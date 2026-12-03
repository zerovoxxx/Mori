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
                        noCache: Bool = false,
                        headers: [String: String] = [:]) async throws -> ProbeHTTPResponse {
        guard url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "::1"].contains(url.host ?? "")),
              url.user == nil, url.password == nil, timeout > 0, timeout.isFinite,
              timeout <= 60, maximumBytes > 0, maximumBytes <= 4 * 1024 * 1024 else {
            throw URLError(.badURL)
        }
        var options: [(String, String?)] = [
            ("silent", nil), ("show-error", nil), ("globoff", nil), ("compressed", nil),
            ("proto", "=https,http"), ("proto-redir", "=https"), ("retry", "0"),
            ("connect-timeout", String(min(8, timeout))), ("max-time", String(timeout)),
            ("user-agent", MoriIdentity.probeUserAgent), ("write-out", "\n%{http_code}\n%{url_effective}")
        ]
        // Never follow HTTP redirects when custom headers (e.g. X-API-Key) are attached,
        // preventing credential leakage to cross-host redirect targets.
        if followsRedirects && headers.isEmpty { options += [("location", nil), ("max-redirs", "5")] }
        if noCache { options.append(("header", "Cache-Control: no-cache")) }
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty,
                  trimmedName.unicodeScalars.allSatisfy({ $0.value >= 0x21 && $0.value <= 0x7e && $0 != ":" }),
                  value.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7f }) else {
                throw URLError(.badURL)
            }
            options.append(("header", "\(trimmedName): \(value)"))
        }
        switch transport {
        case .systemHTTPS(let endpoint): options += [("proxy", endpoint.url), ("noproxy", "")]
        case .tunnel: options += [("proxy", ""), ("noproxy", "*")]
        }
        options.append(("url", url.absoluteString))
        // Keep requests identical, but pass their configuration through a bounded
        // stdin pipe rather than exposing URLs and headers in the process arguments.
        let configuration = options.map { name, value in
            value.map { name + " = \"" + escapeConfigurationValue($0) + "\"" } ?? name
        }.joined(separator: "\n") + "\n"
        let result = await Command.runAsync("/usr/bin/curl", ["--disable", "--config", "-"], timeout: timeout + 1,
                                           maximumOutputBytes: maximumBytes + 4096,
                                           standardInput: Data(configuration.utf8))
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

    private static func escapeConfigurationValue(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\t", with: "\\t")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\u{000B}", with: "\\v")
    }
}
