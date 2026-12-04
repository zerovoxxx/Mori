import CryptoKit
import Darwin
import Foundation

/// Stores the custom HTTPS IP reputation API key in an isolated 0o600 file (`audit-secret.json`).
/// The key is strictly bound to its configured URL so changing the URL never reuses an old key.
public struct AuditSecretStore: Sendable {
    public static let filename = "audit-secret.json"
    private static let maximumFileBytes = 16_384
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
        guard key.utf8.count <= 2048 else { return "服务密钥过长。" }
        for scalar in key.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7f {
                return "服务密钥包含不支持的字符。"
            }
        }
        return nil
    }

    public enum KeyLoadResult: Equatable, Sendable {
        case configured(String)
        case notConfigured
        case unreadable(String)
    }

    public func loadKeyResult(for targetURL: String) -> KeyLoadResult {
        let normalizedTarget = Self.canonicalURL(targetURL)
        guard !normalizedTarget.isEmpty else { return .notConfigured }
        let data: Data
        do {
            data = try PrivateFile.read(url, limit: Self.maximumFileBytes)
        } catch let error as POSIXError where error.code == .ENOENT {
            return .notConfigured
        } catch {
            return .unreadable("无法读取信誉服务密钥（\(error.localizedDescription)）")
        }
        let stored: StoredSecret
        do {
            stored = try JSONDecoder().decode(StoredSecret.self, from: data)
        } catch {
            return .unreadable("已保存的信誉服务密钥无法识别。")
        }
        guard Self.canonicalURL(stored.url) == normalizedTarget, !stored.apiKey.isEmpty else {
            return .notConfigured
        }
        if let validationError = Self.validateAPIKey(stored.apiKey) {
            return .unreadable("已保存的信誉服务密钥无效（\(validationError)）")
        }
        return .configured(stored.apiKey)
    }

    public func loadKey(for targetURL: String) -> String? {
        if case .configured(let key) = loadKeyResult(for: targetURL) {
            return key
        }
        return nil
    }

    public func hasConfiguredKey(for targetURL: String) -> Bool {
        if case .configured = loadKeyResult(for: targetURL) {
            return true
        }
        return false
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
            throw StateStoreError.invalid("请输入有效的 HTTPS 信誉服务地址，地址中不能包含登录信息或换行。")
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

    /// Restore the previous payload if the settings paired with this key cannot be committed.
    public func saveKey(_ apiKey: String, for targetURL: String, committingSettings commit: () -> Bool) throws -> Bool {
        let previous: Data?
        do {
            previous = try PrivateFile.read(url, limit: Self.maximumFileBytes)
        } catch let error as POSIXError where error.code == .ENOENT {
            previous = nil
        }

        try saveKey(apiKey, for: targetURL)
        if commit() { return true }
        if let previous {
            try PrivateFile.write(previous, to: url)
        } else if unlink(url.path) != 0 && errno != ENOENT {
            throw PrivateFile.posixError()
        }
        return false
    }

    public func clear() throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Returns a non-reversible SHA-256 digest of the bound URL and key for configFingerprint.
    public func secretDigest(for targetURL: String) -> String {
        switch loadKeyResult(for: targetURL) {
        case .configured(let key):
            let input = Self.canonicalURL(targetURL) + "\0" + key
            let digest = SHA256.hash(data: Data(input.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()
        case .notConfigured:
            return ""
        case .unreadable(let error):
            // Distinguish unreadable/corrupt secret storage from "unconfigured" in configFingerprint.
            let input = "unreadable\0" + Self.canonicalURL(targetURL) + "\0" + error
            let digest = SHA256.hash(data: Data(input.utf8))
            return digest.map { String(format: "%02x", $0) }.joined()
        }
    }
}
