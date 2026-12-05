import AppKit
import SwiftUI
import MoriCore
import Darwin

@main
enum MoriEntry {
    @MainActor static private(set) var startupWriter: StateWriter?
    @MainActor
    static func main() {
        if let mode = CommandLine.arguments.dropFirst().first, [MoriIdentity.cliArgument, MoriIdentity.legacyCLIArgument].contains(mode) {
            CLIEntry.run()
        } else {
            let others = [MoriIdentity.bundleIdentifier, MoriIdentity.legacyBundleIdentifier]
                .flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
                .filter { $0.processIdentifier != getpid() }
            if let existing = others.first(where: { $0.isFinishedLaunching && !$0.isTerminated }) {
                existing.activate(options: [.activateIgnoringOtherApps])
                return
            }
            do { startupWriter = try StateStore().acquireWriter() }
            catch let error as POSIXError where error.code == .EWOULDBLOCK || error.code == .EAGAIN {
                others.first?.activate(options: [.activateIgnoringOtherApps])
                return
            } catch {
                // Let the window display migration or storage errors and keep the gate closed.
            }
            MoriApp.main()
        }
    }
}

struct MoriApp: App {
    @NSApplicationDelegateAdaptor(MoriAppDelegate.self) private var appDelegate
    @StateObject private var model = MoriModel(writer: MoriEntry.startupWriter)
    @AppStorage(MoriStatusBarDisplayMode.storageKey)
    private var statusBarDisplayModeRaw = MoriStatusBarDisplayMode.compact.rawValue

    private var statusBarDisplayMode: MoriStatusBarDisplayMode {
        MoriStatusBarDisplayMode(rawValue: statusBarDisplayModeRaw) ?? .compact
    }

    var body: some Scene {
        Window("Mori", id: "main") {
            MoriView(model: model)
                .frame(minWidth: 980, minHeight: 720)
                .modifier(MainWindowReopenHandler(delegate: appDelegate, model: model))
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 800)
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button("退出 Mori") { confirmQuit() }.keyboardShortcut("q")
            }
        }
        MenuBarExtra {
            MoriMenuBarPopoverHost(
                model: model,
                delegate: appDelegate,
                onRequestToggleProtection: {
                    DispatchQueue.main.async { confirmToggleProtection() }
                },
                onRequestQuit: {
                    DispatchQueue.main.async { confirmQuit() }
                }
            )
        } label: {
            MoriStatusBarLabel(model: model, displayMode: statusBarDisplayMode)
                .onAppear { appDelegate.bindNoticeFallback(to: model) }
        }
        .menuBarExtraStyle(.window)
    }

    private func confirmToggleProtection() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        if model.state.enabled {
            alert.messageText = "暂停保护？"
            alert.informativeText = "暂停后仅监测网络，出现异常不再自动停止 Claude。已有锁定仍会保留。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "暂停保护")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            model.pauseProtection()
        } else {
            alert.messageText = "启用保护？"
            alert.informativeText = "阻断项异常时，Mori 会停止 Claude 并锁定。网络超时不会关闭已运行的窗口。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "启用保护")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            model.enableProtection()
        }
    }

    static func quitAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "退出 Mori？"
        alert.informativeText = "退出后将停止监控与保护，已打开的 Claude 不受影响。已有锁定下次打开仍需手动解锁。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "退出")
        return alert
    }

    private func confirmQuit() {
        if model.state.enabled {
            NSApplication.shared.activate(ignoringOtherApps: true)
            let alert = Self.quitAlert()
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        model.cancelAudit()
        model.pauseProtection()
        NSApplication.shared.terminate(nil)
    }
}

private struct MoriMenuBarPopoverHost: View {
    @ObservedObject var model: MoriModel
    let delegate: MoriAppDelegate
    @Environment(\.openWindow) private var openWindow
    let onRequestToggleProtection: () -> Void
    let onRequestQuit: () -> Void

    var body: some View {
        MoriMenuBarPopoverView(
            model: model,
            onOpenOverview: {
                model.navigateToOverview()
                openWindow(id: "main")
                NSApplication.shared.activate(ignoringOtherApps: true)
            },
            onOpenGate: { checkID in
                model.navigateToGate(checkID: checkID)
                openWindow(id: "main")
                NSApplication.shared.activate(ignoringOtherApps: true)
            },
            onRequestToggleProtection: onRequestToggleProtection,
            onRequestQuit: onRequestQuit
        )
        .onAppear {
            delegate.bindNoticeFallback(to: model)
            delegate.isMenuBarPopoverVisible = true
        }
        .onDisappear {
            delegate.isMenuBarPopoverVisible = false
        }
    }
}
