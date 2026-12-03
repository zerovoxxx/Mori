import CryptoKit
import Foundation

/// Execution tier of a check in the 2x2 unified gate model.
public enum CheckTier: String, Codable, CaseIterable, Sendable, Hashable {
    case l1 = "L1"
    case l2 = "L2"

    public var label: String {
        switch self {
        case .l1: return "L1 实时"
        case .l2: return "L2 门禁"
        }
    }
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
        case .network: return "网络路径与接管安全"
        case .egress: return "出口合规、一致性与生态可用性"
        case .ipIntelligence: return "IP 信誉与网络画像"
        case .leakProtection: return "协议与旁路防泄露"
        case .fingerprint: return "系统与浏览器环境指纹审计"
        case .gateHygiene: return "进程、门禁与 CLI 运行卫生"
        case .proxyClient: return "代理客户端专属检测（预留）"
        }
    }

    public var icon: String {
        switch self {
        case .network: return "network"
        case .egress: return "globe.asia.australia"
        case .ipIntelligence: return "checkmark.shield"
        case .leakProtection: return "antenna.radiowaves.left.and.right"
        case .fingerprint: return "desktopcomputer"
        case .gateHygiene: return "lock.shield"
        case .proxyClient: return "slider.horizontal.3"
        }
    }
}

/// Configurable enforcement action for the 14 non-hard checks.
public enum ConfigurableAction: String, Codable, CaseIterable, Sendable, Hashable {
    case block
    case warn
    case skip

    public var label: String {
        switch self {
        case .block: return "阻断"
        case .warn: return "告警"
        case .skip: return "跳过"
        }
    }
}

/// Unified two-level enforcement: Hard (non-overridable) vs Configurable (block/warn/skip).
public enum EnforcementPolicy: Equatable, Codable, Sendable, Hashable {
    case hard
    case configurable(ConfigurableAction)

    public var isHard: Bool {
        if case .hard = self { return true }
        return false
    }

    public var configurableAction: ConfigurableAction? {
        if case .configurable(let action) = self { return action }
        return nil
    }

    public var label: String {
        switch self {
        case .hard: return "硬门禁"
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

/// Unified 5-state verdict across all 22 checks.
public enum CheckStatus: String, Codable, CaseIterable, Sendable, Hashable {
    case pass
    case warn
    case fail
    case unknown
    case skip

    public var label: String {
        switch self {
        case .pass: return "通过"
        case .warn: return "提醒"
        case .fail: return "失败"
        case .unknown: return "未知"
        case .skip: return "已跳过"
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

    public var tier: CheckTier {
        switch self {
        case .netTransport, .netPathStability,
             .egressCountry, .egressRestricted, .egressIPPin,
             .gateProcessIntegrity, .gateStatePermit:
            return .l1
        default:
            return .l2
        }
    }

    public var isHard: Bool {
        switch self {
        case .netTransport, .netPathStability,
             .egressCountry, .egressRestricted, .egressIPPin, .egressConsistency,
             .gateProcessIntegrity, .gateStatePermit:
            return true
        default:
            return false
        }
    }

    public static let hardChecks: [CheckID] = allCases.filter(\.isHard)
    public static let configurableChecks: [CheckID] = allCases.filter { !$0.isHard }
    public static let l1Checks: [CheckID] = allCases.filter { $0.tier == .l1 }

    public static func checks(in domain: CheckDomain) -> [CheckID] {
        allCases.filter { $0.domain == domain }
    }

    /// Display titles are computed properties (not enum raw values) so release obfuscation covers sensitive terms.
    public var title: String {
        switch self {
        case .netTransport: return "代理 / 隧道路径与绕过规则安全"
        case .netPathStability: return "保护期间路径稳定性"
        case .egressCountry: return "主出口可达与目标地区匹配"
        case .egressRestricted: return "10 国受限地区硬阻断"
        case .egressIPPin: return "指定出口 IP 严格匹配"
        case .egressConsistency: return "多目标出口一致性"
        case .egressIPChurn: return "出口 IP 变化与 48h 抖动监测"
        case .egressEcosystem: return "Claude 生态可达性与服务状态"
        case .ipTrustScore: return "IP 纯净度 / 信任评分"
        case .ipRiskFlags: return "IP 代理 / 滥用 / 黑名单标记"
        case .ipNetworkType: return "IP 住宅 / 机房属性与 ASN 画像"
        case .leakIPv6: return "IPv6 旁路防护"
        case .leakNICDNS: return "物理网卡 DNS 安全（多网卡）"
        case .leakDNS: return "真实 DNS 出口防泄露"
        case .leakWebRTCUDP: return "WebRTC / UDP 防泄露"
        case .fpTimezone: return "系统与运行环境时区一致性"
        case .fpLocaleLang: return "系统地区、语言与 Claude 客户端语言"
        case .fpHostDevice: return "宿主机环境特征（字体 / VM / GPU）"
        case .fpBrowserRender: return "浏览器 / WebView 渲染与 UA 指纹"
        case .gateProcessIntegrity: return "受保护进程与安装入口完整性"
        case .gateStatePermit: return "守护状态、写入权与配置指纹闭环"
        case .gateCLIEnv: return "CLI 安装冲突与环境变量卫生"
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
}

/// Supported IP intelligence providers.
public enum IPIntelligenceProviderKind: String, Codable, CaseIterable, Sendable, Hashable {
    case netCoffee
    case customHTTPS
    case localIP2Proxy
    case disabled

    public var label: String {
        switch self {
        case .netCoffee: return "Net.Coffee（默认）"
        case .customHTTPS: return "自定义 HTTPS 接口"
        case .localIP2Proxy: return "本地 IP2PROXY.BIN"
        case .disabled: return "关闭"
        }
    }
}

/// Built-in gate policy presets.
public enum AuditPreset: String, Codable, CaseIterable, Sendable, Hashable {
    case standard
    case strict
    case minimal
    case custom

    public var label: String {
        switch self {
        case .standard: return "标准防护（默认）"
        case .strict: return "严格防护"
        case .minimal: return "轻量快速"
        case .custom: return "自定义"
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
    public var requireExactMultiTargetIP: Bool = false
    public var strictNICDNS: Bool = false
    public var allowedNICDNS: [String] = []
    public var udpBlockedByPolicy: Bool = false

    public init() {}

    public static func preset(_ preset: AuditPreset) -> AuditPolicyConfig {
        var config = AuditPolicyConfig()
        config.apply(preset: preset)
        return config
    }

    public mutating func apply(preset: AuditPreset) {
        switch preset {
        case .standard:
            actions = [:]
            for check in CheckID.configurableChecks { actions[check.rawValue] = .warn }
            strictNICDNS = false
            requireExactMultiTargetIP = false
        case .strict:
            let blocking: Set<CheckID> = [
                .egressEcosystem, .ipTrustScore, .ipRiskFlags,
                .leakIPv6, .leakNICDNS, .leakDNS, .leakWebRTCUDP,
                .fpTimezone, .gateCLIEnv
            ]
            actions = [:]
            for check in CheckID.configurableChecks {
                actions[check.rawValue] = blocking.contains(check) ? .block : .warn
            }
            strictNICDNS = true
        case .minimal:
            let skipped: Set<CheckID> = [
                .egressEcosystem, .ipTrustScore, .ipRiskFlags, .ipNetworkType,
                .leakDNS, .leakWebRTCUDP, .fpHostDevice, .fpBrowserRender
            ]
            actions = [:]
            for check in CheckID.configurableChecks {
                actions[check.rawValue] = skipped.contains(check) ? .skip : .warn
            }
            strictNICDNS = false
        case .custom:
            break
        }
    }

    public var matchedPreset: AuditPreset {
        let standard = AuditPolicyConfig.preset(.standard)
        if CheckID.configurableChecks.allSatisfy({ configurableAction(for: $0) == standard.configurableAction(for: $0) })
            && !strictNICDNS && !requireExactMultiTargetIP {
            return .standard
        }
        let strict = AuditPolicyConfig.preset(.strict)
        if CheckID.configurableChecks.allSatisfy({ configurableAction(for: $0) == strict.configurableAction(for: $0) })
            && strictNICDNS {
            return .strict
        }
        let minimal = AuditPolicyConfig.preset(.minimal)
        if CheckID.configurableChecks.allSatisfy({ configurableAction(for: $0) == minimal.configurableAction(for: $0) })
            && !strictNICDNS {
            return .minimal
        }
        return .custom
    }

    public func enforcement(for checkID: CheckID) -> EnforcementPolicy {
        if checkID.isHard { return .hard }
        return .configurable(actions[checkID.rawValue] ?? .warn)
    }

    public func configurableAction(for checkID: CheckID) -> ConfigurableAction {
        guard !checkID.isHard else { return .block }
        return actions[checkID.rawValue] ?? .warn
    }

    @discardableResult
    public mutating func setAction(_ action: ConfigurableAction, for checkID: CheckID) -> Bool {
        guard !checkID.isHard else { return false }
        actions[checkID.rawValue] = action
        return true
    }

    public func isSkipped(_ checkID: CheckID) -> Bool {
        guard !checkID.isHard else { return false }
        return actions[checkID.rawValue] == .skip
    }

    public var validationError: String? {
        for key in actions.keys {
            guard let id = CheckID(rawValue: key) else {
                return "门禁策略包含未知检查项：\(key)。"
            }
            if id.isHard {
                return "硬门禁检查项（\(id.rawValue)）不可降级或跳过。"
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
                return "自定义 IP 信誉接口必须为有效的 https:// 地址，且不得包含凭据或换行。"
            }
        }
        if !customReputationThreshold.isFinite || customReputationThreshold < 0 || customReputationThreshold > 100 {
            return "自定义信誉风险阈值必须在 0 至 100 之间。"
        }
        if !(1...30).contains(customReputationCacheDays) {
            return "自定义信誉缓存天数必须在 1 至 30 天之间。"
        }
        if providerKind == .localIP2Proxy {
            let trimmed = ip2ProxyDatabasePath.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || !(trimmed.hasPrefix("/") || trimmed.hasPrefix("~/"))
                || trimmed.contains("\0") || trimmed.contains("\n") || trimmed.utf8.count >= Int(MAXPATHLEN) {
                return "本地 IP2PROXY.BIN 路径必须为绝对路径或 ~/ 开头的有效路径。"
            }
        }
        for dns in allowedNICDNS {
            let trimmed = dns.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, IPAddress.normalized(trimmed) != nil else {
                return "允许的物理网卡 DNS 列表中包含无效 IP 地址：\(dns)。"
            }
        }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case actions, providerKind, customReputationURL, customReputationThreshold, customReputationCacheDays
        case ip2ProxyDatabasePath, enableASNFallback, requireExactMultiTargetIP, strictNICDNS, allowedNICDNS, udpBlockedByPolicy
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decodedActions = try values.decodeIfPresent([String: ConfigurableAction].self, forKey: .actions) ?? [:]
        // Fail-closed: reject serialized payloads attempting to downgrade or skip any Hard check.
        for (rawKey, _) in decodedActions {
            if let id = CheckID(rawValue: rawKey), id.isHard {
                throw DecodingError.dataCorruptedError(
                    forKey: .actions,
                    in: values,
                    debugDescription: "Hard check \(rawKey) cannot be overridden in auditPolicy.actions"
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
        requireExactMultiTargetIP = try values.decodeIfPresent(Bool.self, forKey: .requireExactMultiTargetIP) ?? false
        strictNICDNS = try values.decodeIfPresent(Bool.self, forKey: .strictNICDNS) ?? false
        allowedNICDNS = try values.decodeIfPresent([String].self, forKey: .allowedNICDNS) ?? []
        udpBlockedByPolicy = try values.decodeIfPresent(Bool.self, forKey: .udpBlockedByPolicy) ?? false
    }
}

/// Complete unified audit report produced by `AuditEvaluator` / `GateAuditRunner`.
public struct AuditReport: Codable, Equatable, Sendable {
    public let configFingerprint: String
    public let transport: NetworkTransport?
    public let completedAt: Date
    public let tier: CheckTier
    public let isCompleteL2: Bool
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

    public var hardChecks: [AuditCheckResult] { checks.filter { $0.enforcement.isHard } }
    public var configurableChecks: [AuditCheckResult] { checks.filter { !$0.enforcement.isHard } }
    public var hardPassCount: Int { hardChecks.filter { $0.status == .pass }.count }
    public var hardTotalCount: Int { hardChecks.count }

    public var blockingFailures: [AuditCheckResult] {
        checks.filter { check in
            let blocks: Bool
            switch check.enforcement {
            case .hard: blocks = true
            case .configurable(let action): blocks = (action == .block)
            }
            return blocks && (check.status == .fail || check.status == .unknown)
        }
    }

    public var overallStatus: CheckStatus {
        if blockingFailures.contains(where: { $0.status == .fail }) { return .fail }
        if blockingFailures.contains(where: { $0.status == .unknown }) { return .unknown }
        if checks.contains(where: { $0.status == .fail || $0.status == .warn || $0.status == .unknown }) {
            return .warn
        }
        return checks.contains(where: { $0.status == .pass }) ? .pass : .unknown
    }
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
    public let reachable: Bool
    public let error: String?

    public init(host: String, httpStatus: Int? = nil, milliseconds: Int, reachable: Bool, error: String? = nil) {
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

    public init(ip: String, countryCode: String? = nil, country: String? = nil,
                region: String? = nil, city: String? = nil, isp: String? = nil) {
        self.ip = ip
        self.countryCode = countryCode
        self.country = country
        self.region = region
        self.city = city
        self.isp = isp
    }

    public var geoSummary: String {
        [country, region, city, isp].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

public struct DNSLeakObservation: Equatable, Sendable {
    public let resolvers: [DNSLeakResolver]
    public init(resolvers: [DNSLeakResolver]) { self.resolvers = resolvers }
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
    public var now: Date = Date()
    public var configFingerprint: String = ""
    public var isCompleteL2: Bool = false
    public var local: LocalHealth = .unknown("等待检测网络路径。")
    public var transport: NetworkTransport? = nil
    public var lastConfirmedTransport: NetworkTransport? = nil
    public var exit: ExitHealth = .unknown("等待检测出口。")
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

    public init() {}
}
