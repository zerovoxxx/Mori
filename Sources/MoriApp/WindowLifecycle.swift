import AppKit
import Combine
import MoriCore
import SwiftUI

@MainActor
final class MoriAppDelegate: NSObject, NSApplicationDelegate {
    var openMainWindow: (() -> Void)?
    var isMenuBarPopoverVisible = false
    private var noticeCancellable: AnyCancellable?
    private weak var observedModel: MoriModel?
    private var presentingNoticeAlert = false

    func bindNoticeFallback(to model: MoriModel) {
        guard observedModel !== model else { return }
        observedModel = model
        noticeCancellable = model.$notice
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak model] message in
                guard let self, let model, !message.isEmpty, !self.presentingNoticeAlert else { return }
                let hasVisibleMainWindow = NSApplication.shared.windows.contains {
                    $0.isVisible && $0.canBecomeMain
                }
                guard !hasVisibleMainWindow, !self.isMenuBarPopoverVisible else { return }
                self.presentingNoticeAlert = true
                DispatchQueue.main.async { [weak self, weak model] in
                    guard let self, let model else { return }
                    defer { self.presentingNoticeAlert = false }
                    let current = model.notice
                    guard !current.isEmpty else { return }
                    let stillNoMain = !NSApplication.shared.windows.contains {
                        $0.isVisible && $0.canBecomeMain
                    }
                    guard stillNoMain, !self.isMenuBarPopoverVisible else { return }
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    let alert = NSAlert()
                    alert.messageText = "Mori"
                    alert.informativeText = MoriTextMasker.protectionMessage(current, hideIP: model.hideIP)
                    alert.addButton(withTitle: "知道了")
                    alert.runModal()
                    if model.notice == current {
                        model.clearNotice()
                    }
                }
            }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard let openMainWindow else { return true }
        openMainWindow()
        sender.activate(ignoringOtherApps: true)
        return false
    }
}

struct MainWindowReopenHandler: ViewModifier {
    let delegate: MoriAppDelegate
    let model: MoriModel
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onAppear {
            delegate.openMainWindow = { [openWindow] in openWindow(id: "main") }
            delegate.bindNoticeFallback(to: model)
        }
    }
}
