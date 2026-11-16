import XCTest
@testable import MoriCore

final class StateMigrationTests: XCTestCase {
    private func directories() throws -> (root: URL, old: URL, new: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (root, root.appendingPathComponent("previous"), root.appendingPathComponent("Mori"))
    }

    func testReadOnlyLoadUsesLegacyWithoutWritingOrMigrating() throws {
        let paths = try directories()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var state = ProtectionState()
        state.lockedReason = "Existing lock"
        state.settings.pinnedIP = "1.1.1.1"
        try StateStore(directory: paths.old).save(state)
        let original = try Data(contentsOf: paths.old.appendingPathComponent("state.json"))
        let store = StateStore(directory: paths.new, legacyDirectory: paths.old)
        XCTAssertEqual(try store.load().lockedReason, state.lockedReason)
        XCTAssertEqual(store.directory, paths.old)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.new.path))
        XCTAssertEqual(try Data(contentsOf: paths.old.appendingPathComponent("state.json")), original)
    }

    func testMigrationMovesLockSettingsEventsAndHistoryWithoutReencoding() throws {
        let paths = try directories()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var state = ProtectionState()
        state.enabled = true
        state.lockedReason = "Existing lock"
        state.heartbeat = Date(timeIntervalSince1970: 1_800_000_000)
        state.settings.pinEnabled = true
        state.settings.pinnedIP = "1.1.1.1"
        try StateStore(directory: paths.old).save(state)
        let files = ["state.json", "events.json", "coffee-history.json", "extra-file"]
        for name in files.dropFirst() {
            try Data("original \(name) 中文\n".utf8).write(to: paths.old.appendingPathComponent(name))
        }
        let originals = try files.map { try Data(contentsOf: paths.old.appendingPathComponent($0)) }
        let store = StateStore(directory: paths.new, legacyDirectory: paths.old)
        try store.migrateLegacyData()
        try store.migrateLegacyData()
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.old.path))
        XCTAssertEqual(store.directory, paths.new)
        for (name, original) in zip(files, originals) {
            XCTAssertEqual(try Data(contentsOf: paths.new.appendingPathComponent(name)), original)
        }
        let restored = try store.load()
        XCTAssertEqual(restored.lockedReason, state.lockedReason)
        XCTAssertEqual(restored.settings, state.settings)
        XCTAssertEqual(restored.heartbeat, state.heartbeat)
        XCTAssertTrue(restored.enabled)
    }

    func testExistingMoriDataIsNeverOverwrittenByLegacyData() throws {
        let paths = try directories()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var previous = ProtectionState()
        previous.lockedReason = "Previous lock"
        try StateStore(directory: paths.old).save(previous)
        var current = ProtectionState()
        current.lockedReason = "Current lock"
        try StateStore(directory: paths.new).save(current)
        let store = StateStore(directory: paths.new, legacyDirectory: paths.old)
        try store.migrateLegacyData()
        XCTAssertEqual(try store.load().lockedReason, current.lockedReason)
        XCTAssertEqual(try StateStore(directory: paths.old).load().lockedReason, previous.lockedReason)
    }

    func testIncompleteDestinationCannotResetLegacyLock() throws {
        let paths = try directories()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var state = ProtectionState()
        state.lockedReason = "Existing lock"
        try StateStore(directory: paths.old).save(state)
        try FileManager.default.createDirectory(at: paths.new, withIntermediateDirectories: true)
        let store = StateStore(directory: paths.new, legacyDirectory: paths.old)
        XCTAssertThrowsError(try store.migrateLegacyData())
        XCTAssertThrowsError(try store.save(ProtectionState()))
        XCTAssertEqual(try StateStore(directory: paths.old).load().lockedReason, state.lockedReason)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.new.appendingPathComponent("state.json").path))
    }

    func testCorruptLegacyStateRemainsAnErrorAfterMigration() throws {
        let paths = try directories()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.old, withIntermediateDirectories: true)
        let original = Data("invalid state".utf8)
        try original.write(to: paths.old.appendingPathComponent("state.json"))
        let store = StateStore(directory: paths.new, legacyDirectory: paths.old)
        try store.migrateLegacyData()
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: store.url), original)
    }
}
