import AppKit
import SwiftUI
import MoriCore

enum MoriEventFilter: String, CaseIterable, Sendable {
    case all
    case audit
    case gate
    case policy
    case process

    var label: String {
        switch self {
        case .all: return "全部记录"
        case .audit: return "门禁审计"
        case .gate: return "启动许可"
        case .policy: return "策略配置"
        case .process: return "进程监测"
        }
    }

    var category: MoriEventCategory? {
        switch self {
        case .all: return nil
        case .audit: return .audit
        case .gate: return .gate
        case .policy: return .policy
        case .process: return .process
        }
    }
}

private struct MoriDiagnosticsSnapshot: Identifiable {
    let id = UUID()
    let result: Result<String, Error>
}

struct MoriView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var model: MoriModel
    @AppStorage(MoriStatusBarDisplayMode.storageKey)
    private var statusBarDisplayModeRaw = MoriStatusBarDisplayMode.compact.rawValue

    @State private var draft: MoriSettings
    @State private var apiKeyDraft = ""
    @State private var eventFilter: MoriEventFilter
    @State private var selectedDrill: String?
    @State private var diagnosticsSnapshot: MoriDiagnosticsSnapshot?
    @State private var confirmEnable = false
    @State private var confirmPause = false
    @State private var confirmRealTest = false

    private static let commonRegions = ["JP", "US", "SG", "GB", "DE", "CA", "AU", "KR", "TW"]

    private static let simulationDrills: [(name: String, subtitle: String)] = [
        ("网络超时", "验证超时只告警、不误杀"),
        ("地区漂移", "L1 硬门禁急停并锁定"),
        ("10国受限(CN)", "离线 CN 表零延迟硬阻断"),
        ("IP 不匹配", "固定 IP 漂移急停锁定"),
        ("代理退出", "ECONNREFUSED 路径失效"),
        ("L2 可配项阻断", "阻断新启动但不急停进程"),
    ]

    private static let appVersion: String? = {
        let key = "CFBundleShortVersionString"
        if Bundle.main.bundleIdentifier == MoriIdentity.bundleIdentifier,
           let version = Bundle.main.object(forInfoDictionaryKey: key) as? String {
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
        return Bundle.main.object(forInfoDictionaryKey: key) as? String
        #endif
    }()

    init(model: MoriModel, initialPage: MoriPage? = nil, initialEventFilter: MoriEventFilter = .all) {
        self.model = model
        if let initialPage {
            model.activePage = initialPage
        }
        _draft = State(initialValue: model.state.settings)
        _eventFilter = State(initialValue: initialEventFilter)
    }

    private var overallPostureTone: MoriTone {
        MoriTheme.postureTone(
            locked: model.state.lockedReason != nil,
            enabled: model.state.enabled,
            l1Decision: model.decision,
            hasConfirmedL2Block: model.hasConfirmedL2Block,
            nonBlockingIssueCount: model.auditReport.nonBlockingIssueCount
        )
    }

    private var isBlockingState: Bool {
        model.state.lockedReason != nil || model.hasConfirmedL2Block || {
            if case .trip = model.decision { return true }
            return false
        }()
    }

    private var gateSidebarBadge: (text: String, tone: MoriTone) {
        let report = model.auditReport
        if !report.confirmedBlockingFailures.isEmpty {
            return ("阻断", .fail)
        }
        if report.attentionCount > 0 {
            return (String(report.attentionCount), .warn)
        }
        return ("\(report.passCount)/\(report.checks.count)", .pass)
    }

    private var guardFooterLabel: String {
        if model.state.lockedReason != nil { return "保护已锁定" }
        return model.state.enabled ? "实时守卫中" : "观察模式"
    }

    private var footerVerdictText: String {
        if model.state.lockedReason != nil { return "保护已锁定" }
        if model.hasConfirmedL2Block { return "L2 门禁阻断新启动" }
        if !model.state.enabled { return "观察模式" }
        if case .wait = model.decision { return "等待网络确认" }
        return "保护运行中"
    }

    private var footerScanText: String {
        if model.auditRunning || model.auditStale || model.auditStage.contains("已取消") {
            return model.auditStage
        }
        if model.checking { return "正在刷新代理与出口…" }
        let ts = model.auditReport.completedAt.formatted(date: .omitted, time: .standard)
        return model.auditReport.isCompleteL2
            ? "最近检测 \(ts) · 缓存有效"
            : "本机基线 \(ts) · 待全检"
    }

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)

        HStack(spacing: 0) {
            sidebar(palette: palette)

            Rectangle()
                .fill(palette.border)
                .frame(width: 1)

            VStack(alignment: .leading, spacing: 0) {
                pageHeader(palette: palette)

                Rectangle()
                    .fill(palette.borderSoft)
                    .frame(height: 1)

                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if let error = model.savingError {
                                HStack(spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                    Text(error)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.fail)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(palette.failBg, in: RoundedRectangle(cornerRadius: 9))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9)
                                        .stroke(palette.failBorder, lineWidth: 1)
                                )
                            }

                            switch model.activePage {
                            case .overview:
                                overviewPage(palette: palette)
                            case .environmentGate:
                                EnvironmentGateView(
                                    model: model,
                                    onSelectScrollTarget: { id in
                                        DispatchQueue.main.async {
                                            withAnimation(.easeOut(duration: 0.2)) {
                                                scrollProxy.scrollTo(id, anchor: .center)
                                            }
                                        }
                                    }
                                )
                            case .settings:
                                settingsPage(palette: palette)
                            case .tests:
                                testsPage(palette: palette)
                            case .activity:
                                activityPage(palette: palette)
                            }
                        }
                        .padding(.top, 16)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 24)
                    }
                    .background(palette.windowBg)
                }

                Rectangle()
                    .fill(palette.borderSoft)
                    .frame(height: 1)

                pageFooter(palette: palette)
            }
            .background(palette.windowBg)
        }
        .ignoresSafeArea(.container, edges: .top)
        .tint(palette.brand)
        .onChange(of: model.activePage) { newPage in
            if newPage == .environmentGate {
                model.enterEnvironmentGateTab()
            } else if newPage == .settings {
                draft = model.state.settings
            }
        }
        .onChange(of: model.state.settings) { latest in
            if model.activePage != .settings {
                draft = latest
            }
        }
        .sheet(item: $diagnosticsSnapshot) { snapshot in
            MoriDiagnosticsPreviewSheet(exportResult: snapshot.result)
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
        } message: {
            Text("暂停后不再执行急停，现有 Claude 会继续运行。已有锁定不会被清除。")
        }
        .alert("真实测试会关闭 Claude", isPresented: $confirmRealTest) {
            Button("取消", role: .cancel) {}
            Button("确认急停并锁定", role: .destructive) { model.realStopTest() }
        } message: {
            Text("会终止当前用户选中的 Claude Desktop / Code 进程，并持续阻止其运行，直到检查通过并手动解锁。请先保存工作。")
        }
        .alert("Mori", isPresented: Binding(get: { !model.notice.isEmpty }, set: { if !$0 { model.notice = "" } })) {
            Button("知道了") { model.notice = "" }
        } message: {
            Text(model.notice)
        }
    }

    // MARK: - Left Sidebar (214pt)

    private func sidebar(palette: MoriPalette) -> some View {
        let badge = gateSidebarBadge

        return VStack(alignment: .leading, spacing: 0) {
            // Safe breathing room for native macOS traffic lights under .hiddenTitleBar
            Spacer().frame(height: 36)

            // Brand Lockup (New Forest Arch Lock Shield icon, zero legacy ACCOUNT eyebrow)
            HStack(spacing: 11) {
                MoriAppIconView(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text("Mori")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(palette.ink)
                            .fixedSize(horizontal: true, vertical: false)
                        if let version = Self.appVersion {
                            Text(verbatim: version)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(palette.ink2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(palette.verBg, in: Capsule())
                                .accessibilityLabel("版本 \(version)")
                        }
                    }
                    Text("统一环境门禁")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.ink3)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 18)

            // 5-Tab Navigation List
            VStack(alignment: .leading, spacing: 4) {
                ForEach(MoriPage.allCases, id: \.self) { item in
                    Button {
                        model.focusedCheckID = nil
                        model.activePage = item
                    } label: {
                        SidebarNavigationLabel(
                            title: item.title,
                            systemImage: item.icon,
                            isSelected: model.activePage == item,
                            badgeText: item == .environmentGate ? badge.text : nil,
                            badgeTone: item == .environmentGate ? badge.tone : nil
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 16)

            // Sidebar Footer: Guard Heartbeat Card + Tray Hint
            Rectangle()
                .fill(palette.border)
                .frame(height: 1)
                .padding(.bottom, 12)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    MoriPulseDot(tone: overallPostureTone, size: 8)
                    Text(guardFooterLabel)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("#\(model.configFingerprintShort)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(palette.ink3)
                        .lineLimit(1)
                }
                Text("本机 2 秒 / 出口 10 秒")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.ink3)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(palette.border, lineWidth: 1)
            )

            Text("关窗后驻留菜单栏继续守护，退出应用将停止监控。")
                .font(.system(size: 12))
                .foregroundStyle(palette.ink3)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 3)
                .padding(.top, 10)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .frame(width: 214)
        .frame(maxHeight: .infinity)
        .background(palette.sidebarBg)
    }

    // MARK: - Single-Line Page Header & 34pt Footer

    private func pageHeader(palette: MoriPalette) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.activePage.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                Text(model.activePage.subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            HStack(spacing: 7) {
                if model.activePage == .overview {
                    Button {
                        if model.hasConfirmedL2Block {
                            model.startFullAudit(forceRefresh: true)
                        } else {
                            model.recheck()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise")
                            Text((model.checking || model.auditRunning) ? "检查中…" : "立即检查")
                        }
                    }
                    .buttonStyle(MoriButtonStyle(variant: .secondary))
                    .disabled(model.checking || model.auditRunning || model.validating)
                } else if model.activePage == .environmentGate {
                    Button {
                        model.hideIP.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: model.hideIP ? "eye.slash" : "eye")
                            Text(model.hideIP ? "已隐藏 IP" : "隐藏 IP")
                        }
                    }
                    .buttonStyle(MoriButtonStyle(variant: model.hideIP ? .activeToggle : .secondary))

                    Button {
                        NSWorkspace.shared.open(NetCoffeeProvider.sourceURL)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.right.square")
                            Text("打开原站")
                        }
                    }
                    .buttonStyle(MoriButtonStyle(variant: .secondary))
                    .help(NetCoffeeProvider.sourceURL.absoluteString)

                    Button {
                        let version = Self.appVersion ?? "dev"
                        diagnosticsSnapshot = MoriDiagnosticsSnapshot(
                            result: Result { try model.exportDiagnosticsJSON(appVersion: version) }
                        )
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.to.line")
                            Text("导出脱敏诊断")
                        }
                    }
                    .buttonStyle(MoriButtonStyle(variant: .secondary))

                    if model.auditRunning {
                        Button("取消检测") {
                            model.cancelAudit()
                        }
                        .buttonStyle(MoriButtonStyle(variant: .dangerGhost))
                    } else {
                        Button {
                            model.startFullAudit(forceRefresh: true)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.clockwise")
                                Text("立即全检")
                            }
                        }
                        .buttonStyle(MoriButtonStyle(variant: .primary))
                        .disabled(model.validating)
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 13)
        .background(palette.headerBg)
    }

    private func pageFooter(palette: MoriPalette) -> some View {
        HStack(spacing: 8) {
            MoriPulseDot(tone: overallPostureTone, size: 7)
            Text(footerVerdictText)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.foreground(for: overallPostureTone))
            Text("|")
                .foregroundStyle(palette.ink3)
            Text("指纹 \(model.configFingerprint12)")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(palette.ink3)
            Spacer(minLength: 8)
            Text(footerScanText)
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(palette.ink3)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 24)
        .frame(height: 34)
        .background(palette.headerBg)
    }

    // MARK: - Tab 1: Overview ("保护概览")

    private func overviewPage(palette: MoriPalette) -> some View {
        let locked = model.state.lockedReason != nil
        let report = model.auditReport
        let tone = overallPostureTone
        let heroTitle: String = {
            if locked { return "保护已锁定" }
            if !model.state.enabled { return "观察模式（未开启急停）" }
            if model.hasConfirmedL2Block { return "L2 门禁已阻断新启动" }
            switch model.decision {
            case .allow, .warn: return "保护运行中"
            case .wait(let reason):
                return model.processStatus.blockingReason == reason ? "等待进程确认" : "等待网络确认"
            case .trip: return "检测到异常"
            }
        }()
        let heroDesc: String = {
            if let reason = model.state.lockedReason { return reason }
            if !model.state.enabled {
                return "正在持续检测网络与出口环境。启用保护后，L1 硬规则异常将立即触发进程急停与锁定。"
            }
            if let l2Reason = model.l2BlockReason {
                return "L2 策略阻断（不急停运行中进程）· \(l2Reason)"
            }
            switch model.decision {
            case .allow, .warn:
                if report.hardPassCount == report.hardTotalCount {
                    return "L1 实时守卫与 \(report.hardPassCount)/\(report.hardTotalCount) 硬门禁全部通过，允许受管启动 Claude Desktop 与 Claude Code。"
                }
                return "L1 实时守卫已通过（硬门禁 \(report.hardPassCount)/\(report.hardTotalCount) 已核验），多目标出口一致性将在全检或受管启动前自动复核。"
            case .wait(let reason), .trip(let reason):
                return reason
            }
        }()
        let l1TagText: String = {
            switch model.decision {
            case .allow, .warn: return "L1 守卫：健康"
            case .trip: return "L1 守卫：已急停"
            case .wait: return "L1 守卫：等待"
            }
        }()
        let launchBlockedHint: String? = {
            if model.canLaunchManaged { return nil }
            if locked { return "解锁前禁止启动" }
            if !model.state.enabled { return "请先启用保护" }
            if model.hasConfirmedL2Block { return "已按 L2 门禁策略拦截" }
            if model.checking || model.validating { return "正在复核门禁…" }
            return "等待网络与进程确认"
        }()

        let nicDetails = report.check(.leakNICDNS)?.nicDNSDetails ?? []
        let activeNICCount = nicDetails.filter { $0.state == .active }.count
        let nicSummaryText = nicDetails.isEmpty
            ? "等待网卡 DNS 枚举"
            : "\(nicDetails.count) 块已枚举（\(activeNICCount) 活跃）"

        let exitIPText = model.currentObservation.map { MoriTextMasker.maskIP($0.ip, hideIP: model.hideIP) } ?? "暂时无法确认"
        let exitGeoLine: String = {
            let geo = report.exitGeoSummary ?? model.currentObservation.map { "地区 \($0.country)" } ?? "等待出口检测"
            return "\(geo) · 目标地区 \(model.state.settings.country)"
        }()
        let trustSummaryLine: String = {
            let provider = report.providerName ?? model.state.settings.auditPolicy.providerKind.label
            if let trust = report.trustScore {
                return "\(String(format: "%.0f", trust)) / 100（\(provider) · \(report.networkTypeLabel)）"
            }
            if let risk = report.riskScore {
                return "风险 \(risk.formatted(.number.precision(.fractionLength(0...1)))) / 100（\(provider) · \(report.networkTypeLabel)）"
            }
            return "等待全量门禁检测（\(provider)）"
        }()

        return VStack(alignment: .leading, spacing: 14) {
            // Hero Posture Card with Fronted Launch Controls
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    if locked {
                        ZStack {
                            RoundedRectangle(cornerRadius: 13)
                                .fill(palette.failSolid)
                                .frame(width: 54, height: 54)
                                .shadow(color: palette.failSolid.opacity(0.30), radius: 8, y: 4)
                            Image(systemName: "lock.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    } else {
                        MoriAppIconView(size: 54)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 9) {
                            Text(heroTitle)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(palette.foreground(for: tone))
                            MoriPill(
                                text: model.state.enabled ? "自动急停已激活" : "仅观察",
                                tone: locked ? .fail : (model.state.enabled ? .pass : .warn)
                            )
                            if !isBlockingState && report.nonBlockingIssueCount > 0 {
                                MoriPill(text: "\(report.nonBlockingIssueCount) 项非阻断提醒", tone: .warn)
                            } else {
                                MoriPill(text: l1TagText, tone: .neutral)
                            }
                        }

                        Text(MoriTextMasker.maskText(heroDesc, hideIP: model.hideIP))
                            .font(.system(size: 14))
                            .foregroundStyle(palette.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                Rectangle()
                    .fill(palette.heroDivider)
                    .frame(height: 1)

                HStack(alignment: .center, spacing: 12) {
                    HStack(spacing: 10) {
                        Button {
                            model.launchDesktop()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "display")
                                Text("启动 Claude Desktop")
                            }
                        }
                        .buttonStyle(MoriButtonStyle(variant: .primary))
                        .disabled(!model.canLaunchManaged || !model.state.settings.protectDesktop)

                        Button {
                            model.launchCLI()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "terminal")
                                Text("启动 Claude Code")
                            }
                        }
                        .buttonStyle(MoriButtonStyle(variant: .secondary))
                        .disabled(!model.canLaunchManaged || !model.state.settings.protectCLI)

                        if let launchBlockedHint {
                            Text(launchBlockedHint)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(locked || model.hasConfirmedL2Block ? palette.fail : palette.warn)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 8) {
                        if model.stopping {
                            ProgressView().controlSize(.small)
                            Text("正在急停…")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.fail)
                        }
                        if locked {
                            Button("重新检查并解锁") {
                                model.recover()
                            }
                            .buttonStyle(MoriButtonStyle(variant: .primary))
                            .disabled(!model.state.enabled || model.checking || model.stopping || model.validating)
                        } else if model.state.enabled && model.hasConfirmedL2Block {
                            Button(model.auditRunning ? "全检中…" : "重新全检") {
                                model.startFullAudit(forceRefresh: true)
                            }
                            .buttonStyle(MoriButtonStyle(variant: .primary))
                            .disabled(model.auditRunning || model.validating)
                        }
                        if model.state.enabled {
                            Button("暂停保护") { confirmPause = true }
                                .buttonStyle(MoriButtonStyle(variant: .secondary))
                        } else {
                            Button("启用保护") { confirmEnable = true }
                                .buttonStyle(MoriButtonStyle(variant: .primary))
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .background(palette.heroGradient(for: tone), in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(palette.borderColor(for: tone), lineWidth: 1)
            )

            // 22-Cell Gate Pulse Matrix
            MoriGatePulseMatrix(
                report: report,
                showExpandAllButton: true,
                onSelectCheck: { id in
                    model.navigateToGate(checkID: id)
                },
                onExpandAll: {
                    model.navigateToGate()
                }
            )

            // Asymmetric 2-Column Architectural Ledger Card
            HStack(alignment: .top, spacing: 0) {
                // Left column: Network path & Egress
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("网络路径与当前出口")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.ink2)
                        Spacer()
                        Button(model.hideIP ? "已掩码" : "隐藏 IP") {
                            model.hideIP.toggle()
                        }
                        .buttonStyle(MoriButtonStyle(variant: model.hideIP ? .activeToggle : .secondary, compact: true))
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(exitIPText)
                            .font(.system(size: 20, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(palette.ink)
                            .textSelection(.enabled)
                        Text(exitGeoLine)
                            .font(.system(size: 13))
                            .foregroundStyle(palette.ink2)
                    }

                    VStack(spacing: 8) {
                        ledgerKVRow(
                            key: "活动路径",
                            value: MoriTextMasker.maskText(model.transport?.summary ?? model.networkStatus.summary, hideIP: model.hideIP),
                            mono: false,
                            palette: palette
                        )
                        ledgerKVRow(key: "信任评分", value: trustSummaryLine, mono: false, palette: palette)
                        ledgerKVRow(
                            key: "归属 ASN",
                            value: MoriTextMasker.maskText(report.asnOrgSummary ?? "等待全量门禁检测", hideIP: model.hideIP),
                            mono: true,
                            isLast: true,
                            palette: palette
                        )
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(palette.cardBg)

                Rectangle()
                    .fill(palette.border)
                    .frame(width: 1)

                // Right column: Protected processes & installations
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("受保护进程与安装入口")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.ink2)
                        Spacer()
                        let procPill: (String, MoriTone) = {
                            if locked { return ("锁定拦截中", .fail) }
                            if case .healthy = model.processStatus { return ("已核实", .pass) }
                            return ("待核实", .warn)
                        }()
                        MoriPill(text: procPill.0, tone: procPill.1, compact: true)
                    }

                    Text(model.processStatus.summary)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 8) {
                        ledgerKVRow(key: "Claude Desktop", value: model.desktopPathDisplay, mono: true, palette: palette)
                        ledgerKVRow(key: "Claude Code", value: model.cliPathDisplay, mono: true, palette: palette)
                        ledgerKVRow(key: "物理网卡 DNS", value: nicSummaryText, mono: false, isLast: true, palette: palette)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .frame(width: 340, alignment: .topLeading)
                .background(palette.cardSubBg)
            }
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(palette.border, lineWidth: 1)
            )

            // Honest Note
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: "info.circle")
                    .font(.system(size: 13))
                Text("进程级守卫存在 2s/10s 检测窗口；L2 可配项设为「阻断」仅阻止新启动与解锁，绝不急停正在运行的 Claude 进程。")
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(palette.ink3)
            .padding(.horizontal, 2)
        }
    }

    private func ledgerKVRow(key: String, value: String, mono: Bool, isLast: Bool = false, palette: MoriPalette) -> some View {
        VStack(spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(key)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.ink3)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                Text(value)
                    .font(mono ? .system(size: 12, weight: .medium, design: .monospaced) : .system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            if !isLast {
                Rectangle()
                    .fill(palette.borderSoft)
                    .frame(height: 1)
            }
        }
    }

    // MARK: - Tab 3: Settings ("出口与规则")

    private func settingsPage(palette: MoriPalette) -> some View {
        let countryValidation: String? = {
            let code = draft.country.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if code.count != 2 || !code.utf8.allSatisfy({ (65...90).contains($0) }) {
                return "目标地区需要填写两位大写 ISO 国家/地区代码（例如 JP、US、SG）。"
            }
            if let restricted = RestrictedRegions.name(forCountryCode: code) {
                return "受限地区不可设为目标：\(code)（\(restricted)）命中 10 国硬阻断名单，已禁止保存。"
            }
            return nil
        }()
        let matchedPreset = draft.auditPolicy.matchedPreset
        let isCustomTuned = matchedPreset != .standard && matchedPreset != .strict
        let draftFingerprint = String(model.configFingerprint(for: draft).prefix(12))
        let isCustomURLInvalid = draft.auditPolicy.providerKind == .customHTTPS
            && !AuditSecretStore.isValidHTTPSURL(draft.auditPolicy.customReputationURL)

        return VStack(alignment: .leading, spacing: 16) {
            // Group 1: Target Region & 10-Country Restriction
            MoriPrefGroup("目标地区与 10 国受限防护", subtitle: "内置 10 国受限表 + 离线 \(OfflineCNIPv4.rangeCount) 段 APNIC CN IPv4") {
                HStack(alignment: .center, spacing: 12) {
                    Text("目标国家 / 地区代码")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.ink)
                        .frame(width: 150, alignment: .leading)

                    moriTextField(
                        placeholder: "JP",
                        text: $draft.country,
                        invalid: countryValidation != nil,
                        palette: palette
                    )
                    .frame(width: 88)
                    .onChange(of: draft.country) { value in
                        let filtered = String(value.uppercased().prefix(2))
                        if filtered != value { draft.country = filtered }
                    }

                    HStack(spacing: 6) {
                        ForEach(Self.commonRegions, id: \.self) { code in
                            let selected = draft.country == code
                            Button {
                                draft.country = code
                            } label: {
                                Text(code)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .foregroundStyle(selected ? .white : palette.ink2)
                                    .background(selected ? palette.brandSolid : palette.sheetBg, in: RoundedRectangle(cornerRadius: 7))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7)
                                            .stroke(selected ? palette.brandSolid : palette.border, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let countryValidation {
                    HStack(spacing: 8) {
                        Image(systemName: "xmark.octagon.fill")
                        Text(countryValidation)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.fail)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.failBg, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9)
                            .stroke(palette.failBorder, lineWidth: 1)
                    )
                } else {
                    Text("禁止设为 CN / HK / MO / RU / KP / IR / SY / CU / BY / VE。运行态命中受限区立即触发 L1 急停锁定。")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.ink3)
                }
            }

            // Group 2: Unified Gate Policy Mode (Strictly 2 Modes: 均衡守护 & 严格门禁) + 3 Switches
            MoriPrefGroup(
                "统一门禁策略模式与细粒度开关",
                subtitle: "当前配置指纹 \(draftFingerprint)",
                headerBadge: {
                    if isCustomTuned {
                        MoriPill(text: "已逐项微调", tone: .neutral, compact: true)
                    }
                }
            ) {
                HStack(alignment: .top, spacing: 10) {
                    presetCard(
                        title: "均衡守护",
                        badgeText: "默认",
                        badgeTone: .pass,
                        description: "8 项硬门禁强制把关，14 项可配项默认告警提醒，不误伤正常使用；也可在「环境门禁检测」逐项微调。",
                        active: matchedPreset == .standard,
                        palette: palette
                    ) {
                        draft.auditPolicy.apply(preset: .standard)
                    }

                    presetCard(
                        title: "严格门禁",
                        badgeText: "严控启动",
                        badgeTone: .warn,
                        description: "将物理网卡 DNS、权威 DNS、IPv6、STUN 与信任分等核心可配项升为阻断，严控启动与解锁（不急停运行中进程）。",
                        active: matchedPreset == .strict,
                        palette: palette
                    ) {
                        draft.auditPolicy.apply(preset: .strict)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 0) {
                    switchRow(
                        title: "严格物理网卡 DNS（leak.nic_dns）",
                        description: "开启后，活跃物理网卡使用局域网路由器私网 DNS（如 192.168.1.1）或公网 IPv6 DNS 将由告警升级为失败。",
                        isOn: $draft.auditPolicy.strictNICDNS,
                        palette: palette
                    )
                    switchRow(
                        title: "多目标出口严格同 IP（requireExactMultiTargetIP）",
                        description: "开启后，Cloudflare 与 claude.ai 即使同属目标国但 IP 不同也将判为失败并阻断启动。",
                        isOn: $draft.auditPolicy.requireExactMultiTargetIP,
                        palette: palette
                    )
                    switchRow(
                        title: "节点已禁用 UDP 策略",
                        description: "确认代理节点已显式阻断全部 UDP 时开启；STUN 零响应将标注策略并通过。",
                        isOn: $draft.auditPolicy.udpBlockedByPolicy,
                        isLast: true,
                        palette: palette
                    )
                }
            }

            // Group 3: IP Intelligence Provider (4 Sources + Expanded Custom/IP2Proxy + Expanded 4-Source ASN Fallback)
            MoriPrefGroup("IP 信誉数据源（IPIntelligenceProvider）", subtitle: "密钥仅存 0o600 audit-secret.json，经 stdin 传给 curl") {
                HStack(spacing: 6) {
                    ForEach(IPIntelligenceProviderKind.allCases, id: \.self) { kind in
                        let selected = draft.auditPolicy.providerKind == kind
                        Button {
                            draft.auditPolicy.providerKind = kind
                        } label: {
                            Text(kind.label)
                                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .foregroundStyle(selected ? palette.windowBg : palette.ink2)
                                .background(selected ? palette.ink : palette.btnBg, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(selected ? palette.ink : palette.border, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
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

                    HStack(alignment: .center, spacing: 12) {
                        Text("HTTPS 接口地址")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(palette.ink)
                            .frame(width: 150, alignment: .leading)
                        moriTextField(
                            placeholder: "https://reputation.example/check",
                            text: $draft.auditPolicy.customReputationURL,
                            invalid: isCustomURLInvalid,
                            palette: palette
                        )
                    }

                    HStack(alignment: .center, spacing: 10) {
                        Text("X-API-Key 请求头")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(palette.ink)
                            .frame(width: 150, alignment: .leading)

                        SecureField(
                            hasConfiguredKey
                                ? "API Key 已配置（留空保持绑定；改 URL 须重填）"
                                : "可选 API Key（仅经 stdin 发送，不落明文）",
                            text: $apiKeyDraft
                        )
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(palette.inputBg, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(palette.border, lineWidth: 1)
                        )

                        Button("更新密钥") {
                            if model.saveCustomAPIKey(apiKeyDraft, for: draft.auditPolicy.customReputationURL) {
                                apiKeyDraft = ""
                            }
                        }
                        .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                        .disabled(apiKeyDraft.isEmpty || isCustomURLInvalid)

                        if hasConfiguredKey || keyReadError != nil {
                            Button("清除密钥") {
                                model.clearCustomAPIKey()
                            }
                            .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                        }
                    }

                    if let keyReadError {
                        Text(keyReadError)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.fail)
                    }

                    HStack(alignment: .center, spacing: 20) {
                        Stepper(
                            value: $draft.auditPolicy.customReputationThreshold,
                            in: 0...100,
                            step: 5
                        ) {
                            Text("风险阻断阈值：\(Int(draft.auditPolicy.customReputationThreshold)) 分（0–100，达阈值判失败）")
                                .font(.system(size: 13))
                                .monospacedDigit()
                                .foregroundStyle(palette.ink)
                        }

                        Stepper(
                            value: $draft.auditPolicy.customReputationCacheDays,
                            in: 1...30
                        ) {
                            Text("缓存天数：\(draft.auditPolicy.customReputationCacheDays) 天（1–30）")
                                .font(.system(size: 13))
                                .monospacedDigit()
                                .foregroundStyle(palette.ink)
                        }
                    }
                } else if draft.auditPolicy.providerKind == .localIP2Proxy {
                    HStack(alignment: .center, spacing: 12) {
                        Text("只读 BIN 文件路径")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(palette.ink)
                            .frame(width: 150, alignment: .leading)
                        moriTextField(
                            placeholder: "绝对路径或 ~/ 开头",
                            text: $draft.auditPolicy.ip2ProxyDatabasePath,
                            invalid: false,
                            palette: palette
                        )
                    }
                    Text("支持 PX1–PX12 本地只读二分查询，内置 128 跳防畸形循环索引保护，零外网发包。")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.ink3)
                } else if draft.auditPolicy.providerKind == .disabled {
                    Text("关闭信誉源后，IP 信任评分、风险标记与网络类型将如实显示为「未知」，不会假装通过。")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.warn)
                }

                Rectangle()
                    .fill(palette.borderSoft)
                    .frame(height: 1)

                switchRow(
                    title: "缺失住宅 / 机房属性时启用 4 源 ASN + PeeringDB 回退",
                    description: "主信誉源未返回网络类型时，经同一代理路径按序回退 ipinfo / ipapi / ip.sb / ipwho.is 与 PeeringDB 补全画像。",
                    isOn: $draft.auditPolicy.enableASNFallback,
                    isLast: true,
                    palette: palette
                )
            }

            // Group 4: Pinned Exit IP
            MoriPrefGroup("指定出口 IP", subtitle: "不绑定代理客户端名称或私有配置路径") {
                switchRow(
                    title: "启用严格出口 IP 匹配",
                    description: "未启用时同地区 IP 变更仅提醒；启用后不一致立即触发急停锁定，自动检测不会覆盖设定值。",
                    isOn: $draft.pinEnabled,
                    isLast: true,
                    palette: palette
                )

                HStack(spacing: 10) {
                    let pinInvalid = draft.pinEnabled && (IPAddress.normalized(draft.pinnedIP) == nil || !IPAddress.isPublic(draft.pinnedIP))
                    moriTextField(
                        placeholder: "例如 203.0.113.42",
                        text: $draft.pinnedIP,
                        invalid: pinInvalid,
                        disabled: !draft.pinEnabled,
                        palette: palette
                    )
                    .frame(width: 240)

                    let freshObs: ExitObservation? = {
                        guard let obs = model.currentObservation,
                              Date().timeIntervalSince(obs.timestamp) <= 25 else { return nil }
                        return obs
                    }()
                    Button {
                        if let obs = freshObs {
                            draft.pinnedIP = obs.ip
                            draft.pinEnabled = true
                        }
                    } label: {
                        Text(freshObs.map { "使用当前出口 (\(MoriTextMasker.maskIP($0.ip, hideIP: model.hideIP)))" } ?? "使用当前出口")
                    }
                    .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                    .disabled(freshObs == nil)
                }
            }

            // Group 5: Protected Targets & Expanded Custom Paths
            MoriPrefGroup("保护对象与安装位置（可选）", subtitle: "监测与受管启动共用同一安装发现结果") {
                HStack(spacing: 24) {
                    Toggle("保护 Claude Desktop", isOn: $draft.protectDesktop)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.ink)
                    Toggle("保护 Claude Code CLI", isOn: $draft.protectCLI)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.ink)
                }

                HStack(alignment: .center, spacing: 12) {
                    Text("Claude Desktop 路径")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.ink)
                        .frame(width: 150, alignment: .leading)
                    moriTextField(
                        placeholder: "留空自动发现（如 /Applications/Claude.app）",
                        text: $draft.desktopApplicationPath,
                        invalid: false,
                        palette: palette
                    )
                }

                HStack(alignment: .center, spacing: 12) {
                    Text("Claude Code 路径")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.ink)
                        .frame(width: 150, alignment: .leading)
                    moriTextField(
                        placeholder: "留空自动发现（如 /opt/homebrew/bin/claude）",
                        text: $draft.cliExecutablePath,
                        invalid: false,
                        palette: palette
                    )
                }

                Text("支持绝对路径与 ~/。Desktop 会核对应用 Bundle 标识；CLI 仅填写可信安装入口，锁定期间从其他入口启动也会在巡检后终止。")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.ink3)
            }

            // Save Bar
            HStack(alignment: .center, spacing: 12) {
                if let error = draft.validationError {
                    Text(error)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(palette.fail)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("保存规则后会自动刷新 configFingerprint 并作废旧缓存，但不会解除已有锁定。")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.ink3)
                }

                Spacer()

                Button("保存并重新检查") {
                    if !apiKeyDraft.isEmpty && draft.auditPolicy.providerKind == .customHTTPS {
                        guard model.saveCustomAPIKey(apiKeyDraft, for: draft.auditPolicy.customReputationURL) else {
                            return
                        }
                        apiKeyDraft = ""
                    }
                    model.saveSettings(draft)
                }
                .buttonStyle(MoriButtonStyle(variant: .primary))
                .disabled(draft.validationError != nil || model.stopping)
            }

            // Lightweight UI Preference (stored strictly in UserDefaults, never in MoriSettings)
            MoriPrefGroup("macOS 状态栏显示偏好", subtitle: "即时生效，不影响配置指纹与门禁缓存") {
                switchRow(
                    title: "在 macOS 状态栏显示地区与态势文字",
                    description: "关闭时默认保持紧凑纯图标（适合刘海屏）；L1 急停锁定时无论是否开启均强制显示「已锁定」红标。",
                    isOn: Binding(
                        get: {
                            (MoriStatusBarDisplayMode(rawValue: statusBarDisplayModeRaw) ?? .compact) == .withStatusText
                        },
                        set: { showText in
                            statusBarDisplayModeRaw = (showText ? MoriStatusBarDisplayMode.withStatusText : .compact).rawValue
                        }
                    ),
                    isLast: true,
                    palette: palette
                )
            }
        }
    }

    private func presetCard(title: String, badgeText: String, badgeTone: MoriTone,
                            description: String, active: Bool, palette: MoriPalette,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.ink)
                    MoriPill(text: badgeText, tone: badgeTone, compact: true)
                }
                Text(description)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.ink2)
                    .lineSpacing(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(active ? palette.brandSoft : palette.cardBg, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(active ? palette.brand : palette.border, lineWidth: active ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func switchRow(title: String, description: String, isOn: Binding<Bool>,
                           isLast: Bool = false, palette: MoriPalette) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.ink)
                    Text(description)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(MoriSwitchToggleStyle())
            }
            .padding(.vertical, 8)

            if !isLast {
                Rectangle()
                    .fill(palette.borderSoft)
                    .frame(height: 1)
            }
        }
    }

    private func moriTextField(placeholder: String, text: Binding<String>,
                               invalid: Bool, disabled: Bool = false,
                               palette: MoriPalette) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 13.5, design: .monospaced))
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(invalid ? palette.inputInvalidBg : palette.inputBg, in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(invalid ? palette.fail : palette.border, lineWidth: 1)
            )
            .opacity(disabled ? 0.55 : 1.0)
            .disabled(disabled)
    }

    // MARK: - Tab 4: Tests ("保护测试")

    private func testsPage(palette: MoriPalette) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            MoriPrefGroup("安全模拟演练（独立沙盒状态）", subtitle: "不关闭真实进程，不改动真实锁定与设置") {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(Self.simulationDrills, id: \.name) { drill in
                        let active = selectedDrill == drill.name
                        Button {
                            selectedDrill = drill.name
                            model.simulate(drill.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(drill.name)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(palette.ink)
                                Text(drill.subtitle)
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.ink2)
                                    .lineLimit(2)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(active ? palette.brandSoft : palette.cardBg, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(active ? palette.brand : palette.border, lineWidth: active ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    if model.simulationOutput.isEmpty {
                        Text("点击上方任意沙盒演练场景，实时对照 L1 实时守卫与 L2 启动门禁判定边界。")
                            .foregroundStyle(palette.simInk.opacity(0.75))
                    } else {
                        ForEach(Array(model.simulationOutput.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .textSelection(.enabled)
                        }
                    }
                }
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(palette.simInk)
                .lineSpacing(4)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.simBg, in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(palette.simBorder, lineWidth: 1)
                )
            }

            MoriPrefGroup("真实急停测试", subtitle: "验证进程识别、终止权限与手动解锁闭环") {
                Text("将会终止当前用户选中的 Claude Desktop / Claude Code 进程并写入持久化锁定，直到环境检查通过并手动解锁。请先保存正在进行的工作。")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 12) {
                    Button("测试真实急停…") {
                        confirmRealTest = true
                    }
                    .buttonStyle(MoriButtonStyle(variant: .danger))
                    .disabled(!model.state.enabled || model.stopping)

                    if !model.state.enabled {
                        Text("请先在「保护概览」启用保护。")
                            .font(.system(size: 12))
                            .foregroundStyle(palette.ink3)
                    }
                }
            }
        }
    }

    // MARK: - Tab 5: Events ("事件记录")

    private func activityPage(palette: MoriPalette) -> some View {
        let filtered = model.events.filter { event in
            guard let category = eventFilter.category else { return true }
            return event.category == category
        }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                HStack(spacing: 6) {
                    ForEach(MoriEventFilter.allCases, id: \.self) { option in
                        let active = eventFilter == option
                        Button {
                            eventFilter = option
                        } label: {
                            Text(option.label)
                                .font(.system(size: 13, weight: active ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 11)
                                .frame(height: 30)
                                .foregroundStyle(active ? palette.windowBg : palette.ink2)
                                .background(active ? palette.ink : palette.btnBg, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(active ? palette.ink : palette.border, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer(minLength: 8)

                Text("共 \(filtered.count) 条（本地最多保留 200 条）")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(palette.ink3)
            }

            VStack(spacing: 0) {
                if filtered.isEmpty {
                    Text("当前分类下暂无事件记录。")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.ink3)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 30)
                } else {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, event in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(event.time.formatted(date: .omitted, time: .standard))
                                .font(.system(size: 12.5, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(palette.ink3)
                                .frame(width: 78, alignment: .leading)

                            MoriPill(
                                text: event.category.label,
                                tone: MoriTone(eventLevel: event.level),
                                compact: true
                            )
                            .frame(width: 74, alignment: .leading)

                            Text(MoriTextMasker.maskText(event.text, hideIP: model.hideIP))
                                .font(.system(size: 13))
                                .foregroundStyle(palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 10)

                        if index < filtered.count - 1 {
                            Rectangle()
                                .fill(palette.borderSoft)
                                .frame(height: 1)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(palette.border, lineWidth: 1)
            )
        }
    }
}
