import SwiftUI
import AppKit
import MoriCore

enum MoriPage: String, CaseIterable {
    case overview = "保护概览"
    case environmentGate = "环境门禁检测"
    case settings = "出口与规则"
    case tests = "保护测试"
    case activity = "事件记录"

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .environmentGate: return "shield.lefthalf.filled.badge.checkmark"
        case .settings: return "slider.horizontal.3"
        case .tests: return "checkmark.shield"
        case .activity: return "clock.arrow.circlepath"
        }
    }
}

struct MoriView: View {
    @ObservedObject var model: MoriModel
    @State private var page: MoriPage
    @State private var draft: MoriSettings
    @State private var apiKeyDraft = ""
    @State private var confirmEnable = false
    @State private var confirmPause = false
    @State private var confirmRealTest = false
    private let accent = Color(red: 0.13, green: 0.37, blue: 0.78)

    private static let mascot: NSImage = {
        if let url = Bundle.main.url(forResource: "MoriMascot", withExtension: "png"),
           let image = NSImage(contentsOf: url) { return image }
        return NSApplication.shared.applicationIconImage
    }()

    private static let appVersion: String? = {
        let key = "CFBundleShortVersionString"
        if let version = Bundle.main.object(forInfoDictionaryKey: key) as? String {
            return version
        }
        #if DEBUG
        let infoURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("packaging/Info.plist")
        let info = try? NSDictionary(contentsOf: infoURL, error: ())
        return info?[key] as? String
        #else
        return nil
        #endif
    }()

    init(model: MoriModel, initialPage: MoriPage = .overview) {
        self.model = model
        _page = State(initialValue: initialPage)
        _draft = State(initialValue: model.state.settings)
    }

    private var statusColor: Color {
        if model.state.lockedReason != nil { return .red }
        if !model.state.enabled { return .orange }
        switch model.decision {
        case .allow: return .green
        case .warn, .wait: return .orange
        case .trip: return .red
        }
    }

    private var networkColor: Color {
        switch model.networkStatus {
        case .healthy: return .green
        case .unsafe: return .red
        case .unknown: return .orange
        }
    }

    private var processColor: Color {
        switch model.processStatus {
        case .healthy: return .green
        case .partial, .unknown: return .orange
        }
    }

    private var exitDecision: Decision {
        MoriPolicy.evaluate(settings: model.state.settings, local: .healthy(interface: ""), exit: model.exit)
    }

    private var exitColor: Color {
        switch exitDecision {
        case .allow, .warn: return .green
        case .trip: return .red
        case .wait: return .orange
        }
    }

    private var exitDetail: String {
        switch exitDecision {
        case .allow: return "出口规则通过"
        case .warn(let reason), .trip(let reason), .wait(let reason): return reason
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(page.rawValue).font(.system(size: 26, weight: .semibold))
                        Text(subtitle).foregroundStyle(.secondary).font(.system(size: 13))
                    }
                    Spacer()
                    if page == .overview {
                        if model.checking { ProgressView().controlSize(.small) }
                        Button { model.recheck() } label: {
                            Label("立即检查", systemImage: "arrow.clockwise")
                        }.disabled(model.checking)
                    }
                }.padding(28)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let error = model.savingError {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red).padding().frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        }
                        switch page {
                        case .overview: overview
                        case .environmentGate:
                            EnvironmentGateView(model: model, appVersion: Self.appVersion ?? "dev")
                        case .settings: settingsContent
                        case .tests: tests
                        case .activity: activity
                        }
                    }.padding(28)
                }
                Divider()
                HStack {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(model.statusTitle)
                    Spacer()
                    Text("本机检查约 2 秒 · 出口检查约 10 秒 · 统一门禁 22 项")
                }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 28).padding(.vertical, 12)
            }.background(Color(nsColor: .windowBackgroundColor))
        }
        .tint(accent)
        .onChange(of: page) { newPage in
            if newPage == .environmentGate {
                model.enterEnvironmentGateTab()
            } else if newPage == .settings {
                draft = model.state.settings
            }
        }
        .onChange(of: model.state.settings) { latest in
            if page != .settings { draft = latest }
        }
        .alert("启用保护与自动急停？", isPresented: $confirmEnable) {
            Button("取消", role: .cancel) {}
            Button("启用保护") { model.enableProtection() }
        } message: {
            Text("确认异常后会终止当前用户选中的 Claude 进程，包括从其他入口启动的进程。正在生成的回答或执行中的任务可能中断。网络超时只告警。")
        }
        .alert("暂停保护？", isPresented: $confirmPause) {
            Button("取消", role: .cancel) {}
            Button("暂停保护", role: .destructive) { model.pauseProtection() }
        } message: { Text("暂停后不再执行急停，现有 Claude 会继续运行。已有锁定不会被清除。") }
        .alert("真实测试会关闭 Claude", isPresented: $confirmRealTest) {
            Button("取消", role: .cancel) {}
            Button("确认急停并锁定", role: .destructive) { model.realStopTest() }
        } message: {
            Text("会终止当前用户选中的 Claude Desktop / Code 进程，并持续阻止其运行，直到检查通过并手动解锁。请先保存工作。")
        }
        .alert("Mori", isPresented: Binding(get: { !model.notice.isEmpty }, set: { if !$0 { model.notice = "" } })) {
            Button("知道了") { model.notice = "" }
        } message: { Text(model.notice) }
    }

    private var subtitle: String {
        switch page {
        case .overview: return "为 Claude 的每次启动与持续运行检查代理环境。"
        case .environmentGate: return "统一 2×2 全局门禁规则与 6 大域 22 项环境指纹审计，含多物理网卡 DNS 泄露检测。"
        case .settings: return "配置目标地区（硬禁 10 国受限区）、门禁策略预设、严格物理网卡 DNS 与 IP 信誉数据源。"
        case .tests: return "先安全演练，再按需验证真实急停。"
        case .activity: return "查看检测变化、锁定原因与恢复操作。"
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 8) {
                Image(nsImage: Self.mascot).resizable().interpolation(.high)
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("ACCOUNT").font(.system(size: 10, weight: .bold)).tracking(2)
                    HStack(spacing: 5) {
                        Text("Mori")
                            .font(.system(size: 21, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                        if let version = Self.appVersion {
                            Text(verbatim: version)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .foregroundStyle(Color.primary.opacity(0.8))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 3)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                                .accessibilityLabel("版本 \(version)")
                        }
                    }
                }
            }.padding(.top, 12)
            VStack(alignment: .leading, spacing: 7) {
                ForEach(MoriPage.allCases, id: \.self) { item in
                    Button { page = item } label: {
                        SidebarNavigationLabel(title: item.rawValue, systemImage: item.icon,
                                               isSelected: page == item, accent: accent)
                    }.buttonStyle(.plain)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                Label("系统网络检测", systemImage: "network").font(.system(size: 12, weight: .medium))
                Text("macOS · 隧道 / HTTPS 代理").font(.system(size: 11)).foregroundStyle(.secondary)
                Divider().padding(.vertical, 4)
                Text("关闭窗口后仍在菜单栏运行。\n退出应用会停止保护。")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineSpacing(4)
            }
        }.padding(20).frame(width: 184).frame(maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor))
    }

    private var overview: some View {
        Group {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 15) {
                    if model.state.lockedReason != nil {
                        Image(systemName: "lock.shield.fill").font(.system(size: 38)).foregroundStyle(statusColor)
                    } else {
                        Image(nsImage: Self.mascot).resizable().interpolation(.high)
                            .frame(width: 58, height: 58)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        Text(model.statusTitle).font(.system(size: 27, weight: .semibold)).foregroundStyle(statusColor)
                        Text(model.statusDetail).font(.system(size: 13)).foregroundStyle(statusColor).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Text(model.state.enabled ? "ACTIVE" : "OBSERVE")
                        .font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(statusColor.opacity(0.10), in: Capsule()).foregroundStyle(statusColor)
                }
                HStack(spacing: 12) {
                    if model.state.enabled {
                        Button("暂停保护") { confirmPause = true }
                    } else {
                        Button("启用保护") { confirmEnable = true }.buttonStyle(.borderedProminent)
                    }
                    if model.state.lockedReason != nil {
                        Button("重新检查并解锁") { model.recover() }
                            .disabled(!model.state.enabled || model.checking || model.stopping)
                    }
                    if model.stopping { ProgressView().controlSize(.small); Text("正在急停…").font(.caption) }
                }
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
                .background(statusColor.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(statusColor.opacity(0.18), lineWidth: 1))

            card("门禁清单健康汇总", icon: "shield.lefthalf.filled.badge.checkmark") {
                let report = model.auditReport
                let configWarnOrFail = report.configurableChecks.filter { $0.status == .warn || $0.status == .fail || $0.status == .unknown }.count
                let skippedCount = report.configurableChecks.filter { $0.status == .skip }.count
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("硬门禁 \(report.hardPassCount)/\(report.hardTotalCount) 通过 · 可配项待关注 \(configWarnOrFail) 项 · 已跳过 \(skippedCount) 项")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(report.overallStatus.color)
                        Text("启动与解锁前将按 L1+L2 统一门禁评估全部 22 项规则，硬门禁不可跳过。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("查看环境门禁检测") { page = .environmentGate }
                }
            }

            EqualHeightRow(minimumHeight: 144) {
                card("代理与隧道", icon: "network") {
                    Text(model.networkStatus.summary).font(.system(size: 14, weight: .medium)).foregroundStyle(networkColor)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(model.networkGuidance)
                        .font(.caption).foregroundStyle(.secondary)
                }
                card("当前出口", icon: "globe.asia.australia") {
                    if let observation = model.currentObservation {
                        Text(model.hideIP ? "••••••••" : observation.ip)
                            .font(.system(size: 17, weight: .medium, design: .monospaced))
                            .foregroundStyle(exitColor).textSelection(.enabled)
                        Text("地区 \(observation.country)  /  目标 \(model.state.settings.country)").font(.caption).foregroundStyle(exitColor)
                        Text(exitDetail).font(.caption).foregroundStyle(exitColor).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("暂时无法确认").font(.system(size: 16, weight: .medium)).foregroundStyle(.orange)
                        Text("网络超时不会关闭正在运行的 Claude。").font(.caption).foregroundStyle(.secondary)
                    }
                    if let checked = model.lastChecked {
                        Text("最近检查 \(checked.formatted(date: .omitted, time: .standard))").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }

            card("进程检查", icon: "app.badge.checkmark") {
                Text(model.processStatus.summary)
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(processColor).fixedSize(horizontal: false, vertical: true)
                Text("仅监测当前用户的 Claude Desktop / Code。其他软件的 Node 进程不会阻断检查；网络异常时终止已核实的 Claude 目标，少数目标无法核实时单独提示。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            card("受保护的启动", icon: "play.circle") {
                HStack(spacing: 12) {
                    Button { model.launchDesktop() } label: { Label("启动 Claude Desktop", systemImage: "macwindow") }
                        .disabled(!model.state.enabled || model.state.lockedReason != nil || !model.state.settings.protectDesktop || model.checking)
                    Button { model.launchCLI() } label: { Label("启动 Claude Code", systemImage: "terminal") }
                        .disabled(!model.state.enabled || model.state.lockedReason != nil || !model.state.settings.protectCLI || model.checking)
                }
                if model.state.settings.protectDesktop {
                    installationStatus("Claude Desktop", available: model.desktopAvailable)
                }
                if model.state.settings.protectCLI {
                    installationStatus("Claude Code", available: model.cliAvailable)
                }
                Text("每次启动前重新检查网络、出口、进程与 L2 门禁规则，终端执行前再次校验配置指纹。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Label("进程级保护存在检测窗口；不绑定特定代理客户端，也不修改系统网络/时区配置。", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func installationStatus(_ name: String, available: Bool?) -> some View {
        Group {
            if let available {
                Label(available ? "\(name)：已找到安装入口" : "\(name)：未找到安装入口，无法受管启动",
                      systemImage: available ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(available ? Color.green : .red)
            } else {
                Label("\(name)：正在检查安装入口…", systemImage: "clock").foregroundStyle(.secondary)
            }
        }.font(.caption)
    }

    var settingsContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            card("目标地区", icon: "globe") {
                HStack {
                    Text("国家 / 地区代码").frame(width: 125, alignment: .leading)
                    TextField("JP", text: $draft.country).textFieldStyle(.roundedBorder).frame(width: 80)
                        .onChange(of: draft.country) { draft.country = $0.uppercased() }
                    Menu("常用地区") {
                        ForEach(["JP", "US", "SG", "GB", "DE", "CA", "AU", "KR", "TW"], id: \.self) { code in
                            Button(code) { draft.country = code }
                        }
                    }.frame(width: 110)
                }
                if let restricted = RestrictedRegions.name(forCountryCode: draft.country) {
                    Label("目标地区禁止选择受限地区：\(restricted)（\(draft.country)）", systemImage: "xmark.octagon.fill")
                        .font(.caption).foregroundStyle(.red)
                }
                Text("硬禁 10 国受限地区（CN/HK/MO/RU/KP/IR/SY/CU/BY/VE）并内嵌离线 APNIC 中国大陆 IPv4 查找表。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            card("门禁策略预设与严格规则", icon: "shield.lefthalf.filled.badge.checkmark") {
                HStack(spacing: 12) {
                    Text("门禁策略预设").frame(width: 125, alignment: .leading)
                    Picker("", selection: Binding(
                        get: { draft.auditPolicy.matchedPreset },
                        set: { draft.auditPolicy.apply(preset: $0) }
                    )) {
                        ForEach(AuditPreset.allCases, id: \.self) { preset in
                            Text(preset.label).tag(preset)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }
                Toggle("严格物理网卡 DNS 模式（私网路由器与公网 IPv6 DNS 升为失败）", isOn: $draft.auditPolicy.strictNICDNS)
                Toggle("多目标出口一致性要求完全同 IP（默认同国不同 IP 仅提醒）", isOn: $draft.auditPolicy.requireExactMultiTargetIP)
                Toggle("节点已禁用 UDP 转发（STUN 零响应按通过标注）", isOn: $draft.auditPolicy.udpBlockedByPolicy)
                Text("8 项硬门禁不可降级或跳过；14 项可配规则也可在「环境门禁检测」页逐行实时切换阻断/告警/跳过。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            card("IP 信誉数据源", icon: "checkmark.shield") {
                HStack(spacing: 12) {
                    Text("主信誉数据源").frame(width: 125, alignment: .leading)
                    Picker("", selection: $draft.auditPolicy.providerKind) {
                        ForEach(IPIntelligenceProviderKind.allCases, id: \.self) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 220)
                }

                if draft.auditPolicy.providerKind == .customHTTPS {
                    let keyLoadResult = model.apiKeyLoadResult(for: draft.auditPolicy.customReputationURL)
                    let hasConfiguredKey: Bool = {
                        if case .configured = keyLoadResult { return true }
                        return false
                    }()
                    let keyReadError: String? = {
                        if case .unreadable(let message) = keyLoadResult { return message }
                        return nil
                    }()
                    TextField("自定义 HTTPS 信誉接口 URL（例如 https://reputation.example/check）",
                              text: $draft.auditPolicy.customReputationURL)
                        .textFieldStyle(.roundedBorder)
                    HStack(spacing: 10) {
                        SecureField(
                            hasConfiguredKey
                                ? "API Key 已配置（留空保持当前绑定密钥；修改 URL 后须重新填写）"
                                : "可选 API Key（仅经 stdin X-API-Key 发送，不落明文配置）",
                            text: $apiKeyDraft
                        )
                        .textFieldStyle(.roundedBorder)
                        Button("更新密钥") {
                            if model.saveCustomAPIKey(apiKeyDraft, for: draft.auditPolicy.customReputationURL) {
                                apiKeyDraft = ""
                            }
                        }
                        .disabled(apiKeyDraft.isEmpty || !AuditSecretStore.isValidHTTPSURL(draft.auditPolicy.customReputationURL))
                        if hasConfiguredKey || keyReadError != nil {
                            Button("清除密钥") { model.clearCustomAPIKey() }
                        }
                    }
                    if let keyReadError {
                        Text(keyReadError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    HStack(spacing: 16) {
                        Stepper("风险阻断阈值：\(Int(draft.auditPolicy.customReputationThreshold))",
                                value: $draft.auditPolicy.customReputationThreshold, in: 0...100, step: 5)
                        Stepper("缓存天数：\(draft.auditPolicy.customReputationCacheDays) 天",
                                value: $draft.auditPolicy.customReputationCacheDays, in: 1...30)
                    }
                    .font(.caption)
                } else if draft.auditPolicy.providerKind == .localIP2Proxy {
                    TextField("本地 IP2PROXY.BIN 路径（绝对路径或 ~/ 开头）",
                              text: $draft.auditPolicy.ip2ProxyDatabasePath)
                        .textFieldStyle(.roundedBorder)
                    Text("纯本地只读解析 PX1–PX12 二进制数据库（严格限 128 跳防畸形索引），零外部网络请求。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Toggle("缺失住宅/机房属性时启用 4 源 ASN + PeeringDB 回退", isOn: $draft.auditPolicy.enableASNFallback)
            }

            card("指定出口 IP", icon: "pin") {
                Toggle("启用严格 IP 匹配", isOn: $draft.pinEnabled)
                HStack {
                    TextField("例如 203.0.113.10（请填写你的实际公网 IP）", text: $draft.pinnedIP)
                        .textFieldStyle(.roundedBorder).disabled(!draft.pinEnabled)
                    Button("使用当前出口") {
                        if let observation = model.currentObservation {
                            draft.pinnedIP = observation.ip
                            draft.pinEnabled = true
                        }
                    }.disabled(model.currentObservation == nil || Date().timeIntervalSince(model.currentObservation?.timestamp ?? .distantPast) > 25)
                }
                Text("留在未启用状态时，同地区 IP 变化只提醒。启用后地址必须一致，自动检测不会覆盖这里的设置。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            card("保护对象", icon: "app.badge.checkmark") {
                Toggle("Claude Desktop", isOn: $draft.protectDesktop)
                Toggle("Claude Code", isOn: $draft.protectCLI)
                Text("仅处理当前用户匹配到的 Claude 进程。锁定期间从其他入口启动，也会在巡检后终止。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            card("安装位置（可选）", icon: "folder") {
                Text("默认自动发现安装位置；自定义目录、命令别名或特殊版本管理器可填写路径。监测与启动使用相同的发现结果。")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Claude Desktop .app 路径，留空自动发现", text: $draft.desktopApplicationPath)
                    .textFieldStyle(.roundedBorder)
                TextField("Claude Code 可执行命令路径，留空自动发现", text: $draft.cliExecutablePath)
                    .textFieldStyle(.roundedBorder)
                Text("Desktop 会核对应用标识；CLI 路径仅填写可信的 Claude 安装入口。支持绝对路径和 ~/。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Button("保存并重新检查") {
                    if !apiKeyDraft.isEmpty && draft.auditPolicy.providerKind == .customHTTPS {
                        guard model.saveCustomAPIKey(apiKeyDraft, for: draft.auditPolicy.customReputationURL) else {
                            return
                        }
                        apiKeyDraft = ""
                    }
                    model.saveSettings(draft)
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.validationError != nil || model.stopping)
                if let error = draft.validationError { Text(error).font(.caption).foregroundStyle(.orange) }
                Spacer()
            }
            Text("修改规则不会解除已有锁定。启动或解锁时若无法确认出口或门禁阻断项未通过，门禁保持关闭。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var tests: some View {
        Group {
            card("安全模拟演练", icon: "testtube.2") {
                Text("使用独立的模拟状态，验证与真实保护相同的 L1/L2 判定逻辑。不会关闭任何进程，也不会更改真实锁定。")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(["网络超时", "地区漂移", "IP 不匹配", "代理退出", "受限地区 (CN/HK)", "L2 可配项阻断"], id: \.self) { scenario in
                        Button { model.simulate(scenario) } label: {
                            Label(scenario, systemImage: "play.circle").frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                    }
                }
                if !model.simulationOutput.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(model.simulationOutput.enumerated()), id: \.offset) { entry in
                            Text(entry.element).font(.system(size: 12, design: .monospaced))
                        }
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                }
            }
            card("真实急停测试", icon: "exclamationmark.shield") {
                Text("关闭选中的真实 Claude 进程并进入锁定。用于验证进程识别、终止权限和手动恢复，不验证真实网络故障。")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
                Button("测试真实急停…", role: .destructive) { confirmRealTest = true }
                    .disabled(!model.state.enabled || model.stopping)
                if !model.state.enabled { Text("先在保护概览中启用保护。").font(.caption).foregroundStyle(.secondary) }
            }
            card("手动验收顺序", icon: "list.number") {
                Text("1. 先演练网络超时与 L2 可配项阻断，确认运行中进程保留不急停。\n2. 演练受限地区 (CN/HK) 与地区漂移，确认触发锁定并保持。\n3. 保存工作后执行真实急停测试。\n4. 返回概览，检查并解锁，再通过门禁启动。")
                    .font(.system(size: 13)).lineSpacing(7)
            }
        }
    }

    private var activity: some View {
        card("最近 200 条事件", icon: "clock") {
            ForEach(model.events) { event in
                HStack(alignment: .top, spacing: 18) {
                    Text(event.time.formatted(date: .omitted, time: .standard))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
                    Text(event.text).font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                }.padding(.vertical, 6)
                if event.id != model.events.last?.id { Divider() }
            }
        }
    }

    private func card<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 16, height: 16)
                Text(title)
            }.font(.system(size: 13, weight: .semibold)).accessibilityElement(children: .combine)
            content()
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }
}
