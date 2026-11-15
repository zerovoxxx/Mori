import Foundation

struct ProbeHTTPResponse {
    let data: Data
    let status: Int
    let url: URL
}

/// Each system curl invocation has its own connections and bounded process/output lifetime.
/// This avoids CFNetwork's per-session retention without reusing a previous exit connection.
/// No shell, curlrc, cookies, credentials, or implicit proxy fallback are used.
enum ProbeHTTP {
    static func request(_ url: URL, transport: NetworkTransport, timeout: TimeInterval,
                        maximumBytes: Int, followsRedirects: Bool = true,
                        noCache: Bool = false) async throws -> ProbeHTTPResponse {
        guard url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "::1"].contains(url.host ?? "")),
              url.user == nil, url.password == nil, timeout > 0, timeout.isFinite,
              timeout <= 60, maximumBytes > 0, maximumBytes <= 4 * 1024 * 1024 else {
            throw URLError(.badURL)
        }
        var arguments = ["--disable", "--silent", "--show-error", "--globoff", "--compressed",
                         "--proto", "=https,http", "--proto-redir", "=https", "--retry", "0",
                         "--connect-timeout", String(min(8, timeout)), "--max-time", String(timeout),
                         "--user-agent", "AccountGuardian", "--write-out", "\n%{http_code}\n%{url_effective}"]
        if followsRedirects { arguments += ["--location", "--max-redirs", "5"] }
        if noCache { arguments += ["--header", "Cache-Control: no-cache"] }
        switch transport {
        case .systemHTTPS(let endpoint): arguments += ["--proxy", endpoint.url, "--noproxy", ""]
        case .tunnel: arguments += ["--proxy", "", "--noproxy", "*"]
        }
        arguments += ["--url", url.absoluteString]
        let result = await Command.runAsync("/usr/bin/curl", arguments, timeout: timeout + 1,
                                           maximumOutputBytes: maximumBytes + 4096)
        try Task.checkCancellation()
        guard result.status == 0 else {
            switch result.status {
            case 5, 6: throw URLError(.cannotFindHost)
            case 7: throw URLError(.cannotConnectToHost)
            case 28: throw URLError(.timedOut)
            case 35, 51, 58, 59, 60, 66, 77, 80, 82, 83, 90, 91: throw URLError(.secureConnectionFailed)
            default: throw URLError(.networkConnectionLost)
            }
        }
        let output = result.outputData
        guard let urlSeparator = output.lastIndex(of: 10),
              let statusSeparator = output[..<urlSeparator].lastIndex(of: 10),
              let statusText = String(data: output[output.index(after: statusSeparator)..<urlSeparator], encoding: .utf8),
              statusText.count == 3, let status = Int(statusText), (100...599).contains(status),
              let address = String(data: output[output.index(after: urlSeparator)...], encoding: .utf8),
              let effectiveURL = URL(string: address), statusSeparator <= maximumBytes else {
            throw URLError(.badServerResponse)
        }
        return ProbeHTTPResponse(data: Data(output[..<statusSeparator]), status: status, url: effectiveURL)
    }
}
