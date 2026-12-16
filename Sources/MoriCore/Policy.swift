import CryptoKit
import Foundation
import Darwin

public struct MoriSettings: Codable, Equatable, Sendable {
    public var country = "JP"
    public var pinnedIP = ""
    public var pinEnabled = false
    public var protectDesktop = true
    public var protectCLI = true
    public var desktopApplicationPath = ""
    public var cliExecutablePath = ""
    public var auditPolicy = AuditPolicyConfig()
    /// Optional local HTTP CONNECT listener for observation only.
    public var grpcProbePort: String?

    public init() {}

    enum CodingKeys: String, CodingKey {
        case country, pinnedIP, pinEnabled, protectDesktop, protectCLI, desktopApplicationPath, cliExecutablePath, auditPolicy
        case grpcProbePort
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        country = try values.decode(String.self, forKey: .country)
        pinnedIP = try values.decode(String.self, forKey: .pinnedIP)
        pinEnabled = try values.decode(Bool.self, forKey: .pinEnabled)
        protectDesktop = try values.decode(Bool.self, forKey: .protectDesktop)
        protectCLI = try values.decode(Bool.self, forKey: .protectCLI)
        desktopApplicationPath = try values.decodeIfPresent(String.self, forKey: .desktopApplicationPath) ?? ""
        cliExecutablePath = try values.decodeIfPresent(String.self, forKey: .cliExecutablePath) ?? ""
        auditPolicy = try values.decodeIfPresent(AuditPolicyConfig.self, forKey: .auditPolicy) ?? AuditPolicyConfig()
        grpcProbePort = try values.decodeIfPresent(String.self, forKey: .grpcProbePort)
    }

    public var grpcProbeEndpoint: ProxyEndpoint? {
        guard let text = grpcProbePort, (1...5).contains(text.utf8.count),
              text.utf8.allSatisfy({ (48...57).contains($0) }), let port = Int(text) else { return nil }
        return ProxyEndpoint(host: "127.0.0.1", port: port)
    }

    public var gateSettings: MoriSettings {
        var copy = self
        copy.grpcProbePort = nil
        return copy
    }

    public func configFingerprint(secretDigest: String = "") -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var payload: Data
        do {
            payload = try encoder.encode(gateSettings)
        } catch {
            // Fail-closed: never collapse unencodable settings to a constant empty digest.
            var randomBytes = [UInt8](repeating: 0, count: 32)
            arc4random_buf(&randomBytes, randomBytes.count)
            payload = Data(randomBytes)
        }
        payload.append(0)
        payload.append(contentsOf: secretDigest.utf8)
        let digest = SHA256.hash(data: payload)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public enum ValidationField: Equatable, Sendable {
        case country, pinnedIP, protectTargets, desktopApplicationPath, cliExecutablePath, auditPolicy, grpcProbePort
    }

    public var validationError: String? { validationIssue?.message }

    public var validationIssue: (field: ValidationField, message: String)? {
        let paths: [(String, ValidationField)] = [
            (desktopApplicationPath, .desktopApplicationPath),
            (cliExecutablePath, .cliExecutablePath),
        ]
        for (path, field) in paths where path.utf8.count >= Int(MAXPATHLEN) {
            return (field, "路径过长，请检查输入")
        }
        if pinnedIP.utf8.count >= Int(INET6_ADDRSTRLEN) {
            return (.pinnedIP, "IP 地址过长，请重新输入")
        }
        if country.count != 2 || !country.utf8.allSatisfy({ (65...90).contains($0) }) {
            return (.country, "国家代码须为 2 位大写字母，例如 JP")
        }
        if let restrictedName = RestrictedRegions.name(forCountryCode: country) {
            return (.country, "\(restrictedName)（\(country)）为受限地区，请选择其他地区")
        }
        if pinEnabled && IPAddress.normalized(pinnedIP) == nil {
            return (.pinnedIP, "请输入有效的公网 IP（不要带端口）")
        }
        if pinEnabled && !IPAddress.isPublic(pinnedIP) {
            return (.pinnedIP, "请填写公网 IP，不能使用本机、局域网或代理虚拟地址")
        }
        if !protectDesktop && !protectCLI { return (.protectTargets, "至少选择 1 个保护对象") }
        for (path, field) in paths where !path.isEmpty {
            if !(path.hasPrefix("/") || path.hasPrefix("~/")) || path.contains("\0") || path.contains("\n") {
                return (field, "请填写以 / 或 ~/ 开头的完整路径")
            }
        }
        if let policyError = auditPolicy.validationError {
            return (.auditPolicy, policyError)
        }
        if grpcProbePort != nil && grpcProbeEndpoint == nil {
            return (.grpcProbePort, "请输入 1 至 65535 的本机代理端口")
        }
        return nil
    }
}

public enum IPAddress {
    public static func normalized(_ value: String) -> String? {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.contains("\0") else { return nil }
        var ipv4 = in_addr()
        var ipv6 = in6_addr()
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if inet_pton(AF_INET, value, &ipv4) == 1 {
            guard inet_ntop(AF_INET, &ipv4, &buffer, socklen_t(buffer.count)) != nil else { return nil }
        } else if inet_pton(AF_INET6, value, &ipv6) == 1 {
            guard inet_ntop(AF_INET6, &ipv6, &buffer, socklen_t(buffer.count)) != nil else { return nil }
        } else {
            return nil
        }
        return String(cString: buffer)
    }

    public static func isPublic(_ value: String) -> Bool {
        guard let normalized = normalized(value) else { return false }
        var v4 = in_addr()
        if inet_pton(AF_INET, normalized, &v4) == 1 {
            let ip = UInt32(bigEndian: v4.s_addr)
            if ip == 0xc0000009 || ip == 0xc000000a { return true }
            let reserved: [(UInt32, Int)] = [
                (0x00000000, 8), (0x0a000000, 8), (0x64400000, 10), (0x7f000000, 8),
                (0xa9fe0000, 16), (0xac100000, 12), (0xc0000000, 24), (0xc0000200, 24),
                (0xc0586300, 24), (0xc0a80000, 16), (0xc6120000, 15), (0xc6336400, 24),
                (0xcb007100, 24), (0xe0000000, 3)
            ]
            return !reserved.contains { ip >> (32 - $0.1) == $0.0 >> (32 - $0.1) }
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, normalized, &v6) == 1 else { return false }
        let words = withUnsafeBytes(of: &v6) {
            (UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self)), Array($0[4...]))
        }
        let prefix = words.0
        guard prefix >> 29 == 1, prefix != 0x20010db8, prefix >> 12 != 0x3fff0,
              prefix >> 16 != 0x2002 else { return false }
        if prefix >> 23 == 0x20010000 >> 23 {
            // Globally reachable exceptions within the IETF protocol-assignment block.
            if prefix == 0x20010001 && words.1.dropLast().allSatisfy({ $0 == 0 }) {
                return [1, 2, 3].contains(words.1.last!)
            }
            return (prefix == 0x20010003 || (prefix == 0x20010004 && words.1.starts(with: [1, 0x12])))
                || prefix >> 4 == 0x2001002 || prefix >> 4 == 0x2001003
        }
        return true
    }

    /// Identifies proxy exception entries that look like IP/CIDR literals (including bracketed
    /// IPv6, slash rules, or legacy BSD `inet_aton` forms) so malformed or ambiguous rules
    /// never silently fall through to domain-wildcard matching.
    public static func isBypassAddressPattern(_ rawPattern: String) -> Bool {
        let pattern = rawPattern.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        if pattern.contains("/") || pattern.contains("[") || pattern.contains("]") { return true }
        if pattern.filter({ $0 == ":" }).count >= 2 { return true }
        if normalized(pattern) != nil { return true }
        guard !pattern.isEmpty, !pattern.contains("\0") else { return false }
        var legacy = in_addr()
        return inet_aton(pattern, &legacy) != 0
    }

    /// Returns true only when `rawPattern` is a strictly valid local/private IP or CIDR
    /// whose entire range falls inside the non-public bypass allowlist.
    /// Explicitly excludes unspecified (0.0.0.0/8, ::/128), all-traffic (0.0.0.0/0, ::/0),
    /// Fake-IP (198.18.0.0/15), public ranges, partial-overlap ranges, and transition IPv6 blocks.
    public static func isSafeLocalBypass(_ rawPattern: String) -> Bool {
        let trimmed = rawPattern.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
        guard !trimmed.isEmpty,
              trimmed.utf8.allSatisfy({ $0 >= 0x21 && $0 <= 0x7e }),
              !trimmed.contains("%") else { return false }

        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return false }
        let hostPart = String(parts[0])
        let explicitPrefix: Int?
        if parts.count == 2 {
            guard let parsed = parseStrictUnsignedDecimal(parts[1], max: 128) else { return false }
            explicitPrefix = parsed
        } else {
            explicitPrefix = nil
        }

        if hostPart.contains(":") {
            let unbracketed: String
            if hostPart.contains("[") || hostPart.contains("]") {
                guard hostPart.hasPrefix("["), hostPart.hasSuffix("]") else { return false }
                let inner = String(hostPart.dropFirst().dropLast())
                guard !inner.contains("["), !inner.contains("]") else { return false }
                unbracketed = inner
            } else {
                unbracketed = hostPart
            }
            let prefix = explicitPrefix ?? 128
            guard (0...128).contains(prefix) else { return false }
            var v6 = in6_addr()
            guard inet_pton(AF_INET6, unbracketed, &v6) == 1 else { return false }
            let bytes = withUnsafeBytes(of: &v6) { Array($0) }
            guard bytes.count == 16 else { return false }
            // ::1/128 (Loopback)
            if prefix == 128 && bytes.prefix(15).allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true }
            // fe80::/10 (Link-Local Unicast)
            if prefix >= 10 && bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 { return true }
            // fc00::/7 (Unique Local Address, includes fd00::/8)
            if prefix >= 7 && (bytes[0] & 0xfe) == 0xfc { return true }
            return false
        }

        guard !hostPart.contains("["), !hostPart.contains("]") else { return false }
        let octets = hostPart.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(octets.count) else { return false }
        var values: [UInt32] = []
        values.reserveCapacity(4)
        for octet in octets {
            guard let value = parseStrictUnsignedDecimal(octet, max: 255) else { return false }
            values.append(UInt32(value))
        }
        let prefix: Int
        if let explicitPrefix {
            guard (0...32).contains(explicitPrefix) else { return false }
            if octets.count < 4 {
                // macOS CFNetwork abbreviated CIDR (e.g. 169.254/16, 10/8):
                // omitted trailing octets must lie strictly in host bits to avoid ambiguity.
                guard explicitPrefix >= 1 && explicitPrefix <= octets.count * 8 else { return false }
            }
            prefix = explicitPrefix
        } else {
            guard octets.count == 4 else { return false }
            prefix = 32
        }
        while values.count < 4 { values.append(0) }
        let address = (values[0] << 24) | (values[1] << 16) | (values[2] << 8) | values[3]
        let allowedV4: [(UInt32, Int)] = [
            (0x7f00_0000, 8),  // 127.0.0.0/8    Loopback (RFC 1122)
            (0x0a00_0000, 8),  // 10.0.0.0/8     Private-Use (RFC 1918)
            (0xac10_0000, 12), // 172.16.0.0/12  Private-Use (RFC 1918)
            (0xc0a8_0000, 16), // 192.168.0.0/16 Private-Use (RFC 1918)
            (0xa9fe_0000, 16), // 169.254.0.0/16 Link-Local (RFC 3927 / macOS default 169.254/16)
            (0x6440_0000, 10)  // 100.64.0.0/10  Shared Address Space (RFC 6598)
        ]
        return allowedV4.contains { net, basePrefix in
            prefix >= basePrefix && (address >> (32 - basePrefix)) == (net >> (32 - basePrefix))
        }
    }

    private static func parseStrictUnsignedDecimal(_ text: Substring, max: Int) -> Int? {
        guard (1...3).contains(text.count) else { return nil }
        if text.count > 1 && text.first == "0" { return nil }
        var result = 0
        for byte in text.utf8 {
            guard (48...57).contains(byte) else { return nil }
            result = result * 10 + Int(byte - 48)
        }
        return result <= max ? result : nil
    }
}

public enum LocalHealth: Equatable, Sendable {
    case healthy(interface: String)
    case unsafe(String)
    case unknown(String)

    public var summary: String {
        switch self {
        case .healthy(let interface): return "网络连接已确认 · \(interface)"
        case .unsafe(let reason), .unknown(let reason): return reason
        }
    }
}

public enum ProcessHealth: Equatable, Sendable {
    case healthy(count: Int)
    case partial(count: Int, reason: String)
    case unknown(String)

    public var count: Int? {
        switch self {
        case .healthy(let count), .partial(let count, _): return count
        case .unknown: return nil
        }
    }

    public var blockingReason: String? {
        switch self {
        case .healthy: return nil
        case .partial(_, let reason), .unknown(let reason): return reason
        }
    }

    public var summary: String {
        switch self {
        case .healthy(let count): return "进程检查已完成 · 已识别 \(count) 个受保护进程"
        case .partial(let count, let reason): return "已识别 \(count) 个受保护进程 · \(reason)"
        case .unknown(let reason): return reason
        }
    }
}

public struct ExitObservation: Codable, Equatable, Sendable {
    public let ip: String
    public let country: String
    public let timestamp: Date

    public init(ip: String, country: String, timestamp: Date = Date()) {
        self.ip = ip
        self.country = country
        self.timestamp = timestamp
    }

    public func isFresh(at now: Date) -> Bool {
        (-5...25).contains(now.timeIntervalSince(timestamp))
    }

    public static func parse(_ text: String, now: Date = Date()) -> ExitObservation? {
        var fields: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let pair = line.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { continue }
            if fields[pair[0]] != nil { return nil }
            fields[pair[0]] = pair[1].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let rawIP = fields["ip"], let ip = IPAddress.normalized(rawIP),
              IPAddress.isPublic(ip), let country = fields["loc"],
              country.count == 2, country != "XX", country != "T1",
              country.utf8.allSatisfy({ (65...90).contains($0) }) else { return nil }
        return ExitObservation(ip: ip, country: country, timestamp: now)
    }
}

public enum ExitHealth: Equatable, Sendable {
    case known(ExitObservation)
    case unknown(String)
}

public enum Decision: Codable, Equatable, Sendable {
    case allow
    case warn(String)
    case trip(String)
    case wait(String)

    public var mayLaunch: Bool {
        switch self {
        case .allow, .warn: return true
        case .trip, .wait: return false
        }
    }
}

public enum MoriPolicy {
    public static func evaluate(settings: MoriSettings, local: LocalHealth,
                                exit: ExitHealth, processes: ProcessHealth? = nil, previousIP: String? = nil,
                                consistency: EgressConsistencyObservation? = nil,
                                now: Date = Date()) -> Decision {
        var snapshot = AuditObservationSnapshot()
        snapshot.now = now
        snapshot.blockingOnly = true
        snapshot.local = local
        snapshot.exit = exit
        snapshot.processes = processes ?? .healthy(count: 0)
        snapshot.previousIP = previousIP
        snapshot.consistency = consistency
        return AuditEvaluator.evaluate(settings: settings, snapshot: snapshot).l1Decision
    }
}

public struct ProtectionState: Codable, Sendable {
    public var settings = MoriSettings()
    public var enabled = false
    public var lockedReason: String?
    public var heartbeat = Date.distantPast
    public var lastIP: String?

    public init() {}

    public mutating func observe(_ decision: Decision) {
        guard enabled, lockedReason == nil else { return }
        if case .trip(let reason) = decision { lockedReason = reason }
    }

    public mutating func recover(_ decision: Decision) -> Bool {
        guard enabled, decision.mayLaunch else { return false }
        lockedReason = nil
        return true
    }

    public func permitsLaunch(_ decision: Decision, now: Date = Date()) -> Bool {
        enabled && lockedReason == nil && decision.mayLaunch
            && now.timeIntervalSince(heartbeat) >= -5 && now.timeIntervalSince(heartbeat) < 8
    }
}

public struct StateStore: Sendable {
    private let preferredDirectory: URL
    private let legacyDirectory: URL?

    // Diagnostics can read the old location without migrating or writing anything.
    public var directory: URL {
        if !FileManager.default.fileExists(atPath: preferredDirectory.path),
           let legacyDirectory, FileManager.default.fileExists(atPath: legacyDirectory.path) {
            return legacyDirectory
        }
        return preferredDirectory
    }
    public var url: URL { directory.appendingPathComponent("state.json") }

    public init() {
        preferredDirectory = MoriIdentity.dataDirectory
        legacyDirectory = MoriIdentity.legacyDataDirectory
    }

    public init(directory: URL, legacyDirectory: URL? = nil) {
        preferredDirectory = directory
        self.legacyDirectory = legacyDirectory
    }

    public func migrateLegacyData() throws {
        guard let legacyDirectory, legacyDirectory.standardizedFileURL != preferredDirectory.standardizedFileURL,
              FileManager.default.fileExists(atPath: legacyDirectory.path) else { return }
        if FileManager.default.fileExists(atPath: preferredDirectory.path) {
            // An incomplete destination must never silently discard an existing lock.
            if !FileManager.default.fileExists(atPath: preferredDirectory.appendingPathComponent("state.json").path),
               FileManager.default.fileExists(atPath: legacyDirectory.appendingPathComponent("state.json").path) {
                throw CocoaError(.fileWriteFileExists)
            }
            return
        }
        // Rename the whole directory so state, events and history move together, unchanged.
        try FileManager.default.moveItem(at: legacyDirectory, to: preferredDirectory)
    }

    static let maximumBytes = 65_536

    public func acquireWriter() throws -> StateWriter {
        let parent = preferredDirectory.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let fd = open(parent.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw PrivateFile.posixError() }
        defer { close(fd) }
        // Hold the old directory's lease across its rename, including concurrent development instances.
        let deadline = ContinuousClock.now.advanced(by: .seconds(1))
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, ContinuousClock.now < deadline else { throw PrivateFile.posixError() }
            usleep(5_000)
        }
        if !FileManager.default.fileExists(atPath: preferredDirectory.path), let legacyDirectory,
           FileManager.default.fileExists(atPath: legacyDirectory.path) {
            let writer = try StateWriter(directory: preferredDirectory, opening: legacyDirectory)
            try migrateLegacyData()
            return writer
        }
        try migrateLegacyData()
        if mkdir(preferredDirectory.path, 0o700) != 0 && errno != EEXIST { throw PrivateFile.posixError() }
        return try StateWriter(directory: preferredDirectory)
    }

    public func load() throws -> ProtectionState {
        let data: Data
        do { data = try PrivateFile.read(url, limit: Self.maximumBytes) }
        catch let error as POSIXError where error.code == .ENOENT {
            let evidence = [".initialized", "events.json", "coffee-history.json", "exit-history.json"]
            if evidence.contains(where: { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }) {
                throw StateStoreError.missing
            }
            return ProtectionState()
        }
        let state = try JSONDecoder().decode(ProtectionState.self, from: data)
        guard (state.lockedReason?.utf8.count ?? 0) <= 4096, (state.lastIP?.utf8.count ?? 0) < Int(INET6_ADDRSTRLEN) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let error = state.settings.validationError { throw StateStoreError.invalid(error) }
        return state
    }

    public func save(_ state: ProtectionState) throws {
        try acquireWriter().save(state)
    }
}
