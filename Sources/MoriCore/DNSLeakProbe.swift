import Foundation

/// Authoritative remote DNS leak probe using random subdomains on `d.ip.net.coffee`
/// and `/api/dns/result/<token>` with bounded concurrency (<= 3) and resolver limit (<= 16).
public struct DNSLeakProbe: Sendable {
    public typealias HTTPFetcher = @Sendable (URL, TimeInterval) async throws -> (data: Data, status: Int)
    public typealias Sleeper = @Sendable (UInt64) async throws -> Void

    public static let resolverLimit = 16
    private let fetch: HTTPFetcher
    private let pause: Sleeper

    public init(transport: NetworkTransport) {
        self.fetch = { url, timeout in
            let response = try await ProbeHTTP.request(
                url, transport: transport, timeout: timeout, maximumBytes: 524_288, noCache: true
            )
            return (response.data, response.status)
        }
        self.pause = { try await Task.sleep(nanoseconds: $0) }
    }

    init(fetch: @escaping HTTPFetcher,
         pause: @escaping Sleeper = { try await Task.sleep(nanoseconds: $0) }) {
        self.fetch = fetch
        self.pause = pause
    }

    private struct DNSResultPayload: Decodable, Equatable, Sendable {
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
                guard inspected <= 256 else { throw DNSLeakError.invalidResponse }
                guard let ip = IPAddress.normalized(try array.decode(String.self)) else {
                    throw DNSLeakError.invalidResponse
                }
                if seen.insert(ip).inserted { addresses.append(ip) }
                guard addresses.count <= DNSLeakProbe.resolverLimit else {
                    throw DNSLeakError.invalidResponse
                }
            }
            ips = addresses
        }
    }

    private struct GeoPayload: Decodable, Equatable, Sendable {
        let country: String?
        let region: String?
        let city: String?
        let isp: String?
        let countryCode: String?
        enum CodingKeys: String, CodingKey {
            case country, region, city, isp
            case countryCode = "country_code"
        }
    }

    public func inspect() async -> ProbeOutcome<DNSLeakObservation> {
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        for index in 1...2 {
            if Task.isCancelled { return .failure("检测已取消") }
            if let url = URL(string: "https://\(token)-\(index).d.ip.net.coffee/pixel.gif?_=\(Int(Date().timeIntervalSince1970 * 1000))") {
                _ = try? await fetch(url, 2)
            }
        }
        do { try await pause(1_500_000_000) } catch { return .failure("检测已取消") }
        var succeeded = false
        var addresses: [String] = []
        var failure = "DNS 检测服务未返回有效结果"
        for attempt in 0..<2 {
            let result: ProbeOutcome<DNSResultPayload> = await fetchJSON("/api/dns/result/\(token)", timeout: 3)
            switch result {
            case .success(let payload):
                succeeded = true
                addresses = payload.ips
                if !addresses.isEmpty { break }
            case .failure(let err):
                succeeded = false
                failure = err
            case .notChecked:
                break
            }
            if !addresses.isEmpty { break }
            if attempt == 0 {
                do { try await pause(1_500_000_000) } catch { return .failure("检测已取消") }
            }
        }
        guard succeeded else { return .failure(failure) }
        let geoMap = await geolocate(addresses)
        let resolvers = addresses.map { ip -> DNSLeakResolver in
            let geo = geoMap[ip]
            return DNSLeakResolver(
                ip: ip,
                countryCode: geo?.countryCode?.uppercased(),
                country: geo?.country,
                region: geo?.region,
                city: geo?.city,
                isp: geo?.isp
            )
        }
        return .success(DNSLeakObservation(resolvers: resolvers))
    }

    private func geolocate(_ addresses: [String]) async -> [String: GeoPayload] {
        var ordered: [String] = []
        var unique: Set<String> = []
        for address in addresses {
            guard !Task.isCancelled else { break }
            guard let ip = IPAddress.normalized(address) else { continue }
            if unique.insert(ip).inserted { ordered.append(ip) }
            if ordered.count == Self.resolverLimit { break }
        }
        let ips = ordered.sorted()
        guard !ips.isEmpty else { return [:] }
        if ips.count > 1 {
            let batch: ProbeOutcome<[String: GeoPayload]> = await fetchJSON("/api/geoip-batch?ips=" + ips.joined(separator: ","), timeout: 4)
            if let values = batch.value {
                return values.filter { unique.contains($0.key) }
            }
        }
        return await withTaskGroup(of: (String, GeoPayload?).self) { group in
            var remaining = ips.makeIterator()
            func enqueue() {
                guard !Task.isCancelled, let ip = remaining.next() else { return }
                _ = group.addTaskUnlessCancelled {
                    let result: ProbeOutcome<GeoPayload> = await self.fetchJSON("/api/geoip/\(ip)", timeout: 4)
                    return (ip, result.value)
                }
            }
            for _ in 0..<3 { enqueue() }
            var values: [String: GeoPayload] = [:]
            for await (ip, geo) in group {
                values[ip] = geo
                enqueue()
            }
            return values
        }
    }

    private func fetchJSON<Value: Decodable>(_ path: String, timeout: TimeInterval) async -> ProbeOutcome<Value> {
        guard let url = URL(string: "https://ip.net.coffee" + path) else { return .failure("地址无效") }
        do {
            try Task.checkCancellation()
            let response = try await fetch(url, timeout)
            guard response.status == 200 else { return .failure("DNS 检测服务暂时无法访问") }
            return .success(try JSONDecoder().decode(Value.self, from: response.data))
        } catch {
            if Task.isCancelled || error is CancellationError { return .failure("检测已取消") }
            if error is DNSLeakError || error is DecodingError { return .failure("DNS 检测服务返回了无法识别的内容") }
            return .failure("DNS 检测未完成，请检查网络后重试")
        }
    }
}

private enum DNSLeakError: Error {
    case invalidResponse
}
