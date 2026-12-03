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
            alert.informativeText = "暂停后不再执行急停，现有 Claude 会继续运行。已有锁定不会被清除。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "暂停保护")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            model.pauseProtection()
        } else {
            alert.messageText = "启用保护与自动急停？"
            alert.informativeText = "确认异常后会终止当前用户选中的 Claude 进程，包括从其他入口启动的进程。正在生成的回答或执行中的任务可能中断。网络超时只告警。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "启用保护")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            model.enableProtection()
        }
    }

    private func confirmQuit() {
        if model.state.enabled {
            NSApplication.shared.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "退出后将停止持续监控和急停保护"
            alert.informativeText = "当前 Claude 可以继续运行。异常锁定会保存，下次打开后仍需要手动恢复。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "退出并停止保护")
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
