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
    @State private var selectedDrill: MoriSimulationScenario?
    @State private var diagnosticsSnapshot: MoriDiagnosticsSnapshot?
    @State private var activeConfirmation: MoriDialogRequest?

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

    private func requestEnableProtection() {
        withAnimation(NSApp?.isActive == true ? .easeOut(duration: 0.16) : nil) {
            activeConfirmation = MoriDialogRequest(content: .enableProtection()) { model.enableProtection() }
        }
    }

    private var overallPostureTone: MoriTone {
        MoriTheme.postureTone(
            locked: model.state.lockedReason != nil,
            enabled: model.state.enabled,
            l1Decision: model.decision,
            hasConfirmedL2Block: model.hasConfirmedL2Block,
            nonBlockingIssueCount: model.gatePresentation.reminderCount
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
        let attentionCount = model.gatePresentation.attention.count
        if attentionCount > 0 {
            return (String(attentionCount), .warn)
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

        let hasDialog = activeConfirmation != nil || model.noticeDialog != nil

        ZStack {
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
                                        onRequestEnableProtection: requestEnableProtection,
                                        onSelectScrollTarget: { anchor in
                                            DispatchQueue.main.async {
                                                guard model.activePage == .environmentGate else { return }
                                                withAnimation(NSApp?.isActive == true ? .easeOut(duration: 0.22) : nil) {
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
            .allowsHitTesting(!hasDialog)
            .disabled(hasDialog)
            .accessibilityHidden(hasDialog)

            if let request = activeConfirmation {
                MoriDialogOverlay(
                    content: request.content,
                    hideIP: model.hideIP,
                    onCancel: {
                        withAnimation(NSApp?.isActive == true ? .easeOut(duration: 0.14) : nil) {
                            activeConfirmation = nil
                        }
                    },
                    onSecondary: nil,
                    onPrimary: {
                        let handler = request.onConfirm
                        withAnimation(NSApp?.isActive == true ? .easeOut(duration: 0.14) : nil) {
                            activeConfirmation = nil
                        }
                        handler()
                    }
                )
            } else if let noticeDialog = model.noticeDialog {
                MoriDialogOverlay(
                    content: noticeDialog,
                    hideIP: model.hideIP,
                    onCancel: nil,
                    onSecondary: noticeDialog.jumpTarget.map { target in
                        {
                            model.clearNotice()
                            model.followNotice(target)
                        }
                    },
                    onPrimary: {
                        model.clearNotice()
                    }
                )
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .tint(palette.brand)
        .onChange(of: hasDialog) { open in
            if open {
                for window in NSApplication.shared.windows where window.isVisible && window.canBecomeMain {
                    window.makeFirstResponder(nil)
                }
            }
        }
        .environment(\.moriDialogPresenter) { content, onConfirm in
            guard activeConfirmation == nil else { return }
            withAnimation(NSApp?.isActive == true ? .easeOut(duration: 0.16) : nil) {
                activeConfirmation = MoriDialogRequest(content: content, onConfirm: onConfirm)
            }
        }
        .onChange(of: model.activePage) { newPage in
            if newPage == .environmentGate {
                model.enterEnvironmentGateTab()
            }
        }
        .sheet(item: $diagnosticsSnapshot) { snapshot in
            MoriDiagnosticsPreviewSheet(exportResult: snapshot.result)
        }
    }

    // MARK: - Left Sidebar (214pt)

    private func sidebar(palette: MoriPalette) -> some View {
        let badge = gateSidebarBadge

        return VStack(alignment: .leading, spacing: 0) {
            // Safe breathing room for native macOS traffic lights under .hiddenTitleBar
            Spacer().frame(height: 36)

            // Brand lockup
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
            Text(model.activePage.title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(palette.ink)
                .lineLimit(1)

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
                            Text((model.checking || model.auditRunning) ? "检测中…" : "重新检测")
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
                                Text("重新检测")
                            }
                        }
                        .buttonStyle(MoriButtonStyle(variant: .primary))
                        .disabled(model.validating)
                    }
                } else if model.activePage == .settings {
                    let settings = settingsToSave
                    if settings != model.state.settings || hasPendingAPIKey {
                        Text("有未保存项")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.warn)
                    }
                    Button("保存并重新检测", action: saveSettings)
                        .buttonStyle(MoriButtonStyle(variant: .primary))
                        .disabled(settings.validationError != nil || apiKeyValidationError != nil || model.stopping)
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
        let presentation = model.gatePresentation
        let issue = locked ? presentation.currentIssue : nil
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
            if let issue { return issue.summary }
            if let reason = model.state.lockedReason { return presentation.lockSummary(reason) }
            if !model.state.enabled {
                if model.observingGRPC {
                    return "gRPC 独立观察 · \(grpcObservationText)。启用保护后会检查 Claude 实际使用的路径。"
                }
                return "当前仅监测网络，不会停止 Claude。启用保护后，阻断项异常将自动停止 Claude 并锁定。"
            }
            if let l2Reason = model.l2BlockReason {
                return "阻断项未通过，暂不能新启动 Claude：\(l2Reason)"
            }
            switch model.decision {
            case .allow, .warn:
                if report.isCompleteL2 {
                    if report.blockingPassCount < report.blockingTotalCount {
                        return "当前没有阻断，可以启动 Claude。仍有检查项待确认。"
                    }
                    return "阻断项已全部通过，可以启动 Claude。"
                }
                return "网络监测中，启动 Claude 前会自动复核阻断项。"
            case .wait(let reason), .trip(let reason):
                return reason
            }
        }()
        let launchBlockedHint: String? = {
            if model.canLaunchManaged { return nil }
            if locked { return model.state.enabled ? "解锁前不能启动" : "先启用保护再解锁" }
            if !model.state.enabled { return "启用保护后可启动" }
            if model.hasConfirmedL2Block { return "等待阻断项通过" }
            if model.checking || model.validating { return "正在检测…" }
            return "等待检测完成"
        }()

        let nicDetails = report.check(.leakNICDNS)?.nicDNSDetails ?? []
        let activeNICCount = nicDetails.filter { $0.state == .active }.count
        let nicSummaryText = nicDetails.isEmpty
            ? "待检测"
            : "\(nicDetails.count) 块网卡（\(activeNICCount) 块活跃）"

        let exitIPText = model.currentObservation.map { MoriTextMasker.maskIP($0.ip, hideIP: model.hideIP) } ?? "未获取"
        let exitGeoLine: String = {
            let geo = model.currentObservation.map { "出口地区 \($0.country)" } ?? "待检测"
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
                    MoriAppIconView(size: 54, locked: locked)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 9) {
                            Text(heroTitle)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(palette.foreground(for: tone))
                            MoriPill(
                                text: model.state.enabled ? "保护已开启" : "保护未开启",
                                tone: locked ? .fail : (model.state.enabled ? .pass : .warn)
                            )
                            if !isBlockingState && presentation.reminderCount > 0 {
                                MoriPill(text: "\(presentation.reminderCount) 项提醒", tone: .warn)
                            }
                            if let issue {
                                Text("先检查「\(issue.id.title)」")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(palette.ink)
                                Spacer(minLength: 4)
                                Button("查看详情") { model.navigateToGate(checkID: issue.id) }
                                    .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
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
                            Text("正在停止 Claude…")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.fail)
                        }
                        if locked && model.state.enabled {
                            Button("检查并解锁") {
                                model.recover()
                            }
                            .buttonStyle(MoriButtonStyle(variant: .primary))
                            .disabled(model.checking || model.stopping || model.validating)
                        } else if model.state.enabled && model.hasConfirmedL2Block {
                            Button(model.auditRunning ? "检测中…" : "重新检测") {
                                model.startFullAudit(forceRefresh: true)
                            }
                            .buttonStyle(MoriButtonStyle(variant: .primary))
                            .disabled(model.auditRunning || model.validating)
                        }
                        if model.state.enabled {
                            Button("暂停保护") {
                                withAnimation(NSApp?.isActive == true ? .easeOut(duration: 0.16) : nil) {
                                    activeConfirmation = MoriDialogRequest(content: .pauseProtection()) {
                                        model.pauseProtection()
                                    }
                                }
                            }
                                .buttonStyle(MoriButtonStyle(variant: .secondary))
                        } else {
                            Button("启用保护", action: requestEnableProtection)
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
                presentation: presentation,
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
                        Button(model.hideIP ? "已隐藏 IP" : "隐藏 IP") {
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
                            key: "网络连接",
                            value: MoriTextMasker.maskText(model.connectionSummary, hideIP: model.hideIP),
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

                    Text(model.processStatus.count.map { "\($0) 个 Claude 进程运行中" } ?? "正在检测进程…")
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

    // MARK: - Tab 3: Settings ("检测规则")

    private var settingsToSave: MoriSettings {
        var settings = draft
        // Check actions are saved immediately from the audit page and menu bar.
        var policy = model.state.settings.auditPolicy
        policy.providerKind = draft.auditPolicy.providerKind
        policy.customReputationURL = draft.auditPolicy.customReputationURL
        policy.customReputationThreshold = draft.auditPolicy.customReputationThreshold
        policy.customReputationCacheDays = draft.auditPolicy.customReputationCacheDays
        policy.ip2ProxyDatabasePath = draft.auditPolicy.ip2ProxyDatabasePath
        policy.enableASNFallback = draft.auditPolicy.enableASNFallback
        settings.auditPolicy = policy
        return settings
    }

    private var hasPendingAPIKey: Bool {
        draft.auditPolicy.providerKind == .customHTTPS && !apiKeyDraft.isEmpty
    }

    private var apiKeyValidationError: String? {
        hasPendingAPIKey ? AuditSecretStore.validateAPIKey(apiKeyDraft) : nil
    }

    private func saveSettings() {
        let settings = settingsToSave
        let saveAPIKey = hasPendingAPIKey
        guard settings.validationError == nil, apiKeyValidationError == nil, !model.stopping else { return }
        guard model.saveSettings(settings, customAPIKey: saveAPIKey ? apiKeyDraft : nil) else { return }
        draft = settings
        if saveAPIKey { apiKeyDraft = "" }
    }

    @ViewBuilder
    private func settingsValidationMessage(
        _ issue: (field: MoriSettings.ValidationField, message: String)?,
        for field: MoriSettings.ValidationField,
        palette: MoriPalette
    ) -> some View {
        if let issue, issue.field == field {
            settingsValidationMessage(issue.message, palette: palette)
        }
    }

    private func settingsValidationMessage(_ message: String, palette: MoriPalette) -> some View {
        Text(message)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(palette.fail)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func settingsPage(palette: MoriPalette) -> some View {
        let validation = settingsToSave.validationIssue
        let isCustomURLInvalid = draft.auditPolicy.providerKind == .customHTTPS
            && !AuditSecretStore.isValidHTTPSURL(draft.auditPolicy.customReputationURL)

        return VStack(alignment: .leading, spacing: 16) {
            // Group 1: Target Region & 10-Country Restriction
            MoriPrefGroup("目标地区与受限地区") {
                HStack(alignment: .center, spacing: 12) {
                    Text("目标地区")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: true, vertical: false)

                    MoriRegionPicker(selection: $draft.country, savedRegion: model.state.settings.country)
                }

                settingsValidationMessage(validation, for: .country, palette: palette)
                Text("以下受限地区不支持选择：\(RestrictedRegions.orderedCodes.joined(separator: "、"))。保护开启时，检测到受限出口会立即停止 Claude 并锁定。")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.ink3)
            }

            // Group 3: IP Intelligence Provider (4 Sources + Expanded Custom/IP2Proxy + Expanded 4-Source ASN Fallback)
            MoriPrefGroup("IP 信誉服务") {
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
                                ? "已保存，留空不修改"
                                : "可选",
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
                        .disabled(apiKeyDraft.isEmpty || isCustomURLInvalid || apiKeyValidationError != nil)

                        if hasConfiguredKey || keyReadError != nil {
                            Button("清除密钥") {
                                model.clearCustomAPIKey()
                            }
                            .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                        }
                    }

                    if let apiKeyValidationError {
                        settingsValidationMessage(apiKeyValidationError, palette: palette)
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
                            Text("风险阈值：\(Int(draft.auditPolicy.customReputationThreshold)) 分（达到即判失败）")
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
                            placeholder: "例如 ~/Downloads/IP2PROXY.BIN",
                            text: $draft.auditPolicy.ip2ProxyDatabasePath,
                            invalid: false,
                            palette: palette
                        )
                    }
                } else if draft.auditPolicy.providerKind == .disabled {
                    Text("关闭后，IP 评分与风险检查将显示为「未知」")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.warn)
                }

                settingsValidationMessage(validation, for: .auditPolicy, palette: palette)

                Rectangle()
                    .fill(palette.borderSoft)
                    .frame(height: 1)

                switchRow(
                    title: "自动补查网络类型",
                    description: "主服务无法判断时，通过其他公开服务补充查询",
                    isOn: $draft.auditPolicy.enableASNFallback,
                    isLast: true,
                    palette: palette
                )
            }

            // Group 4: Pinned Exit IP
            MoriPrefGroup("指定出口 IP") {
                switchRow(
                    title: "锁定为指定出口 IP",
                    description: "出口与下方地址不同时，立即停止 Claude 并锁定",
                    isOn: $draft.pinEnabled,
                    isLast: true,
                    palette: palette
                )

                HStack(spacing: 10) {
                    moriTextField(
                        placeholder: "例如 203.0.113.42",
                        text: $draft.pinnedIP,
                        invalid: validation?.field == .pinnedIP,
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
                        Text("填入当前 IP")
                    }
                    .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                    .disabled(freshObs == nil)
                }
                settingsValidationMessage(validation, for: .pinnedIP, palette: palette)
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
                settingsValidationMessage(validation, for: .protectTargets, palette: palette)

                HStack(alignment: .center, spacing: 12) {
                    Text("Claude Desktop 路径")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.ink)
                        .frame(width: 150, alignment: .leading)
                    moriTextField(
                        placeholder: "留空自动查找",
                        text: $draft.desktopApplicationPath,
                        invalid: validation?.field == .desktopApplicationPath,
                        palette: palette
                    )
                }
                settingsValidationMessage(validation, for: .desktopApplicationPath, palette: palette)

                HStack(alignment: .center, spacing: 12) {
                    Text("Claude Code 路径")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.ink)
                        .frame(width: 150, alignment: .leading)
                    moriTextField(
                        placeholder: "留空自动查找",
                        text: $draft.cliExecutablePath,
                        invalid: validation?.field == .cliExecutablePath,
                        palette: palette
                    )
                }
                settingsValidationMessage(validation, for: .cliExecutablePath, palette: palette)
            }

            Text("保存后自动重新检测，已有锁定仍需手动解锁")
                .font(.system(size: 12))
                .foregroundStyle(palette.ink3)

            // Lightweight UI Preference (stored strictly in UserDefaults, never in MoriSettings)
            MoriPrefGroup("菜单栏显示") {
                switchRow(
                    title: "在菜单栏显示地区和状态",
                    description: "保护锁定时始终在菜单栏显示红色「已锁定」",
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

            grpcSettings(palette: palette)
        }
    }

    private var grpcObservationText: String {
        guard case .healthy = model.networkStatus else { return "等待实际网络路径" }
        guard let result = model.grpcObservation else { return "等待双站检测" }
        return grpcResultText(result, label: "双站")
    }

    private func grpcResultText(_ result: GRPCProbeResult, label: String) -> String {
        let time = result.date.formatted(date: .omitted, time: .standard)
        switch result.status {
        case .consistent(let country): return "\(time) · \(label)出口一致（\(country)）"
        case .different: return "\(time) · \(label)出口不一致"
        case .unavailable: return "\(time) · 无法确认\(label)出口，请检查代理端口和连接"
        case .expired: return "\(time) · 上次结果已过期，请重新检测"
        }
    }

    private func grpcSettings(palette: MoriPalette) -> some View {
        let enabled = draft.grpcProbePort != nil
        let saved = draft.grpcProbePort == model.state.settings.grpcProbePort
        let invalid = enabled && draft.grpcProbeEndpoint == nil
        return MoriPrefGroup("独立出口检测") {
            switchRow(
                title: "通过 gRPC 节点观察出口",
                description: "仅在观察模式下每 10 秒检测双站。保护开启后始终检查 Claude 实际使用的路径。",
                isOn: Binding(
                    get: { draft.grpcProbePort != nil },
                    set: { draft.grpcProbePort = $0 ? model.state.settings.grpcProbePort ?? "" : nil }
                ),
                isLast: !enabled, palette: palette
            )
            if enabled {
                HStack(spacing: 10) {
                    Text("127.0.0.1")
                        .font(.system(size: 14, design: .monospaced))
                    moriTextField(
                        placeholder: "代理端口",
                        text: Binding(get: { draft.grpcProbePort ?? "" }, set: { draft.grpcProbePort = $0 }),
                        invalid: invalid, palette: palette
                    )
                    .frame(width: 124)
                    Button(model.comparingGRPC ? "正在对照…" : "对照出口", action: model.compareGRPCExit)
                        .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                        .disabled(!saved || invalid || model.grpcPortConflict || model.comparingGRPC || model.transport == nil)
                }
                Text("请先在代理客户端将独立的 HTTP 或混合端口绑定到 gRPC 节点。Mori 不会切换节点，出口相同也无法证明上游协议。")
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(palette.ink3)
                if invalid {
                    settingsValidationMessage(settingsToSave.validationIssue, for: .grpcProbePort, palette: palette)
                } else if !saved {
                    Text("保存后可对照实际路径和独立端口的出口。").foregroundStyle(palette.ink3)
                } else if model.grpcPortConflict {
                    Text("端口与系统代理相同，仍在检查实际路径。请更换独立端口。").foregroundStyle(palette.warn)
                } else {
                    Text(model.state.enabled ? "保护中 · 仅按需对照，定时检测使用实际路径" : grpcObservationText)
                        .foregroundStyle(palette.ink2)
                    if let result = model.grpcComparison {
                        Text(grpcResultText(result, label: "两条路径的"))
                            .foregroundStyle(palette.ink)
                    }
                }
            }
        }
        .font(.system(size: 12.5))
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
                    ForEach(MoriSimulationScenario.allCases) { drill in
                        let active = selectedDrill == drill
                        Button {
                            selectedDrill = drill
                            model.simulate(drill)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(drill.title)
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
                        Text("选择上方场景查看模拟结果")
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
                Text("会立即关闭运行中的 Claude 并锁定，请先保存工作，测试后需手动解锁。")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 12) {
                    Button("执行急停测试…") {
                        withAnimation(NSApp?.isActive == true ? .easeOut(duration: 0.16) : nil) {
                            activeConfirmation = MoriDialogRequest(content: .realStopTest()) {
                                model.realStopTest()
                            }
                        }
                    }
                    .buttonStyle(MoriButtonStyle(variant: .danger))
                    .disabled(!model.state.enabled || model.stopping)

                    if !model.state.enabled {
                        Text("需先在「保护概览」启用保护")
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
                    Text(eventFilter == .all ? "还没有事件记录" : "当前分类下还没有记录")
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
