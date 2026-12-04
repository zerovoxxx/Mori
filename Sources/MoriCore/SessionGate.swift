import CryptoKit
import Darwin
import Foundation

public struct ExecutableFile: Codable, Equatable, Sendable {
    public let path: String
    private let device: dev_t
    private let inode: ino_t
    private let size: off_t
    private let seconds: Int
    private let nanoseconds: Int

    init?(_ path: String) {
        self.init(resolved: InstallationDiscovery.canonical(path))
    }

    private init?(resolved: String) {
        var info = stat()
        guard lstat(resolved, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, access(resolved, X_OK) == 0 else { return nil }
        self.path = resolved
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        seconds = info.st_ctimespec.tv_sec
        nanoseconds = info.st_ctimespec.tv_nsec
    }

    var current: Bool { ExecutableFile(resolved: path) == self }
}

public struct LaunchTarget: Codable, Equatable, Sendable {
    public let executable: ExecutableFile
    public let script: ExecutableFile?
    public var current: Bool { executable.current && (script?.current ?? true) }
    public var arguments: [String] { script.map { [$0.path] } ?? [] }

    public static func select(_ installs: ClaudeInstallations,
                              environment: [String: String] = ProcessInfo.processInfo.environment) -> Self? {
        guard let url = installs.cliCommands.first, let entry = ExecutableFile(url.path),
              installs.requestedCLI == nil || installs.requestedCLI == entry.path else { return nil }
        if installs.nativeExecutables.contains(entry.path) { return Self(executable: entry, script: nil) }
        guard installs.scriptEntrypoints.contains(entry.path),
              let bytes = try? PrivateFile.read(url, limit: 512, prefixOnly: true),
              let newline = bytes.firstIndex(of: 10),
              let line = String(data: bytes[..<newline], encoding: .utf8), line.hasPrefix("#!") else { return nil }
        let words = line.dropFirst(2).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let paths: [String]
        if words.count == 2, words[0] == "/usr/bin/env", ["node", "bun"].contains(words[1]) {
            let directories = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            paths = ([installs.runtimeDirectory ?? ""] + directories + ["/opt/homebrew/bin", "/usr/local/bin"])
                .filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0).appendingPathComponent(words[1]).path }
        } else if words.count == 1, words[0].hasPrefix("/") {
            paths = words
        } else { return nil }
        for path in paths {
            if let runtime = ExecutableFile(path), ["node", "bun"].contains(URL(fileURLWithPath: runtime.path).lastPathComponent),
               InstallationDiscovery.hasMachOMagic(runtime.path) { return Self(executable: runtime, script: entry) }
        }
        return nil
    }
}

public struct SessionPermit: Codable, Sendable {
    public let target: LaunchTarget
    public let transport: NetworkTransport
    public let revision: Int
    public let pathRevision: Int
    public let configFingerprint: String
    public let auditRevision: Int
    public let cliEnvAction: ConfigurableAction
    private let issued: UInt64

    public init(target: LaunchTarget, transport: NetworkTransport, revision: Int, pathRevision: Int,
                configFingerprint: String = "", auditRevision: Int = 0,
                cliEnvAction: ConfigurableAction = CheckID.gateCLIEnv.defaultAction) {
        self.revision = revision
        self.pathRevision = pathRevision
        self.target = target
        self.transport = transport
        self.configFingerprint = configFingerprint
        self.auditRevision = auditRevision
        self.cliEnvAction = cliEnvAction
        issued = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
    }

    public var fresh: Bool {
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        return now >= issued && now - issued < 2_000_000_000
    }

    public var current: Bool { fresh && target.current }
}

/// One private local stream per writer. Both ends check the peer's kernel UID and executable.
/// A connection requests one decision and carries no caller-supplied command or process ID.
public final class SessionGate: @unchecked Sendable {
    public enum AdmissionError: Error { case terminalEnvironmentOverride }
    private enum PeerReply: UInt8 { case ready = 1, terminalOverride = 2 }
    public typealias TerminalOverride = @MainActor (SessionPermit, Int32) -> Void
    public typealias Authorize = @MainActor (Int32) async -> SessionPermit?
    public typealias Confirm = @MainActor (SessionPermit, Int32) -> Bool
    private let writer: StateWriter
    private let source: DispatchSourceRead
    private let path: String
    private let queue = DispatchQueue(label: "mori.session")
    private var busy = false

    private static func socketPath(_ store: StateStore) throws -> String {
        let root = "/private/tmp/mori-session-" + String(geteuid())
        if mkdir(root, 0o700) != 0 && errno != EEXIST { throw PrivateFile.posixError() }
        var info = stat()
        guard lstat(root, &info) == 0, info.st_uid == geteuid(), (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_mode & 0o077 == 0 else { throw POSIXError(.EACCES) }
        let key = SHA256.hash(data: Data(InstallationDiscovery.canonical(store.directory.path).utf8))
        return root + "/" + key.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private static func address(_ path: String, operation: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = path.utf8CString
        let fits = withUnsafeMutableBytes(of: &address.sun_path) { destination in
            guard bytes.count <= destination.count else { return false }
            bytes.withUnsafeBytes { destination.copyMemory(from: $0) }
            return true
        }
        guard fits else { errno = ENAMETOOLONG; return -1 }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { operation($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private static func peer(_ fd: Int32) -> Int32? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout.size(ofValue: pid))
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid(),
              getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0, pid > 1,
              let own = ProcessInspector.executablePath(pid: getpid()), let other = ProcessInspector.executablePath(pid: pid),
              own == other else { return nil }
        return pid
    }

    public init(store: StateStore, writer: StateWriter, terminalOverride: TerminalOverride? = nil,
                confirm: @escaping Confirm, authorize: @escaping Authorize) throws {
        guard store.directory.standardizedFileURL.path == writer.directory.standardizedFileURL.path else { throw POSIXError(.EINVAL) }
        self.writer = writer
        path = try Self.socketPath(store)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw PrivateFile.posixError() }
        let path = self.path
        unlink(path)
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              Self.address(path, operation: { bind(fd, $0, $1) }) == 0,
              listen(fd, 8) == 0 else {
            let error = PrivateFile.posixError()
            close(fd)
            unlink(path)
            throw error
        }
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptPeer(fd, terminalOverride: terminalOverride, confirm: confirm, authorize: authorize) }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { unlink(path); source.cancel() }

    private func acceptPeer(_ listener: Int32, terminalOverride: TerminalOverride?, confirm: @escaping Confirm, authorize: @escaping Authorize) {
        let fd = accept(listener, nil, nil)
        guard fd >= 0 else { return }
        var on: Int32 = 1
        guard !busy, fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on))) == 0,
              let pid = Self.peer(fd) else { close(fd); return }
        busy = true
        Task { @MainActor [weak self] in
            defer {
                close(fd)
                self?.queue.async { [weak self] in self?.busy = false }
            }
            guard self != nil, let permit = await authorize(pid), permit.fresh, Self.peer(fd) == pid,
                  var frame = try? JSONEncoder().encode(permit), frame.count < 16_384 else { return }
            frame.append(10)
            guard frame.withUnsafeBytes({ send(fd, $0.baseAddress, $0.count, 0) }) == frame.count else { return }
            // The terminal has at most two seconds to prepare argv/env and validate its pinned files.
            let reply = await Task.detached { () -> PeerReply? in
                var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                var byte: UInt8 = 0
                guard poll(&event, 1, 2000) == 1, recv(fd, &byte, 1, 0) == 1 else { return nil }
                return PeerReply(rawValue: byte)
            }.value
            guard let reply, self != nil, Self.peer(fd) == pid, permit.fresh else { return }
            switch reply {
            case .terminalOverride:
                guard permit.cliEnvAction == .block else { return }
                terminalOverride?(permit, pid)
            case .ready:
                guard confirm(permit, pid) else { return }
            }
            var ack = reply.rawValue
            _ = send(fd, &ack, 1, 0)
        }
    }

    /// prepare calls confirm immediately before exec. The live owner can revoke any outstanding offer.
    public static func withPermit<T>(store: StateStore, prepare: (SessionPermit, () throws -> Void) throws -> T) throws -> T {
        let path = try socketPath(store)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw PrivateFile.posixError() }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        var on: Int32 = 1
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on))) == 0,
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0,
              address(path, operation: { connect(fd, $0, $1) }) == 0, let owner = peer(fd), let start = ProcessInspector.startTime(pid: owner) else { throw POSIXError(.ENOTCONN) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while data.count <= 16_384 && data.last != 10 {
            let count = recv(fd, &buffer, buffer.count, 0)
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw PrivateFile.posixError() }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        guard data.last == 10, data.count <= 16_384, let permit = try? JSONDecoder().decode(SessionPermit.self, from: data),
              permit.current else { throw POSIXError(.EACCES) }
        do {
            return try prepare(permit) {
                var byte = PeerReply.ready.rawValue
                guard permit.current, send(fd, &byte, 1, 0) == 1, recv(fd, &byte, 1, 0) == 1, byte == 1,
                      ProcessInspector.startTime(pid: owner) == start, permit.current else { throw POSIXError(.ESTALE) }
            }
        } catch AdmissionError.terminalEnvironmentOverride {
            var byte = PeerReply.terminalOverride.rawValue
            // Keep the peer alive until the owner has authenticated and processed the refusal.
            guard send(fd, &byte, 1, 0) == 1, recv(fd, &byte, 1, 0) == 1,
                  byte == PeerReply.terminalOverride.rawValue else { throw POSIXError(.ESTALE) }
            throw AdmissionError.terminalEnvironmentOverride
        }
    }
}
