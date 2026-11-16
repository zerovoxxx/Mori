import XCTest
import Darwin
@testable import MoriCore

final class CommandTests: XCTestCase {
    func testStandardInputPreservesBinaryBytesAndClosesAtEOF() {
        let input = Data((0..<131_072).map { UInt8(truncatingIfNeeded: $0) })
        let result = Command.run("/bin/cat", [], timeout: 3, standardInput: input)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.outputData, input)
        XCTAssertEqual(Command.run("/bin/cat", [], timeout: 1, standardInput: Data()).status, 0)
    }

    func testStandardInputAndOutputCannotDeadlockEachOther() {
        let input = Data(repeating: 73, count: 131_072)
        let result = Command.run("/bin/sh", ["-c", "dd if=/dev/zero bs=65536 count=2 2>/dev/null; /bin/cat"],
                                 timeout: 3, standardInput: input)
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.outputData, Data(repeating: 0, count: 131_072) + input)
    }

    func testChildClosingStandardInputCannotSignalParent() {
        let result = Command.run("/bin/sh", ["-c", "exec 0<&-; printf done"], timeout: 2,
                                 standardInput: Data(repeating: 65, count: 262_144))
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output, "done")
    }

    func testUnreadStandardInputStillHonorsDeadline() {
        let start = Date()
        let result = Command.run("/bin/sleep", ["5"], timeout: 0.2,
                                 standardInput: Data(repeating: 65, count: 262_144))
        XCTAssertEqual(result.status, -1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }

    func testCapturesOutputAndExitStatusWithoutShellInterpolation() {
        let result = Command.run("/bin/sh", ["-c", "printf '%s' \"$1\"; exit 7", "mori-test", "中文 $(literal) 'quoted'"])
        XCTAssertEqual(result.status, 7)
        XCTAssertEqual(result.output, "中文 $(literal) 'quoted'")
    }

    func testTimeoutKillsAndReapsChildIgnoringTERM() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pidFile = directory.appendingPathComponent("pid")
        let start = Date()
        let result = Command.run("/bin/sh", ["-c", "trap '' TERM; echo $$ > \"$1\"; exec /bin/sleep 5", "mori-test", pidFile.path], timeout: 0.2)
        XCTAssertEqual(result.status, -1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
        let pid = try XCTUnwrap(Int32(String(contentsOf: pidFile).trimmingCharacters(in: .whitespacesAndNewlines)))
        var status: Int32 = 0
        XCTAssertEqual(waitpid(pid, &status, WNOHANG), -1)
        XCTAssertEqual(errno, ECHILD, "The direct child must already have been reaped")
        XCTAssertEqual(kill(pid, 0), -1)
        XCTAssertEqual(errno, ESRCH)
    }

    func testTimeoutClosesPipeHeldByDescendantAfterLeaderExits() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pidFile = directory.appendingPathComponent("pid")
        let start = Date()
        let result = Command.run("/bin/sh", ["-c", "/bin/sleep 5 & echo $! > \"$1\"; exit 0", "mori-test", pidFile.path], timeout: 0.2)
        XCTAssertEqual(result.status, -1, "An exited leader does not make a stuck pipe a successful command")
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
        let pid = try XCTUnwrap(Int32(String(contentsOf: pidFile).trimmingCharacters(in: .whitespacesAndNewlines)))
        for _ in 0..<50 {
            if case .gone = ProcessInspector.lifecycle(pid: pid) { return }
            usleep(10_000)
        }
        XCTFail("The descendant must also be stopped")
    }

    func testClosedStdoutDoesNotBypassProcessDeadline() {
        let start = Date()
        let result = Command.run("/bin/sh", ["-c", "exec 1>&-; trap '' TERM; exec /bin/sleep 5"], timeout: 0.2)
        XCTAssertEqual(result.status, -1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }

    func testOutputLimitStopsUnboundedWriter() {
        let start = Date()
        let result = Command.run("/usr/bin/yes", [], timeout: 2, maximumOutputBytes: 1024)
        XCTAssertEqual(result.status, -1)
        XCTAssertTrue(result.output.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }

    func testCancellationStopsRunningCommand() async throws {
        let start = Date()
        let task = Task.detached {
            Command.run("/bin/sh", ["-c", "trap '' TERM; exec /bin/sleep 5"], timeout: 5)
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result.status, -1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
    }

    func testSuccessAndSpawnFailureDoNotAccumulateDescriptors() {
        func descriptors() -> Int32 {
            let size = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, nil, 0)
            var buffer = [UInt8](repeating: 0, count: Int(size) + 1024)
            return buffer.withUnsafeMutableBytes {
                proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, $0.baseAddress, Int32($0.count)) / Int32(MemoryLayout<proc_fdinfo>.stride)
            }
        }
        let before = descriptors()
        for _ in 0..<100 {
            XCTAssertEqual(Command.run("/usr/bin/true", []).status, 0)
            XCTAssertEqual(Command.run("/missing/mori-test", []).status, -1)
            XCTAssertEqual(Command.run("/bin/cat", [], timeout: 2, standardInput: Data("config".utf8)).status, 0)
            XCTAssertEqual(Command.run("/missing/mori-test", [], timeout: 2, standardInput: Data("config".utf8)).status, -1)
        }
        XCTAssertLessThanOrEqual(descriptors(), before + 2)
    }
}
