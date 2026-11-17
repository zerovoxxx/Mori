import SwiftUI
import MoriCore

extension NoLockLevel {
    var color: Color {
        switch self {
        case .pass: return .green
        case .failure: return .red
        case .warning: return .orange
        case .unknown: return .secondary
        case .info: return .blue
        }
    }

    var label: String {
        switch self {
        case .pass: return "通过"
        case .failure: return "异常"
        case .warning: return "提醒"
        case .unknown: return "未确认"
        case .info: return "说明"
        }
    }

    var icon: String {
        switch self {
        case .pass: return "checkmark.circle.fill"
        case .failure: return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.circle"
        case .info: return "info.circle.fill"
        }
    }
}

struct VPNPageHeading: View {
    @ObservedObject var model: VPNPageModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("VPN检测").font(.system(size: 26, weight: .semibold))
            Text(model.subtitle).foregroundStyle(.secondary).font(.system(size: 13))
        }
    }
}
struct VPNPageActions: View {
    @ObservedObject var model: VPNPageModel
    var body: some View {
        if model.checking {
            Button("取消本次检测") { model.cancelInspection() }
        }
        Button { model.start() } label: {
            Label(model.report == nil ? "开始检测" : "重新检测", systemImage: "arrow.clockwise")
        }.disabled(model.checking)
    }
}

/// Single VPN shell; subpages have independent content and no background lifecycle.
struct VPNPageView: View {
    @ObservedObject var model: VPNPageModel
    var body: some View {
        VPNPageContent(model: model)
            .background(VPNPageVisibility(registered: model.registerVisibilityOwner,
                                          changed: model.windowVisibilityChanged).frame(width: 0, height: 0))
    }
}
struct VPNPageContent: View {
    @ObservedObject var model: VPNPageModel
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VPNPageCard(title: model.client.map { $0.name + " 只读诊断" } ?? "代理客户端只读诊断", icon: "network") {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.title).font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(model.stale ? Color.secondary : (model.report?.overallLevel.color ?? .secondary))
                        Text("System proxy 和 TUN 必须同时开启。")
                            .font(.system(size: 13, weight: .medium))
                        Text("只读检查，不启停客户端，不修改代理、TUN、DNS 或路由，也不参与启动门禁与自动急停。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.checking { ProgressView().controlSize(.small) }
                }
                Text(model.stage).font(.caption).foregroundStyle(.secondary)
                if let report = model.report, report.client != nil, !model.stale {
                    HStack(spacing: 16) {
                        Text("运行与链路")
                        ForEach([NoLockLevel.pass, .failure, .warning, .unknown], id: \.rawValue) { level in
                            Label("\(level.label) \(report.liveCounts[level, default: 0])", systemImage: level.icon)
                                .foregroundStyle(level.color)
                        }
                    }.font(.caption)
                    Text("最近采集 \(report.checkedAt.formatted(date: .numeric, time: .standard))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let failure = model.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                }
            }
            if let report = model.report, !model.stale {
                switch report.client {
                case .noLock: NoLockView(report: report)
                case .akClash: AKClashView(report: report)
                default: VPNPagePublicState(report: report)
                }
            } else {
                VPNPageCard(title: "正在重新识别代理客户端", icon: "arrow.triangle.2.circlepath") {
                    Text("旧报告与通过计数已失效；确认稳定的核心、7892 监听者与接管路径后自动检测。")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct VPNPagePublicState: View {
    let report: VPNPageReport
    var body: some View {
        VPNPageCard(title: report.summary, icon: "info.circle") {
            if report.state == .conflict {
                if report.bothClientsRunning {
                    Text("请从客户端菜单完全退出其中一个，保留一个代理客户端运行。")
                } else {
                    Text("请完全退出多余核心实例或占用 7892 的程序，保留一个代理客户端运行。")
                }
                Text("关闭窗口不等于完全退出。冲突期间不发送外网请求；退出一个后会自动重新识别并检测。")
            } else if report.state == .inactive {
                Text("可手动启动 NoLock 或 AKClash；页面将自动识别。安装包、配置、marker、lock 或 socket 不证明正在运行。")
            } else if report.state == .starting {
                Text("已观察到客户端 GUI，等待已核验的核心就绪；不由 GUI 或安装包判定通过。")
            } else if report.state == .residue {
                Text("本机 HTTPS 代理仍指向固定 7892，但 TCP 拒绝连接。请在客户端中自行核对，Mori 不自动清理。")
            } else {
                Text("进程、监听者或实际接管证据不足。不会按端口猜客户端，仍继续本地观察。")
            }
        }.font(.system(size: 13))
        VPNPageResults(title: "客户端身份与实际接管", checks: report.liveChecks)
        VPNPageResults(title: "ChatGPT 本次请求", checks: report.networkChecks)
        VPNPageScope()
    }
}

struct VPNPageScope: View {
    var body: some View {
        VPNPageCard(title: "检查范围与限制", icon: "info.circle") {
            Text("成功仅证明 Mori 本次经已确认路径访问 ChatGPT，不代表 Safari、Claude 或所有应用，也不证明实际 DNS/DoH。只检查固定 7892，不扫描自定义端口，不访问控制器或私有 IPC。")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

struct VPNPageCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold))
            content().fixedSize(horizontal: false, vertical: true)
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }
}
struct VPNPageResults: View {
    let title: String
    let checks: [NoLockCheck]
    var body: some View {
        VPNPageCard(title: title, icon: "checklist") { VPNPageRows(checks: checks) }
    }
}
struct VPNPageRows: View {
    let checks: [NoLockCheck]
    var body: some View {
        ForEach(Array(checks.enumerated()), id: \.element.id) { index, check in
            if index > 0 { Divider() }
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: check.level.icon).foregroundStyle(check.level.color)
                    .font(.system(size: 15)).frame(width: 20).padding(.top, 1)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(check.title).font(.system(size: 13, weight: .semibold))
                        Spacer(minLength: 8)
                        Text(check.level.label).font(.system(size: 11, weight: .medium)).foregroundStyle(check.level.color)
                    }
                    Text(check.summary).font(.system(size: 13)).foregroundStyle(check.level.color)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if !check.detail.isEmpty {
                        Text(check.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }.accessibilityElement(children: .combine)
        }
    }
}

/// SwiftUI onDisappear alone does not fire when a retained macOS window is ordered out.
/// This observer belongs only to this page and its own window; it never changes navigation.
struct VPNPageVisibility: NSViewRepresentable {
    var registered: (UUID) -> Void
    var changed: (UUID, Bool) -> Void
    func makeNSView(context: Context) -> Observer {
        let view = Observer()
        view.registered = registered
        view.changed = changed
        return view
    }
    func updateNSView(_ view: Observer, context: Context) {
        view.registered = registered; view.changed = changed
    }
    static func dismantleNSView(_ view: Observer, coordinator: ()) { view.stop() }

    final class Observer: NSView {
        private let owner = UUID()
        var registered: ((UUID) -> Void)?
        var changed: ((UUID, Bool) -> Void)?
        private var tokens: [NSObjectProtocol] = []
        private var closing = false
        private var pendingVisibility: DispatchWorkItem?
        private var lastVisibility: Bool?
        private var visibilityObservation: NSKeyValueObservation?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            closing = false
            guard let window else { return }
            registered?(owner)
            visibilityObservation = window.observe(\.isVisible, options: [.new]) { [weak self] window, _ in
                MainActor.assumeIsolated {
                    if window.isVisible { self?.closing = false }
                    self?.updateVisibility()
                }
            }
            let names: [Notification.Name] = [NSWindow.didChangeOcclusionStateNotification,
                NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                NSWindow.willCloseNotification]
            tokens = names.map { name in
                NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if note.name == NSWindow.willCloseNotification { self.closing = true }
                        else if self.window?.occlusionState.contains(.visible) == true { self.closing = false }
                        self.updateVisibility()
                    }
                }
            }
            updateVisibility()
        }
        private func updateVisibility() {
            deliver(window.map { !closing && $0.isVisible && !$0.isMiniaturized } ?? false)
        }
        func stop() {
            visibilityObservation = nil
            tokens.forEach(NotificationCenter.default.removeObserver)
            tokens.removeAll()
            deliver(false)
        }
        private func deliver(_ visible: Bool) {
            // Preserve a physical hidden→visible edge even if its queued false is coalesced.
            if visible, lastVisibility != true { registered?(owner) }
            lastVisibility = visible
            // AppKit can call this inside a SwiftUI update. Coalesce on the next main turn.
            // Capture the callback, not self: final detach must still deliver false after release.
            pendingVisibility?.cancel()
            let callback = changed
            let identifier = owner
            let work = DispatchWorkItem { callback?(identifier, visible) }
            pendingVisibility = work
            DispatchQueue.main.async(execute: work)
        }
        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
    }
}
