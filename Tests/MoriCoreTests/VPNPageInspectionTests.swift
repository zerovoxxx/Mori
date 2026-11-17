import XCTest
@testable import MoriCore

final class VPNPageInspectionTests: XCTestCase {
    typealias F = VPNPageFixtures
    func testBothClientsRequireBothLivePathsEvenWithHTTPSPass() {
        for identity in [F.identity, F.ak] {
            for missingProxy in [true, false] {
                var local = F.local
                if missingProxy { local.proxy = ProxyConfiguration.none }
                else { local.routes = ["en0", "en0"] }
                let report = VPNPageInspector.evaluate(local: local, identity: identity, network: F.success)
                XCTAssertNotEqual(report.overallLevel, .pass)
                let id = missingProxy ? "system-proxy-live" : "tun-live"
                XCTAssertNotEqual(report.checks.first { $0.id == id }?.level, .pass)
            }
        }
    }
    func testAKClashNeverReadsNoLockConfigurationEvenWhenItWouldFail() async {
        var reads = 0; var requests = 0
        let report = await VPNPageInspector.inspect(sample: { VPNPageSample(local: F.local, identity: F.ak) },
            configuration: { reads += 1; return NoLockSnapshot() }, network: { _ in requests += 1; return F.success })
        XCTAssertEqual(reads, 0); XCTAssertEqual(requests, 1)
        XCTAssertEqual(report.overallLevel, .pass); XCTAssertEqual(report.client, .akClash)
        XCTAssertTrue(report.configurationChecks.isEmpty); XCTAssertTrue(report.physicalDNSChecks.isEmpty)
        XCTAssertNil(report.savedCheckedAt)
    }
    func testBothDirectionsRevalidateBeforeAndAfterRequestAndSuppressStaleRows() async {
        for (first, second) in [(F.identity, F.ak), (F.ak, F.identity)] {
            for beforeRequest in [true, false] {
                var samples = 0; var requests = 0
                let report = await VPNPageInspector.inspect(sample: {
                    samples += 1
                    return VPNPageSample(local: F.local, identity: samples >= (beforeRequest ? 2 : 3) ? second : first)
                }, configuration: { F.local }, network: { _ in requests += 1; return F.success })
                XCTAssertEqual(requests, beforeRequest ? 0 : 1)
                XCTAssertEqual(report.state, .stale); XCTAssertNil(report.client)
                XCTAssertTrue(report.checks.isEmpty); XCTAssertTrue(report.liveCounts.isEmpty)
                XCTAssertNotEqual(report.overallLevel, .pass)
            }
        }
    }
    func testBothClientsDenyUnknownOtherAndConflictingOwnership() async {
        for base in [F.identity, F.ak] {
            for scenario in 0..<4 {
                var identity = base
                if scenario == 0 { identity.enumerationComplete = false }
                if scenario == 1 { identity.owners = [VPNPageInstance(pid: 99, started: 1000, path: "/tmp/proxy", client: .other, role: .other)] }
                if scenario == 2 { identity.instances.append(base.client == .noLock ? F.akCore : F.core) }
                if scenario == 3 { identity.ownershipKnown = false; identity.owners = [] }
                var requests = 0
                let report = await VPNPageInspector.inspect(sample: { VPNPageSample(local: F.local, identity: identity) },
                    configuration: { F.local }, network: { _ in requests += 1; return F.success })
                XCTAssertEqual(requests, 0); XCTAssertNotEqual(report.overallLevel, .pass)
                XCTAssertTrue(report.networkChecks.first?.summary.contains("未发送请求") == true)
            }
        }
    }
    func testB10TwoGUIsOneCoreAndAKServiceCoreDoNotConflict() {
        for base in [F.identity, F.ak] {
            var identity = base
            if !identity.instances.contains(F.gui) { identity.instances.append(F.gui) }
            identity.instances.append(F.akGUI)
            let report = VPNPageInspector.evaluate(local: F.local, identity: identity, network: F.success)
            XCTAssertFalse(identity.conflict)
            XCTAssertEqual(report.client, base.client); XCTAssertEqual(report.overallLevel, .pass)
        }
    }
    func testAKServiceRootInvisibleLsofUsesOnlyVerifiedBoundedCommands() async {
        var commands: [(String, [String])] = []
        let identity = await VPNPageCollector.identity(reachability: .reachable, run: { path, args in
            commands.append((path, args))
            if path == "/bin/ps" { return CommandResult(status: 0, output: "52 0 Tue Nov 17 08:54:58 2026 \(F.akCore.path)\n") }
            if path == "/usr/sbin/lsof" { return CommandResult(status: 1, output: "") }
            return CommandResult(status: 0, output: ",interface,state\nverge-mihomo.52,,\ntcp4 127.0.0.1:7892<->*:*,lo0,Listen\ntcp4 198.18.0.1:53<->*:*,utun4,Listen\n")
        }, resolve: { _ in F.akCore })
        XCTAssertTrue(identity.owns(.akClash)); XCTAssertEqual(identity.client, .akClash)
        XCTAssertEqual(commands.map(\.0), ["/bin/ps", "/usr/sbin/lsof", "/usr/bin/nettop"])
        XCTAssertEqual(commands.last?.1, ["-n", "-L", "1", "-p", "52", "-J", "interface,state"])
        XCTAssertTrue(VPNPageInspector.tunnelOwned(F.local, identity: identity))
    }
    func testEstablishedTunnelTrafficCannotAuthorizeTunnelForEitherClient() {
        for core in [F.core, F.akCore] {
            let output = ",interface,state\ncore.\(core.pid),,\ntcp4 10.0.0.1:555<->PRIVATE_REMOTE:443,utun4,Established\n"
            let listeners = VPNPageCollector.nettop(CommandResult(status: 0, output: output), pid: core.pid)
            XCTAssertEqual(listeners?.tunnels, [])
            var sample = VPNPageSample(local: F.local, identity: core.client == .noLock ? F.identity : F.ak)
            sample.identity.tunnelListeners = [core.pid: listeners?.tunnels ?? []]
            sample.local.proxy = ProxyConfiguration.none
            XCTAssertNil(VPNPageInspector.transport(sample))
            XCTAssertNotEqual(VPNPageInspector.evaluate(local: sample.local, identity: sample.identity, network: F.success).overallLevel, .pass)
        }
    }
    func testBrokenEnabledProxyCannotFallBackToOwnedTUNForEitherClient() {
        for identity in [F.identity, F.ak] {
            for proxy in [ProxyConfiguration.https(F.endpoint), .unsupported("PAC"), .https(ProxyEndpoint(host: "127.0.0.1", port: 9999)!)] {
                var sample = VPNPageSample(local: F.local, identity: identity)
                sample.local.proxy = proxy; sample.local.endpointReachability = .refused
                XCTAssertNil(VPNPageInspector.transport(sample))
            }
        }
    }
    func testBothClientsNetworkRulesAndSensitiveDataStayIsolated() async throws {
        for identity in [F.identity, F.ak] {
            for status in [200, 302, 403] {
                let report = await VPNPageInspector.inspect(sample: { VPNPageSample(local: F.local, identity: identity) },
                    configuration: { var local = F.local; local.configuration?["account"] = "PRIVATE_ACCOUNT"; return local },
                    network: { _ in await NoLockNetworkInspector(request: { url in
                        NoLockHTTPResponse(data: Data("<html>PRIVATE_REMOTE</html>".utf8), status: status, url: url)
                    }).inspect() })
                XCTAssertNotEqual(report.overallLevel, .pass)
                let text = String(decoding: try JSONEncoder().encode(report.checks), as: UTF8.self)
                for secret in ["PRIVATE_REMOTE", "PRIVATE_ACCOUNT", "--token", "NolockSocket"] { XCTAssertFalse(text.contains(secret)) }
            }
        }
    }
    func testSameProductMultipleCoresConflictWithoutInventingOtherProduct() {
        for base in [F.identity, F.ak] {
            var identity = base; var duplicate = base.instances.first { $0.role == .core }!
            duplicate.pid += 100; identity.instances.append(duplicate)
            let report = VPNPageInspector.evaluate(local: F.local, identity: identity)
            XCTAssertEqual(report.state, .conflict)
            XCTAssertFalse(report.summary.contains("NoLock 与 AKClash"))
            XCTAssertNil(VPNPageInspector.transport(VPNPageSample(local: F.local, identity: identity)))
        }
    }
    private func endingWithChangedCore(_ cores: [VPNPageInstance], invalidPID: Int32, reuse: Bool) async -> VPNPageIdentity {
        var reads: [Int32: Int] = [:]
        return await VPNPageCollector.identity(reachability: .reachable, run: { path, args in
            if path == "/bin/ps" {
                return CommandResult(status: 0, output: cores.map { "\($0.pid) 0 Tue Nov 17 08:54:58 2026 \($0.path)\n" }.joined())
            }
            if path == "/usr/sbin/lsof" { return CommandResult(status: 0, output: "p\(cores[0].pid)\nn127.0.0.1:7892\n") }
            let pid = Int32(args[4])!
            let endpoint = pid == cores[0].pid ? "tcp4 127.0.0.1:7892<->*:*,lo0,Listen\n" : ""
            return CommandResult(status: 0, output: ",interface,state\ncore.\(pid),,\n" + endpoint + "tcp4 198.18.0.1:53<->*:*,utun4,Listen\n")
        }, resolve: { pid in
            reads[pid, default: 0] += 1
            guard var value = cores.first(where: { $0.pid == pid }) else { return nil }
            if pid == invalidPID && reads[pid, default: 0] >= (pid == cores[0].pid ? 3 : 2) {
                if !reuse { return nil }
                value.started += 1
            }
            return value
        })
    }
    func testEndValidationDiscardsReusedCoreOwnerAndTunnelAssociations() async {
        for core in [F.core, F.akCore] {
            let identity = await endingWithChangedCore([core], invalidPID: core.pid, reuse: true)
            XCTAssertFalse(identity.enumerationComplete)
            XCTAssertTrue(identity.instances.isEmpty)
            XCTAssertTrue(identity.owners.isEmpty)
            XCTAssertNil(identity.tunnelListeners[core.pid])
            XCTAssertFalse(identity.ownershipKnown)
            XCTAssertFalse(identity.owns(core.client))
            var requests = 0
            let report = await VPNPageInspector.inspect(sample: { VPNPageSample(local: F.local, identity: identity) },
                configuration: { F.local }, network: { _ in requests += 1; return F.success })
            XCTAssertEqual(report.state, .unknown); XCTAssertEqual(requests, 0)
            XCTAssertFalse(report.liveChecks.filter { $0.id.hasSuffix("identity-core") }.contains { $0.level == .pass })
        }
    }
    func testEndValidationDisappearingCoreDoesNotInventDualRunningConflict() async {
        let identity = await endingWithChangedCore([F.core, F.akCore], invalidPID: F.akCore.pid, reuse: false)
        XCTAssertFalse(identity.enumerationComplete)
        XCTAssertEqual(identity.instances, [F.core])
        XCTAssertNil(identity.tunnelListeners[F.akCore.pid])
        XCTAssertFalse(identity.conflict)
        var requests = 0
        let report = await VPNPageInspector.inspect(sample: { VPNPageSample(local: F.local, identity: identity) },
            configuration: { F.local }, network: { _ in requests += 1; return F.success })
        XCTAssertEqual(report.state, .unknown); XCTAssertFalse(report.bothClientsRunning)
        XCTAssertFalse(report.summary.contains("同时运行")); XCTAssertEqual(requests, 0)
    }

}
