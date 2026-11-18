import Darwin
import XCTest
@testable import MoriApp
@testable import MoriCore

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
    var stops: [[ProcessIdentity]] = []
    var holdExit = false
    var holdInventory = false
    var pendingExit: CheckedContinuation<Void, Never>?
    var pendingInventory: CheckedContinuation<Void, Never>?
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
        return MoriModel(store: store, startMonitoring: false, probes: probes)
    }

    func releaseExit() { holdExit = false; pendingExit?.resume(); pendingExit = nil }
    func releaseInventory() { holdInventory = false; pendingInventory?.resume(); pendingInventory = nil }
    func enabled() async throws -> MoriModel {
        let model = model()
        model.enableProtection()
        try await vpnEventually { model.decision.mayLaunch && !model.checking }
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
        try await vpnEventually { f.pendingExit != nil }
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
        try await vpnEventually { f.pendingInventory != nil }
        f.connection = NetworkInspection(health: .unsafe("fixture route failure"))
        await model.refreshLocal()
        try await vpnEventually { !f.stops.isEmpty }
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
        try await vpnEventually { !f.stops.isEmpty }
        XCTAssertNotNil(try f.store.load().lockedReason)
    }

    @MainActor func testRecoveryCannotClearNewLockOrAnnounceFailedWrite() async throws {
        let f = GateFixture()
        f.inspection = ProcessInspection(targets: [])
        let model = try await f.enabled()
        model.realStopTest()
        f.holdExit = true
        model.recover()
        try await vpnEventually { f.pendingExit != nil }
        model.realStopTest()
        f.releaseExit()
        try await vpnEventually { model.notice.contains("尚不能解除") }
        XCTAssertNotNil(model.state.lockedReason)
        try FileManager.default.removeItem(at: f.store.url)
        try FileManager.default.createDirectory(at: f.store.url, withIntermediateDirectories: false)
        model.recover()
        try await vpnEventually { model.savingError != nil }
        XCTAssertNotNil(model.state.lockedReason)
        XCTAssertFalse(model.events.contains { $0.text.contains("已解除锁定") })
        let permit = await model.authorizeCLI(pid: getpid())
        XCTAssertNil(permit)
    }

    @MainActor func testAlternatingCoffeeAddressesDeduplicateAcrossHistoryForOneDay() {
        let now = Date()
        let entries = ["1.1.1.1", "8.8.8.8"].map { CoffeeHistoryEntry(ip: $0, country: "JP", city: "", time: now) }
        XCTAssertTrue(CoffeeModel.recorded("8.8.8.8", at: now.addingTimeInterval(3600), in: entries))
        XCTAssertFalse(CoffeeModel.recorded("8.8.8.8", at: now.addingTimeInterval(86400), in: entries))
    }

    @MainActor func testHiddenVPNPageDropsCachedHTTPResultWhenIPChanges() async throws {
        let driver = VPNPageTestDriver(VPNPageAppFixtures.active(.noLock))
        let model = driver.model()
        defer { model.cancel() }
        model.observedIPChanged("1.1.1.1")
        model.setVisible(true)
        try await vpnEventually { model.report?.overallLevel == .pass }
        model.setVisible(false)
        let count = driver.requests
        model.observedIPChanged("8.8.8.8")
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(driver.requests, count)
        model.setVisible(true)
        try await vpnEventually { driver.requests > count && model.report?.overallLevel == .pass }
    }
}
