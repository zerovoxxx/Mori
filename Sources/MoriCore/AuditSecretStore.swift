import CryptoKit
import Foundation

/// Stores the custom HTTPS IP reputation API key in an isolated 0o600 file (`audit-secret.json`).
/// The key is strictly bound to its configured URL so changing the URL never reuses an old key.
public struct AuditSecretStore: Sendable {
    public static let filename = "audit-secret.json"
    private let directory: URL

    private struct StoredSecret: Codable {
        let url: String
        let apiKey: String
    }

    public init(directory: URL = MoriIdentity.dataDirectory) {
        self.directory = directory
    }

    public var url: URL { directory.appendingPathComponent(Self.filename) }

    public static func canonicalURL(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func validateAPIKey(_ key: String) -> String? {
        guard key.utf8.count <= 2048 else { return "API Key 过长。" }
        for scalar in key.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7f {
                return "API Key 包含非法控制字符。"
            }
        }
        return nil
    }

    public func loadKey(for targetURL: String) -> String? {
        let normalizedTarget = Self.canonicalURL(targetURL)
        guard !normalizedTarget.isEmpty else { return nil }
        guard let data = try? PrivateFile.read(url, limit: 16_384),
              let stored = try? JSONDecoder().decode(StoredSecret.self, from: data),
              Self.canonicalURL(stored.url) == normalizedTarget,
              !stored.apiKey.isEmpty,
              Self.validateAPIKey(stored.apiKey) == nil else {
            return nil
        }
        return stored.apiKey
    }

    public func hasConfiguredKey(for targetURL: String) -> Bool {
        loadKey(for: targetURL) != nil
    }

    public static func isValidHTTPSURL(_ raw: String) -> Bool {
        let trimmed = canonicalURL(raw)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              !trimmed.contains("\0"), !trimmed.contains("\n"), !trimmed.contains("\r"),
              trimmed.utf8.count <= 2048 else {
            return false
        }
        return true
    }

    public func saveKey(_ apiKey: String, for targetURL: String) throws {
        let normalizedTarget = Self.canonicalURL(targetURL)
        guard Self.isValidHTTPSURL(normalizedTarget) else {
            throw StateStoreError.invalid("自定义信誉接口地址必须为有效的 https:// 地址，且不得包含凭据或换行。")
        }
        if let error = Self.validateAPIKey(apiKey) {
            throw StateStoreError.invalid(error)
        }
        if apiKey.isEmpty {
            try clear()
            return
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let payload = StoredSecret(url: normalizedTarget, apiKey: apiKey)
        try PrivateFile.write(JSONEncoder().encode(payload), to: url, mode: 0o600)
    }

    public func clear() throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Returns a non-reversible SHA-256 digest of the bound URL and key for configFingerprint.
    public func secretDigest(for targetURL: String) -> String {
        guard let key = loadKey(for: targetURL) else { return "" }
        let input = Self.canonicalURL(targetURL) + "\0" + key
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
