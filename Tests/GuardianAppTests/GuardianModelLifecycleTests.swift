import XCTest
import GuardianCore
@testable import GuardianApp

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

final class GuardianModelLifecycleTests: XCTestCase {
    @MainActor
    func testMonitoringReleasesModelAndRemovesWakeObserver() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let notifications = TrackingNotificationCenter()
        var model: GuardianModel? = GuardianModel(store: StateStore(directory: directory), notificationCenter: notifications)
        weak var reference: GuardianModel?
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
