import Foundation

public enum CoffeeResult<Value> {
    case notChecked
    case success(Value)
    case failure(String)

    public var value: Value? {
        if case .success(let value) = self { return value }
        return nil
    }

    public var error: String? {
        if case .failure(let reason) = self { return reason }
        return nil
    }
}

public struct CoffeeGeo: Decodable {
    public let country: String?
    public let region: String?
    public let city: String?
    public let isp: String?
    public let countryCode: String?

    enum CodingKeys: String, CodingKey {
        case country, region, city, isp
        case countryCode = "country_code"
    }

    public var summary: String {
        [country, region, city, isp].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

public struct CoffeeRisk: Decodable {
    public let ip: String?
    public let cidr: String?
    public let trustScore: Double?
    public let country: String?
    public let countryCode: String?
    public let region: String?
    public let city: String?
    public let asn: Int?
    public let organization: String?
    public let isResidential: Bool?
    public let isDatacenter: Bool?
    public let isVPN: Bool?
    public let isProxy: Bool?
    public let isTor: Bool?
    public let isCrawler: Bool?
    public let isAbuser: Bool?
    public let companyType: String?
    public let timezone: String?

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

public struct CoffeeResolver {
    public let ip: String
    public let geo: CoffeeGeo?
}

public struct CoffeeAvailability {
    public let host: String
    public let milliseconds: Int
    public let reachable: Bool
}

public struct CoffeeService: Decodable {
    public let indicator: String
    enum CodingKeys: String, CodingKey { case indicator = "overall_indicator" }
}

public struct CoffeeBrowserSnapshot: Decodable {
    public let candidates: [String]
    public let timeZone: String
    public let offsetMinutes: Int
    public let languages: [String]
    public let platform: String
    public let userAgent: String
    public let cookiesEnabled: Bool
    public let networkType: String
    public let doNotTrack: String
    public let touchPoints: Int
    public let webglRenderer: String
    public let canvasHash: String
    public let webglHash: String
    public let webRTCError: String?
}

public struct CoffeeReport {
    public let transport: NetworkTransport
    public let completedAt: Date
    public let cloudflare: CoffeeResult<ExitObservation>
    public let claude: CoffeeResult<ExitObservation>
    public let domestic: CoffeeResult<String>
    public let geolocation: [String: CoffeeGeo]
    public let risk: CoffeeResult<CoffeeRisk>
    public let dns: CoffeeResult<[CoffeeResolver]>
    public let availability: [CoffeeAvailability]
    public let service: CoffeeResult<CoffeeService>
}

struct CoffeeHTTPResponse {
    let data: Data
    let status: Int
    var effectiveURL: URL? = nil
}

/// Public website endpoints only. No Claude credentials, analytics, or /api/session uploads.
public struct CoffeeInspector {
    public static let sourceURL = URL(string: "https://ip.net.coffee/claude/")!
    private let request: @Sendable (URL, TimeInterval) async throws -> CoffeeHTTPResponse
    private let pause: @Sendable (UInt64) async throws -> Void

    init(request: @escaping @Sendable (URL, TimeInterval) async throws -> CoffeeHTTPResponse,
         pause: @escaping @Sendable (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }) {
        self.request = request
        self.pause = pause
    }

    public static func inspect(transport: NetworkTransport,
                               progress: @escaping @Sendable (String) async -> Void = { _ in }) async -> CoffeeReport {
        let inspector = CoffeeInspector { url, timeout in
            let response = try await ProbeHTTP.request(url, transport: transport, timeout: timeout,
                                                       maximumBytes: 1_048_576, noCache: url.path == "/cdn-cgi/trace")
            return CoffeeHTTPResponse(data: response.data, status: response.status, effectiveURL: response.url)
        }
        return await inspector.inspect(transport: transport, progress: progress)
    }

    func inspect(transport: NetworkTransport,
                 progress: @escaping @Sendable (String) async -> Void = { _ in }) async -> CoffeeReport {
        await progress("正在获取 Cloudflare、Claude 和国内出口…")
        async let cloudflare = trace("https://1.1.1.1/cdn-cgi/trace", timeout: 5)
        async let claude = trace("https://claude.ai/cdn-cgi/trace", timeout: 8)
        async let domestic = domesticIP()
        let (cf, cl, cn) = await (cloudflare, claude, domestic)
        await progress("正在查询 Net.Coffee IP 情报、DNS 和服务状态…")
        async let risk: CoffeeResult<CoffeeRisk> = cl.value.map { $0.ip }.mapResult { ip in
            await self.json("/api/iprisk/\(ip)", timeout: 10)
        }
        async let geo = geolocate([cf.value?.ip, cl.value?.ip, cn.value].compactMap { $0 })
        async let dns = dnsResolvers()
        async let availableClaude = availability("claude.ai", url: "https://claude.ai/cdn-cgi/trace")
        async let availableAnthropic = availability("anthropic.com", url: "https://www.anthropic.com/cdn-cgi/trace")
        async let service: CoffeeResult<CoffeeService> = json("/claude/status.json", timeout: 3)
        let results = await (geo, risk, dns, availableClaude, availableAnthropic, service)
        return CoffeeReport(transport: transport, completedAt: Date(),
                            cloudflare: cf, claude: cl, domestic: cn, geolocation: results.0,
                            risk: results.1, dns: results.2, availability: [results.3, results.4],
                            service: results.5)
    }

    private func trace(_ address: String, timeout: TimeInterval) async -> CoffeeResult<ExitObservation> {
        do {
            let response = try await request(URL(string: address)!, timeout)
            guard response.status == 200,
                  let text = String(data: response.data, encoding: .utf8),
                  let observation = ExitObservation.parse(text) else { throw CoffeeError.invalidResponse }
            return .success(observation)
        } catch { return .failure(message(error)) }
    }

    private func domesticIP() async -> CoffeeResult<String> {
        for address in ["https://2026.ip138.com/", "https://my.ip.cn/"] {
            do {
                try Task.checkCancellation()
                let response = try await request(URL(string: address)!, 5)
                guard response.status == 200, response.effectiveURL.map({ $0.scheme == "https" && $0.host == URL(string: address)?.host }) ?? true else { continue }
                // Accept an address displayed as a value. An IP in an error message, link or asset URL is not an exit.
                let text = String(decoding: response.data, as: UTF8.self)
                let pattern = #"(?i)(?:^|>|您的IP(?:地址)?[是为：:\s]*|当前IP[：:\s]*)\s*\[?((?:\d{1,3}\.){3}\d{1,3})\]?\s*(?:<|$)"#
                if let match = text.range(of: pattern, options: .regularExpression),
                   let digits = text[match].range(of: #"(?:\d{1,3}\.){3}\d{1,3}"#, options: .regularExpression),
                   let ip = IPAddress.normalized(String(text[digits])), IPAddress.isPublic(ip) { return .success(ip) }
            } catch { if Task.isCancelled { break } }
        }
        return .failure("未取得国内出口 IP")
    }

    private func json<Value: Decodable>(_ path: String, timeout: TimeInterval) async -> CoffeeResult<Value> {
        do {
            try Task.checkCancellation()
            let response = try await request(URL(string: "https://ip.net.coffee" + path)!, timeout)
            guard response.status == 200 else { throw CoffeeError.http(response.status) }
            return .success(try JSONDecoder().decode(Value.self, from: response.data))
        } catch { return .failure(message(error)) }
    }

    func geolocate(_ addresses: [String]) async -> [String: CoffeeGeo] {
        var ordered: [String] = []
        var unique: Set<String> = []
        for address in addresses {
            guard !Task.isCancelled else { break }
            guard let ip = IPAddress.normalized(address) else { continue }
            if unique.insert(ip).inserted { ordered.append(ip) }
            if ordered.count == Self.resolverLimit { break }
        }
        let ips = ordered.sorted()
        if ips.count > 1 {
            let result: CoffeeResult<[String: CoffeeGeo]> = await json("/api/geoip-batch?ips=" + ips.joined(separator: ","), timeout: 5)
            if let values = result.value { return values.filter { unique.contains($0.key) } }
        }
        return await withTaskGroup(of: (String, CoffeeGeo?).self) { group in
            var remaining = ips.makeIterator()
            func enqueue() {
                guard !Task.isCancelled, let ip = remaining.next() else { return }
                _ = group.addTaskUnlessCancelled {
                    let result: CoffeeResult<CoffeeGeo> = await self.json("/api/geoip/\(ip)", timeout: 5)
                    return (ip, result.value)
                }
            }
            for _ in 0..<3 { enqueue() }
            var values: [String: CoffeeGeo] = [:]
            for await (ip, geo) in group {
                values[ip] = geo
                enqueue()
            }
            return values
        }
    }

    static let resolverLimit = 16

    private struct DNSResult: Decodable {
        let ips: [String]
        enum CodingKeys: String, CodingKey { case dns_servers }
        init(from decoder: Decoder) throws {
            let keys = try decoder.container(keyedBy: CodingKeys.self)
            var array = try keys.nestedUnkeyedContainer(forKey: .dns_servers)
            var seen: Set<String> = []
            var addresses: [String] = []
            var inspected = 0
            while !array.isAtEnd {
                inspected += 1
                guard inspected <= 256 else { throw CoffeeError.invalidResponse }
                guard let ip = IPAddress.normalized(try array.decode(String.self)) else { throw CoffeeError.invalidResponse }
                if seen.insert(ip).inserted { addresses.append(ip) }
                guard addresses.count <= CoffeeInspector.resolverLimit else { throw CoffeeError.invalidResponse }
            }
            ips = addresses
        }
    }

    func dnsResolvers() async -> CoffeeResult<[CoffeeResolver]> {
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        for index in 1...2 {
            if Task.isCancelled { return .failure("检测已取消") }
            _ = try? await request(URL(string: "https://\(token)-\(index).d.ip.net.coffee/pixel.gif?_=\(Int(Date().timeIntervalSince1970 * 1000))")!, 2)
        }
        do { try await pause(1_500_000_000) } catch { return .failure("检测已取消") }
        var successfulResponse = false
        var addresses: [String] = []
        var failure = "DNS 结果接口未返回有效数据"
        for attempt in 0..<2 {
            let result: CoffeeResult<DNSResult> = await json("/api/dns/result/\(token)", timeout: 3)
            if let response = result.value {
                successfulResponse = true
                addresses = response.ips
                if !addresses.isEmpty { break }
            } else if let error = result.error { successfulResponse = false; failure = error }
            if attempt == 0 {
                do { try await pause(1_500_000_000) } catch { return .failure("检测已取消") }
            }
        }
        guard successfulResponse else { return .failure(failure) }
        let geo = await geolocate(addresses)
        return .success(addresses.map { CoffeeResolver(ip: $0, geo: geo[$0]) })
    }

    private func availability(_ host: String, url: String) async -> CoffeeAvailability {
        let start = DispatchTime.now().uptimeNanoseconds
        do {
            // The website's no-cors fetch considers a completed HTTP exchange reachable,
            // irrespective of its status. This is connectivity, not account authentication.
            _ = try await request(URL(string: url)!, 6)
            return CoffeeAvailability(host: host, milliseconds: Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000), reachable: true)
        } catch { return CoffeeAvailability(host: host, milliseconds: -1, reachable: false) }
    }

    private func message(_ error: Error) -> String {
        if Task.isCancelled || error is CancellationError { return "检测已取消" }
        if let error = error as? CoffeeError {
            switch error {
            case .http(let status): return "接口返回 HTTP \(status)"
            case .invalidResponse: return "接口未返回有效数据"
            }
        }
        if error is DecodingError { return "接口数据格式无法识别" }
        return "请求失败或超时，请稍后重试"
    }
}

private enum CoffeeError: Error {
    case invalidResponse, http(Int)
}

private extension Optional where Wrapped == String {
    func mapResult<Value>(_ transform: (String) async -> CoffeeResult<Value>) async -> CoffeeResult<Value> {
        guard let value = self else { return .failure("未取得 Claude 出口 IP，未查询风险接口") }
        return await transform(value)
    }
}
