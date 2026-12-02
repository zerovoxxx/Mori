import XCTest
@testable import MoriCore

final class NoLockPageInspectionTests: XCTestCase {
    typealias F = VPNPageFixtures
    func check(_ report: VPNPageReport, _ id: String) -> NoLockCheck { report.checks.first { $0.id == id || $0.id == "noLock-" + id }! }
    func inspect(_ sample: VPNPageSample) async -> (VPNPageReport, [NetworkTransport]) {
        var requests: [NetworkTransport] = []
        let report = await VPNPageInspector.inspect(sample: { sample }, configuration: { F.local }, network: {
            requests.append($0); return F.success
        })
        return (report, requests)
    }
    func testA01ConfirmedNoLockUsesOwnedTransportAndPreservesDNS() async {
        let (report, sent) = await inspect(VPNPageSample(local: F.local, identity: F.identity))
        XCTAssertEqual(report.state, .active)
        XCTAssertEqual(report.overallLevel, .pass)
        XCTAssertEqual(sent, [.systemHTTPS(F.endpoint)])
        for id in ["identity-gui", "identity-core", "endpoint-owner", "system-proxy-live", "tun-live", "main-dns", "nic-dns-en0"] {
            XCTAssertEqual(check(report, id).level, .pass, id)
        }
        XCTAssertTrue(check(report, "campus-mode").detail.contains("Use hosts"))
    }

    func testNoLockPageAcceptsAliDoHForChinaDomainPolicy() async {
        var saved = F.local
        var config = saved.configuration!
        var patch = config["patchClashConfig"] as! [String: Any]
        var dns = patch["dns"] as! [String: Any]
        dns["nameserver-policy"] = ["geosite:cn": ["https://223.5.5.5/dns-query#DIRECT", "https://223.6.6.6/dns-query#DIRECT"]]
        patch["dns"] = dns
        config["patchClashConfig"] = patch
        saved.configuration = config
        let report = await VPNPageInspector.inspect(
            sample: { VPNPageSample(local: F.local, identity: F.identity) },
            configuration: { saved }, network: { _ in F.success })
        XCTAssertEqual(report.overallLevel, .pass)
        let policy = report.configurationChecks.first { $0.id == "dns-policy" }!
        XCTAssertEqual(policy.level, .pass)
        XCTAssertTrue(policy.summary.contains("中国域名使用阿里 DoH"))
    }

    // A02 changed: AKClash now has its own page and owned probe; NoLock data stays isolated.
    func testA02AKClashHasOwnPageAndCannotBorrowNoLockConfiguration() async {
        var local = F.local; local.coreRunning = false
        let (report, sent) = await inspect(VPNPageSample(local: local, identity: F.ak))
        XCTAssertEqual(report.state, .active)
        XCTAssertEqual(report.client, .akClash)
        XCTAssertEqual(report.summary, "本次检查符合 AKClash 约定")
        XCTAssertEqual(report.overallLevel, .pass)
        XCTAssertEqual(check(report, "system-proxy-live").level, .pass)
        XCTAssertFalse(report.checks.contains { $0.id == "main-dns" })
        XCTAssertTrue(report.savedChecks.isEmpty)
        XCTAssertEqual(sent, [.systemHTTPS(F.endpoint)])
        XCTAssertFalse(report.checks.contains { $0.summary.contains("NoLock") })
        // Reverse safety: a confirmed AKClash core cannot use a NoLock listener.
        var wrong = F.ak; wrong.owners = [F.core]
        let (_, denied) = await inspect(VPNPageSample(local: local, identity: wrong))
        XCTAssertTrue(denied.isEmpty)
    }
    func testA03A04CleanExitAndResidueDifferAndInvalidateSuccess() async {
        let (clean, sent) = await inspect(F.clean)
        XCTAssertEqual(clean.state, .inactive)
        XCTAssertEqual(clean.overallLevel, .info)
        XCTAssertFalse(clean.liveChecks.contains { $0.level == .failure }, "A clean inactive client is not a live NoLock failure")
        XCTAssertTrue(sent.isEmpty)
        XCTAssertNotEqual(F.activeReport.revision, clean.revision)
        var residue = F.clean; residue.local.proxy = .https(F.endpoint)
        let (report, requests) = await inspect(residue)
        XCTAssertEqual(report.state, .residue)
        XCTAssertEqual(report.overallLevel, .warning)
        XCTAssertTrue(requests.isEmpty)
    }
    func testA05SamePortHandoffBeforeOrDuringRequestInvalidates() async {
        for beforeRequest in [true, false] {
            let start = VPNPageSample(local: F.local, identity: F.identity)
            let end = VPNPageSample(local: F.local, identity: F.ak)
            var samples = 0; var requests = 0
            let report = await VPNPageInspector.inspect(sample: {
                samples += 1; return samples >= (beforeRequest ? 2 : 3) ? end : start
            }, configuration: { F.local }, network: { _ in requests += 1; return F.success })
            XCTAssertEqual(report.state, .stale)
            XCTAssertNotEqual(report.overallLevel, .pass)
            XCTAssertEqual(requests, beforeRequest ? 0 : 1)
            XCTAssertEqual(VPNPageInspector.transport(start), .systemHTTPS(F.endpoint))
            XCTAssertNotEqual(start.revision, end.revision)
        }
    }
    func testA06ThirdPartyListenerCannotBorrowCoreIdentity() async {
        var identity = F.identity
        identity.owners = [VPNPageInstance(pid: 61, started: 300, path: "/usr/bin/other-proxy", client: .other, role: .other)]
        let (report, sent) = await inspect(VPNPageSample(local: F.local, identity: identity))
        XCTAssertEqual(report.state, .conflict)
        XCTAssertEqual(check(report, "identity-core").level, .pass)
        XCTAssertNotEqual(check(report, "system-proxy-live").level, .pass)
        XCTAssertTrue(sent.isEmpty)
    }
    func testA07GUIAndCoreLifecycleAreIndependent() {
        var identity = F.identity; identity.instances = [F.gui]; identity.owners = []
        XCTAssertEqual(VPNPageInspector.evaluate(local: F.local, identity: identity).state, .starting)
        identity.instances = [F.core]; identity.owners = [F.core]
        XCTAssertEqual(VPNPageInspector.evaluate(local: F.local, identity: identity).state, .coreOnly)
    }
    func testA08A09RootInvisibleLsofFallsBackToNettopWithoutController() async {
        var commands: [(String, [String])] = []
        let ps = "41 501 Tue Nov 17 08:54:57 2026 \(F.gui.path)\n42 0 Tue Nov 17 08:54:58 2026 \(F.core.path)\n"
        let identity = await VPNPageCollector.identity(reachability: .reachable, run: { path, args in
            commands.append((path, args))
            if path == "/bin/ps" { return CommandResult(status: 0, output: ps) }
            if path == "/usr/sbin/lsof" { return CommandResult(status: 1, output: "") }
            return CommandResult(status: 0, output: ",interface,state\nNolockCore.42,,\ntcp4 127.0.0.1:7892<->*:*,lo0,Listen\ntcp4 198.18.0.1:53<->*:*,utun4,Listen\n")
        }, resolve: { pid in [F.gui, F.core].first { $0.pid == pid } })
        XCTAssertTrue(identity.owns(.noLock))
        XCTAssertEqual(identity.tunnelListeners[F.core.pid], ["utun4"])
        XCTAssertEqual(commands.map(\.0), ["/bin/ps", "/usr/sbin/lsof", "/usr/bin/nettop"])
        XCTAssertEqual(commands.first?.1, ["-axo", "pid=,uid=,lstart=,comm="])
        XCTAssertEqual(commands.last?.1, ["-n", "-L", "1", "-p", "42", "-J", "interface,state"])
        let unknown = await VPNPageCollector.identity(reachability: .reachable, run: { _, _ in CommandResult(status: -1, output: "") })
        XCTAssertFalse(unknown.enumerationComplete)
        XCTAssertEqual(VPNPageInspector.evaluate(local: F.local, identity: unknown).state, .unknown)
    }
    func testA09UDPWithEmptyInterfaceIsNotAnotherProcessHeader() {
        let raw = ",interface,state\nNolockCore.42,,\ntcp4 127.0.0.1:7892<->*:*,lo0,Listen\nudp4 *.1053<->*:*, ,\nudp6 *.1053<->*.*,,\n"
        XCTAssertEqual(VPNPageCollector.nettop(CommandResult(status: 0, output: raw), pid: 42)?.endpoint, true)
    }
    func testA09NativeNettopCSVTrailingDelimiterIsAccepted() {
        let raw = ",interface,state,\nNolockCore.42,,,\ntcp4 127.0.0.1:7892<->*:*,lo0,Listen,\ntcp4 198.18.0.1:53<->*:*,utun4,Listen,\nudp6 *.1053<->*.*,,,\n"
        let value = VPNPageCollector.nettop(CommandResult(status: 0, output: raw), pid: 42)
        XCTAssertEqual(value?.endpoint, true)
        XCTAssertEqual(value?.tunnels, ["utun4"])
    }
    func testA09UnreadableOwnershipWithConfirmedProcessesRemainsUnknown() async {
        let ps = "41 501 Tue Nov 17 08:54:57 2026 \(F.gui.path)\n42 0 Tue Nov 17 08:54:58 2026 \(F.core.path)\n"
        let identity = await VPNPageCollector.identity(reachability: .reachable, run: { path, _ in
            CommandResult(status: path == "/bin/ps" ? 0 : -1, output: path == "/bin/ps" ? ps : "")
        }, resolve: { pid in [F.gui, F.core].first { $0.pid == pid } })
        XCTAssertTrue(identity.enumerationComplete)
        XCTAssertFalse(identity.ownershipKnown)
        let (report, requests) = await inspect(VPNPageSample(local: F.local, identity: identity))
        XCTAssertEqual(check(report, "identity-core").level, .pass)
        XCTAssertEqual(report.state, .unknown)
        XCTAssertTrue(requests.isEmpty)
    }
    func testA10TunnelNeedsListenerAssociationAndKeepsSplitWarning() {
        var identity = F.identity; identity.tunnelListeners = [:]
        var local = F.local
        let report = VPNPageInspector.evaluate(local: local, identity: identity)
        XCTAssertEqual(check(report, "tun-live").level, .unknown)
        XCTAssertTrue(check(report, "tun-live").summary.contains("归属未确认"))
        local.routes = ["utun4", "en0"]
        XCTAssertEqual(check(VPNPageInspector.evaluate(local: local, identity: F.identity), "tun-live").level, .warning)
        local.routes = ["utun4", nil]
        XCTAssertEqual(check(VPNPageInspector.evaluate(local: local, identity: F.identity), "tun-live").level, .unknown)
        local.routes = ["utun5", "utun5"]; local.interfaces?.insert("utun5")
        XCTAssertNotEqual(F.activeReport.revision, VPNPageSample(local: local, identity: F.identity).revision)
    }
    func testA11BothSwitchesAndActualProxyRemainRequired() {
        for key in ["systemProxy", "tun"] {
            var local = F.local
            if key == "systemProxy" { local.configuration?["networkProps"] = ["systemProxy": false] }
            else {
                var patch = local.configuration!["patchClashConfig"] as! [String: Any]
                patch["tun"] = ["enable": false]; local.configuration?["patchClashConfig"] = patch
            }
            XCTAssertEqual(VPNPageInspector.evaluate(local: local, identity: F.identity, network: F.success).overallLevel, .failure)
        }
        var local = F.local; local.proxy = ProxyConfiguration.none
        XCTAssertEqual(VPNPageInspector.transport(VPNPageSample(local: local, identity: F.identity)), .tunnel(["utun4"]))
        XCTAssertEqual(VPNPageInspector.evaluate(local: local, identity: F.identity, network: F.success).overallLevel, .failure)
    }
    func testA12ServiceModeAndPACDoNotRequireGUIParent() async {
        var local = F.local; local.proxy = .unsupported("PAC")
        let (report, requests) = await inspect(VPNPageSample(local: local, identity: F.ak))
        XCTAssertEqual(report.client, .akClash)
        XCTAssertEqual(report.overallLevel, .unknown)
        XCTAssertEqual(check(report, "identity-core").level, .pass)
        XCTAssertTrue(requests.isEmpty)
        for (product, expected) in [("AKClash", VPNPageClient.akClash), ("Clash Verge", .other)] {
            XCTAssertEqual(VPNPageCollector.classify(path: F.akCore.path, metadata: ["CFBundleName": product,
                "CFBundleExecutable": "clash-verge", "CFBundleIdentifier": "io.github.clash-verge-rev.clash-verge-rev"]).0, expected)
        }
    }
    func testA13DualCoresAndConflictingOwnersBlockRequests() async {
        for ownerConflict in [true, false] {
            var identity = F.identity
            if ownerConflict { identity.owners.append(F.akCore) } else { identity.instances.append(F.akCore) }
            let (report, sent) = await inspect(VPNPageSample(local: F.local, identity: identity))
            XCTAssertEqual(report.state, .conflict); XCTAssertTrue(sent.isEmpty)
        }
    }
    func testA14TwoGUIsAreNotDualCoreConflict() {
        var identity = F.identity; identity.instances.append(F.akGUI)
        let report = VPNPageInspector.evaluate(local: F.local, identity: identity, network: F.success)
        XCTAssertEqual(report.state, .active); XCTAssertEqual(report.overallLevel, .pass)
    }
    func testA15CustomPortsAreOutsideFixedContract() {
        var local = F.local
        var patch = local.configuration!["patchClashConfig"] as! [String: Any]
        patch["mixed-port"] = 9999; local.configuration?["patchClashConfig"] = patch
        XCTAssertEqual(check(VPNPageInspector.evaluate(local: local, identity: F.identity), "saved-port").level, .warning)
        local.proxy = .https(ProxyEndpoint(host: "127.0.0.1", port: 9999)!)
        XCTAssertNil(VPNPageInspector.transport(VPNPageSample(local: local, identity: F.identity)))
        XCTAssertEqual(check(VPNPageInspector.evaluate(local: local, identity: F.identity), "system-proxy-live").level, .warning)
    }
    func testA16MetadataMismatchUnreadableAndPIDReuseCannotConfirm() async {
        let valid: [String: Any] = ["CFBundleIdentifier": "com.noapp", "CFBundleExecutable": "Nolock", "CFBundleName": "Nolock"]
        XCTAssertEqual(VPNPageCollector.classify(path: F.core.path, metadata: valid).0, .noLock)
        XCTAssertEqual(VPNPageCollector.classify(path: F.core.path, metadata: [:]).0, .other)
        XCTAssertEqual(VPNPageCollector.classify(path: F.core.path, metadata: nil).0, .unknown)
        XCTAssertEqual(VPNPageCollector.classify(path: "/tmp/NolockCore", metadata: valid).0, .other)
        var reused = F.identity; reused.instances[1].started += 1; reused.owners = [reused.instances[1]]
        XCTAssertNotEqual(F.activeReport.revision, VPNPageSample(local: F.local, identity: reused).revision)
        var calls = 0
        let value = await VPNPageCollector.identity(reachability: .reachable, run: { path, _ in
            if path == "/bin/ps" { return CommandResult(status: 0, output: "42 0 Tue Nov 17 08:54:58 2026 \(F.core.path)\n") }
            return CommandResult(status: -1, output: "")
        }, resolve: { _ in calls += 1; var value = F.core; value.started += UInt64(calls); return value })
        XCTAssertFalse(value.enumerationComplete)
    }
    func testA17TCPDoesNotOverrideHTTPSVerdict() async {
        for level: NoLockLevel in [.unknown, .warning] {
            let result = await VPNPageInspector.inspect(sample: { VPNPageSample(local: F.local, identity: F.identity) },
                configuration: { F.local }, network: { _ in [NoLockCheck(id: "network-chatgpt", title: "ChatGPT", level: level, summary: "HTTP 未通过")] })
            XCTAssertEqual(check(result, "endpoint-owner").level, .pass)
            XCTAssertEqual(check(result, "network-chatgpt").level, level)
            XCTAssertNotEqual(result.overallLevel, .pass)
        }
    }
    func testA17TimeoutAndNonProxyProtocolFailureRemainUnknown() async {
        for code: URLError.Code in [.timedOut, .cannotConnectToHost] {
            let report = await VPNPageInspector.inspect(sample: { VPNPageSample(local: F.local, identity: F.identity) },
                configuration: { F.local }, network: { _ in
                    await NoLockNetworkInspector(request: { _ in throw URLError(code) }).inspect()
                })
            XCTAssertEqual(check(report, "endpoint-owner").level, .pass)
            XCTAssertEqual(check(report, "network-chatgpt").level, .unknown)
            XCTAssertEqual(report.overallLevel, .unknown)
            if code == .timedOut { XCTAssertEqual(check(report, "network-chatgpt").summary, "请求超时") }
        }
    }
    func testA18FailedTruncatedUnrecognizedOutputNeverConfirmsAbsence() {
        for result in [CommandResult(status: -1, output: ""), CommandResult(status: 0, output: "truncated"), CommandResult(status: 0, output: "unknown\n")] {
            XCTAssertNil(VPNPageCollector.processRows(result))
            XCTAssertNil(VPNPageCollector.nettop(result, pid: 42))
            XCTAssertNil(VPNPageCollector.lsof(result))
        }
        var identity = F.identity; identity.ownershipKnown = false
        XCTAssertNotEqual(F.activeReport.revision, VPNPageSample(local: F.local, identity: identity).revision)
    }
    func testA18NegativeSystemUIDDoesNotInvalidateCompleteEnumeration() {
        let output = "1059 -2 Mon Nov 16 08:21:41 2026 /usr/libexec/dhcp6d\n42 0 Tue Nov 17 08:54:58 2026 \(F.core.path)\n"
        XCTAssertEqual(VPNPageCollector.processRows(CommandResult(status: 0, output: output))?.count, 2)
    }
    func testA18IncompleteLsofAndMixedPIDNettopCannotInventOwner() {
        XCTAssertNil(VPNPageCollector.lsof(CommandResult(status: 0, output: "p42\n")))
        let mixed = ",interface,state\nNolockCore.42,,\nother.52,,\ntcp4 127.0.0.1:7892<->*:*,lo0,Listen\n"
        XCTAssertNil(VPNPageCollector.nettop(CommandResult(status: 0, output: mixed), pid: 42))
    }
    func testA19OnlySelectedFieldsAndOnePreferenceKeySurvive() async throws {
        let raw = ",interface,state\nNolockCore.42,,\ntcp4 127.0.0.1:7892<->*:*,lo0,Listen\ntcp4 198.18.0.1:53<->*:*,utun4,Listen\ntcp4 10.0.0.1:555<->PRIVATE_REMOTE:443,utun7,Established\n"
        let listeners = VPNPageCollector.nettop(CommandResult(status: 0, output: raw), pid: 42)!
        XCTAssertEqual(listeners.tunnels, ["utun4"]); XCTAssertTrue(listeners.endpoint)
        var reads: [[String]] = []
        _ = await VPNPageCollector.configuration(run: { path, args in
            if path == "/usr/bin/defaults" { reads.append(args) }
            return CommandResult(status: -1, output: "")
        })
        XCTAssertEqual(reads, [["read", "com.noapp", "flutter.config"]])
        var local = F.local; local.configuration?["account"] = "PRIVATE_ACCOUNT"
        let output = String(decoding: try JSONEncoder().encode(VPNPageInspector.evaluate(local: local, identity: F.identity).checks), as: UTF8.self)
        for secret in ["PRIVATE_REMOTE", "PRIVATE_ACCOUNT", "--token", "NolockSocket"] { XCTAssertFalse(output.contains(secret)) }
    }
    func testA20LegacyContractRemainsUnchangedForSameFixture() {
        var local = F.local; local.coreRunning = false
        let before = NoLockInspector.evaluate(local)
        let page = VPNPageInspector.evaluate(local: local, identity: F.ak)
        XCTAssertEqual(before, NoLockInspector.evaluate(local))
        XCTAssertEqual(before.first { $0.id == "system-proxy-live" }?.level, .pass)
        XCTAssertEqual(NoLockReport(checks: before).overallLevel, .failure)
        XCTAssertEqual(page.client, .akClash)
        XCTAssertTrue(page.savedChecks.isEmpty)
        let runtimeIDs = Set(["core-process", "system-proxy-live", "tun-live"])
        XCTAssertEqual(before.filter { !runtimeIDs.contains($0.id) }, VPNPageInspector.evaluate(local: local, identity: F.identity).savedChecks.filter { $0.id != "saved-port" })
    }
}

// New contract regressions: the previous A02 blocked AKClash as another client.
final class VPNPageContractRegressionTests: XCTestCase {
    typealias F = VPNPageFixtures
    func testAKClashHasItsOwnPassingReportWithoutNoLockPreferenceRead() async {
        var reads = 0
        let report = await VPNPageInspector.inspect(
            sample: { VPNPageSample(local: F.local, identity: F.ak) },
            configuration: { reads += 1; return F.local }, network: { _ in F.success })
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(report.state, .active)
        XCTAssertEqual(report.overallLevel, .pass)
        XCTAssertTrue(report.savedChecks.isEmpty)
        XCTAssertTrue(report.summary.contains("AKClash"))
    }
    func testAKClashThirdPartyOwnerIsAlsoConflict() {
        var id = F.ak
        id.owners = [VPNPageInstance(pid: 61, started: 300, path: "/usr/bin/proxy", client: .other, role: .other)]
        XCTAssertTrue(id.conflict)
    }
}
