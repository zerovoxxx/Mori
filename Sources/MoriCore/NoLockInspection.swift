import Foundation
import SystemConfiguration

public enum NoLockLevel: String, Codable, CaseIterable, Sendable {
    case pass, warning, failure, unknown, info
}

/// A deliberately selected diagnostic value, never raw preferences or credentials.
public struct NoLockCheck: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let level: NoLockLevel
    public let summary: String
    public let detail: String

    public init(id: String, title: String, level: NoLockLevel, summary: String, detail: String = "") {
        self.id = id
        self.title = title
        self.level = level
        self.summary = summary
        self.detail = detail
    }
}

public struct NoLockReport: Codable, Equatable, Sendable {
    public let checkedAt: Date
    public let checks: [NoLockCheck]

    public init(checkedAt: Date = Date(), checks: [NoLockCheck]) {
        self.checkedAt = checkedAt
        self.checks = checks
    }

    public var overallLevel: NoLockLevel {
        for level: NoLockLevel in [.failure, .unknown, .warning] where checks.contains(where: { $0.level == level }) {
            return level
        }
        return checks.contains(where: { $0.level == .pass }) ? .pass : .unknown
    }

    public var summary: String {
        switch overallLevel {
        case .failure: return "发现不符合 NoLock 约定的项目"
        case .unknown: return "部分项目暂时无法确认"
        case .warning: return "检查完成，有需要留意的项目"
        case .pass: return "本次检查符合 NoLock 约定"
        case .info: return "检查信息"
        }
    }
}

struct NoLockNetworkService: Equatable {
    let name: String
    let device: String
    let disabled: Bool
}

struct NoLockSnapshot {
    var configuration: [String: Any]?
    var configurationError: String?
    var services: [NoLockNetworkService]?
    var serviceDNS: [String: [String]?] = [:]
    var proxy: ProxyConfiguration?
    var endpointReachability: ProxyReachability = .unavailable
    var interfaces: Set<String>?
    var routes: [String?] = []
    var coreRunning: Bool?
}

/// NoLock-specific display diagnostics. This does not participate in MoriPolicy.
public enum NoLockInspector {
    public static let expectedCardDNS = ["1.1.1.1", "1.0.0.1"]

    public static func inspect(includeNetwork: Bool = true) async -> NoLockReport {
        let task = Task.detached(priority: .utility) { collect() }
        let local = await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
        var checks = evaluate(local.snapshot)
        if includeNetwork, !Task.isCancelled {
            checks += await NoLockNetworkInspector.inspect(transport: local.transport)
        }
        return NoLockReport(checks: checks)
    }

    static func configuration(from output: String) -> [String: Any]? {
        guard output.utf8.count <= 1_048_576,
              let value = try? JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
              !value.isEmpty else { return nil }
        return value
    }

    static func physicalServices(from output: String) -> [NoLockNetworkService] {
        var result: [NoLockNetworkService] = []
        var pending: (name: String, disabled: Bool)?
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.range(of: "^\\([0-9]+\\) ", options: .regularExpression) != nil,
               let end = line.firstIndex(of: ")") {
                let name = String(line[line.index(after: end)...]).trimmingCharacters(in: .whitespaces)
                pending = (name.hasPrefix("*") ? String(name.dropFirst()) : name, name.hasPrefix("*"))
                continue
            }
            guard let service = pending, line.hasPrefix("(Hardware Port: "),
                  let separator = line.range(of: ", Device: ") else { continue }
            let hardware = String(line.dropFirst("(Hardware Port: ".count).prefix(upTo: separator.lowerBound))
            let device = String(line[separator.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: ") "))
            let physical = hardware.localizedCaseInsensitiveContains("ethernet")
                || hardware.localizedCaseInsensitiveContains("wi-fi")
                || hardware.localizedCaseInsensitiveContains("wi fi")
                || hardware.localizedCaseInsensitiveContains("lan")
            if physical, !hardware.localizedCaseInsensitiveContains("bridge"),
               device.range(of: "^en[0-9]+$", options: .regularExpression) != nil,
               !service.name.isEmpty, service.name.utf8.count <= 256,
               !result.contains(where: { $0.name == service.name }) {
                result.append(NoLockNetworkService(name: service.name, device: device, disabled: service.disabled))
            }
            pending = nil
        }
        return result
    }

    static func dnsServers(from output: String) -> [String]? {
        let lines = output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if lines.count == 1, lines[0].hasPrefix("There aren't any DNS Servers set on ") { return [] }
        guard !lines.isEmpty, lines.count <= 32, lines.allSatisfy({ IPAddress.normalized($0) != nil }) else { return nil }
        return lines
    }

    static func evaluate(_ snapshot: NoLockSnapshot) -> [NoLockCheck] {
        var checks: [NoLockCheck] = []
        if let running = snapshot.coreRunning {
            checks.append(check("core-process", "NoLock 核心进程", running ? .pass : .failure,
                                running ? "发现正在运行的 NoLock 核心" : "未发现 NoLock 核心进程",
                                "只读取可执行文件名称，不读取进程参数、节点或订阅。"))
        } else {
            checks.append(check("core-process", "NoLock 核心进程", .unknown, "无法读取进程状态"))
        }
        let config = snapshot.configuration
        if config == nil {
            checks.append(check("config-read", "NoLock 配置读取", .unknown,
                                snapshot.configurationError ?? "无法读取 NoLock 设置",
                                "只读取 com.noapp 的 flutter.config；未取得配置时不能判断为通过。"))
        }
        let network = config?["networkProps"] as? [String: Any]
        let patch = config?["patchClashConfig"] as? [String: Any]
        let tun = patch?["tun"] as? [String: Any]
        let dns = patch?["dns"] as? [String: Any]
        checks.append(flag("system-proxy-setting", "System proxy 开关", value: network?["systemProxy"] as? Bool,
                           enabled: "已开启（必需）", disabled: "已关闭；本页要求与 TUN 同时开启"))
        checks.append(systemProxyCheck(snapshot, expectedPort: integer(patch?["mixed-port"])))
        checks.append(flag("tun-setting", "TUN 开关", value: tun?["enable"] as? Bool,
                           enabled: "已开启（必需）", disabled: "已关闭；本页要求与 System proxy 同时开启"))
        checks.append(tunnelCheck(snapshot))
        checks.append(flag("dns-override", "DNS 复写", value: config?["overrideDns"] as? Bool,
                           enabled: "已开启", disabled: "未开启，订阅中的 DNS 可能优先"))
        checks.append(flag("dns-enabled", "NoLock DNS 服务设置", value: dns?["enable"] as? Bool,
                           enabled: "已启用", disabled: "未启用"))
        if let mode = dns?["enhanced-mode"] as? String {
            checks.append(check("dns-mode", "DNS 解析模式", mode == "redir-host" ? .pass : .warning,
                                mode == "redir-host" ? "redir-host（符合当前约定）" : "与当前约定的 redir-host 不同",
                                "模式改变会改变域名与目标地址的处理方式；本检查不会自动修复。"))
        } else { checks.append(check("dns-mode", "DNS 解析模式", .unknown, "未取得解析模式")) }
        checks.append(mainDNSCheck(dns?["nameserver"]))
        checks.append(policyCheck(dns?["nameserver-policy"]))
        if let respectsRules = dns?["respect-rules"] as? Bool {
            checks.append(check("dns-routing", "DNS 出站规则", respectsRules ? .pass : .warning,
                                respectsRules ? "respect-rules 已开启" : "respect-rules 未开启，需核对每项 DNS 的出站",
                                "当前约定让网站 DNS 连接遵守 NoLock 分流规则；URL 上的 #RULES 也能单独指定此行为。"))
        } else { checks.append(check("dns-routing", "DNS 出站规则", .unknown, "未取得 respect-rules 设置")) }
        if let fallback = dns?["fallback"] as? [String] {
            let matches = fallback.allSatisfy(isCloudflareDoH)
            checks.append(check("dns-fallback", "后备 DNS", matches ? .pass : .warning,
                                fallback.isEmpty ? "没有额外后备 DNS" : (matches ? "后备上游仍为 Cloudflare DoH" : "存在其他后备上游，可能影响部分解析"),
                                "后备解析同样可能参与查询；没有只检查主 DNS 就忽略后备上游。"))
        } else { checks.append(check("dns-fallback", "后备 DNS", .unknown, "无法读取后备 DNS 设置")) }
        checks.append(bootstrapCheck(id: "default-nameserver", title: "Default nameserver · DNS 引导", value: dns?["default-nameserver"]))
        checks.append(bootstrapCheck(id: "proxy-nameserver", title: "Proxy nameserver · 节点引导", value: dns?["proxy-server-nameserver"]))
        if let servers = dns?["direct-nameserver"] as? [String] {
            checks.append(check("direct-nameserver", "直连网站 DNS", servers.isEmpty ? .pass : .warning,
                                servers.isEmpty ? "跟随主 DNS 与域名策略" : "另行配置，需核对其解析路径",
                                servers.isEmpty ? "没有独立的 direct-nameserver 覆盖主 DNS。" : "单独的直连 DNS 可能改变部分网站的解析服务商。"))
        } else { checks.append(check("direct-nameserver", "直连网站 DNS", .unknown, "未取得直连 DNS 设置")) }
        if let services = snapshot.services, !services.isEmpty {
            let deviceCounts = Dictionary(grouping: services, by: \.device).mapValues(\.count)
            for service in services {
                let baseID = "nic-dns-" + service.device
                // Multiple network services may share the same physical port. Encode the
                // full service name rather than using order or Swift's randomized hash.
                let id = deviceCounts[service.device, default: 0] > 1
                    ? baseID + "-service-" + service.name.utf8.map { String(format: "%02x", $0) }.joined()
                    : baseID
                guard let entry = snapshot.serviceDNS[service.name], let servers = entry else {
                    checks.append(check(id, service.name + " · 网卡 DNS", .unknown, "无法读取 DNS 设置"))
                    continue
                }
                let expected = Set(expectedCardDNS)
                let normalized = Set(servers.compactMap(IPAddress.normalized))
                let matches = normalized == expected
                checks.append(check(id, service.name + " · 网卡 DNS", matches ? .pass : .failure,
                                    matches ? "1.1.1.1、1.0.0.1" : (servers.isEmpty ? "自动获取；不符合当前固定 DNS 约定" : servers.joined(separator: "、") + "（不符合约定）"),
                                    "接口 \(service.device)\(service.disabled ? "（网络服务已停用）" : "")。保存的网卡地址不单独证明 DoH 或实际 DNS 出口。"))
            }
        } else {
            checks.append(check("nic-dns", "物理网卡 DNS", .unknown, "无法确认 Wi-Fi／有线网络服务",
                                "根据 Hardware Port 识别物理网卡，未把虚拟桥接或 TUN 当作物理网卡。"))
        }
        checks.append(check("campus-mode", "校内网模式与 DNS 复写／Hosts", .info, "组合联动已实测",
                            "已实测：校内网模式是组合开关，至少联动 Override DNS（DNS 复写）与 Use hosts；关闭校内网模式会同时关闭这两项。校内网模式不能与 DNS 复写等同。当前没有独立、可靠的校内网状态来源，本页不据此推断其当前开关，也不会切换任何开关。"))
        return checks
    }

    private static func mainDNSCheck(_ value: Any?) -> NoLockCheck {
        guard let servers = value as? [String], !servers.isEmpty else {
            return check("main-dns", "网站主 DNS", .unknown, "未取得有效的主 DNS 列表")
        }
        let valid = servers.allSatisfy(isCloudflareDoH)
        return check("main-dns", "网站主 DNS", valid ? .pass : .failure,
                     valid ? "Cloudflare DoH" : "包含非 Cloudflare DoH 的主上游",
                     valid ? "保存的主 DNS 使用 Cloudflare HTTPS 解析地址；这不单独证明核心当前使用这些设置或实际 DNS 出口。" : "本页检查当前约定，不输出未知 URL，以免暴露自定义解析器凭据。")
    }

    static func isCloudflareDoH(_ value: String) -> Bool {
        guard let url = URLComponents(string: value), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.path == "/dns-query",
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased(),
              ["1.1.1.1", "1.0.0.1", "cloudflare-dns.com", "one.one.one.one"].contains(host) else { return false }
        let fragment = url.fragment?.lowercased() ?? ""
        return !fragment.contains("skip-cert-verify=true") && !fragment.contains("skip-cert-verify=1")
    }

    private static func policyCheck(_ value: Any?) -> NoLockCheck {
        guard let policies = value as? [String: Any] else {
            return check("dns-policy", "域名 DNS 策略", .unknown, "无法读取域名策略")
        }
        let chinaResolvers: Set<String> = ["https://223.5.5.5/dns-query#DIRECT", "https://223.6.6.6/dns-query#DIRECT"]
        var hasChinaPolicy = false
        var privateExceptions = 0
        for (pattern, value) in policies {
            let servers: [String]
            if let string = value as? String { servers = [string] }
            else if let strings = value as? [String], !strings.isEmpty { servers = strings }
            else { return check("dns-policy", "域名 DNS 策略", .unknown, "包含无法识别的域名策略") }
            for server in servers {
                if isCloudflareDoH(server) { continue }
                if pattern == "geosite:cn", chinaResolvers.contains(server) {
                    hasChinaPolicy = true
                    continue
                }
                if isPrivateDNS(server) { privateExceptions += 1; continue }
                return check("dns-policy", "域名 DNS 策略", .warning, "存在其他解析上游覆盖主 DNS",
                             "域名策略优先于主 DNS；请在 NoLock 内核对，未输出自定义域名或 URL。")
            }
        }
        if hasChinaPolicy, privateExceptions == 0 {
            return check("dns-policy", "域名 DNS 策略", .pass, "中国域名使用阿里 DoH · DIRECT（符合约定）",
                         "geosite:cn 使用允许的阿里 HTTPS 解析地址；其他策略仍按原约定检查。本项只核对保存配置，不证明实际 DNS 出口。")
        }
        return check("dns-policy", "域名 DNS 策略", privateExceptions == 0 ? .pass : .warning,
                     privateExceptions == 0 ? "域名策略使用 Cloudflare DoH" : "另有 \(privateExceptions) 项私网 DNS 策略，需核对匹配范围",
                     "私网 DNS 地址不能单独证明该策略只匹配内网域名。本页保留配置、不输出自定义域名，请在 NoLock 中核对企业／局域网例外。")
    }

    private static func bootstrapCheck(id: String, title: String, value: Any?) -> NoLockCheck {
        guard let servers = value as? [String], !servers.isEmpty else {
            return check(id, title, .unknown, "未取得独立的引导 DNS 列表")
        }
        let expected = Set(["https://223.5.5.5/dns-query#DIRECT", "https://223.6.6.6/dns-query#DIRECT"])
        let approved = Set(servers) == expected
        let encrypted = servers.allSatisfy { value in
            guard let url = URLComponents(string: value), url.scheme?.lowercased() == "https",
                  url.user == nil, url.password == nil, let host = url.host,
                  ["223.5.5.5", "223.6.6.6"].contains(host), url.path == "/dns-query" else { return false }
            return !(url.fragment?.lowercased().contains("skip-cert-verify") ?? false)
        }
        return check(id, title, approved && encrypted ? .pass : .warning,
                     approved && encrypted ? "阿里 DoH · DIRECT（符合已验证的引导约定）" : "引导设置与当前约定不同，需核对可达性",
                     id == "proxy-nameserver"
                        ? "仅用于代理节点域名。DIRECT 指不经过代理，HTTPS 仍加密；服务商可看到收到的节点查询和来源 IP。这不等于所有网站交给国内 DNS。"
                        : "用于解析 DNS 服务器自身域名。当前主 DoH 使用 IP 地址，无需为该 IP 再做域名引导；保留独立可达引导以避免启动依赖循环。")
    }

    private static func systemProxyCheck(_ snapshot: NoLockSnapshot, expectedPort: Int?) -> NoLockCheck {
        guard let proxy = snapshot.proxy else { return check("system-proxy-live", "系统代理实际状态", .unknown, "无法读取 macOS 系统代理") }
        switch proxy {
        case .none:
            return check("system-proxy-live", "系统代理实际状态", .failure, "未启用系统 HTTPS 代理",
                         "即使 TUN 可用，本页仍要求 System proxy 与 TUN 同时开启；不会自动切换。")
        case .unsupported:
            return check("system-proxy-live", "系统代理实际状态", .unknown, "系统代理配置无法明确确认",
                         "PAC、冲突的按网卡设置、目标绕过规则或不完整的 HTTPS 代理需要另行核对。")
        case .https(let endpoint):
            guard ["127.0.0.1", "localhost", "::1"].contains(endpoint.host), let expectedPort else {
                return check("system-proxy-live", "系统代理实际状态", .unknown, "无法确认代理属于 NoLock")
            }
            guard endpoint.port == expectedPort else {
                return check("system-proxy-live", "系统代理实际状态", .failure, "系统代理端口与 NoLock 不一致")
            }
            switch snapshot.endpointReachability {
            case .reachable:
                return check("system-proxy-live", "系统代理实际状态", .pass, "本机 NoLock HTTPS 代理可连接",
                             "已核对 macOS 当前代理与 NoLock 端口；本机端口可达不单独证明公网出口正确。")
            case .refused: return check("system-proxy-live", "系统代理实际状态", .failure, "NoLock 代理端口拒绝连接")
            case .unavailable: return check("system-proxy-live", "系统代理实际状态", .unknown, "NoLock 代理端口暂时不可达")
            }
        }
    }

    private static func tunnelCheck(_ snapshot: NoLockSnapshot) -> NoLockCheck {
        guard let interfaces = snapshot.interfaces, snapshot.routes.count == 2,
              snapshot.routes.allSatisfy({ $0 != nil }),
              snapshot.routes.compactMap({ $0 }).allSatisfy(interfaces.contains) else {
            return check("tun-live", "TUN 实际路径", .unknown, "无法完整确认采样路由与接口")
        }
        let routes = snapshot.routes.compactMap { $0 }
        let tunnelRoutes = routes.filter(LocalInspector.isTunnel)
        guard !tunnelRoutes.isEmpty else {
            return check("tun-live", "TUN 实际路径", .warning, "采样目标未经过隧道，需核对分流",
                         "存在 TUN 开关不代表所有连接已接管；合法 DIRECT 分流也可能产生此结果，未直接判为 DNS 泄露。")
        }
        let detail = "两条采样路由：\(routes.joined(separator: "、"))。这是采样证据，不代表所有应用、IPv6 或域名均经过同一路径。"
        return check("tun-live", "TUN 实际路径", tunnelRoutes.count == routes.count ? .pass : .warning,
                     tunnelRoutes.count == routes.count ? "采样路由经过系统隧道" : "部分采样经过隧道，存在分流", detail)
    }

    private static func isPrivateDNS(_ value: String) -> Bool {
        guard let normalized = IPAddress.normalized(value) else { return false }
        if normalized == "::1" || normalized.lowercased().hasPrefix("fc") || normalized.lowercased().hasPrefix("fd") { return true }
        let octets = normalized.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return false }
        return octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168) || octets[0] == 127
    }

    private static func flag(_ id: String, _ title: String, value: Bool?, enabled: String, disabled: String) -> NoLockCheck {
        guard let value else { return check(id, title, .unknown, "未取得有效的开关状态") }
        return check(id, title, value ? .pass : .failure, value ? enabled : disabled)
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, (1...65535).contains(number.intValue) else { return nil }
        return number.intValue
    }

    private static func check(_ id: String, _ title: String, _ level: NoLockLevel, _ summary: String, _ detail: String = "") -> NoLockCheck {
        NoLockCheck(id: id, title: title, level: level, summary: summary, detail: detail)
    }

    private static func collect() -> (snapshot: NoLockSnapshot, transport: NetworkTransport?) {
        var snapshot = NoLockSnapshot()
        // Read exactly one preference key. Other com.noapp keys can contain credentials.
        let configResult = Command.run("/usr/bin/defaults", ["read", "com.noapp", "flutter.config"])
        if configResult.status == 0, let value = configuration(from: configResult.output) {
            snapshot.configuration = value
        } else { snapshot.configurationError = "NoLock 配置不可读或格式无效" }
        let servicesResult = Command.run("/usr/sbin/networksetup", ["-listnetworkserviceorder"])
        if servicesResult.status == 0 {
            let services = physicalServices(from: servicesResult.output)
            snapshot.services = services
            for service in services.prefix(32) {
                if Task.isCancelled { break }
                let result = Command.run("/usr/sbin/networksetup", ["-getdnsservers", service.name])
                let servers = result.status == 0 ? dnsServers(from: result.output) : nil
                snapshot.serviceDNS.updateValue(servers, forKey: service.name)
            }
        }
        if Task.isCancelled { return (snapshot, nil) }
        if let values = SCDynamicStoreCopyProxies(nil) as? [String: Any] {
            snapshot.proxy = SystemProxyParser.parse(values)
            if case .https(let endpoint)? = snapshot.proxy,
               ["127.0.0.1", "localhost", "::1"].contains(endpoint.host) {
                snapshot.endpointReachability = LocalInspector.checkEndpoint(endpoint)
            }
        }
        let interfaces = Command.run("/sbin/ifconfig", ["-l"])
        if interfaces.status == 0 { snapshot.interfaces = Set(interfaces.output.split(whereSeparator: { $0.isWhitespace }).map(String.init)) }
        snapshot.routes = ["1.1.1.1", "8.8.8.8"].map { address in
            let result = Command.run("/sbin/route", ["-n", "get", address])
            return result.status == 0 ? LocalInspector.routeInterface(from: result.output) : nil
        }
        let processResult = Command.run("/bin/ps", ["-axo", "comm="])
        if processResult.status == 0 {
            snapshot.coreRunning = processResult.output.components(separatedBy: .newlines).contains {
                $0.trimmingCharacters(in: .whitespaces).hasSuffix("/Nolock.app/Contents/MacOS/NolockCore")
            }
        }
        let transport: NetworkTransport?
        if let proxy = snapshot.proxy {
            transport = LocalInspector.evaluate(proxy: proxy, routes: snapshot.routes, interfaces: snapshot.interfaces,
                                               reachability: { _ in snapshot.endpointReachability }).transport
        } else { transport = nil }
        return (snapshot, transport)
    }
}
