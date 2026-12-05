import Foundation

/// Multi-source egress trace fallback, multi-target consistency, domestic reference IP,
/// and Claude ecosystem reachability + service status probes.
public struct EgressConsistencyInspector: Sendable {
    public typealias HTTPFetcher = @Sendable (URL, TimeInterval, Bool) async throws -> (data: Data, status: Int, url: URL)

    private let fetch: HTTPFetcher

    public init(transport: NetworkTransport) {
        self.fetch = { url, timeout, noCache in
            let response = try await ProbeHTTP.request(
                url, transport: transport, timeout: timeout, maximumBytes: 524_288, noCache: noCache
            )
            return (response.data, response.status, response.url)
        }
    }

    init(fetch: @escaping HTTPFetcher) {
        self.fetch = fetch
    }

    /// Multi-source primary trace fallback over the confirmed transport:
    /// `www.cloudflare.com` -> `1.1.1.1` -> `claude.ai`.
    public func inspectPrimaryExit(timeoutPerSource: TimeInterval = 5) async -> (health: ExitHealth, source: String?) {
        let sources: [(host: String, url: String)] = [
            ("www.cloudflare.com", "https://www.cloudflare.com/cdn-cgi/trace"),
            ("1.1.1.1", "https://1.1.1.1/cdn-cgi/trace"),
            ("claude.ai", "https://claude.ai/cdn-cgi/trace"),
        ]
        var hadInvalidResponse = false
        for source in sources {
            if Task.isCancelled {
                return (.unknown("出口检测已取消。"), nil)
            }
            guard let url = URL(string: source.url) else { continue }
            do {
                let response = try await fetch(url, timeoutPerSource, true)
                guard response.status == 200,
                      response.url.host == source.host,
                      let text = String(data: response.data, encoding: .utf8),
                      let observation = ExitObservation.parse(text) else {
                    hadInvalidResponse = true
                    continue
                }
                return (.known(observation), source.host)
            } catch {
                if Task.isCancelled { return (.unknown("出口检测已取消。"), nil) }
            }
        }
        if hadInvalidResponse {
            return (.unknown("出口服务未返回有效 IP 和地区，正在重试（不影响已运行的 Claude）"), nil)
        }
        return (.unknown("网络不通或出口检测超时，正在重试（不影响已运行的 Claude）"), nil)
    }

    /// Concurrent multi-target consistency (`1.1.1.1` + `claude.ai`) and optional domestic reference IP.
    public func inspectConsistency(includeDomesticReference: Bool = true) async -> EgressConsistencyObservation {
        async let cf = trace(urlString: "https://1.1.1.1/cdn-cgi/trace", expectedHost: "1.1.1.1", timeout: 5)
        async let cl = trace(urlString: "https://claude.ai/cdn-cgi/trace", expectedHost: "claude.ai", timeout: 8)
        async let dom: String? = includeDomesticReference ? fetchDomesticReferenceIP() : nil
        let (cloudflare, claude, domestic) = await (cf, cl, dom)
        return EgressConsistencyObservation(
            cloudflare: cloudflare,
            claude: claude,
            domesticIP: domestic,
            primarySource: claude.value != nil ? "claude.ai" : (cloudflare.value != nil ? "1.1.1.1" : nil)
        )
    }

    /// The remaining primary-exit source after a two-target inspection has returned no address.
    public func inspectFallbackExit() async -> ExitHealth {
        let result = await trace(urlString: "https://www.cloudflare.com/cdn-cgi/trace",
                                 expectedHost: "www.cloudflare.com", timeout: 5)
        switch result {
        case .success(let observation): return .known(observation)
        case .failure(let reason): return .unknown("暂时无法确认出口：\(reason)")
        case .notChecked: return .unknown("暂时无法确认出口。")
        }
    }

    /// Concurrent Claude ecosystem reachability and service status.
    public func inspectEcosystem() async -> EcosystemObservation {
        async let claudeWeb = probeEndpoint(host: "claude.ai", urlString: "https://claude.ai/cdn-cgi/trace")
        async let anthropicAPI = probeEndpoint(host: "api.anthropic.com", urlString: "https://api.anthropic.com/v1/models")
        async let anthropicWeb = probeEndpoint(host: "www.anthropic.com", urlString: "https://www.anthropic.com/cdn-cgi/trace")
        async let service = fetchServiceStatus()
        let (e1, e2, e3, svc) = await (claudeWeb, anthropicAPI, anthropicWeb, service)
        return EcosystemObservation(
            endpoints: [e1, e2, e3],
            serviceIndicator: svc.indicator,
            serviceError: svc.error
        )
    }

    private func trace(urlString: String, expectedHost: String, timeout: TimeInterval) async -> ProbeOutcome<ExitObservation> {
        guard let url = URL(string: urlString) else { return .failure("无效检测地址") }
        do {
            let response = try await fetch(url, timeout, true)
            guard response.status == 200,
                  response.url.host == expectedHost,
                  let text = String(data: response.data, encoding: .utf8),
                  let observation = ExitObservation.parse(text) else {
                return .failure("未收到有效的出口 IP 和地区")
            }
            return .success(observation)
        } catch {
            return .failure(Task.isCancelled ? "检测已取消" : "请求失败或超时")
        }
    }

    private func fetchDomesticReferenceIP() async -> String? {
        for address in ["https://2026.ip138.com/", "https://my.ip.cn/"] {
            if Task.isCancelled { break }
            guard let url = URL(string: address) else { continue }
            do {
                let response = try await fetch(url, 4, false)
                guard response.status == 200,
                      response.url.scheme == "https",
                      response.url.host == url.host else { continue }
                let text = String(decoding: response.data, as: UTF8.self)
                let pattern = #"(?i)(?:^|>|您的IP(?:地址)?[是为：:\s]*|当前IP[：:\s]*)\s*\[?((?:\d{1,3}\.){3}\d{1,3})\]?\s*(?:<|$)"#
                if let match = text.range(of: pattern, options: .regularExpression),
                   let digits = text[match].range(of: #"(?:\d{1,3}\.){3}\d{1,3}"#, options: .regularExpression),
                   let ip = IPAddress.normalized(String(text[digits])),
                   IPAddress.isPublic(ip) {
                    return ip
                }
            } catch {
                if Task.isCancelled { break }
            }
        }
        return nil
    }

    private func probeEndpoint(host: String, urlString: String) async -> EcosystemEndpointProbe {
        guard let url = URL(string: urlString) else {
            return EcosystemEndpointProbe(host: host, milliseconds: -1, reachable: nil, error: "地址无效")
        }
        let start = DispatchTime.now().uptimeNanoseconds
        do {
            let response = try await fetch(url, 6, true)
            let elapsed = Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            // Any valid TLS + HTTP response (including 401/403 on /v1/models) proves network reachability.
            return EcosystemEndpointProbe(host: host, httpStatus: response.status, milliseconds: elapsed, reachable: true)
        } catch let error as URLError where [.cannotConnectToHost, .secureConnectionFailed].contains(error.code) {
            return EcosystemEndpointProbe(host: host, milliseconds: -1, reachable: false, error: "无法建立安全连接")
        } catch {
            return EcosystemEndpointProbe(host: host, milliseconds: -1, reachable: nil,
                                          error: Task.isCancelled ? "已取消" : "请求未完成，连通性待确认")
        }
    }

    private struct ServicePayload: Decodable {
        let indicator: String
        enum CodingKeys: String, CodingKey { case indicator = "overall_indicator" }
    }

    private func fetchServiceStatus() async -> (indicator: String?, error: String?) {
        guard let url = URL(string: "https://ip.net.coffee/claude/status.json") else {
            return (nil, "状态地址无效")
        }
        do {
            let response = try await fetch(url, 4, false)
            guard response.status == 200 else { return (nil, "暂时无法获取官方服务状态") }
            let decoded = try JSONDecoder().decode(ServicePayload.self, from: response.data)
            return (decoded.indicator, nil)
        } catch {
            return (nil, Task.isCancelled ? "已取消" : "暂时无法获取官方服务状态")
        }
    }
}
