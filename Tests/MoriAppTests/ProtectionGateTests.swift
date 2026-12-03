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
    var exits = 0
    var reads = 0
    var intelligenceCalls = 0
    var cliAuthEnvKeys: [String] = []
    var nicDNSStatic: [String] = ["1.1.1.1"]
    var stops: [[ProcessIdentity]] = []
    var holdExit = false
    var holdInventory = false
    var holdIntelligence = false
    var pendingExit: CheckedContinuation<Void, Never>?
    var pendingInventory: CheckedContinuation<Void, Never>?
    var pendingIntelligence: CheckedContinuation<Void, Never>?
    var store: StateStore { StateStore(directory: root) }

    init() { inspection = ProcessInspection(targets: [target]) }
    deinit { try? FileManager.default.removeItem(at: root) }

    func model() -> MoriModel {
        var probes = ProtectionProbes()
        probes.connection = { self.reads += 1; return self.connection }
        probes.exit = { _ in
            self.exits += 1
            if self.holdExit { await withCheckedContinuation { self.pendingExit = $0 } }
            return self.observation
        }
        probes.processes = { _, _ in
            if self.holdInventory { await withCheckedContinuation { self.pendingInventory = $0 } }
            let url = URL(fileURLWithPath: "/bin/echo")
            let installations = ClaudeInstallations(cliCommands: [url], nativeExecutables: [InstallationDiscovery.canonical(url.path)])
            return (installations, self.inspection, LaunchTarget.select(installations))
        }
        probes.stop = { targets, _ in self.stops.append(targets); return StopReport() }
        probes.auditProbes = GateAuditRunner.Probes(
            consistency: { _ in
                let current = await MainActor.run { self.observation }
                switch current {
                case .known(let obs):
                    return EgressConsistencyObservation(cloudflare: .success(obs), claude: .success(obs))
                case .unknown(let reason):
                    return EgressConsistencyObservation(cloudflare: .failure(reason), claude: .failure(reason))
                }
            },
            ecosystem: { _ in
                EcosystemObservation(
                    endpoints: [
                        EcosystemEndpointProbe(host: "claude.ai", httpStatus: 200, milliseconds: 80, reachable: true),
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
                return .success(IPIntelligenceData(
                    providerName: "Net.Coffee", providerKind: .netCoffee, ip: ip,
                    country: "Japan", countryCode: "JP", city: "Tokyo",
                    asn: 15169, organization: "Example ISP", timezone: "Asia/Tokyo",
                    trustScore: 95, isResidential: true, isDatacenter: false,
                    isVPN: false, isProxy: false, isTor: false, isCrawler: false, isAbuser: false
                ))
            },
            dnsLeak: { _ in
                .success(DNSLeakObservation(resolvers: [
                    DNSLeakResolver(ip: "1.1.1.1", countryCode: "US", country: "United States")
                ]))
            },
            stun: { _, _ in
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
                HostDeviceObservation(matchedChineseFonts: [], vmPresent: false, gpuModel: "Apple M3", resolution: "2560x1600", virtualGPUDetected: false)
            },
            browserRender: {
                .success(BrowserRenderSnapshot(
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
        return MoriModel(store: store, startMonitoring: false, probes: probes)
    }

    func releaseExit() { holdExit = false; pendingExit?.resume(); pendingExit = nil }
    func releaseInventory() { holdInventory = false; pendingInventory?.resume(); pendingInventory = nil }
    func releaseIntelligence() { holdIntelligence = false; pendingIntelligence?.resume(); pendingIntelligence = nil }
    func enabled() async throws -> MoriModel {
        let model = model()
        model.enableProtection()
        try await waitUntil { model.decision.mayLaunch && !model.checking }
        return model
    }
}

final class ProtectionGateTests: XCTestCase {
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
        try await waitUntil { f.pendingExit != nil }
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
        try await waitUntil { f.pendingExit != nil }
        model.realStopTest()
        f.releaseExit()
        try await waitUntil { model.notice.contains("尚不能解除") }
        XCTAssertNotNil(model.state.lockedReason)
        try FileManager.default.removeItem(at: f.store.url)
        try FileManager.default.createDirectory(at: f.store.url, withIntermediateDirectories: false)
        model.recover()
        try await waitUntil { model.savingError != nil }
        XCTAssertNotNil(model.state.lockedReason)
        XCTAssertFalse(model.events.contains { $0.text.contains("已解除锁定") })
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
        model.updateCheckAction(.block, for: .leakNICDNS)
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
        let model = try await f.enabled()

        model.startFullAudit(forceRefresh: true)
        try await waitUntil("full audit completes") { !model.auditRunning && model.auditReport.isCompleteL2 }
        XCTAssertEqual(model.auditReport.check(.gateCLIEnv)?.status, .warn)
        XCTAssertTrue(model.auditReport.l2Decision.mayLaunch)

        // Switching gate.cli_env from .warn to .block must immediately flip status to .fail and block L2.
        model.updateCheckAction(.block, for: .gateCLIEnv)
        XCTAssertEqual(model.auditReport.check(.gateCLIEnv)?.status, .fail)
        XCTAssertFalse(model.auditReport.l2Decision.mayLaunch)

        // Switching back to .warn restores .warn and allows launch; switching to .skip skips cleanly.
        model.updateCheckAction(.warn, for: .gateCLIEnv)
        XCTAssertEqual(model.auditReport.check(.gateCLIEnv)?.status, .warn)
        XCTAssertTrue(model.auditReport.l2Decision.mayLaunch)

        model.updateCheckAction(.skip, for: .gateCLIEnv)
        XCTAssertEqual(model.auditReport.check(.gateCLIEnv)?.status, .skip)
    }

    @MainActor func testSaveCustomAPIKeyValidatesHTTPSAndReturnsResult() {
        let f = GateFixture()
        let model = f.model()
        XCTAssertFalse(model.saveCustomAPIKey("sk-test-123", for: "http://insecure.example/check"))
        XCTAssertFalse(model.notice.isEmpty)
        model.notice = ""
        XCTAssertTrue(model.saveCustomAPIKey("sk-test-123", for: "https://secure.example/check"))
        XCTAssertTrue(model.hasConfiguredAPIKey(for: "https://secure.example/check"))
    }

    @MainActor func testExitIPChangeDuringInFlightL2RejectsLaunchAndBlocksConcurrentUIAudit() async throws {
        let f = GateFixture()
        let model = try await f.enabled()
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

    @MainActor func testAC02_LegacyEventsAndMinimalPresetDecodeCleanly() throws {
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
        var legacyState = ProtectionState()
        legacyState.settings.auditPolicy.apply(preset: .minimal)
        try f.store.save(legacyState)

        let model = f.model()
        XCTAssertNil(model.savingError)
        XCTAssertEqual(model.state.settings.auditPolicy.matchedPreset, .minimal)
        for hard in CheckID.hardChecks {
            model.updateCheckAction(.skip, for: hard)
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

        // 2. Failing leak.nic_dns before full L2 completes:
        //    - In standard mode (action == .warn): NOT blocking, counted in nonBlockingIssueCount even though warnCount == 0.
        //    - In block mode (action == .block): hasConfirmedL2Block == true and l2BlockReason cites "物理网卡 DNS", NOT "多目标出口一致性".
        let fFail = GateFixture()
        fFail.nicDNSStatic = ["223.5.5.5"]
        let failModel = try await fFail.enabled()
        await failModel.runColdStartLocalAudit()
        XCTAssertFalse(failModel.auditReport.isCompleteL2)
        XCTAssertEqual(failModel.auditReport.check(.leakNICDNS)?.status, .fail)
        XCTAssertEqual(failModel.auditReport.warnCount, 0)
        XCTAssertEqual(failModel.auditReport.nonBlockingIssueCount, 1)
        XCTAssertTrue(failModel.auditReport.confirmedBlockingFailures.isEmpty)
        XCTAssertFalse(failModel.hasConfirmedL2Block)

        failModel.updateCheckAction(.block, for: .leakNICDNS)
        XCTAssertEqual(failModel.auditReport.confirmedBlockingFailures.map(\.id), [.leakNICDNS])
        XCTAssertEqual(failModel.auditReport.nonBlockingIssueCount, 0)
        XCTAssertTrue(failModel.hasConfirmedL2Block)
        let reason = try XCTUnwrap(failModel.l2BlockReason)
        XCTAssertTrue(reason.contains("物理网卡 DNS"), "Expected actual L2 blocker reason, got: \(reason)")
        XCTAssertFalse(reason.contains("多目标出口一致性"), "Must not misreport unprobed egress.consistency as blocker: \(reason)")
    }
}
