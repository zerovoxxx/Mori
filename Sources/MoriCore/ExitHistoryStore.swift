import Darwin
import Foundation

/// Local exit history entry persisted in `exit-history.json` (JSON-compatible with legacy `coffee-history.json`).
public struct ExitHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(time.timeIntervalSince1970)-\(ip)" }
    public let ip: String
    public let country: String
    public let city: String
    public let time: Date

    public init(ip: String, country: String, city: String, time: Date = Date()) {
        self.ip = ip
        self.country = country
        self.city = city
        self.time = time
    }
}

/// Manages `exit-history.json` (max 20 entries, 32 KiB cap) with 24h display dedup (top 6)
/// and 48h distinct-IP churn calculation. Read-only migration from legacy `coffee-history.json`
/// without mutating or deleting the original file.
public struct ExitHistoryStore: Sendable {
    public static let filename = "exit-history.json"
    public static let legacyFilename = "coffee-history.json"
    public static let maximumBytes = 32_768
    public static let maximumStoredEntries = 20
    public static let maximumDisplayedEntries = 6

    private let directory: URL

    public init(directory: URL = MoriIdentity.dataDirectory) {
        self.directory = directory
    }

    public var url: URL { directory.appendingPathComponent(Self.filename) }
    public var legacyURL: URL { directory.appendingPathComponent(Self.legacyFilename) }

    public struct LoadResult: Equatable, Sendable {
        public let entries: [ExitHistoryEntry]
        public let migratedFromLegacy: Bool
        public let error: String?
    }

    public func load() -> LoadResult {
        do {
            let entries = try readEntries(from: url)
            return LoadResult(entries: entries, migratedFromLegacy: false, error: nil)
        } catch let error as POSIXError where error.code == .ENOENT {
            // Read-only migration from legacy file without modifying or deleting it.
            do {
                let legacy = try readEntries(from: legacyURL)
                return LoadResult(entries: legacy, migratedFromLegacy: !legacy.isEmpty, error: nil)
            } catch let legacyError as POSIXError where legacyError.code == .ENOENT {
                return LoadResult(entries: [], migratedFromLegacy: false, error: nil)
            } catch {
                return LoadResult(entries: [], migratedFromLegacy: false,
                                  error: "旧出口历史文件无法读取，原件已保留。")
            }
        } catch {
            return LoadResult(entries: [], migratedFromLegacy: false,
                              error: "无法读取出口历史，原有记录已保留。可用「清除历史」重新开始记录。")
        }
    }

    public func save(_ entries: [ExitHistoryEntry], preservingCorruptOriginal: Bool = true) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let bounded = Array(entries.prefix(Self.maximumStoredEntries))
        let data = try JSONEncoder().encode(bounded)
        guard data.count <= Self.maximumBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        if preservingCorruptOriginal {
            // Preserve any unreadable/corrupt existing history file via hard link before atomic replace.
            do {
                _ = try readEntries(from: url)
            } catch let error as POSIXError where error.code == .ENOENT {
                // No existing file to preserve.
            } catch {
                let backup = directory.appendingPathComponent("exit-history.corrupt-" + UUID().uuidString)
                if link(url.path, backup.path) != 0 && errno != ENOENT {
                    throw PrivateFile.posixError()
                }
            }
        }
        try PrivateFile.write(data, to: url, mode: 0o600)
    }

    private func readEntries(from fileURL: URL) throws -> [ExitHistoryEntry] {
        try PrivateFile.readList(fileURL, byteLimit: Self.maximumBytes, countLimit: Self.maximumStoredEntries) { entry in
            IPAddress.normalized(entry.ip) != nil && entry.city.utf8.count <= 512 && entry.country.utf8.count <= 64
        }
    }

    /// True when the same normalized IP was recorded within the preceding 24 hours.
    public static func recorded(_ ip: String, at time: Date, in history: [ExitHistoryEntry]) -> Bool {
        guard let normalized = IPAddress.normalized(ip) else { return false }
        return history.contains { entry in
            IPAddress.normalized(entry.ip) == normalized
                && (0..<(24 * 60 * 60)).contains(time.timeIntervalSince(entry.time))
        }
    }

    /// Inserts a new observation into history unless deduplicated within 24h; retains up to 20 records.
    public static func appending(ip: String, country: String, city: String, at time: Date = Date(),
                                 to history: [ExitHistoryEntry]) -> [ExitHistoryEntry] {
        guard let normalized = IPAddress.normalized(ip), IPAddress.isPublic(normalized) else { return history }
        if recorded(normalized, at: time, in: history) { return history }
        var updated = history
        updated.insert(
            ExitHistoryEntry(ip: normalized,
                             country: String(country.uppercased().prefix(8)),
                             city: String(city.prefix(64)),
                             time: time),
            at: 0
        )
        return Array(updated.prefix(maximumStoredEntries))
    }

    /// Up to 6 most recent entries, deduplicated per IP within 24 hours for UI display.
    public static func displayedEntries(from history: [ExitHistoryEntry]) -> [ExitHistoryEntry] {
        var result: [ExitHistoryEntry] = []
        for entry in history {
            let duplicate = result.contains { kept in
                IPAddress.normalized(kept.ip) == IPAddress.normalized(entry.ip)
                    && abs(kept.time.timeIntervalSince(entry.time)) < 24 * 60 * 60
            }
            if !duplicate {
                result.append(entry)
                if result.count == maximumDisplayedEntries { break }
            }
        }
        return result
    }

    /// Counts distinct public exit IPs observed within the last `hours` (default 48h).
    public static func distinctIPCount(in history: [ExitHistoryEntry],
                                       withinHours hours: Double = 48,
                                       now: Date = Date(),
                                       including currentIP: String? = nil) -> Int {
        let window = hours * 3600
        var seen: Set<String> = []
        for entry in history {
            let age = now.timeIntervalSince(entry.time)
            if age >= -60 && age <= window, let ip = IPAddress.normalized(entry.ip), IPAddress.isPublic(ip) {
                seen.insert(ip)
            }
        }
        if let currentIP, let ip = IPAddress.normalized(currentIP), IPAddress.isPublic(ip) {
            seen.insert(ip)
        }
        return seen.count
    }
}
