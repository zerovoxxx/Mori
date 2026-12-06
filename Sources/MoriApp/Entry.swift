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
        if model.state.enabled {
            guard MoriDialogPanelPresenter.runModal(content: .pauseProtection(), hideIP: model.hideIP) == .primary else { return }
            model.pauseProtection()
        } else {
            guard MoriDialogPanelPresenter.runModal(content: .enableProtection(), hideIP: model.hideIP) == .primary else { return }
            model.enableProtection()
        }
    }

    static func quitDialogContent() -> MoriDialogContent {
        .quitApplication()
    }

    private func confirmQuit() {
        if model.state.enabled {
            guard MoriDialogPanelPresenter.runModal(content: Self.quitDialogContent(), hideIP: model.hideIP) == .primary else { return }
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
            syncHostWindowHeight: true,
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
