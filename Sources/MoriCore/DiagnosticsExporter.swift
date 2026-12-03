import CryptoKit
import Foundation

/// Exports strictly redacted diagnostic JSON with zero public IPs, API keys, credentials,
/// local custom paths, or raw preference/environment values.
public enum DiagnosticsExporter {
    public struct RedactedConfigSummary: Codable, Equatable, Sendable {
        public let targetCountry: String
        public let pinEnabled: Bool
        public let protectDesktop: Bool
        public let protectCLI: Bool
        public let preset: AuditPreset
        public let providerKind: IPIntelligenceProviderKind
        public let customHTTPSConfigured: Bool
        public let customHTTPSHost: String?
        public let customAPIKeyConfigured: Bool
        public let localIP2ProxyConfigured: Bool
        public let strictNICDNS: Bool
        public let requireExactMultiTargetIP: Bool
        public let udpBlockedByPolicy: Bool
        public let actions: [String: ConfigurableAction]
    }

    public struct RedactedNICDetail: Codable, Equatable, Sendable {
        public let serviceName: String
        public let hardwarePort: String
        public let device: String
        public let priority: Int
        public let state: PhysicalNICState
        public let staticDNS: [String]
        public let scopedLiveDNS: [String]
        public let effectiveDNS: [String]
        public let status: CheckStatus
        public let reason: String
    }

    public struct RedactedCheck: Codable, Equatable, Sendable {
        public let id: CheckID
        public let domain: CheckDomain
        public let tier: CheckTier
        public let enforcement: EnforcementPolicy
        public let status: CheckStatus
        public let summary: String
        public let detail: String
        public let metadata: [String: String]
        public let nicDNSDetails: [RedactedNICDetail]
        public let fromCache: Bool
    }

    public struct RedactedReport: Codable, Equatable, Sendable {
        public let formatVersion: Int
        public let exportedAt: Date
        public let appVersion: String
        public let macOSVersion: String
        public let configFingerprint: String
        public let transportKind: String
        public let overallStatus: CheckStatus
        public let l1Decision: String
        public let l2Decision: String
        public let exitCountry: String?
        public let trustScore: Double?
        public let riskScore: Double?
        public let providerName: String?
        public let eventCount: Int
        public let configSummary: RedactedConfigSummary
        public let checks: [RedactedCheck]
    }

    private static let redactedIPMetadataKeys: Set<String> = [
        "ip", "exitIP", "claudeIP", "cloudflareIP", "domesticIP", "cidr",
        "mappedIPs", "resolverIPs", "pinnedIP", "apiKey", "key", "token", "secret", "path"
    ]

    public static func makeConfigSummary(settings: MoriSettings,
                                         customAPIKeyConfigured: Bool = false) -> RedactedConfigSummary {
        let customHost: String? = {
            guard settings.auditPolicy.providerKind == .customHTTPS,
                  let parsed = URLComponents(string: settings.auditPolicy.customReputationURL.trimmingCharacters(in: .whitespacesAndNewlines)),
                  parsed.scheme?.lowercased() == "https",
                  let host = parsed.host, !host.isEmpty else { return nil }
            return host
        }()
        return RedactedConfigSummary(
            targetCountry: settings.country,
            pinEnabled: settings.pinEnabled,
            protectDesktop: settings.protectDesktop,
            protectCLI: settings.protectCLI,
            preset: settings.auditPolicy.matchedPreset,
            providerKind: settings.auditPolicy.providerKind,
            customHTTPSConfigured: customHost != nil,
            customHTTPSHost: customHost,
            customAPIKeyConfigured: customAPIKeyConfigured,
            localIP2ProxyConfigured: settings.auditPolicy.providerKind == .localIP2Proxy && !settings.auditPolicy.ip2ProxyDatabasePath.isEmpty,
            strictNICDNS: settings.auditPolicy.strictNICDNS,
            requireExactMultiTargetIP: settings.auditPolicy.requireExactMultiTargetIP,
            udpBlockedByPolicy: settings.auditPolicy.udpBlockedByPolicy,
            actions: settings.auditPolicy.actions
        )
    }

    /// Computes a privacy-safe SHA-256 fingerprint solely over the redacted config summary so
    /// exported diagnostics never leak `pinnedIP`, local paths, URL paths, or credentials via offline brute-force.
    public static func redactedConfigFingerprint(for configSummary: RedactedConfigSummary) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payload: Data
        do {
            payload = try encoder.encode(configSummary)
        } catch {
            var randomBytes = [UInt8](repeating: 0, count: 32)
            arc4random_buf(&randomBytes, randomBytes.count)
            payload = Data(randomBytes)
        }
        let digest = SHA256.hash(data: payload)
        return "redacted:" + digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func redactedConfigFingerprint(settings: MoriSettings,
                                                 customAPIKeyConfigured: Bool = false) -> String {
        redactedConfigFingerprint(for: makeConfigSummary(settings: settings, customAPIKeyConfigured: customAPIKeyConfigured))
    }

    public static func makeReport(settings: MoriSettings,
                                  report: AuditReport,
                                  eventCount: Int = 0,
                                  appVersion: String = "unknown",
                                  customAPIKeyConfigured: Bool = false,
                                  extraSecrets: [String] = [],
                                  redactPublicIPs: Bool = true,
                                  now: Date = Date()) -> RedactedReport {
        let configSummary = makeConfigSummary(settings: settings, customAPIKeyConfigured: customAPIKeyConfigured)
        let transportKind: String = {
            switch report.transport {
            case .none: return "none"
            case .tunnel(let ifaces): return "tunnel(\(ifaces.joined(separator: ",")))"
            case .systemHTTPS(let ep):
                let host = (redactPublicIPs && IPAddress.isPublic(ep.host)) ? "[REDACTED_IP]" : ep.host
                return "systemHTTPS(\(host):\(ep.port))"
            }
        }()
        let sanitize: (String) -> String = { text in
            redact(text, secrets: extraSecrets, redactPublicIPs: redactPublicIPs)
        }
        let secretKeys: Set<String> = ["apiKey", "key", "token", "secret", "path"]
        let checks = report.checks.map { item -> RedactedCheck in
            var cleanMeta: [String: String] = [:]
            for (k, v) in item.metadata {
                if secretKeys.contains(k) { continue }
                if redactPublicIPs && redactedIPMetadataKeys.contains(k) { continue }
                cleanMeta[k] = sanitize(v)
            }
            let nicDetails = item.nicDNSDetails.map { nic in
                RedactedNICDetail(
                    serviceName: nic.serviceName,
                    hardwarePort: nic.hardwarePort,
                    device: nic.device,
                    priority: nic.priority,
                    state: nic.state,
                    staticDNS: nic.staticDNS.map { redactPublicIPs ? redactDNSAddress($0) : $0 },
                    scopedLiveDNS: nic.scopedLiveDNS.map { redactPublicIPs ? redactDNSAddress($0) : $0 },
                    effectiveDNS: nic.effectiveDNS.map { redactPublicIPs ? redactDNSAddress($0) : $0 },
                    status: nic.status,
                    reason: sanitize(nic.reason)
                )
            }
            return RedactedCheck(
                id: item.id,
                domain: item.domain,
                tier: item.tier,
                enforcement: item.enforcement,
                status: item.status,
                summary: sanitize(item.summary),
                detail: sanitize(item.detail),
                metadata: cleanMeta,
                nicDNSDetails: nicDetails,
                fromCache: item.fromCache
            )
        }
        let exportedFingerprint = redactPublicIPs
            ? redactedConfigFingerprint(for: configSummary)
            : report.configFingerprint
        return RedactedReport(
            formatVersion: 1,
            exportedAt: now,
            appVersion: appVersion,
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            configFingerprint: exportedFingerprint,
            transportKind: transportKind,
            overallStatus: report.overallStatus,
            l1Decision: sanitize(describeDecision(report.l1Decision)),
            l2Decision: sanitize(describeDecision(report.l2Decision)),
            exitCountry: report.exitCountry,
            trustScore: report.trustScore,
            riskScore: report.riskScore,
            providerName: report.providerName,
            eventCount: eventCount,
            configSummary: configSummary,
            checks: checks
        )
    }

    public static func encodeJSON(settings: MoriSettings,
                                  report: AuditReport,
                                  eventCount: Int = 0,
                                  appVersion: String = "unknown",
                                  customAPIKeyConfigured: Bool = false,
                                  extraSecrets: [String] = [],
                                  redactPublicIPs: Bool = true,
                                  now: Date = Date()) throws -> Data {
        let redacted = makeReport(
            settings: settings,
            report: report,
            eventCount: eventCount,
            appVersion: appVersion,
            customAPIKeyConfigured: customAPIKeyConfigured,
            extraSecrets: extraSecrets,
            redactPublicIPs: redactPublicIPs,
            now: now
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(redacted)
    }

    public static func redact(_ text: String, secrets: [String] = [], redactPublicIPs: Bool = true) -> String {
        var result = text
        for secret in secrets where secret.count >= 4 {
            result = result.replacingOccurrences(of: secret, with: "[REDACTED_SECRET]")
        }
        // Redact header/token/Bearer patterns (both `:`/`=` and whitespace-separated `Bearer <token>`)
        result = replaceRegex(#"(?i)\bBearer\s+[^\s,;\"']+"#, in: result) { _ in
            "[REDACTED_CREDENTIAL]"
        }
        result = replaceRegex(#"(?i)(X-API-Key|Authorization|api[_-]?key|token)\s*[:=]\s*[^\s,;\"']+"#, in: result) { _ in
            "[REDACTED_CREDENTIAL]"
        }
        guard redactPublicIPs else { return result }
        // Redact public IPv4 & IPv4 CIDRs using numeric boundaries that:
        // - still match adjacent CJK/letters (e.g. "出口8.8.8.8", "IP8.8.8.8") and sentence punctuation ("8.8.8.8.")
        // - never falsely match 5-octet version strings like "1.2.3.4.5".
        result = replaceRegex(#"(?<![0-9])(?<![0-9]\.)(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:/(?:3[0-2]|[12]?\d))?(?![0-9]|\.[0-9])"#, in: result) { token in
            let ipPart = token.split(separator: "/").first.map(String.init) ?? token
            return IPAddress.isPublic(ipPart) ? "[REDACTED_IP]" : token
        }
        // Redact public IPv6 & IPv6 CIDRs including all RFC 5952 `::` zero-compressed forms and label prefixes (e.g. "IPv6:2400:3200::1").
        result = redactPublicIPv6(in: result)
        return result
    }

    private static func redactPublicIPv6(in input: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?<![0-9a-fA-F:])[0-9a-fA-F:]{2,45}(?:/(?:12[0-8]|1[01]\d|[1-9]?\d))?(?![0-9a-fA-F:])"#
        ) else { return input }
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }
        var output = input
        for match in matches.reversed() {
            guard let range = Range(match.range, in: output) else { continue }
            let token = String(output[range])
            guard token.filter({ $0 == ":" }).count >= 2 else { continue }

            // Detect label prefixes whose trailing hex character got merged (e.g. "IPv6:2400:..." -> prev char is 'v').
            let precededByNonHexASCIIWord: Bool = {
                guard range.lowerBound > output.startIndex else { return false }
                let prev = output[output.index(before: range.lowerBound)]
                guard let ascii = prev.asciiValue else { return false }
                return (ascii >= 0x67 && ascii <= 0x7a) || (ascii >= 0x47 && ascii <= 0x5a) || ascii == 0x5f // g-z, G-Z, _
            }()

            let replacement = redactIPv6Candidate(token, skipLeadingGroup: precededByNonHexASCIIWord)
            if replacement != token {
                output.replaceSubrange(range, with: replacement)
            }
        }
        return output
    }

    private static func redactIPv6Candidate(_ token: String, skipLeadingGroup: Bool) -> String {
        func isValidIPv6Token(_ candidate: String) -> (valid: Bool, isPublic: Bool, normalized: String) {
            guard candidate.filter({ $0 == ":" }).count >= 2 else { return (false, false, "") }
            let ipPart = candidate.split(separator: "/", maxSplits: 1).first.map(String.init) ?? candidate
            guard let norm = IPAddress.normalized(ipPart), norm.contains(":") else { return (false, false, "") }
            return (true, IPAddress.isPublic(norm), norm)
        }

        func isKnownNonPublicIPv6(_ norm: String) -> Bool {
            if norm == "::" || norm == "::1" || norm.hasPrefix("::ffff:") { return true }
            if norm.hasPrefix("fe8") || norm.hasPrefix("fe9") || norm.hasPrefix("fea") || norm.hasPrefix("feb") { return true }
            if norm.hasPrefix("fc") || norm.hasPrefix("fd") || norm.hasPrefix("ff") { return true }
            if norm.hasPrefix("2001:db8:") || norm.hasPrefix("2002:") || norm.hasPrefix("3fff:") { return true }
            return false
        }

        if !skipLeadingGroup {
            let direct = isValidIPv6Token(token)
            if direct.valid {
                if direct.isPublic { return "[REDACTED_IPv6]" }
                // Only preserve known local/reserved non-public IPv6 blocks verbatim; otherwise
                // continue peeling potential hex label prefixes (e.g. "出口6:2400:3200::1", "bad:2400:3200::1").
                if isKnownNonPublicIPv6(direct.normalized) { return token }
            }
        }

        // Peel off leading label prefix up to ':' (e.g. "6:" in "IPv6:2400:..." or leading ":" in "addr:2400:...")
        var searchStart = token.startIndex
        while let colon = token[searchStart...].firstIndex(of: ":") {
            let afterColon = token.index(after: colon)
            guard afterColon < token.endIndex else { break }
            let suffix = String(token[afterColon...])
            let checked = isValidIPv6Token(suffix)
            if checked.valid {
                if checked.isPublic {
                    return String(token[..<afterColon]) + "[REDACTED_IPv6]"
                }
                if isKnownNonPublicIPv6(checked.normalized) {
                    return token
                }
            }
            searchStart = afterColon
        }
        return token
    }

    private static func redactDNSAddress(_ address: String) -> String {
        if IPAddress.isPublic(address) {
            return RestrictedRegions.isChineseDNSResolver(address) ? "[REDACTED_CN_DNS]" : "[REDACTED_PUBLIC_DNS]"
        }
        return address
    }

    private static func describeDecision(_ decision: Decision) -> String {
        switch decision {
        case .allow: return "allow"
        case .warn(let reason): return "warn: \(reason)"
        case .wait(let reason): return "wait: \(reason)"
        case .trip(let reason): return "trip: \(reason)"
        }
    }

    private static func replaceRegex(_ pattern: String, in input: String, transform: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return input }
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }
        var output = input
        for match in matches.reversed() {
            guard let range = Range(match.range, in: output) else { continue }
            let token = String(output[range])
            output.replaceSubrange(range, with: transform(token))
        }
        return output
    }
}
