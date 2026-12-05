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
    private var deferredNoticeScheduled = false

    func bindNoticeFallback(to model: MoriModel) {
        guard observedModel !== model else { return }
        observedModel = model
        noticeCancellable = model.$notice
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak model] message in
                guard let self, let model, !message.isEmpty else { return }
                self.scheduleNoticeFallback(for: model)
            }
    }

    private func scheduleNoticeFallback(for model: MoriModel) {
        guard !model.notice.isEmpty, !presentingNoticeAlert else { return }
        let hasVisibleMainWindow = NSApplication.shared.windows.contains {
            $0.isVisible && $0.canBecomeMain
        }
        guard !hasVisibleMainWindow, !isMenuBarPopoverVisible else { return }
        if MoriDialogPanelPresenter.isPresenting {
            guard !deferredNoticeScheduled else { return }
            deferredNoticeScheduled = true
            MoriDialogPanelPresenter.onModalDismiss { [weak self, weak model] in
                guard let self else { return }
                self.deferredNoticeScheduled = false
                guard let model else { return }
                self.scheduleNoticeFallback(for: model)
            }
            return
        }
        presentingNoticeAlert = true
        DispatchQueue.main.async { [weak self, weak model] in
            guard let self, let model else { return }
            defer {
                self.presentingNoticeAlert = false
                if !model.notice.isEmpty {
                    self.scheduleNoticeFallback(for: model)
                }
            }
            let current = model.notice
            guard !current.isEmpty, let dialog = model.noticeDialog else { return }
            let stillNoMain = !NSApplication.shared.windows.contains {
                $0.isVisible && $0.canBecomeMain
            }
            guard stillNoMain, !self.isMenuBarPopoverVisible else { return }
            guard !MoriDialogPanelPresenter.isPresenting else { return }
            let outcome = MoriDialogPanelPresenter.runModal(content: dialog, hideIP: model.hideIP)
            if model.notice == current {
                model.clearNotice()
            }
            if outcome == .secondary, let target = dialog.jumpTarget {
                switch target {
                case .overview:
                    model.navigateToOverview()
                case .environmentGate:
                    model.navigateToGate()
                }
                self.openMainWindow?()
                NSApplication.shared.activate(ignoringOtherApps: true)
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
