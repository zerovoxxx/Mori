import AppKit
import SwiftUI
import MoriCore

enum MoriDialogTone: Equatable, Sendable {
    case pass
    case brand
    case warn
    case fail
    case neutral
}

enum MoriDialogIcon: Equatable, Sendable {
    case checkmark
    case shieldCheck
    case warning
    case error
    case lock
    case power
    case document

    var systemImageName: String {
        switch self {
        case .checkmark: return "checkmark"
        case .shieldCheck: return "checkmark.shield"
        case .warning: return "exclamationmark.triangle"
        case .error: return "xmark.circle"
        case .lock: return "lock"
        case .power: return "power"
        case .document: return "doc.text"
        }
    }
}

enum MoriDialogJumpTarget: Equatable, Sendable {
    case overview
    case environmentGate
    case check(CheckID)
}

enum MoriDialogResult: Equatable, Sendable {
    case cancel
    case secondary
    case primary
}

struct MoriDialogContent: Equatable, Sendable {
    static let noticeWidth: CGFloat = 388
    static let confirmWidth: CGFloat = 424

    let tone: MoriDialogTone
    let icon: MoriDialogIcon
    let title: String
    let message: String
    let callout: String?
    let calloutTone: MoriDialogTone?
    let footerNote: String?
    let isDestructive: Bool
    let primaryActionTitle: String
    let primaryActionVariant: MoriButtonVariant
    let cancelActionTitle: String?
    let secondaryActionTitle: String?
    let jumpTarget: MoriDialogJumpTarget?
    let width: CGFloat

    init(
        tone: MoriDialogTone,
        icon: MoriDialogIcon,
        title: String,
        message: String,
        callout: String? = nil,
        calloutTone: MoriDialogTone? = nil,
        footerNote: String? = nil,
        isDestructive: Bool = false,
        primaryActionTitle: String = "知道了",
        primaryActionVariant: MoriButtonVariant = .primary,
        cancelActionTitle: String? = nil,
        secondaryActionTitle: String? = nil,
        jumpTarget: MoriDialogJumpTarget? = nil,
        width: CGFloat = MoriDialogContent.noticeWidth
    ) {
        self.tone = tone
        self.icon = icon
        self.title = title
        self.message = message
        self.callout = callout
        self.calloutTone = calloutTone
        self.footerNote = footerNote
        self.isDestructive = isDestructive
        self.primaryActionTitle = primaryActionTitle
        self.primaryActionVariant = primaryActionVariant
        self.cancelActionTitle = cancelActionTitle
        self.secondaryActionTitle = secondaryActionTitle
        self.jumpTarget = jumpTarget
        self.width = width
    }

    static func enableProtection() -> MoriDialogContent {
        MoriDialogContent(
            tone: .brand,
            icon: .shieldCheck,
            title: "启用保护？",
            message: "连续 2 次出口检测失败或确认阻断项异常时，会立即停止 Claude 并锁定。",
            primaryActionTitle: "启用保护",
            primaryActionVariant: .primary,
            cancelActionTitle: "取消",
            width: confirmWidth
        )
    }

    static func pauseProtection() -> MoriDialogContent {
        MoriDialogContent(
            tone: .warn,
            icon: .warning,
            title: "暂停保护？",
            message: "暂停后仅监测网络，异常时不再停止 Claude。已有锁定仍会保留。",
            primaryActionTitle: "暂停保护",
            primaryActionVariant: .warnSolid,
            cancelActionTitle: "取消",
            width: confirmWidth
        )
    }

    static func realStopTest() -> MoriDialogContent {
        MoriDialogContent(
            tone: .fail,
            icon: .error,
            title: "执行真实急停测试？",
            message: "立即关闭运行中的 Claude 并锁定。请先保存工作。",
            callout: "测试后需手动点击「检查并解锁」才能恢复启动",
            calloutTone: .fail,
            isDestructive: true,
            primaryActionTitle: "执行测试",
            primaryActionVariant: .danger,
            cancelActionTitle: "取消",
            width: confirmWidth
        )
    }

    static func quitApplication() -> MoriDialogContent {
        MoriDialogContent(
            tone: .fail,
            icon: .power,
            title: "退出应用？",
            message: "退出后将停止保护，已打开的 Claude 不受影响。已有锁定下次仍需解锁。",
            isDestructive: true,
            primaryActionTitle: "退出",
            primaryActionVariant: .danger,
            cancelActionTitle: "取消",
            width: confirmWidth
        )
    }

    static func blockCheck(item: AuditCheckResult) -> MoriDialogContent {
        let notice = item.id.blockingToggleNotice
        let callout: String?
        if case .dynamicIP = notice {
            callout = "使用非固定出口 IP 时，建议保持「告警」"
        } else {
            callout = nil
        }
        return MoriDialogContent(
            tone: .warn,
            icon: .warning,
            title: "将「\(item.id.title)」设为阻断？",
            message: notice?.message ?? "",
            callout: callout,
            calloutTone: callout == nil ? nil : .warn,
            primaryActionTitle: "设为阻断",
            primaryActionVariant: .warnSolid,
            cancelActionTitle: "取消",
            width: confirmWidth
        )
    }
}

struct MoriDialogRequest: Identifiable {
    let id = UUID()
    let content: MoriDialogContent
    let onConfirm: @MainActor () -> Void
}

private struct MoriDialogPresenterKey: EnvironmentKey {
    static let defaultValue: (@MainActor (MoriDialogContent, @escaping @MainActor () -> Void) -> Void)? = nil
}

extension EnvironmentValues {
    var moriDialogPresenter: (@MainActor (MoriDialogContent, @escaping @MainActor () -> Void) -> Void)? {
        get { self[MoriDialogPresenterKey.self] }
        set { self[MoriDialogPresenterKey.self] = newValue }
    }
}

struct MoriDialogIconBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    let tone: MoriDialogTone
    let icon: MoriDialogIcon

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        let colors = badgeColors(palette: palette)

        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(colors.bg)
                .frame(width: 36, height: 36)
            RoundedRectangle(cornerRadius: 10)
                .stroke(colors.border, lineWidth: 1)
                .frame(width: 36, height: 36)
            Image(systemName: icon.systemImageName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(colors.fg)
        }
        .accessibilityHidden(true)
    }

    private func badgeColors(palette: MoriPalette) -> (fg: Color, bg: Color, border: Color) {
        switch tone {
        case .pass:
            return (palette.pass, palette.passBg, palette.passBorder)
        case .brand:
            return (palette.brand, palette.brandSoft, palette.brand.opacity(palette.isDark ? 0.30 : 0.28))
        case .warn:
            return (palette.warn, palette.warnBg, palette.warnBorder)
        case .fail:
            return (palette.fail, palette.failBg, palette.failBorder)
        case .neutral:
            return (palette.ink2, palette.sheetBg, palette.border)
        }
    }
}

struct MoriDialogCard: View {
    private enum FocusTarget: Hashable {
        case cancel
        case primary
    }

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focusedTarget: FocusTarget?
    let content: MoriDialogContent
    var hideIP: Bool = false
    var onCancel: (() -> Void)? = nil
    var onSecondary: (() -> Void)? = nil
    var onPrimary: () -> Void

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)
        let displayTitle = MoriTextMasker.protectionMessage(content.title, hideIP: hideIP)
        let displayMessage = MoriTextMasker.protectionMessage(content.message, hideIP: hideIP)
        let displayCallout = content.callout.map { MoriTextMasker.protectionMessage($0, hideIP: hideIP) }

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                MoriDialogIconBadge(tone: content.tone, icon: content.icon)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 0) {
                    Text(displayTitle)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    if !displayMessage.isEmpty {
                        Text(displayMessage)
                            .font(.system(size: 13.5))
                            .foregroundStyle(palette.ink2)
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 6)
                    }

                    if let displayCallout, !displayCallout.isEmpty {
                        let calloutColors = calloutStyle(for: content.calloutTone ?? content.tone, palette: palette)
                        Text(displayCallout)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(calloutColors.fg)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(calloutColors.bg, in: RoundedRectangle(cornerRadius: 9))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9)
                                    .stroke(calloutColors.border, lineWidth: 1)
                            )
                            .padding(.top, 12)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 18)
            .background(palette.dialogBg)

            Rectangle()
                .fill(palette.borderSoft)
                .frame(height: 1)

            HStack(alignment: .center, spacing: 8) {
                if let footerNote = content.footerNote, !footerNote.isEmpty {
                    Text(footerNote)
                        .font(.system(size: 12.5))
                        .monospacedDigit()
                        .foregroundStyle(palette.ink3)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if let secondaryTitle = content.secondaryActionTitle, let onSecondary {
                    Button(secondaryTitle) {
                        onSecondary()
                    }
                    .buttonStyle(MoriButtonStyle(variant: .secondary, minWidth: 76))
                }

                if let cancelTitle = content.cancelActionTitle, let onCancel {
                    Button(cancelTitle) {
                        onCancel()
                    }
                    .buttonStyle(MoriButtonStyle(variant: .secondary, minWidth: 76))
                    .focused($focusedTarget, equals: .cancel)
                    .keyboardShortcut(.cancelAction)
                }

                primaryButton
                    .focused($focusedTarget, equals: .primary)
            }
            .background {
                if content.cancelActionTitle == nil || onCancel == nil {
                    Button("") {
                        onPrimary()
                    }
                    .keyboardShortcut(.cancelAction)
                    .focusable(false)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(palette.dialogFooterBg)
        }
        .onAppear {
            if content.isDestructive, content.cancelActionTitle != nil, onCancel != nil {
                focusedTarget = .cancel
            } else {
                focusedTarget = .primary
            }
        }
        .frame(width: content.width)
        .background(palette.dialogBg)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(palette.dialogBorder, lineWidth: 1)
        )
        .overlay(alignment: .top) {
            if palette.isDark {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(palette.dialogTopHighlight, lineWidth: 1)
                    .mask(
                        VStack(spacing: 0) {
                            Rectangle().frame(height: 2)
                            Spacer(minLength: 0)
                        }
                    )
            }
        }
        .shadow(color: palette.elevatedShadowAmbient, radius: 5, y: 2)
        .shadow(color: palette.elevatedShadowPrimary, radius: 24, y: 12)
    }

    @ViewBuilder
    private var primaryButton: some View {
        let base = Button(content.primaryActionTitle) {
            onPrimary()
        }
        .buttonStyle(MoriButtonStyle(variant: content.primaryActionVariant, minWidth: 76))

        if !content.isDestructive {
            base.keyboardShortcut(.defaultAction)
        } else {
            base
        }
    }

    private func calloutStyle(for tone: MoriDialogTone, palette: MoriPalette) -> (fg: Color, bg: Color, border: Color) {
        switch tone {
        case .fail:
            return (palette.calloutFailText, palette.failBg, palette.failBorder)
        case .warn:
            return (palette.calloutWarnText, palette.warnBg, palette.warnBorder)
        case .pass:
            return (palette.pass, palette.passBg, palette.passBorder)
        case .brand:
            return (palette.brand, palette.brandSoft, palette.brand.opacity(0.28))
        case .neutral:
            return (palette.ink2, palette.sheetBg, palette.border)
        }
    }
}

struct MoriDialogOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    let content: MoriDialogContent
    let hideIP: Bool
    let onCancel: (() -> Void)?
    let onSecondary: (() -> Void)?
    let onPrimary: () -> Void

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)

        ZStack {
            palette.dialogScrim
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !content.isDestructive else { return }
                    if let onCancel {
                        onCancel()
                    } else if content.cancelActionTitle == nil {
                        onPrimary()
                    }
                }

            MoriDialogCard(
                content: content,
                hideIP: hideIP,
                onCancel: onCancel,
                onSecondary: onSecondary,
                onPrimary: onPrimary
            )
            .padding(24)
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        }
        .transition(.opacity)
    }
}

/// Borderless floating panel presenting the exact same `MoriDialogCard` when no main window is available
/// (menu bar actions, ⌘Q quit confirmation, or background lock alerts).
@MainActor
final class MoriDialogPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onReturn: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76, let onReturn {
            onReturn()
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
enum MoriDialogPanelPresenter {
    private static let shadowInsets = EdgeInsets(top: 34, leading: 38, bottom: 48, trailing: 38)
    private static weak var activePanel: MoriDialogPanel?
    private static var modalDismissCallbacks: [@MainActor () -> Void] = []

    static var isPresenting: Bool {
        activePanel != nil || NSApplication.shared.modalWindow != nil
    }

    static func onModalDismiss(_ callback: @escaping @MainActor () -> Void) {
        if !isPresenting {
            callback()
        } else {
            modalDismissCallbacks.append(callback)
        }
    }

    static func makePanel(
        content: MoriDialogContent,
        hideIP: Bool = false,
        onResult: @escaping @MainActor (MoriDialogResult) -> Void
    ) -> MoriDialogPanel {
        let horizontalPadding = shadowInsets.leading + shadowInsets.trailing
        let panel = MoriDialogPanel(
            contentRect: NSRect(x: 0, y: 0, width: content.width + horizontalPadding, height: 240),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .modalPanel
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let rootView = MoriDialogCard(
            content: content,
            hideIP: hideIP,
            onCancel: content.cancelActionTitle == nil ? nil : { onResult(.cancel) },
            onSecondary: content.secondaryActionTitle == nil ? nil : { onResult(.secondary) },
            onPrimary: { onResult(.primary) }
        )
        .padding(shadowInsets)
        .fixedSize()

        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)

        panel.onEscape = {
            if content.cancelActionTitle != nil {
                onResult(.cancel)
            } else {
                onResult(.primary)
            }
        }
        if !content.isDestructive {
            panel.onReturn = { onResult(.primary) }
        }
        return panel
    }

    @discardableResult
    static func runModal(
        content: MoriDialogContent,
        hideIP: Bool = false
    ) -> MoriDialogResult {
        if isPresenting {
            activePanel?.makeKeyAndOrderFront(nil)
            return .cancel
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        var outcome: MoriDialogResult = content.cancelActionTitle != nil ? .cancel : .primary
        var finished = false
        let panel = makePanel(content: content, hideIP: hideIP) { result in
            guard !finished else { return }
            finished = true
            outcome = result
            NSApplication.shared.stopModal()
        }
        activePanel = panel
        defer {
            if activePanel === panel {
                activePanel = nil
            }
            panel.orderOut(nil)
            panel.close()
            if !isPresenting, !modalDismissCallbacks.isEmpty {
                let pending = modalDismissCallbacks
                modalDismissCallbacks.removeAll()
                DispatchQueue.main.async {
                    for callback in pending {
                        callback()
                    }
                }
            }
        }
        position(panel)
        panel.makeKeyAndOrderFront(nil)
        NSApplication.shared.runModal(for: panel)
        return outcome
    }

    /// Test helper to exercise the re-entrancy guard without blocking in `NSApplication.runModal`.
    static func withSimulatedActivePanel(_ panel: MoriDialogPanel, body: () -> Void) {
        let previous = activePanel
        activePanel = panel
        defer { activePanel = previous }
        body()
    }

    private static func position(_ panel: NSPanel) {
        let size = panel.frame.size
        let hostWindow = NSApplication.shared.windows.first { $0.isVisible && $0.canBecomeMain && $0 !== panel }
        let targetScreen = hostWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let desiredOrigin: NSPoint
        if let hostFrame = hostWindow?.frame {
            desiredOrigin = NSPoint(
                x: hostFrame.midX - size.width / 2,
                y: hostFrame.midY - size.height / 2
            )
        } else if let visible = targetScreen?.visibleFrame {
            desiredOrigin = NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.midY - size.height / 2
            )
        } else {
            panel.center()
            return
        }

        if let visible = targetScreen?.visibleFrame {
            let maxX = max(visible.minX, visible.maxX - size.width)
            let maxY = max(visible.minY, visible.maxY - size.height)
            let clamped = NSPoint(
                x: min(max(desiredOrigin.x, visible.minX), maxX),
                y: min(max(desiredOrigin.y, visible.minY), maxY)
            )
            panel.setFrameOrigin(clamped)
        } else {
            panel.setFrameOrigin(desiredOrigin)
        }
    }
}
