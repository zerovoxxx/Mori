import Foundation

struct NoLockHTTPResponse {
    let data: Data
    let status: Int
    let url: URL
}

private final class NoLockProbeSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// A ChatGPT application-path probe, independent of saved DNS settings and protection decisions.
public struct NoLockNetworkInspector {
    private let request: @Sendable (URL) async throws -> NoLockHTTPResponse

    init(request: @escaping @Sendable (URL) async throws -> NoLockHTTPResponse) {
        self.request = request
    }

    public static func inspect(transport: NetworkTransport?) async -> [NoLockCheck] {
        guard !Task.isCancelled, let transport else { return unavailableChecks() }
        let configuration = ExitInspector.configuration(transport: transport)
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 7
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration, delegate: NoLockProbeSessionDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let inspector = NoLockNetworkInspector { url in
            var request = URLRequest(url: url)
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse, let responseURL = response.url else {
                throw URLError(.badServerResponse)
            }
            return NoLockHTTPResponse(data: data, status: response.statusCode, url: responseURL)
        }
        return await inspector.inspect()
    }

    func inspect() async -> [NoLockCheck] {
        [await probe()]
    }

    private func probe() async -> NoLockCheck {
        let id = "network-chatgpt"
        let title = "ChatGPT 连通性"
        let url = URL(string: "https://chatgpt.com/cdn-cgi/trace")!
        let scope = "通过应用已确认的代理或隧道检查公开连通性端点，不包含登录信息或账号凭据。"
        do {
            try Task.checkCancellation()
            let response = try await request(url)
            guard response.url == url, response.data.count <= 16_384 else {
                return NoLockCheck(id: id, title: title, level: .unknown,
                                   summary: "响应与预期端点不符", detail: scope)
            }
            guard (200..<300).contains(response.status) else {
                return NoLockCheck(id: id, title: title, level: .warning,
                                   summary: "HTTP \(response.status)，未确认通过", detail: scope)
            }
            // Require the expected trace, not an arbitrary successful HTML page.
            guard let text = String(data: response.data, encoding: .utf8),
                  ExitObservation.parse(text) != nil else {
                return NoLockCheck(id: id, title: title, level: .unknown,
                                   summary: "未取得有效网络探针响应", detail: scope)
            }
            return NoLockCheck(id: id, title: title, level: .pass, summary: "HTTPS 请求成功", detail: scope)
        } catch {
            let reason: String
            if error is CancellationError {
                reason = "检测已取消"
            } else if let error = error as? URLError {
                switch error.code {
                case .timedOut: reason = "请求超时"
                case .secureConnectionFailed, .serverCertificateHasBadDate,
                     .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
                     .serverCertificateNotYetValid, .clientCertificateRejected,
                     .clientCertificateRequired:
                    reason = "TLS 连接未建立"
                case .cannotFindHost, .dnsLookupFailed: reason = "探测域名暂时无法解析"
                case .cancelled: reason = "检测已取消"
                default: reason = "网络请求未完成"
                }
            } else { reason = "网络请求未完成" }
            return NoLockCheck(id: id, title: title, level: .unknown,
                               summary: reason, detail: scope)
        }
    }

    private static func unavailableChecks() -> [NoLockCheck] {
        [NoLockCheck(id: "network-chatgpt", title: "ChatGPT 连通性", level: .unknown,
                        summary: "未发送网络请求",
                        detail: "未取得可确认的代理或隧道路径；不会悄悄改用普通直连。")]
    }
}
