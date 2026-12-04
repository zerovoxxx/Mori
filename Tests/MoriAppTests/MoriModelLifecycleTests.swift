import XCTest
import MoriCore
@testable import MoriApp

private final class TrackingNotificationCenter: NotificationCenter, @unchecked Sendable {
    private let lock = NSLock()
    private var removals = 0

    var removalCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return removals
    }

    override func removeObserver(_ observer: Any) {
        lock.lock()
        removals += 1
        lock.unlock()
        super.removeObserver(observer)
    }
}

final class MoriModelLifecycleTests: XCTestCase {
    @MainActor
    func testLegacyStartupPreservesLockAndReturnsToObservationMode() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let previous = root.appendingPathComponent("previous")
        let current = root.appendingPathComponent("Mori")
        defer { try? FileManager.default.removeItem(at: root) }
        var original = ProtectionState()
        original.enabled = true
        original.lockedReason = "Existing lock"
        original.settings.country = "SG"
        original.settings.pinEnabled = true
        original.settings.pinnedIP = "1.1.1.1"
        try StateStore(directory: previous).save(original)
        let store = StateStore(directory: current, legacyDirectory: previous)
        let model = MoriModel(store: store, startMonitoring: false)
        XCTAssertNil(model.savingError)
        XCTAssertFalse(model.state.enabled)
        XCTAssertEqual(model.state.lockedReason, original.lockedReason)
        XCTAssertEqual(model.state.settings, original.settings)
        XCTAssertFalse(FileManager.default.fileExists(atPath: previous.path))
        XCTAssertEqual(try store.load().lockedReason, original.lockedReason)
    }

    @MainActor
    func testResetPolicySurvivesRelaunchAndKeepsProviderSettings() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = StateStore(directory: directory)
        var state = ProtectionState()
        state.settings.auditPolicy.providerKind = .customHTTPS
        state.settings.auditPolicy.customReputationURL = "https://reputation.example/check"
        state.settings.auditPolicy.setAction(.warn, for: .fpLocaleLang)
        state.settings.auditPolicy.setAction(.block, for: .fpBrowserRender)
        try store.save(state)
        var model: MoriModel? = MoriModel(store: store, startMonitoring: false)
        XCTAssertFalse(try XCTUnwrap(model).state.settings.auditPolicy.isDefaultPolicy)
        model?.resetAuditPolicyToDefault()
        model = nil

        let reopened = MoriModel(store: store, startMonitoring: false)
        let policy = reopened.state.settings.auditPolicy
        XCTAssertTrue(policy.isDefaultPolicy)
        XCTAssertEqual(policy.providerKind, .customHTTPS)
        XCTAssertEqual(policy.customReputationURL, state.settings.auditPolicy.customReputationURL)
        XCTAssertEqual(reopened.auditReport.blockingTotalCount, 12)
    }

    @MainActor
    func testJournalFinishesBeforeModelTeardownReleasesItsDirectory() throws {
        for _ in 0..<25 {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            var model: MoriModel? = MoriModel(store: StateStore(directory: directory), startMonitoring: false)
            model?.record("Final event fixture")
            model = nil
            let data = try PrivateFile.read(directory.appendingPathComponent("events.json"), limit: 512 * 1024)
            XCTAssertEqual(try JSONDecoder().decode([MoriEvent].self, from: data).first?.text, "Final event fixture")
            try FileManager.default.removeItem(at: directory)
        }
    }

    @MainActor
    func testMonitoringReleasesModelAndRemovesWakeObserver() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notifications = TrackingNotificationCenter()
        var model: MoriModel? = MoriModel(store: StateStore(directory: directory), notificationCenter: notifications)
        weak var reference: MoriModel?
        reference = model
        // Let both loops enter their sleep; dropping the app's owner must stop them.
        try await Task.sleep(nanoseconds: 500_000_000)
        model = nil
        for _ in 0..<100 {
            if reference == nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNil(reference)
        XCTAssertEqual(notifications.removalCount, 1)
    }
}
