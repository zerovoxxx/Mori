import AppKit
import SwiftUI
import MoriCore

enum MoriPopoverGateTab: String, CaseIterable, Sendable {
    case attention
    case domains
}

/// Proposes an explicit vertical upper bound (`maxHeight`) even when the parent proposes `nil`
/// (e.g. `MenuBarExtra(.window)` or `ImageRenderer`), enabling `ViewThatFits` to stay naturally
/// sized for short content and switch cleanly to a bounded `ScrollView` when content overflows.
private struct MoriMaxHeightProposalLayout: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let clampedHeight = min(proposal.height ?? maxHeight, maxHeight)
        let childProposal = ProposedViewSize(width: proposal.width, height: clampedHeight)
        let size = subview.sizeThatFits(childProposal)
        return CGSize(width: size.width, height: min(size.height, clampedHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

private struct MoriMenuBarContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct MoriMenuBarWindowHeightSync: NSViewRepresentable {
    let height: CGFloat

    final class WindowObserver: NSView {
        var targetHeight: CGFloat = 0
        private weak var observedWindow: NSWindow?
        private var visibilityObservation: NSKeyValueObservation?
        private var scheduled = false
        private var syncing = false

        private static let observedNotifications: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResizeNotification,
            NSWindow.didChangeOcclusionStateNotification,
        ]

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard let window else { return }
            observedWindow = window
            for name in Self.observedNotifications {
                NotificationCenter.default.addObserver(self, selector: #selector(windowChanged(_:)), name: name, object: window)
            }
            visibilityObservation = window.observe(\.isVisible, options: [.new]) { [weak self] _, change in
                guard change.newValue == true else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.syncing else { return }
                    self.scheduleSync()
                }
            }
            scheduleSync()
        }

        func detach() {
            visibilityObservation?.invalidate()
            visibilityObservation = nil
            guard let observedWindow else { return }
            for name in Self.observedNotifications {
                NotificationCenter.default.removeObserver(self, name: name, object: observedWindow)
            }
            self.observedWindow = nil
        }

        deinit {
            visibilityObservation?.invalidate()
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func windowChanged(_ notification: Notification) {
            guard !syncing else { return }
            scheduleSync()
        }

        func scheduleSync() {
            guard observedWindow != nil, targetHeight > 0, !scheduled, !syncing else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                self.syncFrame()
            }
        }

        private func syncFrame() {
            guard let window = observedWindow, window === self.window, window.isVisible else { return }
            let chromeHeight = window.frame.height - window.contentLayoutRect.height
            let maxVisibleHeight = window.screen.map { max(1, floor($0.visibleFrame.height - chromeHeight)) }
            let desiredHeight = maxVisibleHeight.map { min(targetHeight, $0) } ?? targetHeight
            let layout = window.contentLayoutRect
            let widthDelta = 364 - layout.width
            let heightDelta = desiredHeight - layout.height
            guard abs(widthDelta) > 1.0 || abs(heightDelta) > 1.0 else { return }
            let old = window.frame
            let newHeight = old.height + heightDelta
            let frame = NSRect(x: old.minX, y: old.maxY - newHeight, width: old.width + widthDelta, height: newHeight)
            let contentSize = window.contentRect(forFrameRect: frame).size
            syncing = true
            defer { syncing = false }
            window.contentMinSize = contentSize
            window.contentMaxSize = contentSize
            window.setFrame(frame, display: true, animate: false)
        }
    }

    func makeNSView(context: Context) -> WindowObserver { WindowObserver() }
    func updateNSView(_ view: WindowObserver, context: Context) {
        view.targetHeight = height
        view.scheduleSync()
    }
    static func dismantleNSView(_ view: WindowObserver, coordinator: ()) { view.detach() }
}

private struct MoriSpinningRefreshIcon: View {
    let isSpinning: Bool
    @State private var spinStart = Date()

    var body: some View {
        TimelineView(.animation(paused: !isSpinning)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(spinStart))
            let angle = isSpinning ? elapsed.truncatingRemainder(dividingBy: 0.85) / 0.85 * 360 : 0
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 16, height: 16)
                .rotationEffect(.degrees(angle), anchor: .center)
        }
        .onAppear { if isSpinning { spinStart = Date() } }
        .onChange(of: isSpinning) { running in if running { spinStart = Date() } }
    }
}

private struct MoriMenuBarLaunchButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    let primary: Bool

    func makeBody(configuration: Configuration) -> some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        let bg: Color = primary
            ? (configuration.isPressed ? palette.brandHover : palette.brandSolid)
            : (configuration.isPressed ? palette.sheetBg : palette.btnBg)
        let border: Color = primary
            ? (configuration.isPressed ? palette.brandHover : palette.brandSolid)
            : (configuration.isPressed ? palette.btnHoverBorder : palette.border)
        let fg: Color = primary ? .white : palette.ink

        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .padding(.horizontal, 10)
            .foregroundStyle(fg)
            .background(bg, in: RoundedRectangle(cornerRadius: 9))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(border, lineWidth: 1)
            )
            .opacity(isEnabled ? 1.0 : 0.42)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// 364pt five-layer macOS `MenuBarExtra(.window)` popover mirroring `dir-1.html` & `menubar-design.html`.
struct MoriMenuBarPopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: MoriModel

    var onOpenOverview: () -> Void
    var onOpenGate: (CheckID?) -> Void
    var onRequestToggleProtection: () -> Void
    var onRequestQuit: () -> Void
    var autoTriggerAuditOnAppear: Bool
    let syncHostWindowHeight: Bool

    @State private var gateTab: MoriPopoverGateTab
    @State private var peekCheckID: CheckID?
    @State private var expandedDomain: CheckDomain?
    @State private var quitHovered = false

    init(
        model: MoriModel,
        initialGateTab: MoriPopoverGateTab = .attention,
        initialPeekCheckID: CheckID? = nil,
        initialExpandedDomain: CheckDomain? = nil,
        autoTriggerAuditOnAppear: Bool = true,
        syncHostWindowHeight: Bool = false,
        onOpenOverview: @escaping () -> Void = {},
        onOpenGate: @escaping (CheckID?) -> Void = { _ in },
        onRequestToggleProtection: @escaping () -> Void = {},
        onRequestQuit: @escaping () -> Void = {}
    ) {
        self.model = model
        self.autoTriggerAuditOnAppear = autoTriggerAuditOnAppear
        self.syncHostWindowHeight = syncHostWindowHeight
        self.onOpenOverview = onOpenOverview
        self.onOpenGate = onOpenGate
        self.onRequestToggleProtection = onRequestToggleProtection
        self.onRequestQuit = onRequestQuit
        _gateTab = State(initialValue: initialGateTab)
        _peekCheckID = State(initialValue: initialPeekCheckID)
        _expandedDomain = State(initialValue: initialExpandedDomain)
    }

    private var report: AuditReport { model.auditReport }
    private var presentation: GatePresentation { model.gatePresentation }

    private var locked: Bool { model.state.lockedReason != nil }

    private var headerTone: MoriTone {
        MoriTheme.postureTone(
            locked: locked,
            enabled: model.state.enabled,
            l1Decision: model.decision,
            hasConfirmedL2Block: model.hasConfirmedL2Block,
            nonBlockingIssueCount: presentation.reminderCount
        )
    }

    /// Attention items strictly in canonical 6-domain and 22-check order.
    private var attentionItems: [AuditCheckResult] {
        presentation.attention
    }

    private var headerTitle: String {
        if locked { return "保护已锁定" }
        if !model.state.enabled { return "观察模式" }
        if model.hasConfirmedL2Block { return "启动已拦截" }
        switch model.decision {
        case .allow, .warn:
            return "保护运行中"
        case .wait(let reason):
            return model.processStatus.blockingReason == reason ? "等待进程确认" : "等待网络确认"
        case .trip:
            return "检测到异常"
        }
    }

    private var headerSubtitle: String {
        let passes = "阻断项 \(report.blockingPassCount)/\(report.blockingTotalCount) 通过"
        if let reason = model.state.lockedReason {
            return MoriTextMasker.protectionMessage(presentation.currentIssue?.summary ?? presentation.lockSummary(reason), hideIP: model.hideIP)
        }
        if !model.state.enabled {
            return "仅监测，不停止 Claude"
        }
        if model.hasConfirmedL2Block {
            return presentation.currentIssue?.id.title ?? passes
        }
        if case .wait(let reason) = model.decision {
            return MoriTextMasker.maskText(reason, hideIP: model.hideIP)
        }
        let reminders = presentation.reminderCount
        if reminders > 0 { return "\(passes) · \(reminders) 项提醒" }
        if report.check(.leakWebRTCUDP)?.status == .skip { return passes }
        return report.isCompleteL2 ? "\(passes) · 一切正常" : passes
    }

    private var compactPathLabel: String {
        switch model.transport {
        case .tunnel:
            return "隧道连接"
        case .systemHTTPS:
            return model.hasProxyAndTunnel ? "HTTPS + TUN" : "HTTPS 代理"
        case nil:
            return "待检测"
        }
    }

    private var trustRingData: (progress: Double?, text: String, tone: MoriTone, titlePrefix: String) {
        if let trust = report.trustScore {
            let tone: MoriTone = trust >= 80 ? .pass : (trust >= 25 ? .warn : .fail)
            return (trust / 100.0, String(format: "%.0f", trust), tone, "IP 信任分")
        }
        if let risk = report.riskScore {
            let threshold = model.state.settings.auditPolicy.customReputationThreshold
            let tone: MoriTone = (risk >= threshold) ? .fail : (risk >= 30 ? .warn : .pass)
            let text = risk.formatted(.number.precision(.fractionLength(0...1)))
            return (risk / 100.0, text, tone, "IP 风险分")
        }
        return (nil, "—", .neutral, "IP 信任分")
    }

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)

        MoriMaxHeightProposalLayout(maxHeight: 590) {
            VStack(alignment: .leading, spacing: 0) {
                layer1Header(palette: palette)
                Rectangle().fill(palette.borderSoft).frame(height: 1)

                layer2LaunchDeck(palette: palette)
                Rectangle().fill(palette.borderSoft).frame(height: 1)

                layer3EgressStrip(palette: palette)

                layer4GateQuickPeek(palette: palette)

                Rectangle().fill(palette.borderSoft).frame(height: 1)
                layer5Footer(palette: palette)
            }
        }
        .frame(width: 364)
        // MenuBarExtra can propose the height of the compact shell before the list is shown.
        .fixedSize(horizontal: false, vertical: true)
        .background(palette.cardBg)
        .background {
            if syncHostWindowHeight {
                GeometryReader { geometry in
                    Color.clear.preference(key: MoriMenuBarContentHeight.self, value: geometry.size.height)
                }
                .allowsHitTesting(false)
            }
        }
        .backgroundPreferenceValue(MoriMenuBarContentHeight.self) { height in
            if syncHostWindowHeight, height.isFinite, height > 0 {
                MoriMenuBarWindowHeightSync(height: min(590, max(1, ceil(height))))
                    .allowsHitTesting(false)
            }
        }
        .tint(palette.brand)
        .onAppear {
            if autoTriggerAuditOnAppear {
                model.openMenuBarPopover()
            }
        }
    }

    // MARK: - Layer 1: Posture Control Header

    private func layer1Header(palette: MoriPalette) -> some View {
        HStack(alignment: .center, spacing: 10) {
            MoriAppIconView(size: 34, locked: locked)

            VStack(alignment: .leading, spacing: 1) {
                Text(headerTitle)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.foreground(for: headerTone))
                    .lineLimit(1)
                Text(headerSubtitle)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(palette.ink2)
                    .lineLimit(locked && peekCheckID == nil ? 2 : 1)
                    .truncationMode(.tail)
                    .help(headerSubtitle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                Button {
                    model.hideIP.toggle()
                } label: {
                    Image(systemName: model.hideIP ? "eye.slash" : "eye")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 28, height: 28)
                        .foregroundStyle(model.hideIP ? palette.brand : palette.ink2)
                        .background(
                            model.hideIP ? palette.brandSoft : palette.btnBg,
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(model.hideIP ? palette.brand : palette.border, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help(model.hideIP ? "显示 IP" : "隐藏 IP")
                .accessibilityLabel(model.hideIP ? "显示 IP" : "隐藏 IP")

                Button {
                    if model.auditRunning {
                        model.cancelAudit()
                    } else {
                        model.startFullAudit(forceRefresh: true)
                    }
                } label: {
                    MoriSpinningRefreshIcon(isSpinning: model.auditRunning)
                        .frame(width: 28, height: 28)
                        .contentShape(RoundedRectangle(cornerRadius: 7))
                        .clipped()
                        .foregroundStyle(model.auditRunning ? palette.brand : palette.ink2)
                        .background(
                            model.auditRunning ? palette.brandSoft : palette.btnBg,
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(model.auditRunning ? palette.brand : palette.border, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!model.auditRunning && model.validating)
                .help(model.auditRunning ? "取消检测" : "重新检测")
                .accessibilityLabel(model.auditRunning ? "取消检测" : "重新检测")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 13)
        .padding(.bottom, 11)
        .background(palette.heroGradient(for: headerTone))
    }

    // MARK: - Layer 2: Quick Launch Deck + Conditional Attribution Banner

    private func layer2LaunchDeck(palette: MoriPalette) -> some View {
        let desktopDisabled = !model.canLaunchManaged || !model.state.settings.protectDesktop || model.checking || model.stopping
        let cliDisabled = !model.canLaunchManaged || !model.state.settings.protectCLI || model.checking || model.stopping

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    model.launchDesktop()
                    dismiss()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "display")
                            .font(.system(size: 13, weight: .medium))
                        Text("Claude Desktop")
                    }
                }
                .buttonStyle(MoriMenuBarLaunchButtonStyle(primary: true))
                .disabled(desktopDisabled)

                Button {
                    model.launchCLI()
                    dismiss()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "terminal")
                            .font(.system(size: 13, weight: .medium))
                        Text("Claude Code")
                    }
                }
                .buttonStyle(MoriMenuBarLaunchButtonStyle(primary: false))
                .disabled(cliDisabled)
            }

            launchAttributionBanner(palette: palette)

            if !model.notice.isEmpty {
                noticeBanner(palette: palette)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(palette.cardBg)
    }

    private func noticeBanner(palette: MoriPalette) -> some View {
        let isError = model.noticeIsError
        let tone: MoriTone = isError ? .fail : .neutral
        return HStack(alignment: .top, spacing: 6) {
            Text(MoriTextMasker.protectionMessage(model.notice, hideIP: model.hideIP))
                .font(.system(size: 11.5))
                .foregroundStyle(palette.foreground(for: tone))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.clearNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.foreground(for: tone))
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .help("关闭提示")
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(palette.background(for: tone), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(palette.borderColor(for: tone), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func launchAttributionBanner(palette: MoriPalette) -> some View {
        if locked && model.state.enabled {
            let message = presentation.currentIssue.map { "先检查「\($0.id.title)」" }
                ?? "保护已锁定，解锁前不能启动"
            gateBanner(
                text: message,
                actionTitle: "检查并解锁",
                tone: .fail,
                disabled: model.checking || model.stopping || model.validating,
                palette: palette
            ) {
                model.recover()
            }
        } else if !model.state.enabled {
            gateBanner(
                text: locked ? "保护已锁定，先启用保护再解锁" : "启用保护后才能启动 Claude",
                actionTitle: "启用保护",
                tone: locked ? .fail : .warn,
                disabled: false,
                palette: palette
            ) {
                dismiss()
                onRequestToggleProtection()
            }
        } else if model.hasConfirmedL2Block {
            let blocker = presentation.currentIssue
            let blockerName = blocker?.id.title ?? "等待阻断项通过"
            gateBanner(
                text: "阻断项：\(blockerName)",
                actionTitle: "查看详情",
                tone: .fail,
                disabled: false,
                palette: palette
            ) {
                onOpenGate(blocker?.id)
                dismiss()
            }
        } else if case .wait(let reason) = model.decision {
            gateBanner(
                text: MoriTextMasker.maskText(reason, hideIP: model.hideIP),
                actionTitle: "查看详情",
                tone: .warn,
                disabled: false,
                palette: palette
            ) {
                onOpenOverview()
                dismiss()
            }
        }
    }

    private func gateBanner(
        text: String,
        actionTitle: String,
        tone: MoriTone,
        disabled: Bool,
        palette: MoriPalette,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(palette.foreground(for: tone))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: action) {
                Text(actionTitle)
                    .font(.system(size: 12, weight: .bold))
                    .underline()
                    .foregroundStyle(palette.foreground(for: tone))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .opacity(disabled ? 0.5 : 1.0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(palette.background(for: tone), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(palette.borderColor(for: tone), lineWidth: 1)
        )
    }

    // MARK: - Layer 3: Egress & Trust Ring Strip

    private func layer3EgressStrip(palette: MoriPalette) -> some View {
        let rawIP = report.claudeExit?.ip ?? report.exitIP ?? model.currentObservation?.ip
        let ipText = rawIP.map { MoriTextMasker.maskIP($0, hideIP: model.hideIP) } ?? "待检测"
        let geo = report.exitGeoSummary
            ?? model.currentObservation.map { "地区 \($0.country)" }
            ?? "出口待检测"
        let ring = trustRingData

        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(ipText)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text(compactPathLabel)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.ink2)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(palette.border, lineWidth: 1)
                        )
                }

                Text("\(geo) · 目标 \(model.state.settings.country)")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            MoriTrustRing(
                progress: ring.progress,
                displayText: ring.text,
                tone: ring.tone,
                size: 34,
                lineWidth: 3.2
            )
            .help("\(ring.titlePrefix) \(ring.text)/100")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(palette.sheetBg, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(palette.border, lineWidth: 1)
        )
        .padding(.horizontal, 14)
        .padding(.top, 10)
    }

    // MARK: - Layer 4: Gate Quick Peek (22-Cell Mini Matrix + Bounded Scrollable Body <= 278pt)

    private func layer4GateQuickPeek(palette: MoriPalette) -> some View {
        let hardPillTone: MoriTone = {
            if !report.confirmedBlockingFailures.isEmpty { return .fail }
            if report.nonBlockingIssueCount > 0 || report.unknownCount > 0 { return .warn }
            return .pass
        }()
        let attentionLabel = attentionItems.isEmpty ? "需关注" : "需关注（\(attentionItems.count)）"

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 6) {
                    Text("环境检测")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                    MoriPill(text: "阻断 \(report.blockingPassCount)/\(report.blockingTotalCount)", tone: hardPillTone, compact: true)
                }

                Spacer(minLength: 4)

                HStack(spacing: 2) {
                    gateTabButton(.attention, label: attentionLabel, palette: palette)
                    gateTabButton(.domains, label: "分组总览", palette: palette)
                }
                .padding(2)
                .background(palette.sheetBg, in: RoundedRectangle(cornerRadius: 7))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(palette.border, lineWidth: 1)
                )
            }

            MoriGatePulseMatrix(
                presentation: presentation,
                selectedCheckID: peekCheckID,
                compactMini: true,
                onSelectCheck: { id in
                    onOpenGate(id)
                    dismiss()
                }
            )

            // Total Layer 4 budget <= 278pt: header + 22-cell matrix (~62pt) + scrollable body (<= 214pt).
            MoriMaxHeightProposalLayout(maxHeight: 214) {
                ViewThatFits(in: .vertical) {
                    gateScrollableBody(palette: palette)
                        .fixedSize(horizontal: false, vertical: true)
                    ScrollViewReader { scrollProxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            gateScrollableBody(palette: palette)
                                .id("mori-peek-top")
                                .padding(.vertical, 1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .onChange(of: peekCheckID) { target in
                            guard target != nil else { return }
                            withAnimation(.easeOut(duration: 0.16)) {
                                scrollProxy.scrollTo("mori-peek-top", anchor: .top)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func gateTabButton(_ tab: MoriPopoverGateTab, label: String, palette: MoriPalette) -> some View {
        let active = gateTab == tab
        return Button {
            gateTab = tab
        } label: {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .foregroundStyle(active ? palette.ink : palette.ink3)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(active ? palette.navActiveBg : Color.clear)
                        .shadow(color: active ? Color.black.opacity(0.10) : .clear, radius: 1.5, y: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func gateScrollableBody(palette: MoriPalette) -> some View {
        let peekItem = peekCheckID.flatMap { report.check($0) }

        return VStack(alignment: .leading, spacing: 8) {
            if let peekItem {
                peekCard(for: peekItem, palette: palette)
            }

            switch gateTab {
            case .attention:
                attentionList(peekItem: peekItem, palette: palette)
            case .domains:
                domainsOverviewList(palette: palette)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func peekCard(for item: AuditCheckResult, palette: MoriPalette) -> some View {
        let summaryColor: Color = {
            switch item.status {
            case .fail: return palette.fail
            case .warn: return palette.warn
            case .unknown: return palette.unknown
            case .skip: return palette.ink3
            case .pass: return palette.ink2
            }
        }()

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(item.id.title)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        MoriPill(text: presentation.label(item), tone: presentation.waitsForNetwork(item) ? .neutral : MoriTone(status: item.status), compact: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        peekCheckID = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.ink3)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plain)
                .help("收起")
                .accessibilityLabel("收起详情")
            }

            Text(MoriTextMasker.protectionMessage(presentation.summary(item), hideIP: model.hideIP))
                .font(.system(size: 12, weight: item.status == .fail ? .medium : .regular))
                .foregroundStyle(summaryColor)
                .fixedSize(horizontal: false, vertical: true)

            // Special 1: Compact all physical NICs DNS breakdown for leak.nic_dns
            if item.id == .leakNICDNS, !item.nicDNSDetails.isEmpty {
                VStack(spacing: 4) {
                    ForEach(item.nicDNSDetails) { nic in
                        let dnsDisplay: String = {
                            if !nic.scopedLiveDNS.isEmpty {
                                return nic.scopedLiveDNS
                                    .map { MoriTextMasker.maskIP($0, hideIP: model.hideIP) }
                                    .joined(separator: ", ")
                            }
                            if !nic.staticDNS.isEmpty {
                                return nic.staticDNS
                                    .map { MoriTextMasker.maskIP($0, hideIP: model.hideIP) }
                                    .joined(separator: ", ")
                            }
                            if nic.state == .disabled {
                                return "已停用"
                            }
                            return "自动获取"
                        }()

                        HStack(alignment: .center, spacing: 6) {
                            HStack(spacing: 3) {
                                Text(nic.serviceName)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(nic.state == .disabled ? palette.ink3 : palette.ink)
                                    .lineLimit(1)
                                Text(nic.device)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(palette.ink3)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .layoutPriority(1)

                            Spacer(minLength: 4)

                            Text(dnsDisplay)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(palette.ink2)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            MoriPill(text: nic.status.label, tone: MoriTone(status: nic.status), compact: true)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(palette.sheetBg, in: RoundedRectangle(cornerRadius: 7))
            }

            // Special 2: Inline Forced UDP STUN button under .systemHTTPS
            if item.id == .leakWebRTCUDP, model.usesManualUDP {
                HStack(alignment: .center, spacing: 8) {
                    Text("手动测试可能暴露真实 IP")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.warn)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)

                    Spacer(minLength: 4)

                    Button("手动测试 UDP") {
                        model.runForcedSTUNProbe()
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.warn)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(palette.btnBg, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(palette.warn, lineWidth: 1)
                    )
                    .buttonStyle(.plain)
                    .disabled(model.auditRunning || model.validating)
                    .opacity((model.auditRunning || model.validating) ? 0.5 : 1.0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(palette.warnBg, in: RoundedRectangle(cornerRadius: 7))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(palette.warnBorder, lineWidth: 1)
                )
            }

            Rectangle()
                .fill(palette.borderSoft)
                .frame(height: 1)

            HStack(alignment: .center, spacing: 6) {
                MoriCheckPolicyControl(item: item, compact: true) { action in
                    model.updateCheckAction(action, for: item.id)
                }
                Spacer(minLength: 4)
                Button {
                    onOpenGate(item.id)
                    dismiss()
                } label: {
                    Text("查看详情")
                        .font(.system(size: 12, weight: .bold))
                        .underline()
                        .foregroundStyle(palette.brand)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(palette.elevatedBg)
                .shadow(color: Color.black.opacity(palette.isDark ? 0.28 : 0.08), radius: 5, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(palette.border, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func attentionList(peekItem: AuditCheckResult?, palette: MoriPalette) -> some View {
        if attentionItems.isEmpty && !report.isCompleteL2 {
            Text("部分项目待检测")
                .font(.system(size: 12))
                .foregroundStyle(palette.ink2)
                .padding(.vertical, 9)
        } else if attentionItems.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11.5, weight: .bold))
                Text(report.check(.leakWebRTCUDP)?.status == .skip ? "其他检测已通过，UDP 待手动检测" : "22 项检测全部通过")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(palette.pass)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.passBg, in: RoundedRectangle(cornerRadius: 9))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(palette.passBorder, lineWidth: 1)
            )
        } else if let peekItem, attentionItems.count == 1, attentionItems[0].id == peekItem.id {
            // Single anomaly is already expanded in Quick Peek above — omit duplicate row.
            EmptyView()
        } else {
            VStack(spacing: 0) {
                ForEach(Array(attentionItems.enumerated()), id: \.element.id) { index, item in
                    let isSelected = peekCheckID == item.id
                    let activelyBlocking = item.isBlocking && item.status == .fail && !presentation.isStoredLock(item)

                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            peekCheckID = isSelected ? nil : item.id
                        }
                    } label: {
                        HStack(alignment: .center, spacing: 8) {
                            Circle()
                                .fill(palette.matrixColor(for: item.status))
                                .frame(width: 7, height: 7)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.id.title + (activelyBlocking ? " · 阻断" : ""))
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Text(MoriTextMasker.protectionMessage(presentation.summary(item), hideIP: model.hideIP))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(palette.ink3)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            MoriPill(text: presentation.label(item), tone: MoriTone(status: item.status), compact: true)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(isSelected ? palette.brandSoft : Color.clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index < attentionItems.count - 1 {
                        Rectangle().fill(palette.borderSoft).frame(height: 1)
                    }
                }
            }
            .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 9))
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(palette.borderSoft, lineWidth: 1)
            )
        }
    }

    private func domainsOverviewList(palette: MoriPalette) -> some View {
        let domains = CheckDomain.activeDomains

        return VStack(spacing: 0) {
            ForEach(Array(domains.enumerated()), id: \.element.id) { index, domain in
                let dItems = CheckID.checks(in: domain).compactMap { report.check($0) }
                let passCount = dItems.filter { $0.status == .pass }.count
                let domainStatus: CheckStatus = {
                    if dItems.isEmpty { return .unknown }
                    if dItems.contains(where: { $0.status == .fail }) { return .fail }
                    if dItems.contains(where: { $0.status == .unknown }) { return .unknown }
                    if dItems.contains(where: { $0.status == .warn }) { return .warn }
                    return .pass
                }()
                let isExpanded = expandedDomain == domain

                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        expandedDomain = isExpanded ? nil : domain
                    }
                } label: {
                    HStack(alignment: .center, spacing: 8) {
                        Circle()
                            .fill(palette.matrixColor(for: domainStatus))
                            .frame(width: 7, height: 7)
                        Text(domain.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(passCount)/\(dItems.count)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(palette.ink2)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    Rectangle().fill(palette.borderSoft).frame(height: 1)
                    VStack(spacing: 0) {
                        ForEach(Array(dItems.enumerated()), id: \.element.id) { cIdx, item in
                            let selected = peekCheckID == item.id
                            Button {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    peekCheckID = selected ? nil : item.id
                                }
                            } label: {
                                HStack(alignment: .center, spacing: 8) {
                                    Circle()
                                        .fill(presentation.waitsForNetwork(item) ? palette.pmSkip : palette.matrixColor(for: item.status))
                                        .frame(width: 7, height: 7)
                                    Text(item.id.title)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(palette.ink)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(presentation.label(item))
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.ink3)
                                }
                                .padding(.leading, 22)
                                .padding(.trailing, 9)
                                .padding(.vertical, 5)
                                .background(selected ? palette.brandSoft : Color.clear)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if cIdx < dItems.count - 1 {
                                Rectangle().fill(palette.borderSoft).frame(height: 1)
                            }
                        }
                    }
                    .background(palette.sheetBg)
                }

                if index < domains.count - 1 {
                    Rectangle().fill(palette.borderSoft).frame(height: 1)
                }
            }
        }
        .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 9))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(palette.borderSoft, lineWidth: 1)
        )
    }

    // MARK: - Layer 5: Footer Actions & Guard Metadata

    private func layer5Footer(palette: MoriPalette) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Button("保护概览") {
                        onOpenOverview()
                        dismiss()
                    }
                    .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))

                    Button("环境检测") {
                        onOpenGate(nil)
                        dismiss()
                    }
                    .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                }

                Spacer(minLength: 4)

                if model.state.enabled {
                    Button("暂停保护") {
                        dismiss()
                        onRequestToggleProtection()
                    }
                    .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                } else {
                    Button("启用保护") {
                        dismiss()
                        onRequestToggleProtection()
                    }
                    .buttonStyle(MoriButtonStyle(variant: .primary, compact: true))
                }
            }

            HStack(alignment: .center, spacing: 6) {
                Text(model.protectionStatusDescription)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.ink3)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    dismiss()
                    onRequestQuit()
                } label: {
                    Text("退出 Mori")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(quitHovered ? palette.fail : palette.ink3)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(quitHovered ? palette.failBg : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .onHover { hovering in quitHovered = hovering }
            }
            .padding(.horizontal, 2)
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 8)
        .background(palette.headerBg)
    }
}
