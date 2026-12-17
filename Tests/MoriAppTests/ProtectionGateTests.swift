import Darwin
import XCTest
@testable import MoriApp
@testable import MoriCore

@MainActor
func waitUntil(_ message: String = "condition", timeout: TimeInterval = 5,
               file: StaticString = #filePath, line: UInt = #line,
               _ predicate: @MainActor () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !predicate() {
        if Date() >= deadline {
            XCTFail("Timed out waiting for \(message)", file: file, line: line)
            return
        }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
}

@MainActor
private final class GateFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let path = NetworkTransport.tunnel(["utun4"])
    let target = ProcessIdentity(pid: Int32.max, uid: getuid(), started: "fixture", executable: "/bin/echo", kernelStart: 1)
    var connection = NetworkInspection(health: .healthy(interface: "utun4"), transport: .tunnel(["utun4"]))
    var inspection: ProcessInspection
    var observation: ExitHealth = .known(ExitObservation(ip: "8.8.8.8", country: "JP"))
    var splitExit: EgressConsistencyObservation?
    var runtimeExit: EgressConsistencyObservation?
    var runtimePaths: [NetworkTransport] = []
    var beforePairReturns: (() async -> Void)?
    var independentExit: EgressConsistencyObservation?
    var holdIndependent = false
    var pendingIndependent: CheckedContinuation<Void, Never>?
    var exits = 0
    var reads = 0
    var inventoryReads = 0
    var intelligenceCalls = 0
    var scoresByIP: [String: Double] = [:]
    var heavyCalls: [CheckID: Int] = [:]
    var ecosystemReachable: Bool? = true
    var cliAuthEnvKeys: [String] = []
    var dnsError: String?
    var nicDNSStatic: [String] = ["1.1.1.1"]
    var stops: [[ProcessIdentity]] = []
    var holdConnection = false
    var holdExit = false
    var holdInventory = false
    var holdIntelligence = false
    var pendingExits: [CheckedContinuation<Void, Never>] = []
    var cancelledExits = 0
    var pendingConnection: CheckedContinuation<Void, Never>?
    var pendingInventory: CheckedContinuation<Void, Never>?
    var pendingIntelligence: CheckedContinuation<Void, Never>?
    var store: StateStore { StateStore(directory: root) }

    init() { inspection = ProcessInspection(targets: [target]) }
    deinit { try? FileManager.default.removeItem(at: root) }

    func model(useRuntimeConsistency: Bool = false, startMonitoring: Bool = false) -> MoriModel {
        var probes = ProtectionProbes()
        probes.connection = {
            self.reads += 1
            if self.holdConnection { await withCheckedContinuation { self.pendingConnection = $0 } }
            return self.connection
        }
        probes.exit = { _ in
            self.exits += 1
            if self.holdExit { await withCheckedContinuation { self.pendingExits.append($0) } }
            if Task.isCancelled { self.cancelledExits += 1 }
            return self.observation
        }
        if useRuntimeConsistency {
            probes.runtimeConsistency = { path in
                self.runtimePaths.append(path)
                await self.beforePairReturns?()
                if path != self.connection.transport {
                    if self.holdIndependent { await withCheckedContinuation { self.pendingIndependent = $0 } }
                    if let independent = self.independentExit { return independent }
                }
                if let runtimeExit = self.runtimeExit { return runtimeExit }
                if case .known(let exit) = self.observation {
                    return EgressConsistencyObservation(cloudflare: .success(exit), claude: .success(exit))
                }
                return EgressConsistencyObservation(cloudflare: .failure("请求超时"), claude: .failure("请求超时"))
            }
        }
        probes.processes = { _, _ in
            self.inventoryReads += 1
            let inspection = self.inspection
            if self.holdInventory { await withCheckedContinuation { self.pendingInventory = $0 } }
            let url = URL(fileURLWithPath: "/bin/echo")
            let installations = ClaudeInstallations(cliCommands: [url], nativeExecutables: [InstallationDiscovery.canonical(url.path)])
            return (installations, inspection, LaunchTarget.select(installations))
        }
        probes.stop = { targets, _ in self.stops.append(targets); return StopReport() }
        probes.auditProbes = GateAuditRunner.Probes(
            consistency: { _ in
                let (current, splitExit) = await MainActor.run { (self.observation, self.splitExit) }
                if let splitExit { return splitExit }
                switch current {
                case .known(let obs):
                    return EgressConsistencyObservation(cloudflare: .success(obs), claude: .success(obs))
                case .unknown(let reason):
                    return EgressConsistencyObservation(cloudflare: .failure(reason), claude: .failure(reason))
                }
            },
            ecosystem: { _ in
                let reachable = await MainActor.run {
                    self.heavyCalls[.egressEcosystem, default: 0] += 1
                    return self.ecosystemReachable
                }
                return EcosystemObservation(
                    endpoints: [
                        EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 80, reachable: reachable),
                        EcosystemEndpointProbe(host: "api.anthropic.com", httpStatus: 401, milliseconds: 90, reachable: true),
                        EcosystemEndpointProbe(host: "www.anthropic.com", httpStatus: 200, milliseconds: 85, reachable: true),
                    ],
                    serviceIndicator: "none"
                )
            },
            intelligence: { ip, _, _, _ in
                await MainActor.run { self.intelligenceCalls += 1 }
                let shouldHold = await MainActor.run { self.holdIntelligence }
                if shouldHold {
                    await withCheckedContinuation { continuation in
                        Task { @MainActor in self.pendingIntelligence = continuation }
                    }
                }
                let score = await MainActor.run { self.scoresByIP[ip] ?? 95 }
                return .success(IPIntelligenceData(
                    providerName: "Net.Coffee", providerKind: .netCoffee, ip: ip,
                    country: "Japan", countryCode: "JP", city: "Tokyo",
                    asn: 15169, organization: "Example ISP", timezone: "Asia/Tokyo",
                    trustScore: score, isResidential: true, isDatacenter: false,
                    isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false
                ))
            },
            dnsLeak: { _ in
                let error = await MainActor.run {
                    self.heavyCalls[.leakDNS, default: 0] += 1
                    return self.dnsError
                }
                if let error { return .failure(error) }
                return .success(DNSLeakObservation(resolvers: [
                    DNSLeakResolver(ip: "1.1.1.1", countryCode: "US", country: "United States")
                ]))
            },
            stun: { _, _ in
                await MainActor.run { self.heavyCalls[.leakWebRTCUDP, default: 0] += 1 }
                let current = await MainActor.run { self.observation }
                if case .known(let obs) = current {
                    return STUNObservation(mode: .autoTunnel, mappedIPs: [obs.ip], respondedServers: ["stun.cloudflare.com:3478"])
                }
                return STUNObservation(mode: .autoTunnel)
            },
            ipv6: {
                HostIPv6Observation(activeServices: [HostIPv6Service(name: "Wi-Fi", device: "en0", ipv6Enabled: false, active: true)])
            },
            nicDNS: {
                let dns = await MainActor.run { self.nicDNSStatic }
                return HostNICDNSObservation(services: [
                    RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0",
                                      priority: 1, state: .active, staticDNS: dns)
                ])
            },
            hostTimezone: {
                HostTimezoneObservation(identifier: "Asia/Tokyo", localtimeLink: "/var/db/timezone/zoneinfo/Asia/Tokyo", offsetMinutes: 540)
            },
            hostLocale: {
                HostLocaleObservation(appleLocale: "ja_JP", systemLanguages: ["ja-JP"], desktopLanguages: ["ja-JP"])
            },
            hostDevice: {
                await MainActor.run { self.heavyCalls[.fpHostDevice, default: 0] += 1 }
                return HostDeviceObservation(matchedChineseFonts: [], vmPresent: false, gpuModel: "Apple M3", resolution: "2560x1600", virtualGPUDetected: false)
            },
            browserRender: {
                await MainActor.run { self.heavyCalls[.fpBrowserRender, default: 0] += 1 }
                return .success(BrowserRenderSnapshot(
                    timeZone: "Asia/Tokyo", offsetMinutes: 540, languages: ["ja-JP"],
                    platform: "MacIntel", userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
                    webglState: "passed", webglVendor: "Apple", webglRenderer: "Apple GPU", webglHash: "AABBCCDD",
                    canvasState: "passed", canvasHash: "11223344"
                ))
            },
            cliEnv: { _, _, _ in
                let keys = await MainActor.run { self.cliAuthEnvKeys }
                return HostCLIEnvObservation(cliInstallationPaths: ["/opt/homebrew/bin/claude"], detectedAuthEnvKeys: keys)
            }
        )
        return MoriModel(store: store, startMonitoring: startMonitoring, probes: probes)
    }

    func releaseExit() {
        holdExit = false
        for exit in pendingExits { exit.resume() }
        pendingExits.removeAll()
    }
    func releaseConnection() { holdConnection = false; pendingConnection?.resume(); pendingConnection = nil }
    func releaseInventory() { holdInventory = false; pendingInventory?.resume(); pendingInventory = nil }
    func releaseIntelligence() { holdIntelligence = false; pendingIntelligence?.resume(); pendingIntelligence = nil }
    func selectProxy(port: Int = 7891) {
        let path = NetworkTransport.systemHTTPS(ProxyEndpoint(host: "127.0.0.1", port: port)!)
        connection = NetworkInspection(health: .healthy(interface: path.summary), transport: path)
    }
    func enabled(useRuntimeConsistency: Bool = false) async throws -> MoriModel {
        let model = model(useRuntimeConsistency: useRuntimeConsistency)
        model.enableProtection()
        try await waitUntil { model.decision.mayLaunch && !model.checking }
        return model
    }
}

final class ProtectionGateTests: XCTestCase {
    private let switchLock = "系统代理已切换，运行中的 Claude 可能仍在使用旧代理，请检查并解锁。"
    private let switchEvent = "系统代理已切换，当前未运行 Claude，正在重新检测出口。"

    @MainActor func testRepeatedLockedExitDoesNotDiscardManualAudit() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        var state = ProtectionState()
        state.lockedReason = "DNS 出口防泄露：上次发现受限地区"
        state.lastIP = "1.1.1.1"
        state.settings.auditPolicy.setAction(.block, for: .egressIPChurn)
        state.settings.auditPolicy.setAction(.block, for: .leakDNS)
        try f.store.save(state)
        let model = f.model(useRuntimeConsistency: true)
        model.enableProtection()
        try await waitUntil { model.currentObservation != nil && !model.checking }
        f.holdIntelligence = true
        model.startFullAudit()
        try await waitUntil { f.pendingIntelligence != nil }
        await model.refreshExit()
        f.releaseIntelligence()
        try await waitUntil { !model.auditRunning }
        XCTAssertNotNil(model.lastFullAuditAt)
        XCTAssertFalse(model.auditStale)
        XCTAssertEqual(model.auditReport.check(.leakDNS)?.status, .pass)
        XCTAssertEqual(model.auditReport.check(.egressIPChurn)?.status, .fail)
        XCTAssertEqual(try f.store.load().lastIP, state.lastIP)
        XCTAssertEqual(model.state.lockedReason, state.lockedReason)
        XCTAssertFalse(model.canLaunchManaged)
        model.recover()
        try await waitUntil { model.state.lockedReason == nil }
        XCTAssertEqual(try f.store.load().lastIP, "8.8.8.8")
        XCTAssertEqual(model.auditReport.check(.egressIPChurn)?.status, .pass)
        XCTAssertTrue(model.canLaunchManaged)
    }

    @MainActor func testLockedDNSFailureIsRecordedAndManualRetryReplacesIt() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        var state = ProtectionState()
        state.lockedReason = "DNS 出口防泄露：上次检测到受限地区"
        state.settings.auditPolicy.setAction(.block, for: .leakDNS)
        try f.store.save(state)
        let model = f.model(useRuntimeConsistency: true)
        model.enableProtection()
        try await waitUntil { model.currentObservation != nil && !model.checking }
        f.dnsError = "服务暂时不可用 8.8.8.8"
        model.recover()
        try await waitUntil { model.notice.hasPrefix("暂无法解锁") }
        XCTAssertEqual(model.noticeDialog?.jumpTarget, .check(.leakDNS))
        let event = try XCTUnwrap(model.events.first(where: { $0.category == .gate && $0.level == .fail }))
        XCTAssertTrue(event.text.contains("服务暂时不可用"), event.text)
        XCTAssertTrue(event.text.contains(CheckID.leakDNS.title))
        XCTAssertFalse(event.text.contains("8.8.8.8"))
        XCTAssertEqual(try f.store.load().lockedReason, state.lockedReason)
        XCTAssertFalse(model.canLaunchManaged)
        f.dnsError = nil
        model.startFullAudit()
        try await waitUntil { !model.auditRunning }
        XCTAssertEqual(model.auditReport.blockingFailures.map(\.id), [.gateStatePermit])
        XCTAssertEqual(model.state.lockedReason, state.lockedReason)
        XCTAssertTrue(model.events.first?.text.contains("等待手动解锁") == true)
        XCTAssertNotEqual(model.events.first?.level, .fail)
        model.recover()
        try await waitUntil { model.state.lockedReason == nil }
        XCTAssertNil(try f.store.load().lockedReason)
        XCTAssertEqual(model.auditReport.check(.leakDNS)?.status, .pass)
        XCTAssertEqual(model.auditReport.check(.gateStatePermit)?.status, .pass)
        XCTAssertEqual(f.heavyCalls[.leakDNS], 3)
    }

    @MainActor func testMissingProxyRecoveryKeepsCurrentCauseWhenProtectionRechecksLock() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let model = try await f.enabled()
        model.realStopTest()
        let original = try XCTUnwrap(model.state.lockedReason)
        let reason = "无法连接系统 HTTPS 代理，代理软件可能已关闭"
        f.connection = NetworkInspection(health: .unsafe(reason))
        model.recover()
        try await waitUntil { model.notice.hasPrefix("暂无法解锁") }
        XCTAssertTrue(model.notice.contains(reason), model.notice)
        XCTAssertTrue(model.notice.contains(CheckID.netTransport.title), model.notice)
        XCTAssertEqual(model.state.lockedReason, original)
        XCTAssertFalse(model.canLaunchManaged)
    }

    @MainActor func testRecoveryBeforeFullAuditCanLocateFailedProcessCheck() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let model = try await f.enabled(useRuntimeConsistency: true)
        model.realStopTest()
        let original = try XCTUnwrap(model.state.lockedReason)
        f.inspection = ProcessInspection(targets: [], failureReason: "无法读取进程")
        model.recover()
        try await waitUntil { model.notice.hasPrefix("暂无法解锁") }
        XCTAssertFalse(model.auditReport.isCompleteL2)
        XCTAssertEqual(model.gatePresentation.currentIssue?.id, .gateProcessIntegrity)
        XCTAssertTrue(model.notice.contains("无法读取进程"), model.notice)
        XCTAssertEqual(model.noticeDialog?.jumpTarget, .check(.gateProcessIntegrity))
        XCTAssertEqual(model.state.lockedReason, original)
        XCTAssertFalse(model.canLaunchManaged)
    }

    @MainActor func testLockedExitViolationShowsHighestPriorityRuleAndKeepsDetailTarget() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let model = try await f.enabled(useRuntimeConsistency: true)
        model.realStopTest()
        let original = try XCTUnwrap(model.state.lockedReason)
        for (country, expected) in [("CN", CheckID.egressRestricted), ("SG", .egressCountry)] {
            f.observation = .known(ExitObservation(ip: "1.1.1.1", country: country))
            model.recover()
            try await waitUntil { model.notice.hasPrefix("暂无法解锁") }
            let item = try XCTUnwrap(model.auditReport.check(expected))
            XCTAssertEqual(item.status, .fail)
            XCTAssertEqual(model.gatePresentation.currentIssue?.id, expected)
            XCTAssertTrue(model.notice.contains(expected.title), model.notice)
            XCTAssertTrue(model.notice.contains(item.summary), model.notice)
            XCTAssertEqual(model.noticeDialog?.jumpTarget, .check(expected))
            XCTAssertEqual(model.state.lockedReason, original)
            model.clearNotice()
        }
    }

    @MainActor func testMissingPathPreservesDisabledReputationServiceReason() async throws {
        let f = GateFixture()
        var state = ProtectionState()
        state.settings.auditPolicy.providerKind = .disabled
        state.settings.auditPolicy.setAction(.block, for: .ipRiskFlags)
        try f.store.save(state)
        f.connection = NetworkInspection(health: .unknown("代理冲突"))
        let model = f.model()
        model.startFullAudit()
        try await waitUntil { !model.auditRunning }
        let presentation = model.gatePresentation
        for id in [CheckID.ipRiskFlags, .ipNetworkType, .ipTrustScore] {
            let item = try XCTUnwrap(model.auditReport.check(id))
            XCTAssertFalse(presentation.waitsForNetwork(item))
            XCTAssertTrue(presentation.attention.contains(item))
            XCTAssertEqual(presentation.summary(item), "IP 信誉服务已关闭")
        }
    }

    @MainActor func testProxyConflictReplacesResolvedDNSFailureAfterRecheck() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        var state = ProtectionState()
        state.lockedReason = "历史锁定"
        try f.store.save(state)
        f.nicDNSStatic = ["223.5.5.5"]
        f.connection = NetworkInspection(health: .unknown("网卡代理冲突"))
        let model = f.model()
        model.enableProtection()
        model.startFullAudit()
        try await waitUntil { !model.auditRunning && !model.stopping }
        XCTAssertEqual(model.gatePresentation.currentIssue?.id, .leakNICDNS)
        f.nicDNSStatic = ["1.1.1.1"]
        model.recover()
        try await waitUntil { model.notice.hasPrefix("暂无法解锁") }
        XCTAssertEqual(model.auditReport.check(.leakNICDNS)?.status, .pass)
        XCTAssertEqual(model.noticeDialog?.jumpTarget, .check(.netTransport))
        XCTAssertTrue(model.notice.contains("网卡代理冲突"), model.notice)
        XCTAssertEqual(model.state.lockedReason, state.lockedReason)
    }

    func testMissingPathDoesNotHideIndependentFailuresOrTimeouts() {
        var snapshot = AuditObservationSnapshot()
        snapshot.isCompleteL2 = true
        snapshot.local = .unknown("代理冲突")
        snapshot.timedOutChecks = [.leakDNS]
        snapshot.nicDNS = HostNICDNSObservation(services: [
            RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en1",
                              priority: 1, state: .active, staticDNS: ["223.5.5.5"])
        ])
        snapshot.statePermit = AuditStatePermitObservation(lockedReason: "历史锁定")
        let report = AuditEvaluator.evaluate(settings: MoriSettings(), snapshot: snapshot)
        let presentation = GatePresentation(report: report, lockReason: "历史锁定", reputationEnabled: true, processSampled: false)
        XCTAssertEqual(presentation.currentIssue?.id, .leakNICDNS)
        let attention = Set(presentation.attention.map(\.id))
        XCTAssertTrue(attention.isSuperset(of: [.netTransport, .leakNICDNS, .leakDNS]))
        XCTAssertTrue(attention.isDisjoint(with: [.gateStatePermit, .netPathStability, .egressCountry]))
        XCTAssertTrue(presentation.blockingSummary.contains("1 项失败"), presentation.blockingSummary)
        XCTAssertFalse(report.l2Decision.mayLaunch)
    }

    @MainActor func testGRPCSettingIsOptionalLoopbackOnlyAndNotAGateRule() throws {
        let original = MoriSettings()
        let data = try JSONEncoder().encode(original)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("grpcProbePort"))
        var settings = try JSONDecoder().decode(MoriSettings.self, from: data)
        XCTAssertNil(settings.grpcProbePort)
        for invalid in ["", "0", "65536", "-1", "+42", "12.0", " 42", "１２", "example.org:443", "123\n"] {
            settings.grpcProbePort = invalid
            XCTAssertNil(settings.grpcProbeEndpoint)
            XCTAssertEqual(settings.validationIssue?.field, .grpcProbePort)
        }
        for port in ["1", "65535"] {
            settings.grpcProbePort = port
            XCTAssertNil(settings.validationIssue)
            XCTAssertEqual(settings.grpcProbeEndpoint?.url, "http://127.0.0.1:\(port)")
            XCTAssertEqual(settings.configFingerprint(), original.configFingerprint())
        }
    }

    @MainActor func testGRPCObservationPollsOnlyTheSeparatePortAndRestoresActualChecks() async throws {
        let f = GateFixture()
        f.selectProxy()
        let independent = NetworkTransport.systemHTTPS(try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: 17890)))
        let other = ExitObservation(ip: "9.9.9.9", country: "SG")
        f.independentExit = EgressConsistencyObservation(cloudflare: .success(other), claude: .success(other))
        var state = ProtectionState()
        state.settings.grpcProbePort = "17890"
        try f.store.acquireWriter().save(state)
        let model = f.model(useRuntimeConsistency: true, startMonitoring: true)
        try await waitUntil { model.grpcObservation != nil }
        XCTAssertEqual(model.grpcObservation?.status, .consistent("SG"))
        XCTAssertEqual(f.runtimePaths, [independent])
        XCTAssertEqual(model.transport, f.connection.transport)
        XCTAssertNil(model.currentObservation)
        XCTAssertNil(model.state.lastIP)
        XCTAssertTrue(model.exitHistory.isEmpty)
        XCTAssertNil(model.auditReport.claudeExit)
        try await waitUntil("second independent probe", timeout: 13) { f.runtimePaths.count >= 2 }
        XCTAssertEqual(f.runtimePaths, [independent, independent])
        var settings = model.state.settings
        settings.grpcProbePort = nil
        XCTAssertTrue(model.saveSettings(settings))
        try await waitUntil { model.currentObservation?.ip == "8.8.8.8" }
        XCTAssertEqual(f.runtimePaths.last, f.connection.transport)
        XCTAssertNil(model.grpcObservation)
        XCTAssertNil(try f.store.load().settings.grpcProbePort)
    }

    @MainActor func testGRPCInFlightObservationNeverBlocksRealRetryAndStop() async throws {
        let f = GateFixture()
        f.selectProxy()
        let healthy = ExitObservation(ip: "8.8.8.8", country: "JP")
        f.independentExit = EgressConsistencyObservation(cloudflare: .success(healthy), claude: .success(healthy))
        f.holdIndependent = true
        defer { f.pendingIndependent?.resume() }
        var state = ProtectionState()
        state.settings.grpcProbePort = "17890"
        try f.store.acquireWriter().save(state)
        let model = f.model(useRuntimeConsistency: true, startMonitoring: true)
        try await waitUntil { f.pendingIndependent != nil }
        f.observation = .unknown("实际代理超时")
        model.enableProtection()
        try await waitUntil { model.state.lockedReason != nil && !f.stops.isEmpty }
        XCTAssertTrue(model.state.lockedReason?.contains("连续 2 次出口检测失败") == true)
        XCTAssertEqual(f.exits, 2)
        XCTAssertEqual(f.stops.first, [f.target])
        XCTAssertEqual(f.runtimePaths.dropFirst().filter { $0 != f.connection.transport }.count, 0)
        f.pendingIndependent?.resume()
        f.pendingIndependent = nil
        await Task.yield()
        XCTAssertNil(model.grpcObservation)
        XCTAssertNil(model.state.lastIP)
        XCTAssertFalse(model.canLaunchManaged)
    }

    @MainActor func testGRPCComparisonRequiresFourFreshMatchingObservationsAndCannotUpdateGate() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let original = model.currentObservation
        let history = model.exitHistory
        var settings = model.state.settings
        settings.grpcProbePort = "17890"
        XCTAssertTrue(model.saveSettings(settings))
        XCTAssertEqual(try f.store.load().settings.grpcProbePort, "17890")
        f.runtimePaths.removeAll()
        model.compareGRPCExit()
        try await waitUntil { model.grpcComparison?.status == .consistent("JP") }
        XCTAssertEqual(f.runtimePaths.count, 2)
        XCTAssertTrue(f.runtimePaths.contains(f.path))
        let other = ExitObservation(ip: "9.9.9.9", country: "JP")
        let stale = ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: Date().addingTimeInterval(-60))
        let good = try XCTUnwrap(original)
        for (probe, expected) in [
            (EgressConsistencyObservation(cloudflare: .success(other), claude: .success(good)), GRPCProbeResult.Status.different),
            (EgressConsistencyObservation(cloudflare: .success(other), claude: .success(other)), .different),
            (EgressConsistencyObservation(cloudflare: .success(stale), claude: .success(good)), .unavailable),
            (EgressConsistencyObservation(cloudflare: .success(good), claude: .failure("timeout")), .unavailable)
        ] {
            f.independentExit = probe
            model.compareGRPCExit()
            try await waitUntil { !model.comparingGRPC }
            XCTAssertEqual(model.grpcComparison?.status, expected)
        }
        XCTAssertEqual(model.currentObservation, original)
        XCTAssertEqual(model.exitHistory, history)
        XCTAssertNil(model.state.lockedReason)
        XCTAssertTrue(model.canLaunchManaged)
        XCTAssertTrue(f.stops.isEmpty)
        f.independentExit = nil
        model.compareGRPCExit()
        try await waitUntil { model.grpcComparison?.status == .consistent("JP") }
        f.observation = .unknown("网络超时")
        await model.refreshExit()
        XCTAssertNil(model.grpcComparison, "A new failure must clear the previous match")
        XCTAssertNil(model.state.lockedReason)
        settings.grpcProbePort = nil
        XCTAssertTrue(model.saveSettings(settings))
        await model.refreshExit()
        XCTAssertTrue(model.state.lockedReason?.contains("连续 2 次") == true)
    }

    @MainActor func testGRPCComparisonInFlightCannotOverwriteNewerFailure() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let good = try XCTUnwrap(model.currentObservation)
        var settings = model.state.settings
        settings.grpcProbePort = "17890"
        XCTAssertTrue(model.saveSettings(settings))
        f.independentExit = EgressConsistencyObservation(cloudflare: .success(good), claude: .success(good))
        f.holdIndependent = true
        defer { f.pendingIndependent?.resume() }
        f.runtimePaths.removeAll()
        model.compareGRPCExit()
        try await waitUntil { f.pendingIndependent != nil && f.runtimePaths.contains(f.path) }
        f.observation = .unknown("网络超时")
        await model.refreshExit()
        XCTAssertFalse(model.comparingGRPC)
        f.pendingIndependent?.resume()
        f.pendingIndependent = nil
        await Task.yield()
        XCTAssertNil(model.grpcComparison)
        XCTAssertFalse(model.canLaunchManaged)
        XCTAssertNil(model.state.lockedReason)
    }

    @MainActor func testGRPCComparisonExpiresWithOldestSampleAndCannotReviveAnOldActualIP() async throws {
        let now = Date()
        let earlier = ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: now.addingTimeInterval(-22))
        let latest = ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: now)
        let pair = EgressConsistencyObservation(cloudflare: .success(latest), claude: .success(latest))
        let reference = EgressConsistencyObservation(cloudflare: .success(earlier), claude: .success(latest))
        let result = GRPCProbeResult([pair, reference], now: now)
        XCTAssertEqual(result.status(at: now.addingTimeInterval(2)), .consistent("JP"))
        XCTAssertEqual(result.status(at: now.addingTimeInterval(4)), .expired)

        let f = GateFixture()
        f.observation = .known(ExitObservation(ip: "8.8.8.8", country: "JP", timestamp: now.addingTimeInterval(-60)))
        let model = f.model(useRuntimeConsistency: true)
        await model.refreshLocal()
        await model.refreshExit()
        var settings = model.state.settings
        settings.grpcProbePort = "17890"
        XCTAssertTrue(model.saveSettings(settings))
        XCTAssertNil(model.currentObservation)
        settings.grpcProbePort = nil
        XCTAssertTrue(model.saveSettings(settings))
        XCTAssertNil(model.currentObservation)
    }

    @MainActor func testGRPCComparisonRejectsSharedPortAndDropsResultsOnPathChange() async throws {
        let f = GateFixture()
        f.selectProxy()
        let model = f.model(useRuntimeConsistency: true)
        await model.refreshLocal()
        var settings = model.state.settings
        settings.grpcProbePort = "7891"
        XCTAssertTrue(model.saveSettings(settings))
        XCTAssertTrue(model.grpcPortConflict)
        model.compareGRPCExit()
        XCTAssertTrue(f.runtimePaths.isEmpty)
        settings.grpcProbePort = "17890"
        XCTAssertTrue(model.saveSettings(settings))
        // The OS route can change between the last local check and the click.
        f.selectProxy(port: 7893)
        model.compareGRPCExit()
        try await waitUntil { !model.comparingGRPC }
        XCTAssertEqual(model.grpcComparison?.status, .unavailable)
        XCTAssertFalse(f.runtimePaths.contains(try XCTUnwrap(model.transport)))
        f.selectProxy()
        f.holdIndependent = true
        defer { f.pendingIndependent?.resume() }
        model.compareGRPCExit()
        try await waitUntil { f.pendingIndependent != nil }
        f.selectProxy(port: 7892)
        await model.refreshLocal()
        f.pendingIndependent?.resume()
        f.pendingIndependent = nil
        await Task.yield()
        XCTAssertNil(model.grpcComparison)
        XCTAssertFalse(model.comparingGRPC)
        model.didWake()
        let count = f.runtimePaths.count
        model.compareGRPCExit()
        XCTAssertEqual(f.runtimePaths.count, count)
        XCTAssertFalse(model.comparingGRPC)
    }

    @MainActor func testIdleProxySwitchVerifiesEachNewPathAndAutomaticallyRefreshesExit() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let original = NetworkTransport.systemHTTPS(try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: 7890)))
        f.connection = NetworkInspection(health: .healthy(interface: original.summary), transport: original)
        let model = try await f.enabled()
        let newPort = NetworkTransport.systemHTTPS(try XCTUnwrap(ProxyEndpoint(host: "127.0.0.1", port: 7891)))
        for path in [newPort, f.path] {
            let scans = f.inventoryReads
            let exits = f.exits
            f.connection = NetworkInspection(health: .healthy(interface: path.summary), transport: path)
            await model.refreshLocal()
            guard model.state.lockedReason == nil else { return XCTFail("An idle switch must verify before locking") }
            try await waitUntil("post-switch inventory and exit") {
                f.inventoryReads > scans && f.exits > exits && model.canLaunchManaged
            }
            XCTAssertTrue(f.stops.isEmpty)
            XCTAssertNil(try f.store.load().lockedReason)
            XCTAssertEqual(model.auditReport.check(.netPathStability)?.status, .pass)
            XCTAssertEqual(model.auditReport.check(.gateStatePermit)?.status, .pass)
        }
        let events = model.events.filter { $0.text == switchEvent }
        XCTAssertEqual(events.count, 2)
        XCTAssertTrue(events.allSatisfy { $0.category == .audit && $0.level == .info })
        events.forEach { assertCleanMoriCopy($0.text) }
    }

    @MainActor func testKnownProcessTripsImmediatelyAndOnlyManualRecoveryClearsSwitchLock() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let scans = f.inventoryReads
        f.selectProxy()
        await model.refreshLocal()
        XCTAssertEqual(model.state.lockedReason, switchLock)
        XCTAssertEqual(f.inventoryReads, scans)
        try await waitUntil { f.stops.contains([f.target]) && (try? f.store.load().lockedReason) == self.switchLock }
        f.inspection = ProcessInspection(targets: [])
        f.selectProxy(port: 7890)
        await model.refreshLocal()
        await model.refreshExit()
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning }
        XCTAssertEqual(model.auditReport.check(.gateStatePermit)?.status, .fail)
        model.pauseProtection()
        model.recover()
        XCTAssertEqual(try f.store.load().lockedReason, switchLock)
        model.enableProtection()
        try await waitUntil { !model.checking && model.processStatus == .healthy(count: 0) }
        XCTAssertEqual(model.state.lockedReason, switchLock)
        model.recover()
        try await waitUntil { model.state.lockedReason == nil }
        XCTAssertNil(try f.store.load().lockedReason)
        XCTAssertEqual(model.auditReport.check(.gateStatePermit)?.status, .pass)
    }

    @MainActor func testPostSwitchProcessPartialUnknownAndAssociatedResultsAllLock() async throws {
        for scenario in ["new process", "partial", "unknown", "associated"] {
            let f = GateFixture()
            f.inspection = ProcessInspection(targets: [])
            let model = try await f.enabled()
            switch scenario {
            case "new process": f.inspection = ProcessInspection(targets: [f.target])
            case "partial": f.inspection = ProcessInspection(targets: [f.target], failureReason: "进程检查不完整")
            case "unknown": f.inspection = ProcessInspection(targets: [], failureReason: "无法读取进程")
            default: f.inspection.associated = [f.target.pid: 1]
            }
            f.selectProxy()
            await model.refreshLocal()
            try await waitUntil(scenario) { (try? f.store.load().lockedReason) == self.switchLock }
            XCTAssertEqual(model.state.lockedReason, switchLock)
            XCTAssertFalse(model.canLaunchManaged)
            if !f.inspection.targets.isEmpty { try await waitUntil { f.stops.contains([f.target]) } }
        }
    }

    @MainActor func testSwitchVerificationRejectsLaunchAndOutstandingPermitEvenWithFreshExit() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let model = try await f.enabled()
        let offer = await model.authorizeCLI(pid: getpid())
        let permit = try XCTUnwrap(offer)
        f.holdInventory = true
        defer { f.releaseInventory() }
        f.selectProxy()
        await model.refreshLocal()
        try await waitUntil { f.pendingInventory != nil }
        // The background exit loop can finish before the post-switch inventory.
        await model.refreshExit()
        XCTAssertNotNil(model.currentObservation)
        let pending = try XCTUnwrap(model.auditReport.check(.netPathStability))
        XCTAssertEqual(pending.status, .unknown)
        assertCleanMoriCopy(pending.summary)
        XCTAssertEqual(model.auditReport.l1Decision, .wait(pending.summary))
        XCTAssertEqual(model.auditReport.l2Decision, .wait(pending.summary))
        XCTAssertFalse(model.canLaunchManaged)
        XCTAssertFalse(model.confirmCLI(permit, pid: getpid()))
        let rejected = await model.authorizeCLI(pid: getpid())
        XCTAssertNil(rejected)
        XCTAssertNil(model.state.lockedReason)
        f.releaseInventory()
        try await waitUntil { model.canLaunchManaged }
    }

    @MainActor func testSwitchDiscardsInventoryStartedOnOldPathAndChecksAgainWhenPathFlipsBack() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let model = try await f.enabled()
        let exits = f.exits
        f.holdInventory = true
        model.recheck()
        try await waitUntil { f.pendingInventory != nil && f.exits > exits && !model.checking }
        let scans = f.inventoryReads
        f.selectProxy()
        await model.refreshLocal()
        f.connection = NetworkInspection(health: .healthy(interface: "utun4"), transport: f.path)
        await model.refreshLocal()
        XCTAssertFalse(model.canLaunchManaged)
        f.inspection = ProcessInspection(targets: [f.target])
        f.releaseInventory()
        try await waitUntil { f.stops.contains([f.target]) }
        XCTAssertGreaterThan(f.inventoryReads, scans)
        XCTAssertEqual(model.state.lockedReason, switchLock)
        XCTAssertFalse(model.events.contains { $0.text == switchEvent })
    }

    @MainActor func testSwitchInventoryDeadlineLocksAndLateZeroCannotUnlock() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let model = try await f.enabled()
        f.holdInventory = true
        defer { f.releaseInventory() }
        f.selectProxy()
        await model.refreshLocal()
        try await waitUntil("post-switch scan deadline", timeout: 11) { model.state.lockedReason == self.switchLock }
        f.releaseInventory()
        await model.refreshLocal()
        XCTAssertEqual(model.state.lockedReason, switchLock)
        XCTAssertFalse(model.events.contains { $0.text == switchEvent })
    }

    @MainActor func testSwitchRejectsZeroInventoryStartedBeforeNewPathWasObserved() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let model = try await f.enabled()
        f.holdConnection = true
        let local = Task { await model.refreshLocal() }
        try await waitUntil { f.pendingConnection != nil }
        f.holdInventory = true
        model.recheck()
        try await waitUntil { f.pendingInventory != nil }
        f.selectProxy()
        f.releaseConnection()
        await local.value
        f.inspection = ProcessInspection(targets: [f.target])
        f.releaseInventory()
        try await waitUntil { model.state.lockedReason == self.switchLock && f.stops.contains([f.target]) }
        XCTAssertFalse(model.events.contains { $0.text == switchEvent })
    }

    @MainActor func testVerifiedSwitchRefreshesNewExitBeforeOlderProbeFinishes() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let model = try await f.enabled()
        f.holdExit = true
        defer { f.releaseExit() }
        var oldReturned = false
        let old = Task { await model.refreshExit(); oldReturned = true }
        try await waitUntil { f.pendingExits.count == 1 }
        let exits = f.exits
        f.selectProxy()
        await model.refreshLocal()
        try await waitUntil { model.events.contains { $0.text == self.switchEvent } }
        XCTAssertFalse(model.canLaunchManaged)
        try await waitUntil("new path starts while obsolete probe is suspended", timeout: 1) {
            oldReturned && f.pendingExits.count == 2
        }
        guard f.pendingExits.count == 2 else { return }
        f.pendingExits.removeFirst().resume()
        try await waitUntil { f.cancelledExits == 1 }
        XCTAssertTrue(model.checking)
        XCTAssertNil(model.currentObservation)
        f.observation = .known(ExitObservation(ip: "1.1.1.1", country: "JP"))
        f.releaseExit()
        await old.value
        try await waitUntil { f.exits > exits && model.canLaunchManaged }
        XCTAssertEqual(model.currentObservation?.ip, "1.1.1.1")
        XCTAssertNil(model.state.lockedReason)
    }

    @MainActor func testPolicyInvalidationCancelsPairWithoutStartingFallback() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let exits = f.exits
        f.observation = .unknown("请求超时")
        var pending: CheckedContinuation<Void, Never>?
        var cancelled: Bool?
        f.beforePairReturns = {
            await withCheckedContinuation { pending = $0 }
            cancelled = Task.isCancelled
        }
        let old = Task { await model.refreshExit() }
        try await waitUntil { pending != nil }
        model.pauseProtection()
        XCTAssertFalse(model.checking)
        pending?.resume()
        await old.value
        try await waitUntil { cancelled != nil }
        XCTAssertEqual(cancelled, true)
        XCTAssertEqual(f.exits, exits)
        XCTAssertFalse(model.events.contains { $0.text.contains("1/2") })
        XCTAssertTrue(f.stops.isEmpty)
    }

    @MainActor func testCancellingOneWaiterAndEditingObservationPortKeepSharedExitAlive() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        f.observation = .unknown("请求超时")
        f.holdExit = true
        let first = Task { await model.refreshExit() }
        try await waitUntil { !f.pendingExits.isEmpty }
        first.cancel()
        var settings = model.state.settings
        settings.grpcProbePort = "17890"
        XCTAssertTrue(model.saveSettings(settings))
        XCTAssertTrue(model.checking)
        Task { f.releaseExit() }
        await model.refreshExit()
        await first.value
        XCTAssertEqual(f.cancelledExits, 0)
        XCTAssertEqual(f.exits, 1)
        XCTAssertNil(model.state.lockedReason)
        await model.refreshExit()
        XCTAssertTrue(model.state.lockedReason?.contains("连续 2 次") == true)
    }

    @MainActor func testFreshWaiterDoesNotRestartExitAfterSharedProbeTrips() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let pairs = f.runtimePaths.count
        f.observation = .known(ExitObservation(ip: "223.5.5.5", country: "CN"))
        var pending: CheckedContinuation<Void, Never>?
        f.beforePairReturns = { await withCheckedContinuation { pending = $0 } }
        let patrol = Task { await model.refreshExit() }
        try await waitUntil { pending != nil }
        f.beforePairReturns = nil
        // The shared patrol itself confirms a violation while a newer check waits.
        Task { pending?.resume() }
        await model.refreshExit(after: ContinuousClock.now)
        await patrol.value
        XCTAssertNotNil(model.state.lockedReason)
        XCTAssertFalse(model.canLaunchManaged)
        XCTAssertEqual(f.runtimePaths.count, pairs + 1)
        XCTAssertEqual(f.exits, 0)
        try await waitUntil { f.stops.first == [f.target] }
    }

    @MainActor func testPauseCancelsSwitchAndWakeVerifiesAgainstPreSleepBaseline() async throws {
        for wake in [false, true] {
            let f = GateFixture()
            f.inspection = ProcessInspection(targets: [])
            let model = try await f.enabled()
            f.holdInventory = true
            f.selectProxy()
            await model.refreshLocal()
            try await waitUntil { f.pendingInventory != nil }
            if wake { model.didWake() } else { model.pauseProtection() }
            f.inspection = ProcessInspection(targets: [f.target])
            await model.refreshLocal()
            f.releaseInventory()
            if wake {
                try await waitUntil { model.state.lockedReason == self.switchLock && f.stops.contains([f.target]) }
            } else {
                model.startFullAudit()
                try await waitUntil { !model.auditRunning }
                XCTAssertEqual(model.auditReport.check(.netPathStability)?.status, .pass)
                XCTAssertNil(model.state.lockedReason)
                XCTAssertTrue(f.stops.isEmpty)
            }
            XCTAssertFalse(model.events.contains { $0.text == switchEvent })
        }
    }

    @MainActor func testIdleSwitchStillTripsOnRestrictedOrWrongNewExit() async throws {
        for (country, check) in [("CN", CheckID.egressRestricted), ("US", .egressCountry)] {
            let f = GateFixture()
            f.inspection = ProcessInspection(targets: [])
            let model = try await f.enabled(useRuntimeConsistency: true)
            f.observation = .known(ExitObservation(ip: "1.1.1.1", country: country))
            f.selectProxy()
            await model.refreshLocal()
            try await waitUntil { model.state.lockedReason != nil }
            XCTAssertEqual(model.auditReport.check(check)?.status, .fail)
            XCTAssertNotEqual(model.state.lockedReason, switchLock)
            XCTAssertTrue(model.events.contains { $0.text == switchEvent })
        }
    }

    @MainActor func testUnsafeConnectionDuringSwitchImmediatelyLatchesEvenWithZeroProcesses() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let model = try await f.enabled()
        f.holdInventory = true
        f.selectProxy()
        await model.refreshLocal()
        try await waitUntil { f.pendingInventory != nil }
        f.connection = NetworkInspection(health: .unsafe("系统代理不可用"))
        await model.refreshLocal()
        XCTAssertEqual(model.state.lockedReason, "系统代理不可用")
        f.releaseInventory()
        f.selectProxy()
        await model.refreshLocal()
        XCTAssertEqual(model.state.lockedReason, "系统代理不可用")
        XCTAssertFalse(model.events.contains { $0.text == switchEvent })
    }

    @MainActor func testNoticeSeverityFollowsActionAndClearsWithMessage() async throws {
        let fixture = GateFixture()
        let model = fixture.model()
        model.realStopTest()
        XCTAssertTrue(model.noticeIsError)
        XCTAssertFalse(model.notice.isEmpty)
        model.clearNotice()
        XCTAssertTrue(model.notice.isEmpty)
        XCTAssertFalse(model.noticeIsError)

        var invalid = model.state.settings
        invalid.country = "CN"
        XCTAssertFalse(model.saveSettings(invalid))
        XCTAssertTrue(model.noticeIsError)
        XCTAssertTrue(model.notice.contains("请选择其他地区"))
        XCTAssertTrue(model.saveSettings(model.state.settings))
        XCTAssertEqual(model.notice, "设置已保存")
        XCTAssertFalse(model.noticeIsError)
    }

    @MainActor func testAllSimulationScenariosUseSandboxAndDescribeOutcome() {
        let fixture = GateFixture()
        let model = fixture.model()
        XCTAssertEqual(MoriSimulationScenario.allCases.count, 6)
        for scenario in MoriSimulationScenario.allCases {
            model.simulate(scenario)
            let text = model.simulationOutput.joined(separator: "\n")
            XCTAssertTrue(text.contains("场景：\(scenario.title)"))
            if scenario == .networkTimeout {
                XCTAssertTrue(text.contains("运行中：继续运行"))
                XCTAssertTrue(text.contains("新启动：暂缓启动和解锁"))
                XCTAssertTrue(text.contains("连续 2 次出口检测失败：立即停止 Claude 并锁定"))
                XCTAssertFalse(text.contains("仍保持锁定"))
            } else {
                XCTAssertTrue(text.contains("运行中：停止 Claude 并锁定"))
                XCTAssertTrue(text.contains("新启动：解锁前不能启动"))
                XCTAssertTrue(text.contains("网络恢复后：仍保持锁定"))
                XCTAssertTrue(text.contains("手动解锁复检：已解锁"))
            }
            XCTAssertTrue(text.contains("模拟完成，不影响真实保护状态和运行中的 Claude"))
            XCTAssertFalse(model.state.enabled)
            XCTAssertNil(model.state.lockedReason)
            XCTAssertTrue(fixture.stops.isEmpty)
        }
    }

    @MainActor func testOnlyBlockingProbesRunAtLaunchAndOnExitChange() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let first = await model.authorizeCLI(pid: getpid())
        XCTAssertNotNil(first)
        XCTAssertEqual(f.intelligenceCalls, 0)
        XCTAssertTrue(f.heavyCalls.isEmpty)
        model.updateCheckAction(.block, for: .ipTrustScore)
        try await waitUntil { f.intelligenceCalls == 1 && model.auditReport.check(.ipTrustScore)?.status == .pass }
        let next = await model.authorizeCLI(pid: getpid())
        XCTAssertNotNil(next)
        XCTAssertEqual(f.intelligenceCalls, 1)
        f.observation = .known(ExitObservation(ip: "1.1.1.1", country: "JP"))
        await model.refreshExit()
        try await waitUntil { f.intelligenceCalls == 2 && model.auditReport.check(.ipTrustScore)?.status == .pass }
        XCTAssertTrue(f.heavyCalls.isEmpty)
        model.resetAuditPolicyToDefault()
        XCTAssertTrue(try f.store.load().settings.auditPolicy.isDefaultPolicy)
        XCTAssertEqual(model.auditReport.blockingStrategyCount, 12)
    }

    @MainActor func testRuntimeEcosystemRequiresTwoIndependentFailedSamples() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        f.ecosystemReachable = false
        model.updateCheckAction(.block, for: .egressEcosystem)
        try await waitUntil { model.auditReport.check(.egressEcosystem)?.status == .fail }
        XCTAssertNil(model.state.lockedReason)
        XCTAssertFalse(model.auditReport.l2Decision.mayLaunch)
        let permit = await model.authorizeCLI(pid: getpid())
        XCTAssertNil(permit)
        XCTAssertNil(model.state.lockedReason, "An admission probe cannot shorten the five-second recheck interval")
        await model.refreshLocal()
        XCTAssertTrue(f.stops.isEmpty)
        try await waitUntil("five-second retry stops running Claude", timeout: 8) {
            f.heavyCalls[.egressEcosystem] == 3 && !f.stops.isEmpty && (try? f.store.load().lockedReason) != nil
        }
        XCTAssertEqual(f.stops.first, [f.target])
    }

    @MainActor func testPartialClaudeTimeoutCannotChangeTheConfirmedChurnBaseline() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let baseline = try XCTUnwrap(model.state.lastIP)
        let other = ExitObservation(ip: "1.1.1.1", country: "JP")
        let original = ExitObservation(ip: baseline, country: "JP")
        f.runtimeExit = EgressConsistencyObservation(cloudflare: .success(other), claude: .success(original))
        model.updateCheckAction(.block, for: .egressIPChurn)
        await model.refreshExit()
        let timeout = EgressConsistencyObservation(cloudflare: .success(other), claude: .failure("请求超时"))
        f.runtimeExit = timeout
        f.splitExit = timeout
        await model.refreshExit()
        XCTAssertEqual(model.auditReport.check(.egressIPChurn)?.status, .unknown)
        XCTAssertNil(model.state.lockedReason)
        let permit = await model.authorizeCLI(pid: getpid())
        XCTAssertNil(permit)
        XCTAssertTrue(f.stops.isEmpty)
        model.updateCheckAction(.warn, for: .egressIPChurn)
        await model.refreshExit()
        XCTAssertEqual(try f.store.load().lastIP, baseline)
    }

    @MainActor func testWakeRetriesBlockingReputationAsSoonAsSameExitReturns() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        model.updateCheckAction(.block, for: .ipTrustScore)
        try await waitUntil { model.auditReport.check(.ipTrustScore)?.status == .pass }
        let calls = f.intelligenceCalls
        model.didWake()
        await model.refreshLocal()
        try await waitUntil { model.auditReport.check(.leakNICDNS)?.status == .pass }
        XCTAssertEqual(f.intelligenceCalls, calls)
        await model.refreshExit()
        try await waitUntil("same exit is checked without waiting for the 10-minute TTL") {
            f.intelligenceCalls == calls + 1 && model.auditReport.check(.ipTrustScore)?.status == .pass
        }
    }

    @MainActor func testRecoveryOnlyAcceptsChangedIPAfterEveryBlockerClears() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let baseline = try XCTUnwrap(model.state.lastIP)
        model.updateCheckAction(.block, for: .egressIPChurn)
        let nextIP = "1.1.1.1"
        f.observation = .known(ExitObservation(ip: nextIP, country: "JP"))
        await model.refreshExit()
        try await waitUntil { model.state.lockedReason != nil && !model.stopping && !f.stops.isEmpty }
        XCTAssertEqual(model.state.lastIP, baseline)
        f.nicDNSStatic = ["192.168.1.1"]
        model.recover()
        try await waitUntil { model.notice.hasPrefix("暂无法解锁") }
        XCTAssertEqual(try f.store.load().lastIP, baseline)
        f.nicDNSStatic = ["1.1.1.1"]
        model.recover()
        try await waitUntil { model.state.lockedReason == nil }
        XCTAssertEqual(model.notice, "检查通过，已解锁")
        XCTAssertFalse(model.noticeIsError)
        XCTAssertEqual(try f.store.load().lastIP, nextIP)
        await model.refreshExit()
        XCTAssertEqual(model.auditReport.check(.egressIPChurn)?.status, .pass)
        XCTAssertNil(model.state.lockedReason)
    }

    @MainActor func testConfirmedLocalFaultAtAdmissionTripsEvenIfExitTimesOut() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let previous = await model.authorizeCLI(pid: getpid())
        XCTAssertNotNil(previous)
        f.nicDNSStatic = ["192.168.1.1"]
        f.observation = .unknown("请求超时")
        let permit = await model.authorizeCLI(pid: getpid())
        XCTAssertNil(permit)
        XCTAssertEqual(model.auditReport.check(.leakNICDNS)?.status, .fail)
        try await waitUntil { f.stops.first == [f.target] && (try? f.store.load().lockedReason) != nil }
    }

    @MainActor func testManualWarningReportsIPChangeItJustObserved() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        f.observation = .known(ExitObservation(ip: "1.1.1.1", country: "JP"))
        model.startFullAudit()
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(model.auditReport.check(.egressIPChurn)?.status, .fail)
        XCTAssertTrue(model.auditReport.l2Decision.mayLaunch)
        XCTAssertNil(model.state.lockedReason)
        model.startFullAudit()
        try await waitUntil { !model.auditRunning }
        XCTAssertEqual(model.auditReport.check(.egressIPChurn)?.status, .pass)
    }

    @MainActor func testUnexpectedFingerprintDriftOnCurrentPermitTripsProtection() async throws {
        let f = GateFixture()
        let endpoint = "https://reputation.example/check"
        var state = ProtectionState()
        state.settings.auditPolicy.customReputationURL = endpoint
        try f.store.save(state)
        let model = try await f.enabled(useRuntimeConsistency: true)
        let offer = await model.authorizeCLI(pid: getpid())
        let permit = try XCTUnwrap(offer)
        try AuditSecretStore(directory: f.root).saveKey("fixture-secret", for: endpoint)
        XCTAssertNotEqual(permit.configFingerprint, model.currentConfigFingerprint)
        XCTAssertFalse(model.confirmCLI(permit, pid: getpid()))
        try await waitUntil { f.stops.first == [f.target] && (try? f.store.load().lockedReason) != nil }
        XCTAssertEqual(model.auditReport.check(.gateStatePermit)?.status, .fail)
    }

    @MainActor func testTerminalOverrideRequiresCurrentPermitAndTripsProtection() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let first = await model.authorizeCLI(pid: getpid())
        let old = try XCTUnwrap(first)
        model.updateCheckAction(.warn, for: .gateCLIEnv)
        model.terminalEnvironmentViolation(old, pid: getpid())
        XCTAssertNil(model.state.lockedReason)
        model.resetAuditPolicyToDefault()
        let second = await model.authorizeCLI(pid: getpid())
        model.terminalEnvironmentViolation(try XCTUnwrap(second), pid: getpid())
        try await waitUntil { !f.stops.isEmpty && (try? f.store.load().lockedReason) != nil }
        XCTAssertEqual(model.auditReport.check(.gateCLIEnv)?.status, .fail)
    }

    @MainActor func testFullAuditConfirmsSplitExitAndStopsRunningClaude() async throws {
        let fixture = GateFixture()
        let model = try await fixture.enabled()
        fixture.splitExit = EgressConsistencyObservation(
            cloudflare: .success(ExitObservation(ip: "8.8.8.8", country: "JP")),
            claude: .success(ExitObservation(ip: "8.8.4.4", country: "US"))
        )
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && !model.stopping }
        try await waitUntil("full audit writes the protection lock") {
            (try? fixture.store.load().lockedReason) != nil
        }
        XCTAssertEqual(model.auditReport.check(.egressConsistency)?.status, .fail)
        XCTAssertNotNil(model.state.lockedReason)
        XCTAssertNotNil(try fixture.store.load().lockedReason)
        XCTAssertEqual(fixture.stops.first, [fixture.target])
    }

    @MainActor func testRuntimeDualTargetFaultStopsAndPersistsLockWithHealthyPrimary() async throws {
        let faults: [(ip: String, country: String, requireExactIP: Bool)] = [
            ("223.5.5.5", "CN", false),
            ("8.8.4.4", "US", false),
            ("8.8.4.4", "JP", true),
        ]
        for fault in faults {
            let fixture = GateFixture()
            var settings = ProtectionState()
            settings.settings.auditPolicy.setAction(fault.requireExactIP ? .block : .warn, for: .egressConsistency)
            try fixture.store.save(settings)
            let model = try await fixture.enabled(useRuntimeConsistency: true)
            fixture.runtimeExit = EgressConsistencyObservation(
                cloudflare: .success(ExitObservation(ip: fault.ip, country: fault.country)),
                claude: .success(ExitObservation(ip: "8.8.8.8", country: "JP"))
            )
            await model.refreshExit()

            XCTAssertEqual(model.currentObservation?.country, "JP")
            let id: CheckID = fault.country == "CN" ? .egressRestricted : (fault.requireExactIP ? .egressConsistency : .egressCountry)
            let failedCheck = try XCTUnwrap(model.auditReport.check(id))
            let reason = id.isHard ? failedCheck.summary : "\(id.title)：\(failedCheck.summary)"
            XCTAssertEqual(failedCheck.status, .fail)
            XCTAssertEqual(model.decision, .trip(reason))
            XCTAssertEqual(model.state.lockedReason, reason)
            try await waitUntil("running Claude stopped and lock persisted") {
                fixture.stops.first == [fixture.target]
                    && (try? fixture.store.load().lockedReason) == reason
            }
        }
    }

    @MainActor func testSecondExitFailureStopsImmediatelyAndRequiresManualRecovery() async throws {
        let f = GateFixture()
        f.selectProxy()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let healthy = f.observation
        f.observation = .unknown("请求失败或超时")
        await model.refreshExit()
        XCTAssertNil(model.state.lockedReason)
        XCTAssertTrue(f.stops.isEmpty)
        XCTAssertFalse(model.canLaunchManaged)
        XCTAssertTrue(model.events.contains { $0.level == .warn && $0.text.contains("1/2") })

        await model.refreshExit()
        let reason = try XCTUnwrap(model.state.lockedReason)
        XCTAssertTrue(reason.contains("连续 2 次出口检测失败"))
        XCTAssertEqual(model.statusBarPosture, .l1Locked)
        try await waitUntil { f.stops == [[f.target]] && (try? f.store.load().lockedReason) == reason }
        f.observation = healthy
        await model.refreshExit()
        XCTAssertEqual(model.state.lockedReason, reason)
        XCTAssertFalse(model.canLaunchManaged)
        model.recover()
        try await waitUntil { model.state.lockedReason == nil }
        XCTAssertNil(try f.store.load().lockedReason)
        f.observation = .unknown("请求超时")
        await model.refreshExit()
        XCTAssertNil(model.state.lockedReason)
    }

    @MainActor func testExitRetryChecksRestrictedFallbackEvenWhenPrimaryRecovers() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let healthy = try XCTUnwrap(model.currentObservation)
        f.observation = .unknown("请求超时")
        await model.refreshExit()
        XCTAssertNil(model.state.lockedReason)
        f.runtimeExit = EgressConsistencyObservation(cloudflare: .success(healthy), claude: .success(healthy))
        f.observation = .known(ExitObservation(ip: "223.5.5.5", country: "CN"))
        await model.refreshExit()
        let reason = try XCTUnwrap(model.state.lockedReason)
        XCTAssertFalse(reason.contains("连续 2 次"))
        XCTAssertEqual(model.currentObservation, healthy)
        XCTAssertEqual(model.state.lastIP, healthy.ip)
        try await waitUntil { f.stops.first == [f.target] }
    }

    @MainActor func testExitRetryStopsOnConfirmedPrimaryViolationBeforeFallbackReturns() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        f.observation = .unknown("请求超时")
        await model.refreshExit()
        XCTAssertNil(model.state.lockedReason)
        let restricted = ExitObservation(ip: "223.5.5.5", country: "CN")
        f.runtimeExit = EgressConsistencyObservation(cloudflare: .success(restricted), claude: .success(restricted))
        f.holdExit = true
        let retry = Task { await model.refreshExit() }
        try await waitUntil("primary violation must not wait for the fallback", timeout: 2) {
            model.state.lockedReason != nil && f.stops.first == [f.target]
        }
        f.releaseExit()
        await retry.value
        XCTAssertEqual(model.auditReport.check(.egressRestricted)?.status, .fail)
    }

    @MainActor func testExitRetryIgnoresFailureAfterSamplerDeadline() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        f.observation = .unknown("请求超时")
        await model.refreshExit()
        f.holdExit = true
        // The shared worker can outlive its waiters. Release it only after they have timed out.
        await model.refreshExit()
        XCTAssertFalse(f.pendingExits.isEmpty)
        f.releaseExit()
        try await waitUntil { !model.checking }
        XCTAssertNil(model.state.lockedReason)
        XCTAssertTrue(f.stops.isEmpty)
    }

    @MainActor func testExitFailureMonitorRetriesWithoutWaitingForNormalInterval() async throws {
        let f = GateFixture()
        f.selectProxy()
        f.observation = .unknown("请求超时")
        let model = f.model(useRuntimeConsistency: true, startMonitoring: true)
        model.enableProtection()
        try await waitUntil("two probes and stop before the next 10-second poll") {
            model.state.lockedReason != nil && !f.stops.isEmpty
        }
        XCTAssertEqual(f.exits, 2)
        XCTAssertEqual(f.stops.first, [f.target])
    }

    @MainActor func testExitFailureStreakResetsOnAnyValidSource() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        let healthy = try XCTUnwrap(model.currentObservation)
        let failed = EgressConsistencyObservation(cloudflare: .failure("超时"), claude: .failure("超时"))
        for source in ["claude", "cloudflare", "fallback"] {
            f.runtimeExit = failed
            f.observation = .unknown("请求超时")
            await model.refreshExit()
            XCTAssertNil(model.state.lockedReason)
            if source == "fallback" {
                f.observation = .known(healthy)
            } else {
                f.runtimeExit = EgressConsistencyObservation(
                    cloudflare: source == "cloudflare" ? .success(healthy) : .failure("超时"),
                    claude: source == "claude" ? .success(healthy) : .failure("超时")
                )
            }
            await model.refreshExit()
            XCTAssertEqual(model.currentObservation, healthy)
        }
        f.observation = .unknown("请求超时")
        await model.refreshExit()
        XCTAssertNil(model.state.lockedReason)
        XCTAssertTrue(f.stops.isEmpty)
    }

    @MainActor func testExitFailureCountsSharedSampleOnceAndRejectsObsoleteResults() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        f.observation = .unknown("请求超时")
        f.holdExit = true
        let first = Task { await model.refreshExit() }
        try await waitUntil { !f.pendingExits.isEmpty }
        Task { f.releaseExit() }
        await model.refreshExit()
        await first.value
        XCTAssertNil(model.state.lockedReason)

        f.holdExit = true
        let stale = Task { await model.refreshExit() }
        try await waitUntil { !f.pendingExits.isEmpty }
        model.didWake()
        f.releaseExit()
        await stale.value
        await model.refreshLocal()
        await model.refreshExit()
        XCTAssertNil(model.state.lockedReason)
        model.pauseProtection()
        for _ in 0..<2 { await model.refreshExit() }
        XCTAssertNil(model.state.lockedReason)
        XCTAssertTrue(f.stops.isEmpty)
        let exits = f.exits
        model.enableProtection()
        try await waitUntil { f.exits > exits && !model.checking }
        XCTAssertNil(model.state.lockedReason)
        await model.refreshExit()
        XCTAssertNotNil(model.state.lockedReason)
    }

    @MainActor func testRuntimePartialTimeoutKeepsClaudeRunningAndBlocksLaunchAndRecovery() async throws {
        let fixture = GateFixture()
        let model = try await fixture.enabled(useRuntimeConsistency: true)
        let timeout = EgressConsistencyObservation(
            cloudflare: .success(ExitObservation(ip: "8.8.8.8", country: "JP")),
            claude: .failure("请求超时")
        )
        fixture.runtimeExit = timeout
        fixture.splitExit = timeout
        await model.refreshExit()

        XCTAssertEqual(model.auditReport.check(.egressConsistency)?.status, .unknown)
        XCTAssertTrue(model.decision.mayLaunch)
        XCTAssertFalse(model.canLaunchManaged)
        guard case .wait = model.auditReport.l2Decision else { return XCTFail("Startup must wait for both exits") }
        let permit = await model.authorizeCLI(pid: getpid())
        XCTAssertNil(permit)
        XCTAssertNil(model.state.lockedReason)
        XCTAssertTrue(fixture.stops.isEmpty)

        model.realStopTest()
        try await waitUntil { !model.stopping }
        let lock = try XCTUnwrap(model.state.lockedReason)
        model.recover()
        try await waitUntil("recovery reports the timeout") { model.notice.hasPrefix("暂无法解锁") }
        XCTAssertEqual(model.state.lockedReason, lock)
        XCTAssertEqual(try fixture.store.load().lockedReason, lock)
    }

    @MainActor func testRuntimePollKeepsDomesticReferenceWhenPrimaryExitChanges() async throws {
        let fixture = GateFixture()
        let model = try await fixture.enabled(useRuntimeConsistency: true)
        let initial = ExitObservation(ip: "8.8.8.8", country: "JP")
        fixture.splitExit = EgressConsistencyObservation(cloudflare: .success(initial), claude: .success(initial),
                                                        domesticIP: "114.114.114.114")
        model.startFullAudit()
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(model.auditReport.domesticIP, "114.114.114.114")

        let changed = ExitObservation(ip: "8.8.4.4", country: "JP")
        fixture.runtimeExit = EgressConsistencyObservation(cloudflare: .success(changed), claude: .success(changed))
        await model.refreshExit()

        XCTAssertEqual(model.auditReport.claudeExit, changed)
        XCTAssertEqual(model.auditReport.domesticIP, "114.114.114.114")
        XCTAssertEqual(model.auditReport.check(.egressConsistency)?.status, .unknown)
        XCTAssertNil(model.state.lockedReason)
    }

    @MainActor func testNewerLiveExitCannotInheritAnotherRoutesReputationOrStop() async throws {
        let f = GateFixture()
        let model = try await f.enabled(useRuntimeConsistency: true)
        model.updateCheckAction(.block, for: .ipTrustScore)
        try await waitUntil { model.auditReport.check(.ipTrustScore)?.status == .pass }
        let different = ExitObservation(ip: "1.1.1.1", country: "JP")
        f.splitExit = EgressConsistencyObservation(cloudflare: .success(different), claude: .success(different))
        f.scoresByIP[different.ip] = 10
        f.holdIntelligence = true
        model.startFullAudit()
        try await waitUntil { f.pendingIntelligence != nil }
        await model.refreshExit()
        f.releaseIntelligence()
        try await waitUntil { !model.auditRunning }
        XCTAssertEqual(model.auditReport.claudeExit?.ip, "8.8.8.8")
        XCTAssertNotEqual(model.auditReport.trustScore, 10)
        XCTAssertNil(model.state.lockedReason)
        XCTAssertTrue(f.stops.isEmpty)
    }

    @MainActor func testInFlightLaunchAuditCannotReplaceNewerPartialExitTimeout() async throws {
        let fixture = GateFixture()
        let model = try await fixture.enabled(useRuntimeConsistency: true)
        model.updateCheckAction(.block, for: .ipTrustScore)
        fixture.holdIntelligence = true
        let authorization = Task { await model.authorizeCLI(pid: getpid()) }
        try await waitUntil("launch audit reaches its intelligence query") { fixture.pendingIntelligence != nil }
        fixture.runtimeExit = EgressConsistencyObservation(
            cloudflare: .failure("请求超时"),
            claude: .success(ExitObservation(ip: "8.8.8.8", country: "JP"))
        )
        await model.refreshExit()
        fixture.releaseIntelligence()

        let permit = await authorization.value
        XCTAssertNil(permit)
        XCTAssertEqual(model.auditReport.check(.egressConsistency)?.status, .unknown)
        XCTAssertNil(model.state.lockedReason)
        XCTAssertTrue(fixture.stops.isEmpty)
    }

    @MainActor func testOpenAndRepairPreserveDamagedOriginalAndLock() throws {
        let f = GateFixture()
        try FileManager.default.createDirectory(at: f.root, withIntermediateDirectories: true)
        let bytes = Data("incomplete previous settings".utf8)
        try bytes.write(to: f.store.url)
        var model: MoriModel? = f.model()
        model?.enableProtection()
        XCTAssertFalse(model!.state.enabled)
        XCTAssertNotNil(model?.savingError)
        XCTAssertEqual(try Data(contentsOf: f.store.url), bytes)
        model = nil
        let reopened = f.model()
        XCTAssertEqual(try Data(contentsOf: f.store.url), bytes)
        reopened.saveSettings(MoriSettings())
        XCTAssertNil(reopened.savingError)
        XCTAssertNotNil(try f.store.load().lockedReason)
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: f.root, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("state.before-repair-") })
        XCTAssertEqual(try Data(contentsOf: backup), bytes)
    }

    @MainActor func testIncompleteProcessesAndPauseRevokeRealTimeCLIAuthority() async throws {
        let f = GateFixture()
        let model = try await f.enabled()
        let exits = f.exits
        let reads = f.reads
        let offer = await model.authorizeCLI(pid: getpid())
        let permit = try XCTUnwrap(offer)
        XCTAssertGreaterThan(f.exits, exits)
        XCTAssertGreaterThanOrEqual(f.reads, reads + 2)
        f.inspection = ProcessInspection(targets: [], failureReason: "unknown")
        let rejected = await model.authorizeCLI(pid: getpid())
        XCTAssertNil(rejected)
        XCTAssertFalse(model.confirmCLI(permit, pid: getpid()))
        XCTAssertNil(model.state.lockedReason)
        model.pauseProtection()
        XCTAssertFalse(model.confirmCLI(permit, pid: getpid()))
        XCTAssertEqual(try f.store.load().heartbeat, Date.distantPast)
    }

    @MainActor func testWakeDiscardsTransportAndProbesCannotStartFromOldPath() async throws {
        let f = GateFixture()
        let model = try await f.enabled()
        let count = f.exits
        model.didWake()
        XCTAssertNil(model.transport)
        XCTAssertFalse(model.decision.mayLaunch)
        await model.refreshExit()
        XCTAssertEqual(f.exits, count)
        await model.refreshLocal()
        await model.refreshExit()
        XCTAssertEqual(f.exits, count + 1)
    }

    @MainActor func testPathChangeDuringFreshExitRejectsOffer() async throws {
        let f = GateFixture()
        let model = try await f.enabled()
        f.holdExit = true
        let work = Task { await model.authorizeCLI(pid: getpid()) }
        try await waitUntil { !f.pendingExits.isEmpty }
        f.connection = NetworkInspection(health: .healthy(interface: "utun5"), transport: .tunnel(["utun5"]))
        f.releaseExit()
        let result = await work.value
        XCTAssertNil(result)
        XCTAssertNil(model.currentObservation)
    }

    @MainActor func testConfirmedFaultStopsCachedTargetsBeforeSlowInventoryReturns() async throws {
        let f = GateFixture()
        let model = try await f.enabled()
        f.holdInventory = true
        let request = Task { await model.authorizeCLI(pid: getpid()) }
        try await waitUntil { f.pendingInventory != nil }
        f.connection = NetworkInspection(health: .unsafe("fixture route failure"))
        await model.refreshLocal()
        try await waitUntil { !f.stops.isEmpty }
        XCTAssertEqual(f.stops.first, [f.target])
        XCTAssertNotNil(model.state.lockedReason)
        XCTAssertNotNil(f.pendingInventory)
        f.releaseInventory()
        let result = await request.value
        XCTAssertNil(result)
    }

    @MainActor func testTerminalFaultLatchesLockWhileUnknownExitOnlyWaits() async throws {
        let f = GateFixture()
        let model = try await f.enabled()
        f.observation = .unknown("timeout")
        let timeout = await model.authorizeCLI(pid: getpid())
        XCTAssertNil(timeout)
        XCTAssertNil(model.state.lockedReason)
        XCTAssertTrue(f.stops.isEmpty)
        f.observation = .known(ExitObservation(ip: "8.8.8.8", country: "US"))
        let wrong = await model.authorizeCLI(pid: getpid())
        XCTAssertNil(wrong)
        try await waitUntil { !f.stops.isEmpty }
        XCTAssertNotNil(try f.store.load().lockedReason)
    }

    @MainActor func testRecoveryCannotClearNewLockOrAnnounceFailedWrite() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let model = try await f.enabled()
        model.realStopTest()
        f.holdExit = true
        model.recover()
        try await waitUntil { !f.pendingExits.isEmpty }
        model.realStopTest()
        f.releaseExit()
        try await waitUntil { model.notice.contains("暂无法解锁") }
        XCTAssertNotNil(model.state.lockedReason)
        try FileManager.default.removeItem(at: f.store.url)
        try FileManager.default.createDirectory(at: f.store.url, withIntermediateDirectories: false)
        model.recover()
        try await waitUntil { model.savingError != nil }
        XCTAssertNotNil(model.state.lockedReason)
        XCTAssertFalse(model.events.contains { $0.text.contains("已解锁") })
        let permit = await model.authorizeCLI(pid: getpid())
        XCTAssertNil(permit)
    }

    @MainActor func testAlternatingExitAddressesDeduplicateAcrossHistoryForOneDay() {
        let now = Date()
        let entries = ["1.1.1.1", "8.8.8.8"].map { ExitHistoryEntry(ip: $0, country: "JP", city: "", time: now) }
        XCTAssertTrue(ExitHistoryStore.recorded("8.8.8.8", at: now.addingTimeInterval(3600), in: entries))
        XCTAssertFalse(ExitHistoryStore.recorded("8.8.8.8", at: now.addingTimeInterval(86400), in: entries))
    }

    @MainActor func testExitIPAndPolicyChangeInvalidateUnifiedGateCacheAndPermit() async throws {
        let f = GateFixture()
        let model = try await f.enabled()
        model.updateCheckAction(.block, for: .ipTrustScore)
        let firstOffer = await model.authorizeCLI(pid: getpid())
        let first = try XCTUnwrap(firstOffer)
        XCTAssertEqual(f.intelligenceCalls, 1)

        // Repeated L2 authorization with identical (fingerprint, transport, exitIP) reuses cached intelligence.
        let secondOffer = await model.authorizeCLI(pid: getpid())
        let second = try XCTUnwrap(secondOffer)
        XCTAssertEqual(f.intelligenceCalls, 1)
        XCTAssertEqual(first.configFingerprint, second.configFingerprint)

        // Changing exit IP invalidates L2 cache and re-queries intelligence.
        f.observation = .known(ExitObservation(ip: "1.1.1.1", country: "JP"))
        let thirdOffer = await model.authorizeCLI(pid: getpid())
        let third = try XCTUnwrap(thirdOffer)
        XCTAssertEqual(f.intelligenceCalls, 2)

        // Inline policy mutation changes configFingerprint and revokes previously issued permit.
        model.updateCheckAction(.warn, for: .leakNICDNS)
        XCTAssertFalse(model.confirmCLI(third, pid: getpid()))
        XCTAssertNotEqual(model.currentConfigFingerprint, third.configFingerprint)
    }

    @MainActor func testPollingAfterFullAuditAndDuringCLIAuthorizeConfirmRetainsAllL2Observations() async throws {
        let f = GateFixture()
        let model = try await f.enabled()

        model.startFullAudit(forceRefresh: true)
        try await waitUntil("full audit completes") { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(model.auditReport.check(.leakNICDNS)?.status, .pass)
        XCTAssertEqual(model.auditReport.check(.leakNICDNS)?.nicDNSDetails.count, 1)
        XCTAssertEqual(model.auditReport.check(.ipTrustScore)?.status, .pass)
        XCTAssertEqual(model.auditReport.check(.fpBrowserRender)?.status, .pass)
        XCTAssertEqual(model.auditReport.l2Decision, .allow)

        // Simulate 2s local & 10s exit background polling: L2 observations must NEVER be wiped back to .unknown.
        await model.refreshLocal()
        await model.refreshExit()
        XCTAssertTrue(model.auditReport.isCompleteL2)
        XCTAssertEqual(model.auditReport.check(.leakNICDNS)?.status, .pass)
        XCTAssertEqual(model.auditReport.check(.leakNICDNS)?.nicDNSDetails.count, 1)
        XCTAssertEqual(model.auditReport.check(.ipTrustScore)?.status, .pass)
        XCTAssertEqual(model.auditReport.check(.fpBrowserRender)?.status, .pass)
        XCTAssertEqual(model.auditReport.l2Decision, .allow)

        // Simulate 2s local poll hitting between authorizeCLI() and confirmCLI(): permit must still confirm cleanly!
        var strict = model.state.settings
        strict.auditPolicy.setAction(.block, for: .leakNICDNS)
        strict.auditPolicy.setAction(.block, for: .ipTrustScore)
        model.saveSettings(strict)
        try await waitUntil("exit ready after saveSettings") { model.decision.mayLaunch && !model.checking }

        let offer = await model.authorizeCLI(pid: getpid())
        let permit = try XCTUnwrap(offer)
        await model.refreshLocal()
        XCTAssertTrue(model.confirmCLI(permit, pid: getpid()),
                      "2s polling between authorizeCLI and confirmCLI must preserve full L2 snapshot")
    }

    @MainActor func testInlineActionSwitchImmediatelyReevaluatesStatusAndL2Decision() async throws {
        let f = GateFixture()
        f.cliAuthEnvKeys = ["ANTHROPIC_API_KEY"]
        let model = f.model()
        model.updateCheckAction(.warn, for: .gateCLIEnv)
        model.enableProtection()
        model.startFullAudit(forceRefresh: true)
        try await waitUntil { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(model.auditReport.check(.gateCLIEnv)?.status, .fail)
        XCTAssertTrue(model.auditReport.l2Decision.mayLaunch)
        model.updateCheckAction(.block, for: .gateCLIEnv)
        try await waitUntil { model.state.lockedReason != nil && !f.stops.isEmpty }
        XCTAssertFalse(model.auditReport.l2Decision.mayLaunch)
        model.updateCheckAction(.warn, for: .gateCLIEnv)
        XCTAssertNotNil(model.state.lockedReason)
        model.recover()
        try await waitUntil { model.state.lockedReason == nil }
        XCTAssertEqual(model.auditReport.check(.gateCLIEnv)?.status, .fail)
    }

    @MainActor func testSaveCustomAPIKeyValidatesHTTPSAndReturnsResult() {
        let f = GateFixture()
        let model = f.model()
        XCTAssertFalse(model.saveCustomAPIKey("sk-test-123", for: "http://insecure.example/check"))
        XCTAssertFalse(model.notice.isEmpty)
        model.clearNotice()
        XCTAssertTrue(model.saveCustomAPIKey("sk-test-123", for: "https://secure.example/check"))
        XCTAssertTrue(model.hasConfiguredAPIKey(for: "https://secure.example/check"))
    }

    @MainActor func testExitIPChangeDuringInFlightL2RejectsLaunchAndBlocksConcurrentUIAudit() async throws {
        let f = GateFixture()
        let model = try await f.enabled()
        model.updateCheckAction(.block, for: .ipTrustScore)
        f.holdIntelligence = true

        let authTask = Task { await model.authorizeCLI(pid: getpid()) }
        try await waitUntil("L2 intelligence probe pauses in flight") { f.pendingIntelligence != nil }

        // L9: While launch gate L2 is validating, UI full-audit triggers must be ignored so browserProbe is not cancelled.
        XCTAssertTrue(model.validating)
        model.startFullAudit(forceRefresh: true)
        XCTAssertFalse(model.auditRunning)

        // M1: Same-country exit IP changes mid-flight -> invalidateAuditCache bumps auditRevision.
        f.observation = .known(ExitObservation(ip: "1.1.1.1", country: "JP"))
        await model.refreshExit()
        XCTAssertTrue(model.auditStale)

        // Release stale L2 probe (for old IP 8.8.8.8) -> freshCheck MUST reject instead of allowing or overwriting snapshot!
        f.releaseIntelligence()
        let permit = await authTask.value
        XCTAssertNil(permit, "In-flight L2 bound to old IP must be rejected when exit IP changes mid-flight")
        XCTAssertTrue(model.auditStale)
        XCTAssertFalse(model.validating)
    }

    @MainActor func testLegacyEventsAndDefaultPolicyDecodeCleanly() throws {
        // Legacy events.json with only (id, time, text) must decode cleanly with safe defaults.
        let legacyID = UUID()
        let legacyEventsJSON = """
        [
          {"id": "\(legacyID.uuidString)", "time": 1800000000, "text": "Legacy event entry"}
        ]
        """
        let decodedEvents = try JSONDecoder().decode([MoriEvent].self, from: Data(legacyEventsJSON.utf8))
        XCTAssertEqual(decodedEvents.count, 1)
        XCTAssertEqual(decodedEvents[0].id, legacyID)
        XCTAssertEqual(decodedEvents[0].text, "Legacy event entry")
        XCTAssertEqual(decodedEvents[0].category, .audit)
        XCTAssertEqual(decodedEvents[0].level, .info)

        // Legacy state.json with minimal preset actions must load cleanly without repair and keep Hard checks immutable.
        let f = GateFixture()
        let legacyState = ProtectionState()
        try f.store.save(legacyState)

        let model = f.model()
        XCTAssertNil(model.savingError)
        XCTAssertTrue(model.state.settings.auditPolicy.isDefaultPolicy)
        for hard in CheckID.hardChecks {
            model.updateCheckAction(.warn, for: hard)
            XCTAssertEqual(model.state.settings.auditPolicy.enforcement(for: hard), .hard)
        }
    }

    @MainActor func testAC03_CrossWindowNavigationRouteContractAndPostureCalibration() {
        let f = GateFixture()
        let model = f.model()
        XCTAssertEqual(model.activePage, .overview)
        XCTAssertNil(model.focusedCheckID)
        XCTAssertEqual(model.focusRequestToken, 0)

        model.navigateToGate(checkID: .leakNICDNS)
        XCTAssertEqual(model.activePage, .environmentGate)
        XCTAssertEqual(model.focusedCheckID, .leakNICDNS)
        let firstToken = model.focusRequestToken
        XCTAssertGreaterThan(firstToken, 0)

        // Repeated jump to the exact same CheckID must increment focusRequestToken so views re-expand & re-scroll.
        model.navigateToGate(checkID: .leakNICDNS)
        XCTAssertEqual(model.focusedCheckID, .leakNICDNS)
        XCTAssertGreaterThan(model.focusRequestToken, firstToken)

        model.navigateToOverview()
        XCTAssertEqual(model.activePage, .overview)

        // Posture color calibration (SPEC 1 Round 2)
        XCTAssertEqual(MoriTheme.postureTone(locked: true, enabled: true, l1Decision: .allow, hasConfirmedL2Block: false, nonBlockingIssueCount: 0), .fail)
        XCTAssertEqual(MoriTheme.postureTone(locked: false, enabled: false, l1Decision: .allow, hasConfirmedL2Block: false, nonBlockingIssueCount: 0), .warn)
        XCTAssertEqual(MoriTheme.postureTone(locked: false, enabled: true, l1Decision: .allow, hasConfirmedL2Block: true, nonBlockingIssueCount: 0), .fail)
        XCTAssertEqual(MoriTheme.postureTone(locked: false, enabled: true, l1Decision: .allow, hasConfirmedL2Block: false, nonBlockingIssueCount: 1), .pass)
        XCTAssertEqual(MoriTheme.postureTone(locked: false, enabled: true, l1Decision: .allow, hasConfirmedL2Block: false, nonBlockingIssueCount: 2), .pass)
        XCTAssertEqual(MoriTheme.postureTone(locked: false, enabled: true, l1Decision: .allow, hasConfirmedL2Block: false, nonBlockingIssueCount: 3), .warn)
    }

    @MainActor func testColdStartConfirmedBlockersAndNonBlockingIssueAccounting() async throws {
        // 1. Clean cold start (!isCompleteL2): unprobed egress.consistency (.unknown) must NOT count as confirmed blocking failure.
        let f = GateFixture()
        let model = try await f.enabled()
        await model.runColdStartLocalAudit()
        XCTAssertFalse(model.auditReport.isCompleteL2)
        XCTAssertEqual(model.auditReport.check(.egressConsistency)?.status, .unknown)
        XCTAssertTrue(model.auditReport.confirmedBlockingFailures.isEmpty)
        XCTAssertFalse(model.hasConfirmedL2Block)
        XCTAssertEqual(model.auditReport.nonBlockingIssueCount, 0)
        XCTAssertTrue(model.gatePresentation.attention.isEmpty)

        let failing = GateFixture()
        failing.nicDNSStatic = ["192.168.1.1"]
        let blocked = failing.model()
        blocked.enableProtection()
        try await waitUntil { blocked.state.lockedReason != nil && !failing.stops.isEmpty }
        XCTAssertEqual(blocked.auditReport.check(.leakNICDNS)?.status, .fail)
        XCTAssertTrue(try XCTUnwrap(blocked.state.lockedReason).contains(CheckID.leakNICDNS.title))
        XCTAssertEqual(try failing.store.load().lockedReason, blocked.state.lockedReason)
    }
}
