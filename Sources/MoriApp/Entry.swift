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
    @StateObject private var coffee = CoffeeModel()
    @StateObject private var vpn = VPNPageModel()

    var body: some Scene {
        Window("Mori", id: "main") {
            MoriView(model: model, coffee: coffee, vpn: vpn)
                .frame(minWidth: 980, minHeight: 720)
                .modifier(MainWindowReopenHandler(delegate: appDelegate))
                .task { coffee.startAutomatically() }
        }
        .defaultSize(width: 1080, height: 800)
        .commands {
            CommandGroup(replacing: .appTermination) {
                Button("退出 Mori") { confirmQuit() }.keyboardShortcut("q")
            }
        }
        MenuBarExtra(model.statusTitle, systemImage: model.state.lockedReason != nil ? "exclamationmark.triangle.fill" : "lock.fill") {
            MenuContents(model: model)
            Divider()
            Button("退出并停止保护") { confirmQuit() }
        }
    }

    private func confirmQuit() {
        if model.state.enabled {
            let alert = NSAlert()
            alert.messageText = "退出后将停止持续监控和急停保护"
            alert.informativeText = "当前 Claude 可以继续运行。异常锁定会保存，下次打开后仍需要手动恢复。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "退出并停止保护")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        model.pauseProtection()
        coffee.cancel()
        vpn.cancel()
        NSApplication.shared.terminate(nil)
    }
}

struct MenuContents: View {
    @ObservedObject var model: MoriModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text(model.statusTitle)
        Text(model.statusDetail)
        Divider()
        Text("网络：\(model.networkStatus.summary)")
        Text("进程：\(model.processStatus.summary)")
        Divider()
        Button("打开控制面板") {
            openWindow(id: "main")
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
        Button("检查并解除锁定") { model.recover() }
            .disabled(model.state.lockedReason == nil || !model.state.enabled)
    }
}
