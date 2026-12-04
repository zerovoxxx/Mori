import Darwin
import XCTest
@testable import MoriCore

final class ProtectionIntegrityTests: XCTestCase {
    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testWriterExclusivityPrivateCommitAndMissingInitializedState() throws {
        let store = StateStore(directory: try temporary())
        var writer: StateWriter? = try store.acquireWriter()
        var locked = ProtectionState()
        locked.lockedReason = "persistent lock"
        try writer!.save(locked)
        XCTAssertThrowsError(try store.acquireWriter())
        XCTAssertThrowsError(try store.save(ProtectionState()))
        XCTAssertEqual(try store.load().lockedReason, locked.lockedReason)
        var info = stat()
        XCTAssertEqual(stat(store.url.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        writer = nil
        _ = try store.acquireWriter()
        try FileManager.default.removeItem(at: store.url)
        XCTAssertThrowsError(try store.load())
    }

    func testBoundedFilesSemanticValidationAndIndependentFault() throws {
        let root = try temporary()
        let url = root.appendingPathComponent("state.json")
        XCTAssertEqual(mkfifo(url.path, 0o600), 0)
        XCTAssertThrowsError(try StateStore(directory: root).load())
        try FileManager.default.removeItem(at: url)
        try Data(repeating: 32, count: StateStore.maximumBytes + 1).write(to: url)
        XCTAssertThrowsError(try StateStore(directory: root).load())
        var state = ProtectionState()
        state.settings.country = "invalid"
        try JSONEncoder().encode(state).write(to: url)
        XCTAssertThrowsError(try StateStore(directory: root).load())
        XCTAssertEqual(MoriPolicy.evaluate(settings: state.settings, local: .unsafe("fault"), exit: .unknown("timeout")), .trip("fault"))
        try Data("[1,2,3]".utf8).write(to: url)
        XCTAssertThrowsError(try PrivateFile.readList(url, byteLimit: 100, countLimit: 2) { (_: Int) in true })
    }

    func testSpecialUsePrefixesAndBinaryBoundaries() {
        for ip in ["192.0.0.8", "192.0.2.8", "192.88.99.1", "198.51.100.8", "203.0.113.8", "3fff:fff::1",
                   "2001:2::1", "2001:db8::1", "::2001:1", "2002::1", "8.8.8.8\0extra"] {
            XCTAssertFalse(IPAddress.isPublic(ip), ip)
        }
        for ip in ["192.0.0.9", "192.0.0.10", "8.8.8.8", "2606:4700:4700::1111", "2001:1::3", "2001:3::1", "2001:4:112::1", "3fff:1000::1"] {
            XCTAssertTrue(IPAddress.isPublic(ip), ip)
        }
    }

    func testPartialEnumerationRetainsGoodRowsAndTracksOnlyAssociatedRuntimes() {
        let line = "92 501 Tue Nov 17 08:54:57 2026 /bin/node\n"
        XCTAssertTrue(ProcessInspector.parseRows(CommandResult(status: 0, output: line + "93 -2 Tue Nov 17 08:54:57 2026 /bin/tool\n")).complete)
        let partial = ProcessInspector.parseRows(CommandResult(status: 0, output: line + "truncated row\n"))
        XCTAssertFalse(partial.complete)
        XCTAssertEqual(partial.processes.count, 1)
        let node = partial.processes[0].resolvingExecutable("/bin/node", kernelStart: 88)
        func check(_ known: [Int32: UInt64]) -> ProcessHealth {
            ProcessInspector.evaluate([node], settings: MoriSettings(), uid: 501, arguments: { _ in [] },
                                      lifecycle: { _ in .running }, associated: known).health
        }
        XCTAssertNotNil(check([92: 88]).blockingReason)
        XCTAssertEqual(check([92: 87]), .healthy(count: 0))
        XCTAssertEqual(check([:]), .healthy(count: 0))
    }

    func testInstallationLimitKeepsRunningOldVersionAndExcludesWrappers() throws {
        let root = try temporary()
        let versions = root.appendingPathComponent(".local/share/claude/versions")
        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
        for n in 0..<259 { try Data().write(to: versions.appendingPathComponent(String(n))) }
        let old = versions.appendingPathComponent("older")
        try FileManager.default.copyItem(atPath: "/bin/echo", toPath: old.path)
        let path = InstallationDiscovery.canonical(old.path)
        let shell = root.appendingPathComponent("claude")
        try PrivateFile.write(Data("#!/bin/sh\n".utf8), to: shell, mode: 0o700)
        var settings = MoriSettings()
        settings.cliExecutablePath = shell.path
        let pid = ProcessIdentity(pid: Int32.max, uid: getuid(), started: "fixture", executable: path)
        let found = InstallationDiscovery.discover(settings: settings, processes: [pid], environment: ["PATH": root.path], home: root)
        XCTAssertTrue(found.incomplete)
        XCTAssertTrue(found.nativeExecutables.contains(path))
        XCTAssertFalse(found.cliCommands.contains(shell))
        XCTAssertNil(LaunchTarget.select(found))
        XCTAssertNotNil(ProcessInspector.inspect([pid], settings: settings, installations: found).failureReason)
    }

    func testPinnedFilesAreInvalidatedWhenReplaced() throws {
        let root = try temporary()
        let path = root.appendingPathComponent("cli")
        try FileManager.default.copyItem(atPath: "/bin/echo", toPath: path.path)
        let canonical = InstallationDiscovery.canonical(path.path)
        let files = ClaudeInstallations(cliCommands: [path], nativeExecutables: [canonical])
        let target = try XCTUnwrap(LaunchTarget.select(files))
        XCTAssertTrue(target.current)
        try FileManager.default.removeItem(at: path)
        try FileManager.default.copyItem(atPath: "/bin/echo", toPath: path.path)
        XCTAssertFalse(target.current)
    }

    func testRevokedStopDoesNotEscalateAgainstDisposableChild() async throws {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "trap '' TERM; printf R; exec /bin/sleep 10"]
        p.standardOutput = pipe
        try p.run()
        defer { if p.isRunning { kill(p.processIdentifier, SIGKILL) }; p.waitUntilExit() }
        _ = try pipe.fileHandleForReading.read(upToCount: 1)
        let id = try XCTUnwrap(ProcessInspector.snapshot()?.first { $0.pid == p.processIdentifier })
        XCTAssertEqual(id.executable, "/bin/sleep")
        let token = StopAuthorization()
        let stopping = Task { await ProcessStopper.stop([id], authorization: token) }
        try await Task.sleep(for: .milliseconds(100))
        token.cancel()
        let report = await stopping.value
        XCTAssertTrue(p.isRunning)
        XCTAssertEqual(report.stopped, 0)
    }

    func testActiveLegacyWriterCannotBeMovedByAnotherInstance() throws {
        let root = try temporary()
        let old = StateStore(directory: root.appendingPathComponent("old"))
        let writer = try old.acquireWriter()
        try writer.save(ProtectionState())
        let next = StateStore(directory: root.appendingPathComponent("new"), legacyDirectory: old.directory)
        XCTAssertThrowsError(try next.acquireWriter())
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("new").path))
        withExtendedLifetime(writer) {}
    }

    @MainActor func testLocalChannelRequiresFinalOwnerConfirmation() async throws {
        let store = StateStore(directory: try temporary())
        let writer = try store.acquireWriter()
        let path = InstallationDiscovery.canonical("/bin/echo")
        let target = try XCTUnwrap(LaunchTarget.select(ClaudeInstallations(cliCommands: [URL(fileURLWithPath: path)], nativeExecutables: [path])))
        let expectedFingerprint = MoriSettings().configFingerprint()
        var allow = true
        var checks = 0
        let override = expectation(description: "validated peer reported terminal override")
        let gate = try SessionGate(store: store, writer: writer, terminalOverride: { permit, pid in
            XCTAssertEqual(permit.configFingerprint, expectedFingerprint)
            XCTAssertEqual(pid, getpid())
            override.fulfill()
        }, confirm: { permit, pid in
            checks += 1
            return allow && pid == getpid() && permit.configFingerprint == expectedFingerprint
        }) { pid in
            XCTAssertEqual(pid, getpid())
            return SessionPermit(target: target, transport: .tunnel(["fixture"]), revision: 1, pathRevision: 1,
                                 configFingerprint: expectedFingerprint, auditRevision: 1)
        }
        func ask() async -> Bool {
            await Task.detached {
                (try? SessionGate.withPermit(store: store) { permit, confirm in
                    XCTAssertEqual(permit.configFingerprint, expectedFingerprint)
                    try confirm()
                    return true
                }) == true
            }.value
        }
        let granted = await ask()
        XCTAssertTrue(granted)
        allow = false
        let denied = await ask()
        XCTAssertFalse(denied)
        let rejected = await Task.detached {
            do {
                try SessionGate.withPermit(store: store) { _, _ in throw SessionGate.AdmissionError.terminalEnvironmentOverride }
                return false
            } catch SessionGate.AdmissionError.terminalEnvironmentOverride { return true }
            catch { return false }
        }.value
        XCTAssertTrue(rejected)
        await fulfillment(of: [override], timeout: 3)
        XCTAssertEqual(checks, 2)
        withExtendedLifetime(gate) {}
    }
}
