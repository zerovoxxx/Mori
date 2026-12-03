import Foundation
import Darwin

public enum Command {
    public static func run(_ executable: String, _ arguments: [String]) -> CommandResult {
        autoreleasepool { run(executable, arguments, timeout: 3) }
    }

    // A private process group also covers descendants holding stdout open. poll keeps
    // pipe reads deadline-bound, without delayed work items retaining exited processes.
    static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval,
                    maximumOutputBytes: Int = 4 * 1024 * 1024,
                    standardInput: Data? = nil,
                    isCancelled: @Sendable () -> Bool = { Task.isCancelled }) -> CommandResult {
        let failure = CommandResult(status: -1, output: "")
        guard !isCancelled(), timeout.isFinite, timeout > 0, timeout <= 86_400,
              maximumOutputBytes > 0, (standardInput?.count ?? 0) <= 256 * 1024, !executable.contains("\0"),
              !arguments.contains(where: { $0.contains("\0") }) else { return failure }
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1_000_000_000)
        var descriptors: [Int32] = [-1, -1]
        guard pipe(&descriptors) == 0 else { return failure }
        let reader = descriptors[0]
        let writer = descriptors[1]
        defer { close(reader) }
        var writerOpen = true
        defer { if writerOpen { close(writer) } }
        guard fcntl(reader, F_SETFL, O_NONBLOCK) == 0 else { return failure }

        var inputReader: Int32 = -1
        var inputWriter: Int32 = -1
        defer {
            if inputReader >= 0 { close(inputReader) }
            if inputWriter >= 0 { close(inputWriter) }
        }
        if standardInput != nil {
            var inputDescriptors: [Int32] = [-1, -1]
            guard pipe(&inputDescriptors) == 0 else { return failure }
            inputReader = inputDescriptors[0]
            inputWriter = inputDescriptors[1]
            // A child may close stdin early. EPIPE must not deliver SIGPIPE to the app.
            guard fcntl(inputWriter, F_SETFL, O_NONBLOCK) == 0,
                  fcntl(inputWriter, F_SETNOSIGPIPE, 1) == 0 else { return failure }
        }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return failure }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawn_file_actions_addclose(&actions, reader) == 0,
              posix_spawn_file_actions_adddup2(&actions, writer, STDOUT_FILENO) == 0,
              writer == STDOUT_FILENO || posix_spawn_file_actions_addclose(&actions, writer) == 0,
              posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0) == 0 else { return failure }
        if inputReader >= 0 {
            guard posix_spawn_file_actions_adddup2(&actions, inputReader, STDIN_FILENO) == 0,
                  posix_spawn_file_actions_addclose(&actions, inputReader) == 0,
                  posix_spawn_file_actions_addclose(&actions, inputWriter) == 0 else { return failure }
        } else if posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) != 0 {
            return failure
        }

        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { return failure }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setpgroup(&attributes, 0) == 0,
              posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0 else {
            return failure
        }
        let strings = ([executable] + arguments).map { strdup($0) }
        defer { strings.forEach { free($0) } }
        let environment = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") }
        defer { environment.forEach { free($0) } }
        guard strings.allSatisfy({ $0 != nil }), environment.allSatisfy({ $0 != nil }) else { return failure }
        let argv = strings + [nil]
        let envp = environment + [nil]
        var child: pid_t = 0
        let spawnStatus = argv.withUnsafeBufferPointer { argv in
            envp.withUnsafeBufferPointer { envp in
                posix_spawn(&child, executable, &actions, &attributes, argv.baseAddress!, envp.baseAddress!)
            }
        }
        close(writer)
        writerOpen = false
        if inputReader >= 0 { close(inputReader); inputReader = -1 }
        guard spawnStatus == 0 else { return failure }
        if standardInput?.isEmpty == true { close(inputWriter); inputWriter = -1 }

        var reaped = false
        var status: Int32 = 0
        var eof = false
        var data = Data()
        var inputOffset = 0
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            if !reaped {
                let result = waitpid(child, &status, WNOHANG)
                if result == child { reaped = true }
                else if result < 0, errno != EINTR {
                    stop(child, reaped: &reaped, status: &status)
                    return failure
                }
            }
            let now = DispatchTime.now().uptimeNanoseconds
            if isCancelled() || now >= deadline {
                stop(child, reaped: &reaped, status: &status)
                return failure
            }
            if reaped && eof {
                let exitStatus = status & 0x7f == 0 ? (status >> 8) & 0xff : status & 0x7f
                return CommandResult(status: exitStatus, outputData: data)
            }
            let milliseconds = Int32(min(eof ? 1 : 20, max(1, (deadline - now) / 1_000_000)))
            var pending = [pollfd(fd: eof ? -1 : reader, events: Int16(POLLIN), revents: 0),
                           pollfd(fd: inputWriter, events: Int16(POLLOUT), revents: 0)]
            let result = poll(&pending, nfds_t(pending.count), milliseconds)
            if result < 0 {
                if errno == EINTR { continue }
                stop(child, reaped: &reaped, status: &status)
                return failure
            }
            if pending[0].revents & Int16(POLLNVAL) != 0 {
                stop(child, reaped: &reaped, status: &status)
                return failure
            }
            if pending[0].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
                let count = read(reader, &buffer, buffer.count)
                if count > 0 {
                    guard count <= maximumOutputBytes - data.count else {
                        stop(child, reaped: &reaped, status: &status)
                        return failure
                    }
                    data.append(contentsOf: buffer.prefix(count))
                } else if count == 0 { eof = true }
                else if errno != EINTR && errno != EAGAIN {
                    stop(child, reaped: &reaped, status: &status)
                    return failure
                }
            }
            if inputWriter >= 0 {
                if pending[1].revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0 {
                    close(inputWriter)
                    inputWriter = -1
                } else if pending[1].revents & Int16(POLLOUT) != 0, let standardInput {
                    let count = standardInput.withUnsafeBytes { bytes in
                        Darwin.write(inputWriter, bytes.baseAddress!.advanced(by: inputOffset),
                                     min(16_384, bytes.count - inputOffset))
                    }
                    if count > 0 { inputOffset += count }
                    else if count < 0 && errno != EAGAIN && errno != EINTR && errno != EPIPE {
                        stop(child, reaped: &reaped, status: &status)
                        return failure
                    }
                    if inputOffset == standardInput.count || (count < 0 && errno == EPIPE) {
                        close(inputWriter)
                        inputWriter = -1
                    }
                }
            }
        }
    }

    // Blocking child I/O belongs on a Dispatch worker, keeping Swift's cooperative
    // executor available for local protection checks while HTTP requests are pending.
    static func runAsync(_ executable: String, _ arguments: [String], timeout: TimeInterval,
                         maximumOutputBytes: Int, standardInput: Data? = nil) async -> CommandResult {
        await runCancellable { isCancelled in
            run(executable, arguments, timeout: timeout, maximumOutputBytes: maximumOutputBytes,
                standardInput: standardInput, isCancelled: isCancelled)
        }
    }

    /// Runs a blocking synchronous task on a utility Dispatch worker while propagating
    /// Swift Task cancellation into the closure via `isCancelled`.
    static func runCancellable<T: Sendable>(
        _ work: @escaping @Sendable (@escaping @Sendable () -> Bool) -> T
    ) async -> T {
        let cancellation = CommandCancellation()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    let result = autoreleasepool {
                        work { cancellation.isCancelled }
                    }
                    continuation.resume(returning: result)
                }
            }
        }, onCancel: { cancellation.cancel() })
    }

    private static func stop(_ child: pid_t, reaped: inout Bool, status: inout Int32) {
        kill(-child, SIGTERM)
        let grace = DispatchTime.now().uptimeNanoseconds + 100_000_000
        while !reaped && DispatchTime.now().uptimeNanoseconds < grace {
            let result = waitpid(child, &status, WNOHANG)
            if result == child || (result < 0 && errno == ECHILD) { reaped = true }
            else { usleep(5_000) }
        }
        // The leader may already be gone while a descendant still owns the pipe.
        kill(-child, SIGKILL)
        if !reaped {
            while waitpid(child, &status, 0) < 0 && errno == EINTR {}
            reaped = true
        }
    }
}

private final class CommandCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
