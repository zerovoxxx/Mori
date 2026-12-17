import Foundation

/// Execution tier of a check in the 2x2 unified gate model.
public enum CheckTier: String, Codable, CaseIterable, Sendable, Hashable {
    case l1 = "L1"
    case l2 = "L2"
}

/// Six active check domains plus a reserved `.proxyClient` slot for future proxy-client rules.
public enum CheckDomain: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case network
    case egress
    case ipIntelligence
    case leakProtection
    case fingerprint
    case gateHygiene
    case proxyClient

    public var id: String { rawValue }

    public static let activeDomains: [CheckDomain] = [
        .network, .egress, .ipIntelligence, .leakProtection, .fingerprint, .gateHygiene
    ]

    public var title: String {
        switch self {
        case .network: return "代理与网络连接"
        case .egress: return "出口地区与连通性"
        case .ipIntelligence: return "IP 质量与风险"
        case .leakProtection: return "防泄露检测"
        case .fingerprint: return "时区、语言与设备"
        case .gateHygiene: return "应用与保护状态"
        case .proxyClient: return "代理客户端检测"
        }
    }

}

public enum CheckFrequencyTier: String, Codable, CaseIterable, Sendable {
    case f1 = "F1", f2 = "F2", f3 = "F3", f4 = "F4"
}

public enum BlockingToggleNotice: Equatable, Sendable {
    case heavy(String)
    case dynamicIP(String)

    public var message: String {
        switch self {
        case .heavy(let reason), .dynamicIP(let reason): return reason
        }
    }
}
public enum ConfigurableAction: String, Codable, CaseIterable, Sendable, Hashable {
    case block
    case warn

    public var label: String {
        switch self {
        case .block: return "阻断"
        case .warn: return "告警"
        }
    }


}

/// Blocking rules apply both at admission and during protection.
public enum EnforcementPolicy: Equatable, Codable, Sendable, Hashable {
    case hard
    case configurable(ConfigurableAction)

    public var isHard: Bool {
        if case .hard = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .hard: return "阻断"
        case .configurable(let action): return action.label
        }
    }

    private enum CodingKeys: String, CodingKey { case kind, action }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .kind)
        if kind == "hard" {
            self = .hard
        } else if kind == "configurable" {
            self = .configurable(try container.decode(ConfigurableAction.self, forKey: .action))
        } else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "Unknown enforcement kind")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .hard:
            try container.encode("hard", forKey: .kind)
        case .configurable(let action):
            try container.encode("configurable", forKey: .kind)
            try container.encode(action, forKey: .action)
        }
    }
}

/// Four audit verdicts, plus checks that did not run.
public enum CheckStatus: String, Codable, CaseIterable, Sendable, Hashable {
    case pass
    case warn
    case fail
    case unknown
    case skip

    public var label: String {
        switch self {
        case .pass: return "通过"
        case .warn: return "告警"
        case .fail: return "失败"
        case .unknown: return "未知"
        case .skip: return "已停用"
        }
    }
}

/// Canonical 22-item checklist identifiers across the 6 active domains.
public enum CheckID: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    // Domain 1: network (2)
    case netTransport = "net.transport"
    case netPathStability = "net.path_stability"

    // Domain 2: egress (6)
    case egressCountry = "egress.country"
    case egressRestricted = "egress.restricted"
    case egressIPPin = "egress.ip_pin"
    case egressConsistency = "egress.consistency"
    case egressIPChurn = "egress.ip_churn"
    case egressEcosystem = "egress.ecosystem"

    // Domain 3: ipIntelligence (3)
    case ipTrustScore = "ip.trust_score"
    case ipRiskFlags = "ip.risk_flags"
    case ipNetworkType = "ip.network_type"

    // Domain 4: leakProtection (4)
    case leakIPv6 = "leak.ipv6"
    case leakNICDNS = "leak.nic_dns"
    case leakDNS = "leak.dns"
    case leakWebRTCUDP = "leak.webrtc_udp"

    // Domain 5: fingerprint (4)
    case fpTimezone = "fp.timezone"
    case fpLocaleLang = "fp.locale_lang"
    case fpHostDevice = "fp.host_device"
    case fpBrowserRender = "fp.browser_render"

    // Domain 6: gateHygiene (3)
    case gateProcessIntegrity = "gate.process_integrity"
    case gateStatePermit = "gate.state_permit"
    case gateCLIEnv = "gate.cli_env"

    public var id: String { rawValue }

    public var domain: CheckDomain {
        switch self {
        case .netTransport, .netPathStability: return .network
        case .egressCountry, .egressRestricted, .egressIPPin, .egressConsistency, .egressIPChurn, .egressEcosystem: return .egress
        case .ipTrustScore, .ipRiskFlags, .ipNetworkType: return .ipIntelligence
        case .leakIPv6, .leakNICDNS, .leakDNS, .leakWebRTCUDP: return .leakProtection
        case .fpTimezone, .fpLocaleLang, .fpHostDevice, .fpBrowserRender: return .fingerprint
        case .gateProcessIntegrity, .gateStatePermit, .gateCLIEnv: return .gateHygiene
        }
    }

    public var tier: CheckTier { isHard ? .l1 : .l2 }

    public var frequencyTier: CheckFrequencyTier {
        switch self {
        case .netTransport, .netPathStability, .gateProcessIntegrity, .gateStatePermit: return .f1
        case .egressCountry, .egressRestricted, .egressIPPin: return .f2
        case .leakIPv6, .leakNICDNS, .fpTimezone, .fpLocaleLang, .gateCLIEnv: return .f3
        case .egressConsistency, .egressIPChurn, .egressEcosystem, .ipTrustScore, .ipRiskFlags,
             .ipNetworkType, .leakDNS, .leakWebRTCUDP, .fpHostDevice, .fpBrowserRender: return .f4
        }
    }

    public var isHard: Bool { frequencyTier == .f1 || frequencyTier == .f2 }
    public var defaultAction: ConfigurableAction { frequencyTier == .f4 ? .warn : .block }

    public func statusLabel(_ status: CheckStatus) -> String {
        self == .leakWebRTCUDP && status == .skip ? "待手动检测" : status.label
    }

    public var probeTTL: TimeInterval? {
        switch self {
        case .egressEcosystem: return 180
        case .ipTrustScore, .ipRiskFlags, .ipNetworkType, .leakDNS, .leakWebRTCUDP: return 600
        case .fpHostDevice, .fpBrowserRender: return 1800
        default: return nil
        }
    }

    public var cadenceLabel: String {
        switch frequencyTier {
        case .f1: return self == .gateStatePermit ? "状态变化时立即检查" : "每 2 秒"
        case .f2: return "每 10 秒检查"
        case .f3: return self == .gateCLIEnv ? "每 60 秒，启动 Claude Code 前复检" : "每 60 秒，切换网络或唤醒时复检"
        case .f4:
            if let probeTTL { return "每 \(Int(probeTTL / 60)) 分钟，切换网络或换 IP 时复检" }
            return "每 10 秒随出口检查核对"
        }
    }

    public var blockingToggleNotice: BlockingToggleNotice? {
        switch self {
        case .egressConsistency: return .dynamicIP("共享或动态代理可能出现多个出口 IP，不一致时会停止 Claude 并锁定。")
        case .egressIPChurn: return .dynamicIP("出口 IP 变化时会立即停止 Claude 并锁定。手动解锁后将以当前 IP 为准。")
        case .egressEcosystem: return .heavy("需要连接 3 个服务站点和状态页，最长约 6 秒。运行中连续 2 次不可达时会停止 Claude 并锁定。")
        case .ipTrustScore, .ipRiskFlags: return .heavy("启动和换 IP 时需要等待信誉服务响应，最长约 10 秒。")
        case .ipNetworkType: return .heavy("启动时需要查询网络类型，可能耗时几秒。识别为机房 IP 时仅提醒，不阻断。")
        case .leakDNS: return .heavy("需要逐个查询 DNS 服务器所在地区，地址较多时检测会更久。")
        case .leakWebRTCUDP: return .heavy("有隧道时自动检测，可能等待约 4 秒。仅使用 HTTPS 代理时只检查手动测试结果。")
        case .fpHostDevice: return .heavy("读取本机硬件和字体耗时稍长，检测到虚拟机或常见中文字体时会停止 Claude 并锁定。")
        case .fpBrowserRender: return .heavy("启动和切换网络时会自动检测浏览器环境，每次约需 1–8 秒。")
        default: return nil
        }
    }

    public static let hardChecks: [CheckID] = allCases.filter(\.isHard)
    public static let configurableChecks: [CheckID] = allCases.filter { !$0.isHard }

    public static func checks(in domain: CheckDomain) -> [CheckID] {
        allCases.filter { $0.domain == domain }
    }

    /// Display titles are computed properties (not enum raw values) so release obfuscation covers sensitive terms.
    public var title: String {
        switch self {
        case .netTransport: return "代理与隧道连接"
        case .netPathStability: return "网络连接稳定性"
        case .egressCountry: return "出口地区匹配"
        case .egressRestricted: return "受限地区检查"
        case .egressIPPin: return "指定出口 IP"
        case .egressConsistency: return "多站点 IP 一致性"
        case .egressIPChurn: return "出口 IP 变化"
        case .egressEcosystem: return "Claude 服务连通性"
        case .ipTrustScore: return "IP 信任分"
        case .ipRiskFlags: return "IP 风险标记"
        case .ipNetworkType: return "IP 网络类型"
        case .leakIPv6: return "IPv6 防泄露"
        case .leakNICDNS: return "网卡 DNS"
        case .leakDNS: return "DNS 出口防泄露"
        case .leakWebRTCUDP: return "UDP 防泄露"
        case .fpTimezone: return "系统与浏览器时区"
        case .fpLocaleLang: return "系统与应用语言"
        case .fpHostDevice: return "本机设备环境"
        case .fpBrowserRender: return "浏览器环境"
        case .gateProcessIntegrity: return "Claude 进程识别"
        case .gateStatePermit: return "保护状态"
        case .gateCLIEnv: return "Claude Code 环境"
        }
    }

    public var blockingCondition: String {
        switch self {
        case .netTransport: return "代理拒绝连接、直连或设置无效时停止 Claude 并锁定"
        case .netPathStability: return "运行 Claude 时代理地址、端口改变或在代理与隧道间切换，将停止 Claude 并锁定"
        case .gateProcessIntegrity: return "无法确认运行中的 Claude 进程时暂缓启动与解锁"
        case .gateStatePermit: return "状态保存失败或规则变化时停止 Claude 并锁定；锁定后不会自动解除，需手动检查并解锁"
        case .egressCountry: return "Cloudflare 或 Claude 出口偏离目标地区时停止 Claude 并锁定"
        case .egressRestricted: return "出口位于受限地区（含中国大陆）时停止 Claude 并锁定"
        case .egressIPPin: return "锁定为指定出口 IP 后，出口与指定地址不同时停止 Claude 并锁定"
        case .egressConsistency: return "Cloudflare 与 Claude 出口 IP 不同时停止 Claude 并锁定"
        case .egressIPChurn: return "出口 IP 变化时停止 Claude 并锁定，手动解锁后以当前 IP 为准"
        case .egressEcosystem: return "有服务站点连不上时暂缓启动，运行中连续 2 次连不上时停止 Claude 并锁定"
        case .ipTrustScore: return "信任分低于 25 或风险分达到所设阈值时停止 Claude 并锁定"
        case .ipRiskFlags: return "发现匿名代理、爬虫、滥用或风险名单标记时停止 Claude 并锁定"
        case .ipNetworkType: return "机房 IP 仅提醒，无法确认网络类型时暂缓启动与解锁"
        case .leakIPv6: return "活跃网卡开启 IPv6 或 IPv6 可能绕过隧道时停止 Claude 并锁定"
        case .leakNICDNS: return "活跃网卡使用国内、私网、公网 IPv6 或未确认的自动 DNS，或发现额外国内 DNS 时停止 Claude 并锁定"
        case .leakDNS: return "Claude 出口在中国大陆以外，却检测到中国大陆 DNS 时停止 Claude 并锁定"
        case .leakWebRTCUDP: return "UDP 出口位于受限地区或与 Claude 出口 IP 不同时停止 Claude 并锁定"
        case .fpTimezone: return "系统或浏览器使用中国大陆时区，或两者时区不同时停止 Claude 并锁定"
        case .fpLocaleLang: return "系统或 Claude Desktop 首选简体中文，或首选语言偏离目标地区时停止 Claude 并锁定"
        case .fpHostDevice: return "发现虚拟机、虚拟显卡或常见中文字体时停止 Claude 并锁定"
        case .fpBrowserRender: return "浏览器图形渲染异常或系统信息不一致时停止 Claude 并锁定"
        case .gateCLIEnv: return "检测到多份 Claude Code 安装，或终端环境变量覆盖了默认登录或代理设置时停止 Claude 并锁定"
        }
    }

    public var explanation: String {
        switch self {
        case .netTransport:
            return "确认访问 Claude 时走了代理或隧道，避免直连。"
        case .netPathStability:
            return "检查网络连接是否变化，以免 Claude 继续使用旧连接。"
        case .egressCountry:
            return "确认 Cloudflare 与 Claude 的出口都在目标地区。"
        case .egressRestricted:
            return "检查当前出口是否位于中国大陆等受限地区。"
        case .egressIPPin:
            return "确认当前公网 IP 与你指定的出口地址一致。"
        case .egressConsistency:
            return "核对 Cloudflare 与 Claude 看到的出口 IP 是否一致。"
        case .egressIPChurn:
            return "检查出口 IP 是否变化，统计近 48 小时使用的地址。"
        case .egressEcosystem:
            return "检查 Claude 网站能否连接，以及官方服务状态。"
        case .ipTrustScore:
            return "查看出口 IP 的信任分或风险分，识别高风险地址。"
        case .ipRiskFlags:
            return "查看出口 IP 是否有代理、爬虫或滥用记录。"
        case .ipNetworkType:
            return "查看出口属于住宅 IP 还是机房 IP，以及网络运营商。"
        case .leakIPv6:
            return "检查 IPv6 是否可能绕过代理，暴露真实地址。"
        case .leakNICDNS:
            return "核对各网卡的 DNS 设置，查找可能泄露位置的连接。"
        case .leakDNS:
            return "逐个查询 DNS 服务器所在地区。下方列出可能泄露或地区待确认的地址，全部正常时显示第一个出口。"
        case .leakWebRTCUDP:
            return "检查 UDP 是否可能绕过代理，暴露真实地址。"
        case .fpTimezone:
            return "核对系统、浏览器与目标地区的时区是否一致。"
        case .fpLocaleLang:
            return "核对系统、浏览器与 Claude Desktop 的语言是否符合目标地区。"
        case .fpHostDevice:
            return "检查本机是否存在虚拟机特征或常见中文字体。"
        case .fpBrowserRender:
            return "检查浏览器图形渲染和设备信息是否正常。"
        case .gateProcessIntegrity:
            return "确认能识别当前运行的 Claude 进程。"
        case .gateStatePermit:
            return "确认保护状态正常且未锁定，触发锁定后需手动检查并解锁。"
        case .gateCLIEnv:
            return "检查 Claude Code 安装与终端登录、代理设置是否冲突。"
        }
    }
}

/// Active/disconnected/disabled state for a physical NIC service.
public enum PhysicalNICState: String, Codable, Equatable, Sendable {
    case active
    case disconnected
    case disabled

    public var label: String {
        switch self {
        case .active: return "活跃"
        case .disconnected: return "未连接"
        case .disabled: return "已停用"
        }
    }
}

/// Per-NIC DNS audit breakdown rendered inside the `leak.nic_dns` check.
public struct PhysicalNICDNSDetail: Codable, Equatable, Sendable, Identifiable {
    public let id: String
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

    public init(id: String, serviceName: String, hardwarePort: String, device: String, priority: Int,
                state: PhysicalNICState, staticDNS: [String], scopedLiveDNS: [String],
                effectiveDNS: [String], status: CheckStatus, reason: String) {
        self.id = id
        self.serviceName = serviceName
        self.hardwarePort = hardwarePort
        self.device = device
        self.priority = priority
        self.state = state
        self.staticDNS = staticDNS
        self.scopedLiveDNS = scopedLiveDNS
        self.effectiveDNS = effectiveDNS
        self.status = status
        self.reason = reason
    }
}

/// Single check output inside `AuditReport`.
public struct AuditCheckResult: Codable, Equatable, Sendable, Identifiable {
    public let id: CheckID
    public let domain: CheckDomain
    public let tier: CheckTier
    public let enforcement: EnforcementPolicy
    public let status: CheckStatus
    public let summary: String
    public let detail: String
    public let metadata: [String: String]
    public let nicDNSDetails: [PhysicalNICDNSDetail]
    public let checkedAt: Date
    public let fromCache: Bool

    public init(id: CheckID,
                enforcement: EnforcementPolicy,
                status: CheckStatus,
                summary: String,
                detail: String = "",
                metadata: [String: String] = [:],
                nicDNSDetails: [PhysicalNICDNSDetail] = [],
                checkedAt: Date = Date(),
                fromCache: Bool = false) {
        self.id = id
        self.domain = id.domain
        self.tier = id.tier
        self.enforcement = id.isHard ? .hard : enforcement
        self.status = status
        self.summary = summary
        self.detail = detail
        self.metadata = metadata
        self.nicDNSDetails = nicDNSDetails
        self.checkedAt = checkedAt
        self.fromCache = fromCache
    }

    public var isBlockingStrategy: Bool {
        switch enforcement {
        case .hard: return true
        case .configurable(let action): return action == .block
        }
    }

    public var isBlocking: Bool {
        isBlockingStrategy && (status == .fail || status == .unknown)
    }
}

/// Supported IP intelligence providers.
public enum IPIntelligenceProviderKind: String, Codable, CaseIterable, Sendable, Hashable {
    case netCoffee
    case customHTTPS
    case localIP2Proxy
    case disabled

    public var label: String {
        switch self {
        case .netCoffee: return "Net.Coffee"
        case .customHTTPS: return "自定义服务"
        case .localIP2Proxy: return "本地信誉库"
        case .disabled: return "关闭"
        }
    }
}

/// User-configurable gate policy stored inside `MoriSettings`.
public struct AuditPolicyConfig: Codable, Equatable, Sendable {
    public private(set) var actions: [String: ConfigurableAction] = [:]
    public var providerKind: IPIntelligenceProviderKind = .netCoffee
    public var customReputationURL: String = ""
    public var customReputationThreshold: Double = 50
    public var customReputationCacheDays: Int = 7
    public var ip2ProxyDatabasePath: String = ""
    public var enableASNFallback: Bool = true
    public var allowedNICDNS: [String] = []

    public init() {}

    public var activeBlockingConfigurableChecks: Set<CheckID> {
        Set(CheckID.configurableChecks.filter { configurableAction(for: $0) == .block })
    }

    public var isDefaultPolicy: Bool {
        CheckID.configurableChecks.allSatisfy { configurableAction(for: $0) == $0.defaultAction }
    }

    public mutating func resetActionsToDefault() { actions.removeAll() }

    public func enforcement(for checkID: CheckID) -> EnforcementPolicy {
        if checkID.isHard { return .hard }
        return .configurable(configurableAction(for: checkID))
    }

    public func configurableAction(for checkID: CheckID) -> ConfigurableAction {
        guard !checkID.isHard else { return .block }
        return actions[checkID.rawValue] ?? checkID.defaultAction
    }

    @discardableResult
    public mutating func setAction(_ action: ConfigurableAction, for checkID: CheckID) -> Bool {
        guard !checkID.isHard else { return false }
        actions[checkID.rawValue] = action == checkID.defaultAction ? nil : action
        return true
    }

    public var validationError: String? {
        for key in actions.keys {
            guard let id = CheckID(rawValue: key) else {
                return "检测策略包含无法识别的检查项。"
            }
            if id.isHard {
                return "「\(id.title)」是固定阻断项，策略不可修改。"
            }
        }
        if providerKind == .customHTTPS {
            let trimmed = customReputationURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  let components = URLComponents(string: trimmed),
                  components.scheme?.lowercased() == "https",
                  let host = components.host, !host.isEmpty,
                  components.user == nil, components.password == nil,
                  !trimmed.contains("\0"), !trimmed.contains("\n"), !trimmed.contains("\r"),
                  trimmed.utf8.count <= 2048 else {
                return "请输入有效的 HTTPS 信誉服务地址，地址中不能包含登录信息或换行。"
            }
        }
        if !customReputationThreshold.isFinite || customReputationThreshold < 0 || customReputationThreshold > 100 {
            return "风险阈值需在 0–100 之间"
        }
        if !(1...30).contains(customReputationCacheDays) {
            return "评分保留天数需在 1–30 天之间"
        }
        if providerKind == .localIP2Proxy {
            let trimmed = ip2ProxyDatabasePath.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || !(trimmed.hasPrefix("/") || trimmed.hasPrefix("~/"))
                || trimmed.contains("\0") || trimmed.contains("\n") || trimmed.utf8.count >= Int(MAXPATHLEN) {
                return "请输入本地信誉库的完整文件路径。"
            }
        }
        for dns in allowedNICDNS {
            let trimmed = dns.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, IPAddress.normalized(trimmed) != nil else {
                return "允许的 DNS 列表包含无效 IP：\(dns)"
            }
        }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case actions, providerKind, customReputationURL, customReputationThreshold, customReputationCacheDays
        case ip2ProxyDatabasePath, enableASNFallback, allowedNICDNS
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decodedActions = try values.decodeIfPresent([String: ConfigurableAction].self, forKey: .actions) ?? [:]
        // Fail-closed: reject serialized payloads attempting to downgrade or skip any Hard check.
        for rawKey in decodedActions.keys {
            guard let id = CheckID(rawValue: rawKey), !id.isHard else {
                throw DecodingError.dataCorruptedError(
                    forKey: .actions,
                    in: values,
                    debugDescription: "无法覆盖检测策略 \(rawKey)。"
                )
            }
        }
        actions = decodedActions
        providerKind = try values.decodeIfPresent(IPIntelligenceProviderKind.self, forKey: .providerKind) ?? .netCoffee
        customReputationURL = try values.decodeIfPresent(String.self, forKey: .customReputationURL) ?? ""
        customReputationThreshold = try values.decodeIfPresent(Double.self, forKey: .customReputationThreshold) ?? 50
        customReputationCacheDays = try values.decodeIfPresent(Int.self, forKey: .customReputationCacheDays) ?? 7
        ip2ProxyDatabasePath = try values.decodeIfPresent(String.self, forKey: .ip2ProxyDatabasePath) ?? ""
        enableASNFallback = try values.decodeIfPresent(Bool.self, forKey: .enableASNFallback) ?? true
        allowedNICDNS = try values.decodeIfPresent([String].self, forKey: .allowedNICDNS) ?? []
    }
}

/// Complete unified audit report produced by `AuditEvaluator` / `GateAuditRunner`.
public struct AuditReport: Codable, Equatable, Sendable {
    public let configFingerprint: String
    public let transport: NetworkTransport?
    public let completedAt: Date
    public let tier: CheckTier
    public let isCompleteL2: Bool
    public let inspectedChecks: Set<CheckID>
    public let exitIP: String?
    public let exitCountry: String?
    public let domesticIP: String?
    public let cloudflareExit: ExitObservation?
    public let claudeExit: ExitObservation?
    public let trustScore: Double?
    public let riskScore: Double?
    public let providerName: String?
    public let checks: [AuditCheckResult]
    public let l1Decision: Decision
    public let l2Decision: Decision

    public init(configFingerprint: String,
                transport: NetworkTransport?,
                completedAt: Date = Date(),
                tier: CheckTier,
                isCompleteL2: Bool,
                inspectedChecks: Set<CheckID> = [],
                exitIP: String?,
                exitCountry: String?,
                domesticIP: String? = nil,
                cloudflareExit: ExitObservation? = nil,
                claudeExit: ExitObservation? = nil,
                trustScore: Double? = nil,
                riskScore: Double? = nil,
                providerName: String? = nil,
                checks: [AuditCheckResult],
                l1Decision: Decision,
                l2Decision: Decision) {
        self.configFingerprint = configFingerprint
        self.transport = transport
        self.completedAt = completedAt
        self.tier = tier
        self.isCompleteL2 = isCompleteL2
        self.inspectedChecks = inspectedChecks
        self.exitIP = exitIP
        self.exitCountry = exitCountry
        self.domesticIP = domesticIP
        self.cloudflareExit = cloudflareExit
        self.claudeExit = claudeExit
        self.trustScore = trustScore
        self.riskScore = riskScore
        self.providerName = providerName
        self.checks = checks
        self.l1Decision = l1Decision
        self.l2Decision = l2Decision
    }

    public func check(_ id: CheckID) -> AuditCheckResult? {
        checks.first { $0.id == id }
    }

    public func checks(in domain: CheckDomain) -> [AuditCheckResult] {
        checks.filter { $0.domain == domain }
    }

    public var fixedBlockingChecks: [AuditCheckResult] { checks.filter { $0.enforcement.isHard } }
    public var configurableChecks: [AuditCheckResult] { checks.filter { !$0.enforcement.isHard } }
    public var blockingPassCount: Int { checks.filter { $0.isBlockingStrategy && $0.status == .pass }.count }
    public var blockingTotalCount: Int { blockingStrategyCount }
    public var passCount: Int { checks.filter { $0.status == .pass }.count }
    public var warnCount: Int { checks.filter { $0.status == .warn }.count }
    public var failCount: Int { checks.filter { $0.status == .fail }.count }
    public var unknownCount: Int { checks.filter { $0.status == .unknown }.count }
    public var attentionCount: Int { checks.filter { $0.status != .pass && $0.status != .skip }.count }
    public var blockingStrategyCount: Int { checks.filter(\.isBlockingStrategy).count }
    public var warningStrategyCount: Int { checks.count - blockingStrategyCount }

    public var blockingFailures: [AuditCheckResult] {
        checks.filter(\.isBlocking)
    }

    /// A completed probe with unknown results withholds admission, including in a targeted audit.
    public var confirmedBlockingFailures: [AuditCheckResult] {
        blockingFailures.filter { isCompleteL2 || $0.status == .fail || inspectedChecks.contains($0.id) }
    }

    /// Count of non-blocking issues (warn / non-blocking fail, plus non-blocking unknown once L2 completes)
    /// used for calm-pine vs warm-amber posture calibration and reminder badges.
    public var nonBlockingIssueCount: Int {
        checks.filter { check in
            if isCompleteL2 {
                return !check.isBlocking && check.status != .pass && check.status != .skip
            }
            return !(check.isBlocking && check.status == .fail) && (check.status == .fail || check.status == .warn)
        }.count
    }

    public var overallStatus: CheckStatus {
        if blockingFailures.contains(where: { $0.status == .fail }) { return .fail }
        if blockingFailures.contains(where: { $0.status == .unknown }) { return .unknown }
        if checks.contains(where: { $0.status == .fail || $0.status == .warn || $0.status == .unknown }) {
            return .warn
        }
        return checks.contains(where: { $0.status == .pass }) ? .pass : .unknown
    }

    public var riskFlags: [AuditRiskFlagItem] {
        let meta = check(.ipRiskFlags)?.metadata ?? [:]
        let defs: [(id: String, key: String, label: String, hitText: String)] = [
            ("vpn", "vpn", "VPN", "命中"),
            ("proxy", "proxy", "代理", "命中"),
            ("tor", "tor", "Tor", "命中"),
            ("crawler", "crawler", "爬虫", "命中"),
            ("abuser", "abuser", "滥用", "有"),
        ]
        return defs.map { def in
            let raw = meta[def.key]
            let state: AuditRiskFlagState
            let valueText: String
            switch raw {
            case "是":
                state = .hit
                valueText = def.hitText
            case "否":
                state = .clean
                valueText = "无"
            default:
                state = .unknown
                valueText = "—"
            }
            return AuditRiskFlagItem(id: def.id, label: def.label, valueText: valueText, state: state)
        }
    }

    public var networkTypeLabel: String {
        if let restricted = check(.egressRestricted), restricted.status == .fail {
            return "受限地区 IP"
        }
        guard let item = check(.ipNetworkType) else { return "待检测" }
        switch item.status {
        case .pass:
            if item.metadata["networkType"] == "nonDatacenter"
                || item.summary.hasPrefix("非机房")
                || item.summary.hasPrefix("非数据中心") {
                return "非机房 IP"
            }
            return "住宅 IP"
        case .warn: return "机房 IP"
        case .fail: return "异常 IP"
        case .unknown, .skip: return "待检测"
        }
    }

    public var isResidentialNetwork: Bool? {
        if let restricted = check(.egressRestricted), restricted.status == .fail { return false }
        guard let item = check(.ipNetworkType) else { return nil }
        switch item.status {
        case .pass: return true
        case .warn, .fail: return false
        case .unknown, .skip: return nil
        }
    }

    public var asnOrgSummary: String? {
        let meta = check(.ipNetworkType)?.metadata ?? [:]
        let parts = [meta["asn"], meta["organization"] ?? meta["isp"]]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public var asnCIDRSummary: String? {
        let meta = check(.ipNetworkType)?.metadata ?? [:]
        let parts = [meta["asn"], meta["organization"] ?? meta["isp"], meta["cidr"]]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public var exitGeoSummary: String? {
        let meta = check(.ipNetworkType)?.metadata ?? [:]
        if let country = meta["country"], !country.isEmpty, let city = meta["city"],
           country.caseInsensitiveCompare(city) == .orderedSame { return country }
        let parts = [meta["country"], meta["city"]]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        return exitCountry.map { "地区 \($0)" }
    }
}

public enum AuditRiskFlagState: Equatable, Sendable {
    case clean
    case hit
    case unknown
}

public struct AuditRiskFlagItem: Equatable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let valueText: String
    public let state: AuditRiskFlagState

    public var chipText: String { "\(label) \(valueText)" }
}

/// Generic probe result for L2 probes.
public enum ProbeOutcome<Value: Equatable & Sendable>: Equatable, Sendable {
    case notChecked
    case success(Value)
    case failure(String)

    public var value: Value? {
        if case .success(let v) = self { return v }
        return nil
    }

    public var error: String? {
        if case .failure(let message) = self { return message }
        return nil
    }
}

// MARK: - Observation Snapshots (pure value inputs to AuditEvaluator)

public struct EgressConsistencyObservation: Equatable, Sendable {
    public let cloudflare: ProbeOutcome<ExitObservation>
    public let claude: ProbeOutcome<ExitObservation>
    public let domesticIP: String?
    public let primarySource: String?

    public init(cloudflare: ProbeOutcome<ExitObservation>,
                claude: ProbeOutcome<ExitObservation>,
                domesticIP: String? = nil,
                primarySource: String? = nil) {
        self.cloudflare = cloudflare
        self.claude = claude
        self.domesticIP = domesticIP
        self.primarySource = primarySource
    }
}

public struct EcosystemEndpointProbe: Codable, Equatable, Sendable {
    public let host: String
    public let httpStatus: Int?
    public let milliseconds: Int
    /// nil when the request timed out or connectivity could not be determined.
    public let reachable: Bool?
    public let error: String?

    public init(host: String, httpStatus: Int? = nil, milliseconds: Int, reachable: Bool?, error: String? = nil) {
        self.host = host
        self.httpStatus = httpStatus
        self.milliseconds = milliseconds
        self.reachable = reachable
        self.error = error
    }
}

public struct EcosystemObservation: Equatable, Sendable {
    public let endpoints: [EcosystemEndpointProbe]
    public let serviceIndicator: String?
    public let serviceError: String?

    public init(endpoints: [EcosystemEndpointProbe], serviceIndicator: String? = nil, serviceError: String? = nil) {
        self.endpoints = endpoints
        self.serviceIndicator = serviceIndicator
        self.serviceError = serviceError
    }
}

public struct IPIntelligenceData: Codable, Equatable, Sendable {
    public let providerName: String
    public let providerKind: IPIntelligenceProviderKind
    public let ip: String?
    public let country: String?
    public let countryCode: String?
    public let region: String?
    public let city: String?
    public let cidr: String?
    public let asn: Int?
    public let organization: String?
    public let isp: String?
    public let timezone: String?
    public let trustScore: Double?
    public let riskScore: Double?
    public let riskLevel: String?
    public let isResidential: Bool?
    public let isDatacenter: Bool?
    public let isVPN: Bool?
    public let isProxy: Bool?
    public let isTor: Bool?
    public let isCrawler: Bool?
    public let isAbuser: Bool?
    public let blacklistCount: Int?
    public let usageType: String?
    public let proxyType: String?
    public let asnSource: String?

    public init(providerName: String,
                providerKind: IPIntelligenceProviderKind,
                ip: String? = nil,
                country: String? = nil,
                countryCode: String? = nil,
                region: String? = nil,
                city: String? = nil,
                cidr: String? = nil,
                asn: Int? = nil,
                organization: String? = nil,
                isp: String? = nil,
                timezone: String? = nil,
                trustScore: Double? = nil,
                riskScore: Double? = nil,
                riskLevel: String? = nil,
                isResidential: Bool? = nil,
                isDatacenter: Bool? = nil,
                isVPN: Bool? = nil,
                isProxy: Bool? = nil,
                isTor: Bool? = nil,
                isCrawler: Bool? = nil,
                isAbuser: Bool? = nil,
                blacklistCount: Int? = nil,
                usageType: String? = nil,
                proxyType: String? = nil,
                asnSource: String? = nil) {
        self.providerName = providerName
        self.providerKind = providerKind
        self.ip = ip
        self.country = country
        self.countryCode = countryCode
        self.region = region
        self.city = city
        self.cidr = cidr
        self.asn = asn
        self.organization = organization
        self.isp = isp
        self.timezone = timezone
        self.trustScore = trustScore
        self.riskScore = riskScore
        self.riskLevel = riskLevel
        self.isResidential = isResidential
        self.isDatacenter = isDatacenter
        self.isVPN = isVPN
        self.isProxy = isProxy
        self.isTor = isTor
        self.isCrawler = isCrawler
        self.isAbuser = isAbuser
        self.blacklistCount = blacklistCount
        self.usageType = usageType
        self.proxyType = proxyType
        self.asnSource = asnSource
    }
}

public struct DNSLeakResolver: Codable, Equatable, Sendable {
    public let ip: String
    public let countryCode: String?
    public let country: String?
    public let region: String?
    public let city: String?
    public let isp: String?
    let lookupError: String?

    public init(ip: String, countryCode: String? = nil, country: String? = nil,
                region: String? = nil, city: String? = nil, isp: String? = nil, lookupError: String? = nil) {
        self.ip = ip
        self.countryCode = countryCode
        self.country = country
        self.region = region
        self.city = city
        self.isp = isp
        self.lookupError = lookupError
    }

    public var geoSummary: String {
        [country, region, city, isp].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var regionCode: String? {
        guard let code = countryCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              code.utf8.count == 2, code.utf8.allSatisfy({ (65...90).contains($0) }),
              code != "XX", code != "ZZ" else { return nil }
        return code
    }
}

public struct DNSLeakObservation: Equatable, Sendable {
    public let resolvers: [DNSLeakResolver]
    // Lookup can stop before the end of the observed list.
    let resolverCount: Int
    public init(resolvers: [DNSLeakResolver], resolverCount: Int? = nil) {
        self.resolvers = resolvers
        self.resolverCount = resolverCount ?? resolvers.count
    }
}

public enum STUNExecutionMode: String, Codable, Equatable, Sendable {
    case autoTunnel
    case skippedSystemHTTPS
    case skippedNoTransport
    case forcedSystemHTTPS
}

public struct STUNObservation: Equatable, Sendable {
    public let mode: STUNExecutionMode
    public let mappedIPs: [String]
    public let respondedServers: [String]
    public let error: String?

    public init(mode: STUNExecutionMode, mappedIPs: [String] = [], respondedServers: [String] = [], error: String? = nil) {
        self.mode = mode
        self.mappedIPs = mappedIPs
        self.respondedServers = respondedServers
        self.error = error
    }
}

public struct HostIPv6Service: Equatable, Sendable {
    public let name: String
    public let device: String?
    public let ipv6Enabled: Bool?
    public let active: Bool

    public init(name: String, device: String? = nil, ipv6Enabled: Bool?, active: Bool) {
        self.name = name
        self.device = device
        self.ipv6Enabled = ipv6Enabled
        self.active = active
    }
}

public struct HostIPv6Observation: Equatable, Sendable {
    public let activeServices: [HostIPv6Service]
    public let globalIPv6Interfaces: [String]
    public let defaultIPv6RouteInterface: String?
    public let inspectionError: String?

    public init(activeServices: [HostIPv6Service] = [],
                globalIPv6Interfaces: [String] = [],
                defaultIPv6RouteInterface: String? = nil,
                inspectionError: String? = nil) {
        self.activeServices = activeServices
        self.globalIPv6Interfaces = globalIPv6Interfaces
        self.defaultIPv6RouteInterface = defaultIPv6RouteInterface
        self.inspectionError = inspectionError
    }
}

public struct RawPhysicalNICDNS: Equatable, Sendable {
    public let serviceName: String
    public let hardwarePort: String
    public let device: String
    public let priority: Int
    public let state: PhysicalNICState
    public let staticDNS: [String]
    public let staticDNSReadFailed: Bool
    public let scopedLiveDNS: [String]

    public init(serviceName: String, hardwarePort: String, device: String, priority: Int,
                state: PhysicalNICState, staticDNS: [String], staticDNSReadFailed: Bool = false,
                scopedLiveDNS: [String] = []) {
        self.serviceName = serviceName
        self.hardwarePort = hardwarePort
        self.device = device
        self.priority = priority
        self.state = state
        self.staticDNS = staticDNS
        self.staticDNSReadFailed = staticDNSReadFailed
        self.scopedLiveDNS = scopedLiveDNS
    }
}

public struct HostNICDNSObservation: Equatable, Sendable {
    public let services: [RawPhysicalNICDNS]
    public let globalDNS: [String]
    public let unexpectedSupplementalResolvers: [String]
    public let inspectionError: String?

    public init(services: [RawPhysicalNICDNS] = [],
                globalDNS: [String] = [],
                unexpectedSupplementalResolvers: [String] = [],
                inspectionError: String? = nil) {
        self.services = services
        self.globalDNS = globalDNS
        self.unexpectedSupplementalResolvers = unexpectedSupplementalResolvers
        self.inspectionError = inspectionError
    }
}

public struct HostTimezoneObservation: Equatable, Sendable {
    public let identifier: String
    public let localtimeLink: String?
    public let offsetMinutes: Int

    public init(identifier: String, localtimeLink: String? = nil, offsetMinutes: Int) {
        self.identifier = identifier
        self.localtimeLink = localtimeLink
        self.offsetMinutes = offsetMinutes
    }
}

public struct HostLocaleObservation: Equatable, Sendable {
    public let appleLocale: String?
    public let systemLanguages: [String]
    public let desktopLanguages: [String]

    public init(appleLocale: String? = nil, systemLanguages: [String] = [], desktopLanguages: [String] = []) {
        self.appleLocale = appleLocale
        self.systemLanguages = systemLanguages
        self.desktopLanguages = desktopLanguages
    }
}

public struct HostDeviceObservation: Equatable, Sendable {
    public let matchedChineseFonts: [String]
    public let vmPresent: Bool?
    public let gpuModel: String
    public let resolution: String
    public let virtualGPUDetected: Bool
    public let inspectionError: String?

    public init(matchedChineseFonts: [String] = [], vmPresent: Bool? = nil,
                gpuModel: String = "", resolution: String = "", virtualGPUDetected: Bool = false,
                inspectionError: String? = nil) {
        self.matchedChineseFonts = matchedChineseFonts
        self.vmPresent = vmPresent
        self.gpuModel = gpuModel
        self.resolution = resolution
        self.virtualGPUDetected = virtualGPUDetected
        self.inspectionError = inspectionError
    }
}

public struct BrowserRenderSnapshot: Codable, Equatable, Sendable {
    public let timeZone: String
    public let offsetMinutes: Int
    public let languages: [String]
    public let platform: String
    public let userAgent: String
    public let clientHintsPlatform: String?
    public let clientHintsMobile: Bool?
    public let clientHintsBrands: [String]
    public let cookiesEnabled: Bool
    public let doNotTrack: String
    public let touchPoints: Int
    public let screenWidth: Int
    public let screenHeight: Int
    public let colorDepth: Int
    public let pixelRatio: Double
    public let webglState: String
    public let webglVendor: String
    public let webglRenderer: String
    public let webglVersion: String
    public let webglHash: String
    public let canvasState: String
    public let canvasHash: String
    public let audioState: String
    public let audioLabels: [String]

    public init(timeZone: String, offsetMinutes: Int, languages: [String], platform: String,
                userAgent: String, clientHintsPlatform: String? = nil, clientHintsMobile: Bool? = nil,
                clientHintsBrands: [String] = [], cookiesEnabled: Bool = true, doNotTrack: String = "未设置",
                touchPoints: Int = 0, screenWidth: Int = 0, screenHeight: Int = 0, colorDepth: Int = 24,
                pixelRatio: Double = 2, webglState: String = "passed", webglVendor: String = "",
                webglRenderer: String = "", webglVersion: String = "", webglHash: String = "",
                canvasState: String = "passed", canvasHash: String = "", audioState: String = "unavailable",
                audioLabels: [String] = []) {
        self.timeZone = timeZone
        self.offsetMinutes = offsetMinutes
        self.languages = languages
        self.platform = platform
        self.userAgent = userAgent
        self.clientHintsPlatform = clientHintsPlatform
        self.clientHintsMobile = clientHintsMobile
        self.clientHintsBrands = clientHintsBrands
        self.cookiesEnabled = cookiesEnabled
        self.doNotTrack = doNotTrack
        self.touchPoints = touchPoints
        self.screenWidth = screenWidth
        self.screenHeight = screenHeight
        self.colorDepth = colorDepth
        self.pixelRatio = pixelRatio
        self.webglState = webglState
        self.webglVendor = webglVendor
        self.webglRenderer = webglRenderer
        self.webglVersion = webglVersion
        self.webglHash = webglHash
        self.canvasState = canvasState
        self.canvasHash = canvasHash
        self.audioState = audioState
        self.audioLabels = audioLabels
    }
}

public struct HostCLIEnvObservation: Equatable, Sendable {
    public let cliInstallationPaths: [String]
    public let detectedAuthEnvKeys: [String]
    public var terminalOverrideDetected = false

    public init(cliInstallationPaths: [String] = [], detectedAuthEnvKeys: [String] = []) {
        self.cliInstallationPaths = cliInstallationPaths
        self.detectedAuthEnvKeys = detectedAuthEnvKeys
    }
}

public struct AuditStatePermitObservation: Equatable, Sendable {
    public let hasWriter: Bool
    public let needsRepair: Bool
    public let lockedReason: String?
    public let savingError: String?
    public let permitFingerprintMatches: Bool

    public init(hasWriter: Bool = true, needsRepair: Bool = false, lockedReason: String? = nil,
                savingError: String? = nil, permitFingerprintMatches: Bool = true) {
        self.hasWriter = hasWriter
        self.needsRepair = needsRepair
        self.lockedReason = lockedReason
        self.savingError = savingError
        self.permitFingerprintMatches = permitFingerprintMatches
    }
}

public struct AuditObservationSnapshot: Equatable, Sendable {
    public struct ManualUDPTest: Equatable, Sendable {
        let transport: NetworkTransport
        let exitIP: String?
        public let result: AuditCheckResult
        var isHistorical = false
    }

    public var now: Date = Date()
    public var configFingerprint: String = ""
    public var isCompleteL2: Bool = false
    public var inspectedChecks: Set<CheckID> = []
    public var local: LocalHealth = .unknown("网络连接待检测")
    public var transport: NetworkTransport? = nil
    public var udpTransport: NetworkTransport?
    public var lastManualUDPTest: ManualUDPTest?
    var usesManualUDP: Bool {
        if case .systemHTTPS = udpTransport ?? transport { return true }
        return false
    }
    public var lastConfirmedTransport: NetworkTransport? = nil
    public var verifyingTransportSwitch = false
    public var exit: ExitHealth = .unknown("出口待检测")
    /// Automatic checks retain the last manual diagnosis for warning rows.
    public var blockingOnly = false
    public var manualResults: [CheckID: AuditCheckResult] = [:]
    public var useBrowserForLocalChecks = true
    public var consecutiveEcosystemFailures = 0
    public var confirmCurrentIPAsBaselineForRecovery = false
    public var previousIP: String? = nil
    public var distinctIPCount48h: Int = 0
    public var historyCount: Int = 0
    public var processes: ProcessHealth? = nil
    public var statePermit: AuditStatePermitObservation = AuditStatePermitObservation()
    public var consistency: EgressConsistencyObservation? = nil
    public var ecosystem: EcosystemObservation? = nil
    public var intelligence: ProbeOutcome<IPIntelligenceData>? = nil
    public var ipv6: HostIPv6Observation? = nil
    public var nicDNS: HostNICDNSObservation? = nil
    public var dnsLeak: ProbeOutcome<DNSLeakObservation>? = nil
    public var stun: STUNObservation? = nil
    public var hostTimezone: HostTimezoneObservation? = nil
    public var hostLocale: HostLocaleObservation? = nil
    public var hostDevice: HostDeviceObservation? = nil
    public var browserRender: ProbeOutcome<BrowserRenderSnapshot>? = nil
    public var cliEnv: HostCLIEnvObservation? = nil
    public var cachedChecks: Set<CheckID> = []
    public var timedOutChecks: Set<CheckID> = []

    public mutating func invalidateUDPPath() {
        lastManualUDPTest?.isHistorical = true
        stun = nil
        manualResults.removeValue(forKey: .leakWebRTCUDP)
        timedOutChecks.remove(.leakWebRTCUDP)
        cachedChecks.remove(.leakWebRTCUDP)
        inspectedChecks.remove(.leakWebRTCUDP)
    }

    public mutating func noteUDPReferenceExit(_ ip: String?) {
        // A confirmed change retires this diagnosis even if the original IP returns.
        if let ip, ip != lastManualUDPTest?.exitIP { lastManualUDPTest?.isHistorical = true }
    }

    public mutating func mergeLocalObservations(from other: Self) {
        ipv6 = other.ipv6
        nicDNS = other.nicDNS
        hostTimezone = other.hostTimezone
        hostLocale = other.hostLocale
        cliEnv = other.cliEnv
        let local = Set(CheckID.configurableChecks.filter { $0.frequencyTier == .f3 })
        inspectedChecks = inspectedChecks.subtracting(local).union(other.inspectedChecks.intersection(local))
        timedOutChecks = timedOutChecks.subtracting(local).union(other.timedOutChecks.intersection(local))
    }

    public init() {}
}
