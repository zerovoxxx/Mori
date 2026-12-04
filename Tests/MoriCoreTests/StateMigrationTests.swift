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

    func testLegacyStateWithoutAuditPolicyBackfillsDefaultsAndKeepsLock() throws {
        let paths = try directories()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.new, withIntermediateDirectories: true)
        let legacyJSON = """
        {
          "settings": {
            "country": "JP",
            "pinnedIP": "",
            "pinEnabled": false,
            "protectDesktop": true,
            "protectCLI": true
          },
          "enabled": true,
          "lockedReason": "Legacy persisted lock",
          "heartbeat": 0
        }
        """
        try Data(legacyJSON.utf8).write(to: paths.new.appendingPathComponent("state.json"))
        let store = StateStore(directory: paths.new)
        let restored = try store.load()
        XCTAssertEqual(restored.lockedReason, "Legacy persisted lock")
        XCTAssertEqual(restored.settings.auditPolicy.providerKind, .netCoffee)
        for id in CheckID.configurableChecks {
            XCTAssertEqual(restored.settings.auditPolicy.configurableAction(for: id), id.defaultAction)
        }
    }

    func testTwoActionSchemaRejectsSkipAndExportsOnlyEffectivePolicy() throws {
        var settings = MoriSettings()
        for id in CheckID.configurableChecks {
            let data = try JSONSerialization.data(withJSONObject: ["actions": [id.rawValue: "skip"]])
            XCTAssertThrowsError(try JSONDecoder().decode(AuditPolicyConfig.self, from: data))
        }
        settings.auditPolicy.setAction(.block, for: .ipTrustScore)
        settings.auditPolicy.setAction(.warn, for: .leakNICDNS)
        XCTAssertFalse(settings.auditPolicy.isDefaultPolicy)
        let policyData = try JSONEncoder().encode(settings.auditPolicy)
        XCTAssertEqual(try JSONDecoder().decode(AuditPolicyConfig.self, from: policyData), settings.auditPolicy)
        let summary = DiagnosticsExporter.makeConfigSummary(settings: settings)
        XCTAssertEqual(summary.actions.count, 15)
        for data in [policyData, try JSONEncoder().encode(summary)] {
            let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
            XCTAssertTrue(Set(keys).isDisjoint(with: ["preset", "strictNICDNS", "requireExactMultiTargetIP", "udpBlockedByPolicy", "policySchemaVersion"]))
        }
        settings.auditPolicy.resetActionsToDefault()
        XCTAssertTrue(settings.auditPolicy.isDefaultPolicy)
        XCTAssertEqual(settings.auditPolicy.activeBlockingConfigurableChecks, [.fpLocaleLang, .fpTimezone, .leakNICDNS, .leakIPv6, .gateCLIEnv])
    }

    func testLegacyStateWithRestrictedCountryTriggersRepairAndPreservesOriginalHardLink() throws {
        let paths = try directories()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.new, withIntermediateDirectories: true)
        let restrictedJSON = """
        {
          "settings": {
            "country": "HK",
            "pinnedIP": "",
            "pinEnabled": false,
            "protectDesktop": true,
            "protectCLI": true
          },
          "enabled": false,
          "lockedReason": null,
          "heartbeat": 0
        }
        """
        let stateURL = paths.new.appendingPathComponent("state.json")
        let originalBytes = Data(restrictedJSON.utf8)
        try originalBytes.write(to: stateURL)
        let store = StateStore(directory: paths.new)
        XCTAssertThrowsError(try store.load()) { error in
            guard case StateStoreError.invalid(let reason) = error else {
                return XCTFail("Expected StateStoreError.invalid, got \(error)")
            }
            XCTAssertTrue(reason.contains("香港") || reason.contains("HK"))
        }
        let writer = try store.acquireWriter()
        try writer.save(ProtectionState(), preservingOriginal: true)
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: paths.new, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("state.before-repair-") })
        XCTAssertEqual(try Data(contentsOf: backup), originalBytes)
    }

    func testMissingStateWithLegacyOrNewHistoryEvidenceThrowsMissing() throws {
        for evidence in ["coffee-history.json", "exit-history.json"] {
            let paths = try directories()
            defer { try? FileManager.default.removeItem(at: paths.root) }
            try FileManager.default.createDirectory(at: paths.new, withIntermediateDirectories: true)
            try Data("[]".utf8).write(to: paths.new.appendingPathComponent(evidence))
            let store = StateStore(directory: paths.new)
            XCTAssertThrowsError(try store.load()) { error in
                guard case StateStoreError.missing = error else {
                    return XCTFail("Expected StateStoreError.missing for \(evidence), got \(error)")
                }
            }
        }
    }

    func testExitHistoryReadOnlyMigratesLegacyHistoryWithoutMutatingOriginal() throws {
        let paths = try directories()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.new, withIntermediateDirectories: true)
        let legacyEntry = ExitHistoryEntry(ip: "8.8.8.8", country: "JP", city: "Tokyo", time: Date())
        let rawLegacy = try JSONEncoder().encode([legacyEntry])
        let legacyFile = paths.new.appendingPathComponent("coffee-history.json")
        try rawLegacy.write(to: legacyFile)

        let historyStore = ExitHistoryStore(directory: paths.new)
        let loaded = historyStore.load()
        XCTAssertTrue(loaded.migratedFromLegacy)
        XCTAssertEqual(loaded.entries.map(\.ip), ["8.8.8.8"])
        XCTAssertEqual(try Data(contentsOf: legacyFile), rawLegacy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: historyStore.url.path))
    }

    func testExitHistoryStorePreservesCorruptOriginalOnSubsequentSave() throws {
        let paths = try directories()
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.new, withIntermediateDirectories: true)
        let historyStore = ExitHistoryStore(directory: paths.new)
        let corruptBytes = Data("{broken-history-json".utf8)
        try corruptBytes.write(to: historyStore.url)

        let loaded = historyStore.load()
        XCTAssertNotNil(loaded.error)
        XCTAssertTrue(loaded.entries.isEmpty)

        // Saving new entries (or clearing) must preserve the corrupt original as a hard-linked backup.
        try historyStore.save([ExitHistoryEntry(ip: "8.8.8.8", country: "JP", city: "Tokyo", time: Date())])
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: paths.new, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("exit-history.corrupt-") })
        XCTAssertEqual(try Data(contentsOf: backup), corruptBytes)
        XCTAssertEqual(historyStore.load().entries.map(\.ip), ["8.8.8.8"])
    }
}
