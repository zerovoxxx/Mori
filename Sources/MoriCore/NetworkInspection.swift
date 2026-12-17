import Foundation
import CFNetwork
import Network
import SystemConfiguration

public struct ProxyEndpoint: Equatable, Codable, Sendable {
    public let host: String
    public let port: Int

    public init?(host: String, port: Int) {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        guard (1...65535).contains(port), !host.isEmpty,
              host.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-:").contains($0) }),
              !host.contains(":") || IPAddress.normalized(host) != nil else { return nil }
        self.host = host
        self.port = port
    }

    public var url: String {
        "http://\(host.contains(":") ? "[\(host)]" : host):\(port)"
    }
}

public enum NetworkTransport: Equatable, Codable, Sendable {
    case tunnel([String])
    case systemHTTPS(ProxyEndpoint)

    public var summary: String {
        switch self {
        case .tunnel: return "系统隧道"
        case .systemHTTPS(let endpoint): return "系统 HTTPS 代理 · \(endpoint.host):\(endpoint.port)"
        }
    }

    public func cliEnvironment(from environment: [String: String]) -> [String: String] {
        var result = environment
        for key in ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY",
                    "http_proxy", "https_proxy", "all_proxy", "no_proxy"] {
            result.removeValue(forKey: key)
        }
        if case .systemHTTPS(let endpoint) = self {
            for key in ["HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy"] { result[key] = endpoint.url }
        }
        return result
    }

    public func requiresProcessRestart(after previous: NetworkTransport) -> Bool {
        guard self != previous else { return false }
        if case .tunnel = self, case .tunnel = previous { return false }
        return true
    }
}

public enum ProxyConfiguration: Equatable {
    case none
    case https(ProxyEndpoint)
    case unsupported(String)
}

public enum ProxyReachability: Equatable {
    case reachable
    case refused
    case unavailable
}

public struct NetworkInspection: Equatable {
    public let health: LocalHealth
    public let transport: NetworkTransport?
    /// The system HTTPS proxy and the routed UDP path can coexist.
    public let udpTransport: NetworkTransport?

    public init(health: LocalHealth, transport: NetworkTransport? = nil, udpTransport: NetworkTransport? = nil) {
        self.health = health
        self.transport = transport
        self.udpTransport = udpTransport ?? transport
    }
}

public enum SystemProxyParser {
    public static let protectedHosts = [
        "www.cloudflare.com",
        "challenges.cloudflare.com",
        "claude.ai",
        "claude.com",
        "api.anthropic.com",
        "anthropic.com",
        "claudeusercontent.com",
        "platform.claude.com",
    ]

    private static func enabled(_ value: Any?) -> Bool { (value as? NSNumber)?.intValue == 1 }

    private static func conflict(on device: String, key: String, global: [String: Any]) -> String {
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]
        let interface = interfaces?.first { SCNetworkInterfaceGetBSDName($0) as String? == device }
        let name = interface.flatMap { SCNetworkInterfaceGetLocalizedDisplayName($0) as String? }
            .map { "\($0)（\(device)）" } ?? device
        let difference: String
        switch key {
        case "HTTPSEnable":
            difference = enabled(global[key]) ? "未开启 HTTPS 代理，系统代理已开启" : "已开启 HTTPS 代理，系统代理未开启"
        case "HTTPSProxy": difference = "的 HTTPS 代理地址与系统设置不同"
        case "HTTPSPort": difference = "的 HTTPS 代理端口与系统设置不同"
        case "SOCKSEnable": difference = "的 SOCKS 代理开关与系统设置不同"
        case "ExceptionsList": difference = "的代理忽略列表与系统设置不同"
        default: difference = "的自动代理设置与系统设置不同"
        }
        return "\(name) \(difference)。请在「系统设置 → 网络」中统一各网卡的代理和忽略列表。"
    }

    public static func parse(_ values: [String: Any]) -> ProxyConfiguration {
        if enabled(values["ProxyAutoConfigEnable"]) || enabled(values["ProxyAutoDiscoveryEnable"]) {
            return .unsupported("检测到自动代理，无法确认 Claude 的连接。请使用系统 HTTPS 代理或全局隧道。")
        }
        if let scoped = values["__SCOPED__"] as? [String: [String: Any]] {
            for (device, configuration) in scoped.sorted(by: { $0.key < $1.key }) {
                let keys = ["HTTPSEnable", "HTTPSProxy", "HTTPSPort", "SOCKSEnable", "ProxyAutoConfigEnable", "ProxyAutoDiscoveryEnable", "ExceptionsList"]
                for key in keys {
                    let scopedValue = configuration[key] ?? (key.hasSuffix("Enable") ? 0 : "")
                    let globalValue = values[key] ?? (key.hasSuffix("Enable") ? 0 : "")
                    if !NSDictionary(dictionary: [key: scopedValue]).isEqual(to: [key: globalValue]) {
                        return .unsupported(conflict(on: device, key: key, global: values))
                    }
                }
            }
        }
        if enabled(values["HTTPSEnable"]) {
            guard let host = values["HTTPSProxy"] as? String, let port = values["HTTPSPort"] as? NSNumber,
                  let endpoint = ProxyEndpoint(host: host, port: port.intValue) else {
                return .unsupported("请检查系统 HTTPS 代理的地址和端口")
            }
            let exceptions: [String]
            if let rawExceptions = values["ExceptionsList"] {
                guard let list = rawExceptions as? [String] else {
                    return .unsupported("系统代理忽略列表格式有误，请检查其中的地址")
                }
                exceptions = list
            } else {
                exceptions = []
            }
            for exception in exceptions {
                let pattern = exception.lowercased().trimmingCharacters(in: .whitespaces)
                if pattern == "<local>" { continue }
                if IPAddress.isBypassAddressPattern(pattern) {
                    if IPAddress.isSafeLocalBypass(pattern) { continue }
                    return .unsupported("系统代理忽略列表中有公网或无法识别的地址，请检查列表")
                }
                // Some clients interpret wildcards more broadly than CFNetwork. Keep
                // conservative overlap checks for protected targets, not unrelated hosts.
                let escaped = NSRegularExpression.escapedPattern(for: pattern).replacingOccurrences(of: "\\*", with: ".*")
                let expression = "^\(escaped)$"
                if protectedHosts.contains(where: { $0.range(of: expression, options: .regularExpression) != nil
                    || (pattern.hasPrefix(".") && ($0.hasSuffix(pattern) || $0 == String(pattern.dropFirst())))
                    || pattern.hasSuffix(".claude.ai") || pattern.hasSuffix(".anthropic.com")
                    || pattern.hasSuffix(".claude.com") || pattern.hasSuffix(".claudeusercontent.com") }) {
                    return .unsupported("代理忽略列表可能让 Claude 或出口检测绕过代理，请移除相关域名")
                }
            }
            for host in protectedHosts {
                let url = URL(string: "https://\(host)/")!
                let proxies = CFNetworkCopyProxiesForURL(url as CFURL, values as CFDictionary)
                    .takeRetainedValue() as? [[String: Any]]
                guard let selected = proxies?.first,
                      selected[kCFProxyTypeKey as String] as? String == kCFProxyTypeHTTPS as String,
                      let selectedHost = selected[kCFProxyHostNameKey as String] as? String,
                      let selectedPort = selected[kCFProxyPortNumberKey as String] as? NSNumber,
                      ProxyEndpoint(host: selectedHost, port: selectedPort.intValue) == endpoint else {
                    return .unsupported("\(host) 未使用当前 HTTPS 代理，请检查代理忽略列表")
                }
            }
            return .https(endpoint)
        }
        if enabled(values["SOCKSEnable"]) {
            return .unsupported("当前只开启了 SOCKS 代理，请启用系统 HTTPS 代理或全局隧道")
        }
        if enabled(values["HTTPEnable"]) {
            return .unsupported("当前只开启了 HTTP 代理，请同时启用 HTTPS 代理或全局隧道")
        }
        return .none
    }
}

private final class ConnectionOutcome {
    private let lock = NSLock()
    private var value: ProxyReachability = .unavailable

    func set(_ result: ProxyReachability) {
        lock.lock()
        value = result
        lock.unlock()
    }

    func get() -> ProxyReachability {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

public enum LocalInspector {
    public static func routeInterface(from output: String) -> String? {
        output.components(separatedBy: .newlines)
            .first { $0.trimmingCharacters(in: .whitespaces).hasPrefix("interface:") }?
            .components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces)
    }

    public static func isTunnel(_ interface: String) -> Bool {
        interface.range(of: "^(utun|tun|ppp|ipsec|wg)[0-9]+$", options: .regularExpression) != nil
    }

    public static func evaluate(proxy: ProxyConfiguration, routes: [String?], interfaces: Set<String>?,
                                reachability: (ProxyEndpoint) -> ProxyReachability) -> NetworkInspection {
        let resolved = routes.compactMap { $0 }
        let routesKnown = routes.count >= 2 && resolved.count == routes.count && !resolved.contains("")
        let interfacesPresent = interfaces.map { resolved.allSatisfy($0.contains) } ?? false
        let tunnel: [String] = routesKnown && interfacesPresent && resolved.allSatisfy(isTunnel)
            ? Array(Set(resolved)).sorted() : []
        switch proxy {
        case .unsupported(let reason): return NetworkInspection(health: .unknown(reason))
        case .https(let endpoint):
            switch reachability(endpoint) {
            case .refused: return NetworkInspection(health: .unsafe("无法连接系统 HTTPS 代理，代理软件可能已关闭"))
            case .unavailable: return NetworkInspection(health: .unknown("暂时连不上代理，正在重试（不影响已运行的 Claude）"))
            case .reachable:
                let transport = NetworkTransport.systemHTTPS(endpoint)
                if !tunnel.isEmpty {
                    let label = "HTTPS 代理 + TUN（\(tunnel.joined(separator: "、"))） · \(endpoint.host):\(endpoint.port)"
                    return NetworkInspection(health: .healthy(interface: label), transport: transport, udpTransport: .tunnel(tunnel))
                }
                return NetworkInspection(health: .healthy(interface: transport.summary), transport: transport)
            }
        case .none:
            guard interfaces != nil, routesKnown else {
                return NetworkInspection(health: .unknown("暂时无法确认网络连接，正在重试（不影响已运行的 Claude）"))
            }
            guard interfacesPresent else {
                return NetworkInspection(health: .unknown("网络连接正在变化，等待重新检测"))
            }
            guard !tunnel.isEmpty else {
                return NetworkInspection(health: .unsafe("未检测到代理或全局隧道，当前可能为直连，请开启代理软件"))
            }
            let transport = NetworkTransport.tunnel(tunnel)
            return NetworkInspection(health: .healthy(interface: transport.summary), transport: transport)
        }
    }

    public static func currentConnection() async -> NetworkInspection {
        let work = Task.detached { inspectConnection() }
        return await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
    }

    public static func inspectConnection() -> NetworkInspection {
        guard let values = SCDynamicStoreCopyProxies(nil) as? [String: Any] else {
            return NetworkInspection(health: .unknown("无法读取系统代理设置，请重新检测"))
        }
        let proxy = SystemProxyParser.parse(values)
        if case .unsupported(let reason) = proxy { return NetworkInspection(health: .unknown(reason)) }
        // Numeric route lookups read the kernel routing table without sending packets.
        let routes = ["1.1.1.1", "8.8.8.8"].map { destination -> String? in
            let result = Command.run("/sbin/route", ["-n", "get", destination], timeout: 0.5)
            return result.status == 0 ? routeInterface(from: result.output) : nil
        }
        let interfaces = Set(routes.compactMap { $0 }.filter { if_nametoindex($0) != 0 })
        return evaluate(proxy: proxy, routes: routes, interfaces: interfaces, reachability: checkEndpoint)
    }

    public static func checkEndpoint(_ endpoint: ProxyEndpoint) -> ProxyReachability {
        let outcome = ConnectionOutcome()
        let semaphore = DispatchSemaphore(value: 0)
        let connection = NWConnection(host: NWEndpoint.Host(endpoint.host),
                                      port: NWEndpoint.Port(rawValue: UInt16(endpoint.port))!, using: .tcp)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: outcome.set(.reachable); semaphore.signal()
            case .failed(let error), .waiting(let error):
                if case .posix(let code) = error, code == .ECONNREFUSED { outcome.set(.refused) }
                semaphore.signal()
            default: break
            }
        }
        connection.start(queue: DispatchQueue(label: "mori.proxy-probe"))
        defer { connection.cancel() }
        let end = DispatchTime.now() + 2
        while !Task.isCancelled && DispatchTime.now() < end {
            if semaphore.wait(timeout: min(end, DispatchTime.now() + .milliseconds(100))) == .success { return outcome.get() }
        }
        return .unavailable
    }
}
