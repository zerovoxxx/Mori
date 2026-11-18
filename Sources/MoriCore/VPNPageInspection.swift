import Foundation

public enum VPNPageClient: String, Equatable {
    case noLock, akClash, other, unknown
    public var name: String {
        switch self {
        case .noLock: return "NoLock"
        case .akClash: return "AKClash"
        case .other: return "其他程序"
        case .unknown: return "未确认客户端"
        }
    }
}
enum VPNPageRole: String, Equatable { case gui, core, other }

/// Only selected process evidence; never arguments, credentials or installation markers.
struct VPNPageInstance: Equatable {
    var pid: Int32
    var started: UInt64
    var path: String
    var client: VPNPageClient
    var role: VPNPageRole
}

struct VPNPageIdentity: Equatable {
    var instances: [VPNPageInstance] = []
    var enumerationComplete = true
    var owners: [VPNPageInstance] = []
    var ownershipKnown = false
    var selectedHost: String?
    var tunnelListeners: [Int32: Set<String>] = [:]

    func instances(_ client: VPNPageClient, _ role: VPNPageRole) -> [VPNPageInstance] {
        instances.filter { $0.client == client && $0.role == role }
    }
    var conflict: Bool {
        let cores = instances.filter { [.noLock, .akClash].contains($0.client) && $0.role == .core }
        return cores.count > 1 || owners.count > 1
            || (cores.count == 1 && owners.contains { $0 != cores[0] })
    }
    var uncertain: Bool { !enumerationComplete || (instances + owners).contains { $0.client == .unknown } }
    var client: VPNPageClient? {
        guard !uncertain, !conflict else { return nil }
        let cores = instances.filter { [.noLock, .akClash].contains($0.client) && $0.role == .core }
        return cores.count == 1 ? cores[0].client : nil
    }
    func owns(_ client: VPNPageClient) -> Bool {
        ownershipKnown && owners.count == 1 && owners[0].client == client && owners[0].role == .core
            && instances.contains(owners[0])
    }
}

/// Includes microsecond process starts and ownership, even when transport stays at 7892.
public struct VPNPageRevision: Equatable {
    var identity: VPNPageIdentity
    var proxy: ProxyConfiguration?
    var reachability: ProxyReachability
    var interfaces: Set<String>?
    var routes: [String?]

}

public enum VPNPageState: String {
    case active, inactive, residue, starting, coreOnly, unknown, conflict, stale
}

public struct VPNPageReport {
    public let checkedAt: Date
    public let savedCheckedAt: Date?
    public let client: VPNPageClient?
    public let state: VPNPageState
    public let liveChecks: [NoLockCheck]
    public let savedChecks: [NoLockCheck]
    public let networkChecks: [NoLockCheck]
    public let revision: VPNPageRevision
    public var checks: [NoLockCheck] { liveChecks + savedChecks + networkChecks }
    public var physicalDNSChecks: [NoLockCheck] { savedChecks.filter { $0.id.hasPrefix("nic-dns") } }
    public var configurationChecks: [NoLockCheck] { savedChecks.filter { !$0.id.hasPrefix("nic-dns") } }
    public var overallLevel: NoLockLevel {
        switch state {
        case .inactive: return .info
        case .residue, .starting, .coreOnly, .conflict, .stale: return .warning
        case .unknown: return .unknown
        case .active: return NoLockReport(checks: checks).overallLevel
        }
    }
    public var bothClientsRunning: Bool {
        !revision.identity.instances(.noLock, .core).isEmpty && !revision.identity.instances(.akClash, .core).isEmpty
    }
    public var summary: String {
        switch state {
        case .inactive: return "未检测到运行中的代理客户端"
        case .residue: return "未检测到客户端核心；发现不可用的本机代理设置"
        case .starting: return "客户端已启动，核心尚未就绪"
        case .coreOnly: return "发现 NoLock 核心，GUI 未检出"
        case .unknown: return "部分状态未确认"
        case .conflict:
            if bothClientsRunning {
                return "检测到 NoLock 与 AKClash 同时运行"
            }
            return "检测到多核心实例或监听归属冲突"
        case .stale: return "正在重新识别代理客户端"
        case .active:
            switch overallLevel {
            case .pass: return "本次检查符合 \(client?.name ?? "当前客户端") 约定"
            case .failure: return "发现不符合 \(client?.name ?? "当前客户端") 约定的项目"
            case .unknown: return "部分项目暂时无法确认"
            case .warning: return "检查完成，有需要留意的项目"
            case .info: return "检查信息"
            }
        }
    }
    public var liveCounts: [NoLockLevel: Int] {
        Dictionary(grouping: liveChecks + networkChecks, by: \.level).mapValues(\.count)
    }
}

/// Opaque outside MoriCore: page consumers can compare revisions, not access raw preferences.
public struct VPNPageSample {
    public static var unconfirmed: VPNPageSample {
        VPNPageSample(local: NoLockSnapshot(), identity: VPNPageIdentity(enumerationComplete: false))
    }
    var local: NoLockSnapshot
    var identity: VPNPageIdentity
    public var revision: VPNPageRevision {
        VPNPageRevision(identity: identity, proxy: local.proxy, reachability: local.endpointReachability,
                        interfaces: local.interfaces, routes: local.routes)
    }
}

/// Opaque NoLock-only saved settings, collected through the same local serial lane.
public struct VPNPageSavedSettings {
    var snapshot: NoLockSnapshot
    public static var unavailable: VPNPageSavedSettings { VPNPageSavedSettings(snapshot: NoLockSnapshot()) }
}

/// GUI-only contract. The legacy CLI inspector and network implementation remain unchanged.
public enum VPNPageInspector {
    public static func sample() async -> VPNPageSample { await VPNPageCollector.sample() }
    public static func localReport(_ sample: VPNPageSample) -> VPNPageReport {
        evaluate(local: sample.local, identity: sample.identity, includeSaved: false)
    }
    public static func savedSettings() async -> VPNPageSavedSettings {
        VPNPageSavedSettings(snapshot: await VPNPageCollector.configuration())
    }
    public static func inspect(initial: VPNPageSample, sample: @escaping () async -> VPNPageSample,
                               settings: @escaping () async -> VPNPageSavedSettings) async -> VPNPageReport {
        await inspect(sample: sample, configuration: { await settings().snapshot },
                      network: { await NoLockNetworkInspector.inspect(transport: $0) }, initial: initial)
    }
    static func inspect(sample: () async -> VPNPageSample,
                        configuration: () async -> NoLockSnapshot,
                        network: (NetworkTransport) async -> [NoLockCheck],
                        initial: VPNPageSample? = nil) async -> VPNPageReport {
        let before: VPNPageSample
        if let initial { before = initial } else { before = await sample() }
        guard !Task.isCancelled, let client = before.identity.client else { return localReport(before) }
        // AKClash never reads com.noapp, networksetup DNS or any unverified saved configuration.
        let saved = client == .noLock ? await configuration() : NoLockSnapshot()
        let savedAt = client == .noLock ? Date() : nil
        guard !Task.isCancelled else { return evaluate(local: before.local, identity: before.identity, stale: true) }
        let ready = await sample()
        guard !Task.isCancelled, before.revision == ready.revision else {
            return evaluate(local: ready.local, identity: ready.identity, stale: true)
        }
        var checks = skippedRequest(client)
        if let transport = transport(ready) { checks = await network(transport) }
        guard !Task.isCancelled else { return evaluate(local: ready.local, identity: ready.identity, stale: true) }
        let after = await sample()
        let stale = Task.isCancelled || ready.revision != after.revision
        var local = after.local
        if !stale && client == .noLock {
            local.configuration = saved.configuration; local.configurationError = saved.configurationError
            local.services = saved.services; local.serviceDNS = saved.serviceDNS
        }
        return evaluate(local: local, identity: after.identity, network: checks, stale: stale, savedCheckedAt: savedAt)
    }
    private static func skippedRequest(_ client: VPNPageClient?) -> [NoLockCheck] {
        [NoLockCheck(id: "network-chatgpt", title: "ChatGPT 连通性", level: .unknown,
            summary: "未发送请求：当前路径未确认属于当前客户端",
            detail: "当前客户端：\(client?.name ?? "未确认")。不会换用其他客户端或普通直连；不代表 Safari、Claude 或所有应用路径，也不证明实际 DNS/DoH。")]
    }
    static func transport(_ sample: VPNPageSample) -> NetworkTransport? {
        let id = sample.identity
        guard let client = id.client else { return nil }
        if case .https(let endpoint)? = sample.local.proxy {
            guard isFixedEndpoint(endpoint), sample.local.endpointReachability == .reachable, id.owns(client) else { return nil }
            if endpoint.host == "localhost" {
                guard let host = id.selectedHost, ["127.0.0.1", "::1"].contains(host),
                      let numeric = ProxyEndpoint(host: host, port: endpoint.port) else { return nil }
                return .systemHTTPS(numeric)
            }
            return .systemHTTPS(endpoint)
        }
        guard let proxy = sample.local.proxy else { return nil }
        let proposed = LocalInspector.evaluate(proxy: proxy, routes: sample.local.routes,
            interfaces: sample.local.interfaces, reachability: { _ in sample.local.endpointReachability }).transport
        if case .tunnel(let interfaces)? = proposed,
           tunnelOwned(sample.local, identity: id), !interfaces.isEmpty { return proposed }
        return nil
    }
    static func isFixedEndpoint(_ endpoint: ProxyEndpoint) -> Bool {
        ["127.0.0.1", "localhost", "::1"].contains(endpoint.host) && endpoint.port == 7892
    }
    static func tunnelOwned(_ local: NoLockSnapshot, identity: VPNPageIdentity) -> Bool {
        guard let client = identity.client, let interfaces = local.interfaces, local.routes.count == 2,
              local.routes.allSatisfy({ $0 != nil }),
              local.routes.compactMap({ $0 }).allSatisfy(interfaces.contains),
              let core = identity.instances(client, .core).first else { return false }
        let tunnels = Set(local.routes.compactMap { $0 }.filter(LocalInspector.isTunnel))
        return !tunnels.isEmpty && tunnels.isSubset(of: identity.tunnelListeners[core.pid] ?? [])
    }
    static func evaluate(local: NoLockSnapshot, identity: VPNPageIdentity,
                         network: [NoLockCheck] = [], stale: Bool = false, includeSaved: Bool = true, savedCheckedAt: Date? = nil) -> VPNPageReport {
        let client = stale ? nil : identity.client
        let name = client?.name ?? "当前客户端"
        var saved: [NoLockCheck] = []
        if client == .noLock && includeSaved {
            let runtimeIDs: Set<String> = ["core-process", "system-proxy-live", "tun-live"]
            saved = NoLockInspector.evaluate(local).filter { !runtimeIDs.contains($0.id) }
            let patch = local.configuration?["patchClashConfig"] as? [String: Any]
            let port = (patch?["mixed-port"] as? NSNumber)?.intValue
            saved.insert(NoLockCheck(id: "saved-port", title: "保存的混合端口",
                level: port == 7892 ? .pass : (port == nil ? .unknown : .warning),
                summary: port == 7892 ? "7892（固定端口约定）" : "保存端口未确认或超出固定 7892 约定",
                detail: "保存设置不等于当前生效配置；不扫描或修改端口。"), at: 0)
        }
        func runtime(_ product: VPNPageClient, _ role: VPNPageRole) -> NoLockCheck {
            let values = identity.instances(product, role)
            let known = !identity.uncertain
            let id = client == nil ? "\(product.rawValue)-identity-\(role.rawValue)" : "identity-\(role.rawValue)"
            return NoLockCheck(id: id, title: product.name + (role == .gui ? " GUI" : " 核心"),
                level: !values.isEmpty ? .pass : (known ? .info : .unknown),
                summary: !values.isEmpty ? "已确认运行 · PID \(values.map { String($0.pid) }.joined(separator: "、"))"
                    : (known ? "未检出" : "未确认：进程枚举或包信息不可读"),
                detail: "核对实际可执行路径、包信息与启动身份；安装包、配置及 socket 残留不证明运行。GUI 缺席不单独证明核心已退出。")
        }
        let owner = identity.owners.isEmpty ? (identity.ownershipKnown ? "未检出监听者" : "监听归属未确认")
            : identity.owners.map { "\($0.client.name) · PID \($0.pid)" }.joined(separator: "、")
        let tcp: String
        switch local.endpointReachability {
        case .reachable: tcp = "TCP 可连接"
        case .refused: tcp = "TCP 拒绝连接"
        case .unavailable: tcp = "TCP 可达性未确认"
        }
        var live: [NoLockCheck] = []
        for product in client.map({ [$0] }) ?? [.noLock, .akClash] {
            live += [runtime(product, .gui), runtime(product, .core)]
        }
        live.append(NoLockCheck(id: "endpoint-owner", title: "本机 7892 监听归属",
            level: identity.conflict ? .warning : (client.map(identity.owns) == true ? .pass : .unknown),
            summary: (identity.conflict ? "归属冲突 · " : "") + owner,
            detail: "监听 PID 与核心路径关联；\(tcp)。TCP 成功不等于 HTTP 代理或 HTTPS 成功。包名和路径用于本机诊断，不是防伪认证。"))
        let proxyLevel: NoLockLevel
        let proxySummary: String
        switch local.proxy {
        case .none?: proxyLevel = .failure; proxySummary = "未启用系统 HTTPS 代理"
        case .https(let endpoint)?:
            if !isFixedEndpoint(endpoint) { proxyLevel = .warning; proxySummary = "实际代理超出本机固定 7892 约定" }
            else if client.map(identity.owns) != true { proxyLevel = .unknown; proxySummary = "实际 HTTPS 代理：\(owner)；\(tcp)" }
            else {
                proxyLevel = local.endpointReachability == .reachable ? .pass : (local.endpointReachability == .refused ? .failure : .unknown)
                proxySummary = "\(name) HTTPS 代理 · \(tcp)"
            }
        default: proxyLevel = .unknown; proxySummary = "系统代理配置无法明确确认（PAC 或读取不完整）"
        }
        live.append(NoLockCheck(id: "system-proxy-live", title: "系统代理实际状态", level: proxyLevel, summary: proxySummary,
            detail: "System proxy 与 TUN 必须同时开启并关联当前客户端；地址和端口相同不能证明归属。不自动切换或修复。"))
        let routes = local.routes.compactMap { $0 }
        let hasTunnel = routes.contains(where: LocalInspector.isTunnel)
        let tunLevel: NoLockLevel
        let tunSummary: String
        if local.interfaces == nil || local.routes.count != 2 || routes.count != 2 || !routes.allSatisfy({ local.interfaces!.contains($0) }) {
            tunLevel = .unknown; tunSummary = "无法完整确认采样路由与接口"
        } else if !hasTunnel {
            tunLevel = .warning; tunSummary = "采样目标未经过隧道，需核对分流"
        } else if !tunnelOwned(local, identity: identity) {
            tunLevel = .unknown; tunSummary = "系统隧道可见，\(name)归属未确认"
        } else if !routes.allSatisfy(LocalInspector.isTunnel) {
            tunLevel = .warning; tunSummary = "部分采样经过隧道，存在分流"
        } else { tunLevel = .pass; tunSummary = "采样路由经过 \(name) 关联隧道" }
        live.append(NoLockCheck(id: "tun-live", title: "TUN 实际路径", level: tunLevel, summary: tunSummary,
            detail: "两条采样路由：\(routes.joined(separator: "、"))。须有当前核心的本地 Listen/接口关联；普通 Established 连接不构成归属。不代表所有应用、IPv6 或域名，也不据此推断 DNS 泄露。"))
        let state: VPNPageState
        if stale { state = .stale }
        else if identity.conflict { state = .conflict }
        else if identity.uncertain { state = .unknown }
        else if client == nil {
            if identity.instances.contains(where: { [.noLock, .akClash].contains($0.client) && $0.role == .gui }) { state = .starting }
            else if case .https(let endpoint)? = local.proxy, isFixedEndpoint(endpoint), local.endpointReachability == .refused { state = .residue }
            else if local.proxy == ProxyConfiguration.none, local.endpointReachability == .refused,
                    identity.ownershipKnown, identity.owners.isEmpty, !hasTunnel,
                    local.interfaces != nil, routes.count == 2 { state = .inactive }
            else { state = .unknown }
        } else if client == .noLock && identity.instances(.noLock, .gui).isEmpty { state = .coreOnly }
        else if !identity.ownershipKnown || (hasTunnel && !tunnelOwned(local, identity: identity)) { state = .unknown }
        else { state = .active }
        if state == .inactive {
            live = live.map { check in
                guard ["system-proxy-live", "tun-live"].contains(check.id) else { return check }
                return NoLockCheck(id: check.id, title: check.title, level: .info,
                    summary: "未检出客户端接管", detail: "未发现不可用的本机代理设置；可手动启动 NoLock 或 AKClash。")
            }
        }
        return VPNPageReport(checkedAt: Date(), savedCheckedAt: saved.isEmpty ? nil : (savedCheckedAt ?? Date()), client: client, state: state,
            liveChecks: stale ? [] : live, savedChecks: saved,
            networkChecks: stale ? [] : (network.isEmpty ? skippedRequest(client) : network),
            revision: VPNPageSample(local: local, identity: identity).revision)
    }
}
