import CryptoKit
import Darwin
import Foundation

/// Unified IP intelligence provider contract (Net.Coffee, Custom HTTPS, Local IP2PROXY.BIN).
public protocol IPIntelligenceProvider: Sendable {
    var name: String { get }
    var kind: IPIntelligenceProviderKind { get }
    func lookup(ip: String, transport: NetworkTransport) async -> ProbeOutcome<IPIntelligenceData>
}

public typealias IPIntelligenceHTTPFetcher = @Sendable (URL, NetworkTransport, TimeInterval, [String: String]) async throws -> (data: Data, status: Int)

@Sendable
private func defaultIntelligenceFetch(_ url: URL, transport: NetworkTransport,
                                      timeout: TimeInterval, headers: [String: String]) async throws -> (data: Data, status: Int) {
    let response = try await ProbeHTTP.request(
        url, transport: transport, timeout: timeout, maximumBytes: 524_288,
        followsRedirects: headers.isEmpty, noCache: false, headers: headers
    )
    return (response.data, response.status)
}

// MARK: - 1. NetCoffeeProvider

public struct NetCoffeeProvider: IPIntelligenceProvider {
    public static let sourceURL = URL(string: "https://ip.net.coffee/claude/")!

    public let name = "Net.Coffee"
    public let kind: IPIntelligenceProviderKind = .netCoffee
    private let fetch: IPIntelligenceHTTPFetcher

    public init() {
        self.fetch = defaultIntelligenceFetch
    }

    init(fetch: @escaping IPIntelligenceHTTPFetcher) {
        self.fetch = fetch
    }

    private struct RiskPayload: Decodable {
        let ip: String?
        let cidr: String?
        let trustScore: Double?
        let country: String?
        let countryCode: String?
        let region: String?
        let city: String?
        let asn: Int?
        let organization: String?
        let isResidential: Bool?
        let isDatacenter: Bool?
        let isVPN: Bool?
        let isProxy: Bool?
        let isTor: Bool?
        let isCrawler: Bool?
        let isAbuser: Bool?
        let companyType: String?
        let timezone: String?

        enum CodingKeys: String, CodingKey {
            case ip, cidr, country, countryCode, region, city, asn, isResidential, timezone
            case trustScore = "trust_score"
            case organization = "asOrganization"
            case isDatacenter = "is_datacenter"
            case isVPN = "is_vpn"
            case isProxy = "is_proxy"
            case isTor = "is_tor"
            case isCrawler = "is_crawler"
            case isAbuser = "is_abuser"
            case companyType = "company_type"
        }
    }

    public func lookup(ip: String, transport: NetworkTransport) async -> ProbeOutcome<IPIntelligenceData> {
        guard let normalized = IPAddress.normalized(ip), IPAddress.isPublic(normalized),
              let escaped = normalized.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://ip.net.coffee/api/iprisk/\(escaped)") else {
            return .failure("无效公网 IP，未查询 Net.Coffee")
        }
        do {
            try Task.checkCancellation()
            let response = try await fetch(url, transport, 10, [:])
            guard response.status == 200 else { return .failure("Net.Coffee 接口返回 HTTP \(response.status)") }
            let payload = try JSONDecoder().decode(RiskPayload.self, from: response.data)
            let data = IPIntelligenceData(
                providerName: name,
                providerKind: kind,
                ip: payload.ip ?? normalized,
                country: payload.country,
                countryCode: payload.countryCode?.uppercased(),
                region: payload.region,
                city: payload.city,
                cidr: payload.cidr,
                asn: payload.asn,
                organization: payload.organization,
                isp: payload.organization,
                timezone: payload.timezone,
                trustScore: payload.trustScore,
                isResidential: payload.isResidential,
                isDatacenter: payload.isDatacenter,
                isVPN: payload.isVPN,
                isProxy: payload.isProxy,
                isTor: payload.isTor,
                isCrawler: payload.isCrawler,
                isAbuser: payload.isAbuser,
                usageType: payload.companyType
            )
            return .success(data)
        } catch {
            if Task.isCancelled || error is CancellationError { return .failure("检测已取消") }
            if error is DecodingError { return .failure("Net.Coffee 返回数据格式无法识别") }
            return .failure("Net.Coffee 请求失败或超时")
        }
    }
}

// MARK: - 2. CustomHTTPSReputationProvider

public struct CustomHTTPSReputationProvider: IPIntelligenceProvider {
    public let name = "自定义 HTTPS 信誉源"
    public let kind: IPIntelligenceProviderKind = .customHTTPS
    public let endpointURL: String
    public let apiKey: String?
    public let cacheDays: Int
    public let cacheDirectory: URL?
    public let ignoreDiskCache: Bool
    private let fetch: IPIntelligenceHTTPFetcher
    private let nowProvider: @Sendable () -> Date

    public init(endpointURL: String,
                apiKey: String?,
                cacheDays: Int = 7,
                cacheDirectory: URL? = MoriIdentity.dataDirectory,
                ignoreDiskCache: Bool = false) {
        self.endpointURL = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey
        self.cacheDays = max(1, min(30, cacheDays))
        self.cacheDirectory = cacheDirectory
        self.ignoreDiskCache = ignoreDiskCache
        self.fetch = defaultIntelligenceFetch
        self.nowProvider = { Date() }
    }

    init(endpointURL: String,
         apiKey: String?,
         cacheDays: Int = 7,
         cacheDirectory: URL? = nil,
         ignoreDiskCache: Bool = false,
         now: @escaping @Sendable () -> Date = { Date() },
         fetch: @escaping IPIntelligenceHTTPFetcher) {
        self.endpointURL = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.apiKey = apiKey
        self.cacheDays = max(1, min(30, cacheDays))
        self.cacheDirectory = cacheDirectory
        self.ignoreDiskCache = ignoreDiskCache
        self.nowProvider = now
        self.fetch = fetch
    }

    public static func buildRequestURL(base: String, ip: String) -> URL? {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let normalized = IPAddress.normalized(ip), IPAddress.isPublic(normalized) else {
            return nil
        }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "ip" }
        items.append(URLQueryItem(name: "ip", value: normalized))
        components.queryItems = items
        return components.url
    }

    private struct CacheEntry: Codable {
        let cachedAt: Date
        let data: IPIntelligenceData
    }

    public func lookup(ip: String, transport: NetworkTransport) async -> ProbeOutcome<IPIntelligenceData> {
        guard let requestURL = Self.buildRequestURL(base: endpointURL, ip: ip),
              let normalizedIP = IPAddress.normalized(ip) else {
            return .failure("自定义信誉源地址必须为有效的 https:// 地址，且目标 IP 须为公网地址。")
        }
        // Key disk cache by endpoint + non-reversible key digest + IP (never storing raw key).
        let keyTag: String = {
            guard let key = apiKey, !key.isEmpty else { return "nokey" }
            let digest = SHA256.hash(data: Data((endpointURL + "\0" + key).utf8))
            return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        }()
        let cacheKey = "\(endpointURL)|\(keyTag)|\(normalizedIP)"
        let now = nowProvider()
        if !ignoreDiskCache, let cached = readCacheEntry(for: cacheKey) {
            let age = now.timeIntervalSince(cached.cachedAt)
            if age >= 0 && age < TimeInterval(cacheDays * 86_400) {
                return .success(cached.data)
            }
        }
        var headers: [String: String] = [:]
        if let key = apiKey, !key.isEmpty {
            guard AuditSecretStore.validateAPIKey(key) == nil else {
                return .failure("自定义信誉源 API Key 包含非法字符。")
            }
            headers["X-API-Key"] = key
        }
        do {
            try Task.checkCancellation()
            let response = try await fetch(requestURL, transport, 10, headers)
            guard response.status == 200 else {
                // Fail-closed: never return expired disk cache on auth/HTTP errors.
                return .failure("自定义信誉接口返回 HTTP \(response.status)")
            }
            guard let jsonObject = try JSONSerialization.jsonObject(with: response.data) as? [String: Any] else {
                return .failure("自定义信誉接口未返回 JSON 对象")
            }
            let normalized = Self.normalizePayload(jsonObject, ip: normalizedIP, providerName: name)
            writeCacheEntry(CacheEntry(cachedAt: now, data: normalized), for: cacheKey)
            return .success(normalized)
        } catch {
            if Task.isCancelled || error is CancellationError { return .failure("检测已取消") }
            return .failure("自定义信誉接口请求失败或超时")
        }
    }

    /// Two-pass key normalization: Pass 1 exact match (case-insensitive), Pass 2 suffix match.
    /// Order prevents e.g. `proxy` suffix-matching `residential_proxy` before exact `is_proxy`/`proxy`.
    public static func normalizePayload(_ payload: [String: Any], ip: String,
                                        providerName: String = "自定义 HTTPS 信誉源") -> IPIntelligenceData {
        // Flatten top-level plus known single-level nested objects (`data`, `security`, `privacy`, `risk`)
        var properties: [(key: String, value: Any)] = []
        for (k, v) in payload.sorted(by: { $0.key < $1.key }) {
            properties.append((k.lowercased(), v))
        }
        for nestedKey in ["data", "security", "privacy", "risk", "ip"] {
            if let nested = payload[nestedKey] as? [String: Any] {
                for (k, v) in nested.sorted(by: { $0.key < $1.key }) {
                    properties.append((k.lowercased(), v))
                }
            }
        }

        func findNumber(_ exactNames: [String], suffixNames: [String]? = nil,
                        excludingKeySubstrings: [String] = []) -> Double? {
            let suffixes = suffixNames ?? exactNames
            for exact in [true, false] {
                let candidates = exact ? exactNames : suffixes
                for name in candidates {
                    for (key, value) in properties {
                        if !exact && excludingKeySubstrings.contains(where: { key.contains($0) }) {
                            continue
                        }
                        let matched = exact ? (key == name) : key.hasSuffix(name)
                        guard matched else { continue }
                        if let num = parseNumber(value) { return num }
                    }
                }
            }
            return nil
        }

        func findBool(_ names: [String]) -> Bool? {
            for exact in [true, false] {
                for name in names {
                    for (key, value) in properties {
                        let matched = exact ? (key == name) : key.hasSuffix(name)
                        guard matched else { continue }
                        if let flag = parseBool(value) { return flag }
                    }
                }
            }
            return nil
        }

        func findText(_ names: [String], maxLen: Int = 64) -> String? {
            for exact in [true, false] {
                for name in names {
                    for (key, value) in properties {
                        let matched = exact ? (key == name) : key.hasSuffix(name)
                        guard matched else { continue }
                        if let str = value as? String {
                            let cleaned = str.unicodeScalars.map { ($0.value < 0x20 || $0.value == 0x7f) ? " " : String($0) }
                                .joined().trimmingCharacters(in: .whitespacesAndNewlines)
                            if !cleaned.isEmpty { return String(cleaned.prefix(maxLen)) }
                        }
                    }
                }
            }
            return nil
        }

        let riskScore = findNumber(
            ["fraud_score", "fraudscore", "risk_score", "riskscore", "threat_score", "threatscore", "score"],
            suffixNames: ["fraud_score", "fraudscore", "risk_score", "riskscore", "threat_score", "threatscore"],
            excludingKeySubstrings: ["trust"]
        )
        let riskLevel = findText(["risk_level", "risklevel", "level", "verdict", "ai_verdict"], maxLen: 40)
        let isProxy = findBool(["is_proxy", "proxy", "is_residential_proxy", "residential_proxy", "residential_proxy_access"])
        let isVPN = findBool(["is_vpn", "vpn", "is_anonymous_vpn", "anonymous_vpn", "privacy"])
        let isTor = findBool(["is_tor", "tor", "is_tor_exit", "tor_exit"])
        let isCrawler = findBool(["is_crawler", "crawler", "is_bot", "bot"])
        let isAbuser = findBool(["is_abuser", "abuser", "recent_abuse"])
        let isDatacenter = findBool(["is_datacenter", "datacenter", "is_hosting", "hosting", "is_cloud", "cloud", "is_server", "server"])
        let isResidential = findBool(["is_residential", "residential"]) ?? isDatacenter.map { !$0 }
        let blacklistNum = findNumber(["blacklist", "blacklists", "blacklist_count", "dnsbl", "abuse_score", "abuse_confidence_score"])
        let blacklistCount = blacklistNum.map { max(0, Int($0.rounded(.towardZero))) }
        let countryCode = findText(["country_code", "countrycode", "country_iso"], maxLen: 8)?.uppercased()
        let country = findText(["country_name", "country"], maxLen: 64)
        let city = findText(["city"], maxLen: 64)
        let org = findText(["organization", "as_organization", "org", "isp"], maxLen: 128)
        let asn = findNumber(["asn"]).map { Int($0) }
        let timezone = findText(["timezone", "time_zone"], maxLen: 64)

        return IPIntelligenceData(
            providerName: providerName,
            providerKind: .customHTTPS,
            ip: ip,
            country: country,
            countryCode: countryCode,
            city: city,
            asn: asn,
            organization: org,
            isp: org,
            timezone: timezone,
            riskScore: riskScore,
            riskLevel: riskLevel,
            isResidential: isResidential,
            isDatacenter: isDatacenter,
            isVPN: isVPN,
            isProxy: isProxy,
            isTor: isTor,
            isCrawler: isCrawler,
            isAbuser: isAbuser,
            blacklistCount: blacklistCount
        )
    }

    private static func parseNumber(_ value: Any) -> Double? {
        if let number = value as? NSNumber {
            // Distinguish NSNumber booleans from numeric values on Foundation.
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            let d = number.doubleValue
            return d.isFinite ? d : nil
        }
        if let text = value as? String,
           let d = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)),
           d.isFinite {
            return d
        }
        return nil
    }

    private static func parseBool(_ value: Any) -> Bool? {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue
        }
        if let boolVal = value as? Bool { return boolVal }
        if let text = value as? String {
            switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: return nil
            }
        }
        return nil
    }

    private var cacheFileURL: URL? {
        cacheDirectory?.appendingPathComponent("ip-reputation-cache.json")
    }

    private func loadCacheMap() throws -> [String: CacheEntry] {
        guard let url = cacheFileURL else { return [:] }
        do {
            let data = try PrivateFile.read(url, limit: 262_144)
            return try JSONDecoder().decode([String: CacheEntry].self, from: data)
        } catch let error as POSIXError where error.code == .ENOENT {
            return [:]
        }
    }

    private func readCacheEntry(for key: String) -> CacheEntry? {
        do {
            return try loadCacheMap()[key]
        } catch {
            fputs("[Mori] ip-reputation-cache read error: \(error.localizedDescription)\n", stderr)
            return nil
        }
    }

    private func writeCacheEntry(_ entry: CacheEntry, for key: String) {
        guard let dir = cacheDirectory, let url = cacheFileURL else { return }
        var map: [String: CacheEntry]
        do {
            map = try loadCacheMap()
        } catch {
            fputs("[Mori] ip-reputation-cache load before write error: \(error.localizedDescription)\n", stderr)
            map = [:]
        }
        map[key] = entry
        if map.count > 64 {
            let sorted = map.sorted { $0.value.cachedAt > $1.value.cachedAt }.prefix(64)
            map = Dictionary(uniqueKeysWithValues: sorted.map { ($0.key, $0.value) })
        }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let encoded = try JSONEncoder().encode(map)
            guard encoded.count <= 262_144 else {
                fputs("[Mori] ip-reputation-cache skipped write: payload exceeds 256 KiB limit\n", stderr)
                return
            }
            try PrivateFile.write(encoded, to: url, mode: 0o600)
        } catch {
            fputs("[Mori] ip-reputation-cache write error: \(error.localizedDescription)\n", stderr)
        }
    }
}

// MARK: - 3. IP2ProxyBinaryReader (Pure Swift PX1-PX12 Read-Only Parser, <= 128 Reads)

public struct IP2ProxyBinaryReader: IPIntelligenceProvider {
    public let name = "本地 IP2PROXY.BIN"
    public let kind: IPIntelligenceProviderKind = .localIP2Proxy
    public let databasePath: String
    public let maxReads: Int

    public init(databasePath: String, maxReads: Int = 128) {
        self.databasePath = databasePath
        self.maxReads = max(16, min(256, maxReads))
    }

    private static let expectedColumns: [UInt8] = [0, 2, 3, 5, 6, 7, 8, 10, 11, 12, 12, 13, 14]
    private static let countryPos:   [Int] = [0, 2, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3]
    private static let regionPos:    [Int] = [0, 0, 0, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4]
    private static let cityPos:      [Int] = [0, 0, 0, 5, 5, 5, 5, 5, 5, 5, 5, 5, 5]
    private static let ispPos:       [Int] = [0, 0, 0, 0, 6, 6, 6, 6, 6, 6, 6, 6, 6]
    private static let proxyTypePos: [Int] = [0, 0, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2]
    private static let usageTypePos: [Int] = [0, 0, 0, 0, 0, 0, 8, 8, 8, 8, 8, 8, 8]
    private static let asnPos:       [Int] = [0, 0, 0, 0, 0, 0, 0, 9, 9, 9, 9, 9, 9]
    private static let asPos:        [Int] = [0, 0, 0, 0, 0, 0, 0, 10, 10, 10, 10, 10, 10]
    private static let threatPos:    [Int] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 12, 12, 12, 12]
    private static let fraudScorePos:[Int] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 14]

    public func lookup(ip: String, transport: NetworkTransport) async -> ProbeOutcome<IPIntelligenceData> {
        await Command.runCancellable { isCancelled in
            self.lookupSync(ip: ip, isCancelled: isCancelled)
        }
    }

    public func lookupSync(ip: String) -> ProbeOutcome<IPIntelligenceData> {
        lookupSync(ip: ip, isCancelled: { Task.isCancelled })
    }

    func lookupSync(ip: String, isCancelled: @Sendable () -> Bool) -> ProbeOutcome<IPIntelligenceData> {
        guard !isCancelled() else { return .failure("本地 IP2PROXY.BIN 查询已取消") }
        guard let normalized = IPAddress.normalized(ip), IPAddress.isPublic(normalized) else {
            return .failure("仅支持查询公网 IP")
        }
        let expanded = (databasePath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return .failure("本地 IP2PROXY.BIN 路径无效") }

        let fd = open(expanded, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return .failure("无法打开本地 IP2PROXY.BIN 文件") }
        defer { close(fd) }

        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size >= 64 else {
            return .failure("本地 IP2PROXY.BIN 文件格式无效或过小")
        }
        let fileSize = UInt64(info.st_size)
        var readsRemaining = maxReads

        func boundedRead(offset: UInt64, length: Int) -> [UInt8]? {
            guard !isCancelled(), readsRemaining > 0, length > 0, length <= 4096,
                  offset <= fileSize, UInt64(length) <= fileSize - offset else {
                return nil
            }
            readsRemaining -= 1
            var buf = [UInt8](repeating: 0, count: length)
            let got = pread(fd, &buf, length, off_t(offset))
            guard got == length else { return nil }
            return buf
        }

        func readUInt32LE(_ bytes: [UInt8], at index: Int) -> UInt32 {
            UInt32(bytes[index])
                | (UInt32(bytes[index + 1]) << 8)
                | (UInt32(bytes[index + 2]) << 16)
                | (UInt32(bytes[index + 3]) << 24)
        }

        func readString(at pointerOffset: UInt64) -> String? {
            guard let lenByte = boundedRead(offset: pointerOffset, length: 1) else { return nil }
            let len = Int(lenByte[0])
            if len == 0 { return "" }
            guard let content = boundedRead(offset: pointerOffset + 1, length: len) else { return nil }
            return String(decoding: content, as: UTF8.self)
        }

        guard let header = boundedRead(offset: 0, length: 64) else {
            return .failure("无法读取 IP2PROXY.BIN 文件头")
        }
        let dbType = Int(header[0])
        let dbColumn = header[1]
        let productCode = header[29]
        guard productCode == 2,
              dbType >= 1 && dbType < Self.expectedColumns.count,
              dbColumn == Self.expectedColumns[dbType] else {
            return .failure("不支持的 IP2PROXY.BIN 格式或产品标识（仅支持 PX1–PX12）")
        }

        let ipv4Count = UInt64(readUInt32LE(header, at: 5))
        let ipv4Base = UInt64(readUInt32LE(header, at: 9))
        let ipv6Count = UInt64(readUInt32LE(header, at: 13))
        let ipv6Base = UInt64(readUInt32LE(header, at: 17))
        let ipv4IndexBase = UInt64(readUInt32LE(header, at: 21))
        let ipv6IndexBase = UInt64(readUInt32LE(header, at: 25))

        let colCount = UInt64(dbColumn)
        let isIPv4 = !normalized.contains(":")

        var rowBytes: [UInt8]?
        if isIPv4 {
            guard let targetIP = OfflineCNIPv4.parseIPv4(normalized),
                  ipv4Count > 0, ipv4Base >= 1 else {
                return .failure("数据库不含 IPv4 记录")
            }
            let baseOffset = ipv4Base - 1
            let rowSize = colCount * 4
            var low: UInt64 = 0
            var high: UInt64 = ipv4Count - 1
            if ipv4IndexBase >= 1 {
                let prefix = UInt64(targetIP >> 16)
                let idxOffset = (ipv4IndexBase - 1) + prefix * 8
                guard let idxBytes = boundedRead(offset: idxOffset, length: 8) else {
                    return .failure("IP2PROXY.BIN 索引越界或损坏")
                }
                let idxLow = UInt64(readUInt32LE(idxBytes, at: 0))
                let idxHigh = UInt64(readUInt32LE(idxBytes, at: 4))
                guard idxLow <= idxHigh, idxHigh <= ipv4Count else {
                    return .failure("IP2PROXY.BIN 索引范围异常")
                }
                if idxLow == idxHigh && idxLow >= ipv4Count {
                    return .failure("IP 未命中本地数据库")
                }
                low = idxLow
                high = min(idxHigh, ipv4Count - 1)
            }

            var hops = 0
            while low <= high {
                hops += 1
                guard hops <= 64, readsRemaining > 0 else {
                    return .failure("IP2PROXY.BIN 索引超过 128 跳读取上限，已中止")
                }
                let mid = low + (high - low) / 2
                let offset = baseOffset + mid * rowSize
                guard let pair = boundedRead(offset: offset, length: Int(rowSize + 4)) else {
                    return .failure("IP2PROXY.BIN 记录偏移越界或超过读取预算")
                }
                let ipFrom = readUInt32LE(pair, at: 0)
                let ipTo = readUInt32LE(pair, at: Int(rowSize))
                if targetIP < ipFrom {
                    if mid == 0 { break }
                    high = mid - 1
                } else if targetIP >= ipTo {
                    low = mid + 1
                } else {
                    rowBytes = Array(pair.prefix(Int(rowSize)))
                    break
                }
            }
        } else {
            // IPv6 lookup (16-byte address prefix + (colCount - 1) * 4)
            var v6 = in6_addr()
            guard inet_pton(AF_INET6, normalized, &v6) == 1,
                  ipv6Count > 0, ipv6Base >= 1 else {
                return .failure("数据库不含 IPv6 记录")
            }
            let targetBytes = withUnsafeBytes(of: &v6) { Array($0) }
            let baseOffset = ipv6Base - 1
            let rowSize = 16 + (colCount - 1) * 4
            var low: UInt64 = 0
            var high: UInt64 = ipv6Count - 1
            if ipv6IndexBase >= 1 {
                let prefix = UInt64((UInt16(targetBytes[0]) << 8) | UInt16(targetBytes[1]))
                let idxOffset = (ipv6IndexBase - 1) + prefix * 8
                guard let idxBytes = boundedRead(offset: idxOffset, length: 8) else {
                    return .failure("IP2PROXY.BIN IPv6 索引越界或损坏")
                }
                let idxLow = UInt64(readUInt32LE(idxBytes, at: 0))
                let idxHigh = UInt64(readUInt32LE(idxBytes, at: 4))
                guard idxLow <= idxHigh, idxHigh <= ipv6Count else {
                    return .failure("IP2PROXY.BIN IPv6 索引范围异常")
                }
                low = idxLow
                high = min(idxHigh, ipv6Count - 1)
            }
            var hops = 0
            while low <= high {
                hops += 1
                guard hops <= 64, readsRemaining > 0 else {
                    return .failure("IP2PROXY.BIN IPv6 索引超过读取上限，已中止")
                }
                let mid = low + (high - low) / 2
                let offset = baseOffset + mid * rowSize
                guard let pair = boundedRead(offset: offset, length: Int(rowSize + 16)) else {
                    return .failure("IP2PROXY.BIN IPv6 记录越界或超过读取预算")
                }
                // IP2Proxy BIN stores IPv6 addresses as 16-byte little-endian unsigned 128-bit integers;
                // reverse to big-endian before comparing against network-order `inet_pton` bytes.
                let ipFrom = Array(pair[0..<16].reversed())
                let ipTo = Array(pair[Int(rowSize)..<Int(rowSize + 16)].reversed())
                if compareIPv6(targetBytes, ipFrom) < 0 {
                    if mid == 0 { break }
                    high = mid - 1
                } else if compareIPv6(targetBytes, ipTo) >= 0 {
                    low = mid + 1
                } else {
                    rowBytes = Array(pair.prefix(Int(rowSize)))
                    break
                }
            }
        }

        guard let row = rowBytes else {
            return .failure("IP 未在本地 IP2PROXY.BIN 中命中")
        }

        func fieldString(column: Int) -> String? {
            guard column >= 2 else { return nil }
            let slotOffset = isIPv4 ? (column - 1) * 4 : (16 + (column - 2) * 4)
            guard slotOffset + 4 <= row.count else { return nil }
            let ptr = UInt64(readUInt32LE(row, at: slotOffset))
            return readString(at: ptr)
        }

        func cleanValue(_ raw: String?) -> String? {
            guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty, s != "-" else { return nil }
            return s
        }

        let rawProxyType = fieldString(column: Self.proxyTypePos[dbType])
        let proxyType = cleanValue(rawProxyType)?.uppercased()
        let rawCountryCode = fieldString(column: Self.countryPos[dbType])
        let countryCode = cleanValue(rawCountryCode)?.uppercased()
        let region = cleanValue(fieldString(column: Self.regionPos[dbType]))
        let city = cleanValue(fieldString(column: Self.cityPos[dbType]))
        let isp = cleanValue(fieldString(column: Self.ispPos[dbType]))
        let rawUsage = cleanValue(fieldString(column: Self.usageTypePos[dbType]))?.uppercased()
        let usageType: String? = {
            guard let u = rawUsage else { return nil }
            if u == "ISP/MOB" || u == "SES/AIC" { return u }
            return (u.count == 3 && u.utf8.allSatisfy { (65...90).contains($0) }) ? u : nil
        }()
        let asn = cleanValue(fieldString(column: Self.asnPos[dbType])).flatMap(Int.init)
        let org = cleanValue(fieldString(column: Self.asPos[dbType]))
        let rawThreat = fieldString(column: Self.threatPos[dbType])
        let threat = cleanValue(rawThreat)?.uppercased()
        let fraudScore = cleanValue(fieldString(column: Self.fraudScorePos[dbType])).flatMap(Double.init)

        let hasProxyColumn = Self.proxyTypePos[dbType] > 0 || dbType == 1
        let isProxy: Bool?
        let isVPN: Bool?
        let isTor: Bool?
        if dbType == 1 {
            // PX1 only stores country: "-" means not in proxy DB, non-dash means proxy hit,
            // nil rawCountryCode means read/pointer failure (fail-closed -> unknown).
            if rawCountryCode == nil {
                isProxy = nil
                isVPN = nil
                isTor = nil
            } else if countryCode != nil {
                isProxy = true
                // PX1 does not classify proxy sub-types (VPN/TOR/PUB).
                isVPN = nil
                isTor = nil
            } else {
                isProxy = false
                isVPN = false
                isTor = false
            }
        } else if hasProxyColumn, rawProxyType != nil {
            isProxy = (proxyType != nil)
            isVPN = (proxyType == "VPN")
            isTor = (proxyType == "TOR")
        } else {
            isProxy = nil; isVPN = nil; isTor = nil
        }

        let isDatacenter: Bool? = {
            if proxyType == "DCH" || usageType == "DCH" || usageType == "CDN" { return true }
            if let usageType, ["ISP", "MOB", "ISP/MOB", "COM", "ORG", "EDU", "GOV"].contains(usageType) { return false }
            return nil
        }()
        let isResidential: Bool? = {
            if isDatacenter == true { return false }
            if let usageType, ["ISP", "MOB", "ISP/MOB"].contains(usageType) { return true }
            if proxyType == "RES" { return true }
            return isDatacenter.map { !$0 }
        }()
        let isAbuser: Bool? = {
            guard Self.threatPos[dbType] > 0, rawThreat != nil else { return nil }
            guard let t = threat else { return false }
            return t.contains("SPAM") || t.contains("SCANNER") || t.contains("FORUM") || t.contains("BOTNET") || t.contains("ABUSE")
        }()
        let isCrawler: Bool? = {
            guard Self.threatPos[dbType] > 0, rawThreat != nil else { return nil }
            guard let t = threat else { return false }
            return t.contains("BOT") || t.contains("CRAWL") || t.contains("SCRAP")
        }()

        return .success(IPIntelligenceData(
            providerName: "\(name) (PX\(dbType))",
            providerKind: .localIP2Proxy,
            ip: normalized,
            countryCode: countryCode,
            region: region,
            city: city,
            asn: asn,
            organization: org ?? isp,
            isp: isp,
            riskScore: fraudScore,
            isResidential: isResidential,
            isDatacenter: isDatacenter,
            isVPN: isVPN,
            isProxy: isProxy,
            isTor: isTor,
            isCrawler: isCrawler,
            isAbuser: isAbuser,
            usageType: usageType,
            proxyType: proxyType
        ))
    }

    private func compareIPv6(_ lhs: [UInt8], _ rhs: [UInt8]) -> Int {
        for i in 0..<16 {
            if lhs[i] < rhs[i] { return -1 }
            if lhs[i] > rhs[i] { return 1 }
        }
        return 0
    }
}

// MARK: - 4. ASN + PeeringDB Fallback (4 sources, 6s per source)

public struct ASNFallbackInspector: Sendable {
    private let fetch: IPIntelligenceHTTPFetcher

    public init() {
        self.fetch = defaultIntelligenceFetch
    }

    init(fetch: @escaping IPIntelligenceHTTPFetcher) {
        self.fetch = fetch
    }

    public func enrich(_ base: IPIntelligenceData, ip: String, transport: NetworkTransport) async -> IPIntelligenceData {
        if base.isResidential != nil || base.isDatacenter != nil {
            return base
        }
        guard let normalized = IPAddress.normalized(ip), IPAddress.isPublic(normalized),
              let escaped = normalized.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return base
        }

        var asn = base.asn
        var org = base.organization
        var country = base.country
        var countryCode = base.countryCode
        var city = base.city
        var timezone = base.timezone
        var asnSource = base.asnSource

        if asn == nil || org == nil {
            let sources: [(name: String, url: String)] = [
                ("ipinfo.io", "https://ipinfo.io/\(escaped)/json"),
                ("ipapi.co", "https://ipapi.co/\(escaped)/json/"),
                ("api.ip.sb", "https://api.ip.sb/geoip/\(escaped)"),
                ("ipwho.is", "https://ipwho.is/\(escaped)"),
            ]
            for source in sources {
                if Task.isCancelled { break }
                guard let url = URL(string: source.url) else { continue }
                do {
                    let response = try await fetch(url, transport, 6, [:])
                    guard response.status == 200,
                          let obj = try JSONSerialization.jsonObject(with: response.data) as? [String: Any] else { continue }
                    if let parsed = Self.parseASNJSON(obj, source: source.name) {
                        asn = asn ?? parsed.asn
                        org = org ?? parsed.org
                        country = country ?? parsed.country
                        countryCode = countryCode ?? parsed.countryCode
                        city = city ?? parsed.city
                        timezone = timezone ?? parsed.timezone
                        asnSource = source.name
                        if asn != nil { break }
                    }
                } catch {
                    if Task.isCancelled { break }
                }
            }
        }

        var isResidential = base.isResidential
        var isDatacenter = base.isDatacenter
        if let asn, isResidential == nil && isDatacenter == nil, !Task.isCancelled,
           let pdbURL = URL(string: "https://www.peeringdb.com/api/net?asn=\(asn)&fields=asn,info_type") {
            if let response = try? await fetch(pdbURL, transport, 6, [:]),
               response.status == 200,
               let obj = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any],
               let rows = obj["data"] as? [[String: Any]],
               let infoType = rows.first?["info_type"] as? String {
                if infoType == "Cable/DSL/ISP" {
                    isResidential = true
                    isDatacenter = false
                    asnSource = (asnSource.map { "\($0) + PeeringDB" }) ?? "PeeringDB"
                } else if infoType == "Content" {
                    isResidential = false
                    isDatacenter = true
                    asnSource = (asnSource.map { "\($0) + PeeringDB" }) ?? "PeeringDB"
                }
            }
        }

        return IPIntelligenceData(
            providerName: base.providerName,
            providerKind: base.providerKind,
            ip: base.ip ?? normalized,
            country: country,
            countryCode: countryCode,
            region: base.region,
            city: city,
            cidr: base.cidr,
            asn: asn,
            organization: org,
            isp: base.isp ?? org,
            timezone: timezone,
            trustScore: base.trustScore,
            riskScore: base.riskScore,
            riskLevel: base.riskLevel,
            isResidential: isResidential,
            isDatacenter: isDatacenter,
            isVPN: base.isVPN,
            isProxy: base.isProxy,
            isTor: base.isTor,
            isCrawler: base.isCrawler,
            isAbuser: base.isAbuser,
            blacklistCount: base.blacklistCount,
            usageType: base.usageType,
            proxyType: base.proxyType,
            asnSource: asnSource
        )
    }

    private struct ParsedASN {
        let asn: Int?
        let org: String?
        let country: String?
        let countryCode: String?
        let city: String?
        let timezone: String?
    }

    private static func parseASNJSON(_ obj: [String: Any], source: String) -> ParsedASN? {
        var asn: Int?
        var org: String?
        if let rawASN = obj["asn"] as? Int {
            asn = rawASN
        } else if let rawASN = obj["asn"] as? String {
            asn = Int(rawASN.replacingOccurrences(of: "AS", with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces))
        } else if let conn = obj["connection"] as? [String: Any] {
            if let num = conn["asn"] as? Int { asn = num }
            if let o = conn["org"] as? String, !o.isEmpty { org = o }
            else if let isp = conn["isp"] as? String, !isp.isEmpty { org = isp }
        }
        if let rawOrg = obj["org"] as? String, !rawOrg.isEmpty {
            // ipinfo.io formats org as "AS15169 Google LLC"
            if asn == nil, rawOrg.uppercased().hasPrefix("AS"),
               let space = rawOrg.firstIndex(of: " ") {
                asn = Int(rawOrg[rawOrg.index(rawOrg.startIndex, offsetBy: 2)..<space])
                org = String(rawOrg[rawOrg.index(after: space)...]).trimmingCharacters(in: .whitespaces)
            } else {
                org = org ?? rawOrg
            }
        } else if let o = obj["organization"] as? String, !o.isEmpty {
            org = org ?? o
        } else if let o = obj["isp"] as? String, !o.isEmpty {
            org = org ?? o
        }
        let cc = ((obj["country_code"] as? String) ?? (obj["country"] as? String))
            .flatMap { $0.count == 2 ? $0.uppercased() : nil }
        let countryName = (obj["country_name"] as? String) ?? (obj["country"] as? String)
        let city = obj["city"] as? String
        let tz: String? = {
            if let s = obj["timezone"] as? String, !s.isEmpty { return s }
            if let tzObj = obj["timezone"] as? [String: Any], let id = tzObj["id"] as? String, !id.isEmpty { return id }
            return nil
        }()
        guard asn != nil || org != nil || cc != nil else { return nil }
        return ParsedASN(asn: asn, org: org, country: countryName, countryCode: cc, city: city, timezone: tz)
    }
}
