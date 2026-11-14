import Foundation
import GuardianCore

/// Read-only diagnostics; deliberately independent from GuardianModel protection state.
@MainActor
final class NoLockModel: ObservableObject {
    @Published private(set) var report: NoLockReport?
    @Published private(set) var checking = false
    @Published private(set) var stage = "应用启动时自动检测一次，也可手动重新检测。"
    @Published private(set) var stale = false
    @Published private(set) var failure: String?

    private var task: Task<Void, Never>?
    private var generation = 0
    private var didStartAutomatically = false
    private var observedTransport: NetworkTransport?
    private var hasObservedTransport = false
    private var guardianIP: String?

    func startAutomatically() {
        guard !didStartAutomatically else { return }
        didStartAutomatically = true
        guard report == nil, !checking else { return }
        start()
    }

    func start() {
        cancel()
        let current = generation
        checking = true
        stale = report != nil
        failure = nil
        stage = "正在读取 NoLock 配置、网卡 DNS 和实际连接状态…"
        task = Task { [weak self] in
            guard let self else { return }
            let before = await Task.detached { LocalInspector.inspectConnection() }.value
            guard self.generation == current, !Task.isCancelled else { return }
            self.observedTransport = before.transport
            self.hasObservedTransport = true
            let report = await NoLockInspector.inspect()
            let after = await Task.detached { LocalInspector.inspectConnection() }.value
            guard self.generation == current, !Task.isCancelled else { return }
            self.checking = false
            self.report = report
            self.stale = before.transport != after.transport
            self.observedTransport = after.transport
            if self.stale {
                self.failure = "检测期间网络路径发生变化，请重新检测。"
                self.stage = "本次结果已失效"
            } else {
                self.stage = "检测完成；结果仅反映本次检查时的状态。"
            }
        }
    }

    func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        if checking { stage = "检测已取消" }
        checking = false
    }

    func transportChanged(_ transport: NetworkTransport?) {
        guard hasObservedTransport, observedTransport != transport else { return }
        observedTransport = transport
        invalidate("网络路径已变化，请重新检测。")
    }

    func guardianIPChanged(_ ip: String?) {
        let previous = guardianIP
        guardianIP = ip
        guard let previous, previous != ip else { return }
        invalidate("出口 IP 已变化，请重新检测。")
    }

    private func invalidate(_ reason: String) {
        guard report != nil || checking else { return }
        cancel()
        stale = true
        failure = reason
    }
}
