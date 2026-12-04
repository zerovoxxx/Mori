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
        case .all: return "全部"
        case .audit: return MoriEventCategory.audit.label
        case .gate: return MoriEventCategory.gate.label
        case .policy: return MoriEventCategory.policy.label
        case .process: return MoriEventCategory.process.label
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
        ("网络超时", "等待网络确认，已运行的 Claude 继续运行"),
        ("多站点出口不一致", "出口地区不一致时急停并锁定"),
        ("出口位于受限地区", "发现受限出口时急停并锁定"),
        ("IP 不匹配", "出口与指定地址不同时急停并锁定"),
        ("代理中断", "确认代理失效时急停并锁定"),
        ("本机规则阻断", "网卡 DNS 异常时急停锁定，修复后手动复检解锁"),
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
        return model.state.enabled ? "保护运行中" : "观察模式"
    }

    private var footerVerdictText: String {
        if model.state.lockedReason != nil { return "保护已锁定" }
        if !model.state.enabled { return "观察模式" }
        if model.hasConfirmedL2Block { return "启动已拦截" }
        if case .wait(let reason) = model.decision {
            return model.processStatus.blockingReason == reason ? "等待进程确认" : "等待网络确认"
        }
        return "保护运行中"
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
                                    onSelectScrollTarget: { anchor in
                                        DispatchQueue.main.async {
                                            guard model.activePage == .environmentGate else { return }
                                            withAnimation(.easeOut(duration: 0.22)) {
                                                scrollProxy.scrollTo(anchor, anchor: .center)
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
                .id(model.activePage)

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
            if model.activePage == .settings {
                // Inline policy changes in the popover also apply to the open settings draft.
                for id in CheckID.configurableChecks {
                    draft.auditPolicy.setAction(latest.auditPolicy.configurableAction(for: id), for: id)
                }
            } else {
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
            Text("确认阻断项异常时，Mori 会关闭受保护的 Claude 并锁定。网络超时会暂缓启动和解锁，已打开的 Claude 可以继续运行。")
        }
        .alert("暂停保护？", isPresented: $confirmPause) {
            Button("取消", role: .cancel) {}
            Button("暂停保护", role: .destructive) { model.pauseProtection() }
        } message: {
            Text("Mori 将继续监测网络，已打开的 Claude 可以继续运行。已有锁定会保留。")
        }
        .alert("真实测试会关闭 Claude", isPresented: $confirmRealTest) {
            Button("取消", role: .cancel) {}
            Button("确认急停并锁定", role: .destructive) { model.realStopTest() }
        } message: {
            Text("请先保存工作。测试会关闭受保护的 Claude 并锁定，检查通过后可手动解锁。")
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
                    Text("Claude 网络保护")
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
                        if item == .environmentGate {
                            model.navigateToGate()
                        } else {
                            model.activePage = item
                        }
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
                    .accessibilityLabel(item.title)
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
                }
                Text(model.protectionStatusDescription)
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

            Text("关闭窗口后仍在菜单栏运行")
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
                    .minimumScaleFactor(0.80)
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
                            Text((model.checking || model.auditRunning) ? "检测中…" : "立即检测")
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
                            Text("打开 Net.Coffee")
                        }
                    }
                    .buttonStyle(MoriButtonStyle(variant: .secondary))

                    Button {
                        let version = Self.appVersion ?? "dev"
                        diagnosticsSnapshot = MoriDiagnosticsSnapshot(
                            result: Result { try model.exportDiagnosticsJSON(appVersion: version) }
                        )
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.to.line")
                            Text("导出诊断报告")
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
                                Text("立即检测")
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
            Spacer(minLength: 8)
            Text(model.detectionTimeText)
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
            if !model.state.enabled { return "观察模式" }
            if model.hasConfirmedL2Block { return "启动已拦截" }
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
                return "当前仅监测网络与出口。启用保护后，阻断项异常将立即停止 Claude 并锁定。"
            }
            if let l2Reason = model.l2BlockReason {
                return "阻断策略未通过（运行中的 Claude 可继续使用）：\(l2Reason)"
            }
            switch model.decision {
            case .allow, .warn:
                if report.isCompleteL2 {
                    return "所有阻断策略已通过，可安全启动 Claude Desktop 与 Claude Code。"
                }
                return "正在监测网络。启动 Claude 前会检查全部阻断策略。"
            case .wait(let reason), .trip(let reason):
                return reason
            }
        }()
        let launchBlockedHint: String? = {
            if model.canLaunchManaged { return nil }
            if locked { return "解锁前禁止启动" }
            if !model.state.enabled { return "请先启用保护" }
            if model.hasConfirmedL2Block { return "等待阻断项通过" }
            if model.checking || model.validating { return "正在检测环境…" }
            return "等待网络与进程确认"
        }()

        let nicDetails = report.check(.leakNICDNS)?.nicDNSDetails ?? []
        let activeNICCount = nicDetails.filter { $0.state == .active }.count
        let nicSummaryText = nicDetails.isEmpty
            ? "待检测"
            : "\(nicDetails.count) 块网卡（\(activeNICCount) 块活跃）"

        let exitIPText = model.currentObservation.map { MoriTextMasker.maskIP($0.ip, hideIP: model.hideIP) } ?? "暂时无法确认"
        let exitGeoLine: String = {
            let geo = model.currentObservation.map { "出口地区 \($0.country)" } ?? "等待出口检测"
            return "\(geo) · 目标 \(model.state.settings.country)"
        }()
        let trustSummaryLine: String = {
            let provider = report.providerName ?? model.state.settings.auditPolicy.providerKind.label
            if let trust = report.trustScore {
                return "\(String(format: "%.0f", trust)) / 100（\(provider) · \(report.networkTypeLabel)）"
            }
            if let risk = report.riskScore {
                return "风险 \(risk.formatted(.number.precision(.fractionLength(0...1)))) / 100（\(provider) · \(report.networkTypeLabel)）"
            }
            return "待检测"
        }()
        let network = report.check(.ipNetworkType)?.metadata ?? [:]
        let operatorName = network["organization"] ?? network["isp"] ?? "待检测"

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
                                text: model.state.enabled ? "自动急停已开启" : "未开启急停",
                                tone: locked ? .fail : (model.state.enabled ? .pass : .warn)
                            )
                            if !isBlockingState && report.nonBlockingIssueCount > 0 {
                                MoriPill(text: "\(report.nonBlockingIssueCount) 项提醒", tone: .warn)
                            }
                        }

                        Text(MoriTextMasker.protectionMessage(heroDesc, hideIP: model.hideIP))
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
                            Button(model.auditRunning ? "检测中…" : "重新检测") {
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
                        Text("当前出口与网络")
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
                            key: "代理通道",
                            value: MoriTextMasker.maskText(model.transport?.summary ?? model.networkStatus.summary, hideIP: model.hideIP),
                            mono: false,
                            palette: palette
                        )
                        ledgerKVRow(key: "IP 信任分", value: trustSummaryLine, mono: false, palette: palette)
                        ledgerKVRow(
                            key: "网络运营商",
                            value: MoriTextMasker.maskText(operatorName, hideIP: model.hideIP),
                            mono: false,
                            isLast: true,
                            palette: palette
                        )
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(palette.cardBg)

                Rectangle()
                    .fill(palette.border)
                    .frame(width: 1)

                // Right column: Protected processes & installations
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("受保护应用")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.ink2)
                        Spacer()
                        let procPill: (String, MoriTone) = {
                            if locked { return ("已锁定", .fail) }
                            if case .healthy = model.processStatus { return ("正常", .pass) }
                            return ("检测中", .warn)
                        }()
                        MoriPill(text: procPill.0, tone: procPill.1, compact: true)
                    }

                    Text(model.processStatus.count.map { "当前检测到 \($0) 个运行中的 Claude 进程" } ?? "正在检查 Claude 进程…")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 8) {
                        ledgerKVRow(key: "Claude Desktop", value: model.desktopInstallationText, mono: true, palette: palette)
                        ledgerKVRow(key: "Claude Code", value: model.cliInstallationText, mono: true, palette: palette)
                        ledgerKVRow(key: "网卡 DNS", value: nicSummaryText, mono: false, isLast: true, palette: palette)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
                .frame(width: 340)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .background(palette.cardSubBg)
            }
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(palette.border, lineWidth: 1)
            )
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
                return "请输入两位地区代码，例如 JP、US 或 SG。"
            }
            if let restricted = RestrictedRegions.name(forCountryCode: code) {
                return "\(restricted)（\(code)）是受限地区，请选择其他目标地区。"
            }
            return nil
        }()
        let isCustomURLInvalid = draft.auditPolicy.providerKind == .customHTTPS
            && !AuditSecretStore.isValidHTTPSURL(draft.auditPolicy.customReputationURL)

        return VStack(alignment: .leading, spacing: 16) {
            // Group 1: Target Region & 10-Country Restriction
            MoriPrefGroup("目标地区与受限地区") {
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
                    Text("受限地区包括 CN、HK、MO、RU、KP、IR、SY、CU、BY、VE。保护开启时，检测到受限出口就会急停并锁定。")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.ink3)
                }
            }

            // Group 3: IP Intelligence Provider (4 Sources + Expanded Custom/IP2Proxy + Expanded 4-Source ASN Fallback)
            MoriPrefGroup("IP 信誉数据源") {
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
                        Text("HTTPS 服务地址")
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
                        Text("服务密钥")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(palette.ink)
                            .frame(width: 150, alignment: .leading)

                        SecureField(
                            hasConfiguredKey
                                ? "留空使用已保存的密钥"
                                : "填写该服务的密钥（可选）",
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
                            Text("风险阈值 \(Int(draft.auditPolicy.customReputationThreshold)) 分（达到阈值记为失败）")
                                .font(.system(size: 13))
                                .monospacedDigit()
                                .foregroundStyle(palette.ink)
                        }

                        Stepper(
                            value: $draft.auditPolicy.customReputationCacheDays,
                            in: 1...30
                        ) {
                            Text("评分保留 \(draft.auditPolicy.customReputationCacheDays) 天")
                                .font(.system(size: 13))
                                .monospacedDigit()
                                .foregroundStyle(palette.ink)
                        }
                    }
                } else if draft.auditPolicy.providerKind == .localIP2Proxy {
                    HStack(alignment: .center, spacing: 12) {
                        Text("本地信誉库路径")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(palette.ink)
                            .frame(width: 150, alignment: .leading)
                        moriTextField(
                            placeholder: "输入完整文件路径",
                            text: $draft.auditPolicy.ip2ProxyDatabasePath,
                            invalid: false,
                            palette: palette
                        )
                    }
                } else if draft.auditPolicy.providerKind == .disabled {
                    Text("关闭后依赖信誉服务的评分和风险检查将显示为「未知」。")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.warn)
                }

                Rectangle()
                    .fill(palette.borderSoft)
                    .frame(height: 1)

                switchRow(
                    title: "允许补查网络类型",
                    description: "主信誉服务无法区分住宅宽带与数据中心时，使用其他服务查询。",
                    isOn: $draft.auditPolicy.enableASNFallback,
                    isLast: true,
                    palette: palette
                )
            }

            // Group 4: Pinned Exit IP
            MoriPrefGroup("指定出口 IP") {
                switchRow(
                    title: "启用严格出口 IP 匹配",
                    description: "启用后，发现实际出口与指定 IP 不同时会急停并锁定。",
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
            MoriPrefGroup("保护对象与安装位置") {
                HStack(spacing: 24) {
                    Toggle("保护 Claude Desktop", isOn: $draft.protectDesktop)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.ink)
                    Toggle("保护 Claude Code", isOn: $draft.protectCLI)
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
                        placeholder: "留空自动查找",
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
                        placeholder: "留空自动查找",
                        text: $draft.cliExecutablePath,
                        invalid: false,
                        palette: palette
                    )
                }

            }

            // Save Bar
            HStack(alignment: .center, spacing: 12) {
                if let error = draft.validationError {
                    Text(error)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(palette.fail)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("保存后将按新规则重新检测，不会解除已有锁定。")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.ink3)
                }

                Spacer()

                Button("保存并重新检测") {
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
            MoriPrefGroup("菜单栏显示") {
                switchRow(
                    title: "在菜单栏显示地区和状态",
                    description: "保护锁定时始终显示红色的「已锁定」。",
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
                Toggle(title, isOn: isOn)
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
            MoriPrefGroup("模拟演练") {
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
                        Text("选择一个场景查看模拟结果。")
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

            MoriPrefGroup("真实急停测试") {
                Text("测试会关闭受保护的 Claude 并锁定。请先保存工作，测试后需检查并手动解锁。")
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

                Text("共 \(filtered.count) 条")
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

                            Text(MoriTextMasker.protectionMessage(event.text, hideIP: model.hideIP))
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
