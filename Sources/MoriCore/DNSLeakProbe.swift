import CFNetwork
import Foundation

/// Match Net.Coffee's Claude check: two random hostnames, one result list,
/// then look up the observed resolvers one at a time in response order.
public struct DNSLeakProbe: Sendable {
    public typealias HTTPFetcher = @Sendable (URL, TimeInterval) async throws -> (data: Data, status: Int)
    public typealias Sleeper = @Sendable (UInt64) async throws -> Void

    public static let resolverLimit = 256
    private enum Client: Sendable {
        case live(NetworkTransport)
        case injected(HTTPFetcher)
    }
    private let client: Client
    private let pause: Sleeper

    public init(transport: NetworkTransport) {
        client = .live(transport)
        pause = { try await Task.sleep(nanoseconds: $0) }
    }

    init(fetch: @escaping HTTPFetcher,
         pause: @escaping Sleeper = { try await Task.sleep(nanoseconds: $0) }) {
        client = .injected(fetch)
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
            while !array.isAtEnd {
                guard array.currentIndex < DNSLeakProbe.resolverLimit else { throw DNSLeakError.tooManyAddresses }
                guard let ip = IPAddress.normalized(try array.decode(String.self)) else {
                    throw DNSLeakError.invalidResponse
                }
                if seen.insert(ip).inserted { addresses.append(ip) }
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
        switch client {
        case .injected(let fetch):
            return await inspect(fetch: fetch)
        case .live(let transport):
            // Reuse the TLS connection only within this probe. A new round or a
            // changed proxy must never inherit another round's connection pool.
            let session = Self.lookupSession(transport)
            defer { session.invalidateAndCancel() }
            return await inspect { url, timeout in
                if url.path == "/pixel.gif" {
                    let response = try await ProbeHTTP.request(url, transport: transport, timeout: timeout,
                                                               maximumBytes: 524_288, followsRedirects: false, noCache: true)
                    return (response.data, response.status)
                }
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
                request.setValue(MoriIdentity.probeUserAgent, forHTTPHeaderField: "User-Agent")
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                var data = Data()
                for try await byte in bytes {
                    guard data.count < 524_288 else { throw URLError(.dataLengthExceedsMaximum) }
                    data.append(byte)
                }
                return (data, http.statusCode)
            }
        }
    }

    private static func lookupSession(_ transport: NetworkTransport) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 3
        switch transport {
        case .systemHTTPS(let proxy):
            config.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPSEnable as String: 1,
                kCFNetworkProxiesHTTPSProxy as String: proxy.host,
                kCFNetworkProxiesHTTPSPort as String: proxy.port
            ]
        case .tunnel:
            config.connectionProxyDictionary = [kCFNetworkProxiesHTTPSEnable as String: 0]
        }
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private func inspect(fetch: HTTPFetcher) async -> ProbeOutcome<DNSLeakObservation> {
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        for index in 1...2 {
            guard !Task.isCancelled else { return .failure("检测已取消") }
            guard let url = URL(string: "https://\(token)-\(index).d.ip.net.coffee/pixel.gif?_=\(Int(Date().timeIntervalSince1970 * 1000))") else {
                return .failure("地址无效")
            }
            do { _ = try await fetch(url, 2) } catch {
                // Resolution can succeed even when the image request times out.
                if Task.isCancelled || error is CancellationError { return .failure("检测已取消") }
            }
        }

        var addresses: [String] = []
        for attempt in 0..<2 {
            do { try await pause(1_500_000_000) } catch { return .failure("检测已取消") }
            let result: ProbeOutcome<DNSResultPayload> = await fetchJSON("/api/dns/result/\(token)", fetch: fetch)
            if let payload = result.value {
                addresses = payload.ips
                if !addresses.isEmpty { break }
            } else if attempt == 1 || Task.isCancelled {
                return .failure(result.error ?? "DNS 检测服务未返回有效结果")
            }
        }

        var resolvers: [DNSLeakResolver] = []
        for ip in addresses {
            let result: ProbeOutcome<GeoPayload> = await fetchJSON("/api/geoip/\(ip)", fetch: fetch)
            guard !Task.isCancelled else { return .failure("检测已取消") }
            let geo = result.value
            let resolver = DNSLeakResolver(ip: ip, countryCode: geo?.countryCode?.uppercased(), country: geo?.country,
                                           region: geo?.region, city: geo?.city, isp: geo?.isp, lookupError: result.error)
            resolvers.append(resolver)
            // One mainland resolver determines the result for any non-mainland exit.
            if resolver.regionCode == "CN" { break }
        }
        // A valid list is evidence even when none of the geolocation requests succeeded.
        // The evaluator withholds admission in that case, keeping the per-address reasons.
        return .success(DNSLeakObservation(resolvers: resolvers, resolverCount: addresses.count))
    }

    private func fetchJSON<Value: Decodable>(_ path: String, fetch: HTTPFetcher) async -> ProbeOutcome<Value> {
        guard let url = URL(string: "https://ip.net.coffee" + path) else { return .failure("地址无效") }
        do {
            try Task.checkCancellation()
            let response = try await fetch(url, 3)
            guard response.status == 200 else { return .failure("检测服务返回 HTTP \(response.status)") }
            return .success(try JSONDecoder().decode(Value.self, from: response.data))
        } catch {
            if Task.isCancelled || error is CancellationError { return .failure("检测已取消") }
            if (error as? URLError)?.code == .timedOut { return .failure("查询超时") }
            if case DNSLeakError.tooManyAddresses = error {
                return .failure("DNS 检测服务返回超过 \(Self.resolverLimit) 条记录，无法完成检测")
            }
            if error is DNSLeakError || error is DecodingError { return .failure("DNS 检测服务返回了无法识别的内容") }
            return .failure("DNS 检测未完成，请检查网络后重试")
        }
    }
}

private enum DNSLeakError: Error {
    case invalidResponse, tooManyAddresses
}
