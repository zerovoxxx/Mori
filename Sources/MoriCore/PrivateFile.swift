import Darwin
import Foundation

/// Opens the actual inode before checking its type or size. A FIFO cannot block startup.
public enum PrivateFile {
    private static let listLimit = CodingUserInfoKey(rawValue: "maximum-records")!
    private struct Records<Value: Decodable>: Decodable {
        let values: [Value]
        init(from decoder: Decoder) throws {
            guard let limit = decoder.userInfo[PrivateFile.listLimit] as? Int else { throw CocoaError(.fileReadCorruptFile) }
            var array = try decoder.unkeyedContainer()
            guard (array.count ?? 0) <= limit else { throw CocoaError(.fileReadTooLarge) }
            var records: [Value] = []
            while !array.isAtEnd {
                guard records.count < limit else { throw CocoaError(.fileReadTooLarge) }
                records.append(try array.decode(Value.self))
            }
            values = records
        }
    }

    public static func readList<Value: Decodable>(_ url: URL, byteLimit: Int, countLimit: Int,
                                                  valid: (Value) -> Bool) throws -> [Value] {
        let decoder = JSONDecoder()
        decoder.userInfo[listLimit] = countLimit
        let rows = try decoder.decode(Records<Value>.self, from: read(url, limit: byteLimit)).values
        guard rows.allSatisfy(valid) else { throw CocoaError(.fileReadCorruptFile) }
        return rows
    }

    public static func read(_ url: URL, limit: Int, prefixOnly: Bool = false) throws -> Data {
        guard limit >= 0, limit < Int.max else { throw POSIXError(.EINVAL) }
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw posixError() }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw posixError() }
        guard (info.st_mode & S_IFMT) == S_IFREG, prefixOnly || info.st_size <= limit else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: min(limit + 1, 16_384))
        while data.count < limit || !prefixOnly {
            let count = Darwin.read(fd, &buffer, min(buffer.count, limit - data.count + (prefixOnly ? 0 : 1)))
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw posixError() }
            if count == 0 { break }
            guard data.count + count <= limit else { throw CocoaError(.fileReadTooLarge) }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }

    public static func write(_ data: Data, to url: URL, mode: mode_t = 0o600) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".tmp-" + UUID().uuidString)
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw posixError() }
        defer { close(fd); unlink(temporary.path) }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let n = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw posixError() }
                offset += n
            }
        }
        guard fchmod(fd, mode) == 0, fsync(fd) == 0, rename(temporary.path, url.path) == 0 else { throw posixError() }
    }

    static func posixError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}

public final class StateWriter: Sendable {
    private let fd: Int32
    public let directory: URL

    init(directory: URL, opening source: URL? = nil) throws {
        self.directory = directory
        let fd = open((source ?? directory).path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw PrivateFile.posixError() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), flock(fd, LOCK_EX | LOCK_NB) == 0,
              fchmod(fd, 0o700) == 0 else {
            let error = PrivateFile.posixError()
            close(fd)
            throw error
        }
        self.fd = fd
    }

    deinit { close(fd) }

    public func save(_ state: ProtectionState, preservingOriginal: Bool = false) throws {
        if let error = state.settings.validationError { throw StateStoreError.invalid(error) }
        let data = try JSONEncoder().encode(state)
        guard data.count <= StateStore.maximumBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        var locked = stat()
        var current = stat()
        guard fstat(fd, &locked) == 0, lstat(directory.path, &current) == 0,
              locked.st_dev == current.st_dev, locked.st_ino == current.st_ino else { throw POSIXError(.ESTALE) }
        let url = directory.appendingPathComponent("state.json")
        let marker = directory.appendingPathComponent(".initialized")
        if access(marker.path, F_OK) != 0 { try PrivateFile.write(Data(), to: marker) }
        if preservingOriginal {
            // A hard link preserves even an oversized or malformed original without reading it.
            let backup = directory.appendingPathComponent("state.before-repair-" + UUID().uuidString)
            if link(url.path, backup.path) != 0 && errno != ENOENT { throw PrivateFile.posixError() }
        }
        try PrivateFile.write(data, to: url)
    }
}

public enum StateStoreError: LocalizedError {
    case missing, invalid(String)
    public var errorDescription: String? {
        switch self {
        case .missing: return "保护状态文件缺失，请打开 Mori 重新保存设置后检查并解锁。"
        case .invalid(let reason): return reason
        }
    }
}
