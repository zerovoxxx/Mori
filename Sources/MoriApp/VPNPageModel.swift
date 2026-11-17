import Foundation
import MoriCore

/// One in-flight local collection shared by the observer and full inspection.
/// Cancellation propagates to bounded commands; a late collector cannot create an overlap.
@MainActor
private final class VPNPageSampler {
    private let operation: () async -> VPNPageSample
    private let settingsOperation: () async -> VPNPageSavedSettings
    private var collectingSettings: (UUID, Task<VPNPageSavedSettings, Never>)?
    private var running: (UUID, Task<VPNPageSample, Never>)?
    init(_ operation: @escaping () async -> VPNPageSample, settings: @escaping () async -> VPNPageSavedSettings) {
        self.operation = operation; self.settingsOperation = settings
    }
    deinit { running?.1.cancel(); collectingSettings?.1.cancel() }
    func sample() async -> VPNPageSample {
        guard !Task.isCancelled else { return .unconfirmed }
        while let settings = collectingSettings {
            _ = await settings.1.value
            if collectingSettings?.0 == settings.0 { collectingSettings = nil }
            guard !Task.isCancelled else { return .unconfirmed }
        }
        let work: (UUID, Task<VPNPageSample, Never>)
        if let running { work = running }
        else {
            work = (UUID(), Task { [operation] in
                guard !Task.isCancelled else { return .unconfirmed }
                return await operation()
            })
            running = work
        }
        let result = await withTaskCancellationHandler(operation: { await work.1.value }, onCancel: { work.1.cancel() })
        if running?.0 == work.0 { running = nil }
        return result
    }
    func settings() async -> VPNPageSavedSettings {
        guard !Task.isCancelled else { return .unavailable }
        while let sample = running {
            _ = await sample.1.value
            if running?.0 == sample.0 { running = nil }
            guard !Task.isCancelled else { return .unavailable }
        }
        let work: (UUID, Task<VPNPageSavedSettings, Never>)
        if let collectingSettings { work = collectingSettings }
        else {
            work = (UUID(), Task { [settingsOperation] in
                guard !Task.isCancelled else { return .unavailable }
                return await settingsOperation()
            })
            collectingSettings = work
        }
        let result = await withTaskCancellationHandler(operation: { await work.1.value }, onCancel: { work.1.cancel() })
        if collectingSettings?.0 == work.0 { collectingSettings = nil }
        return result
    }

}

/// Sole VPN page lifecycle. No protection state, client management or persistent data.
@MainActor
final class VPNPageModel: ObservableObject {
    typealias Inspection = (VPNPageSample, @escaping () async -> VPNPageSample, @escaping () async -> VPNPageSavedSettings) async -> VPNPageReport
    @Published private(set) var report: VPNPageReport?
    @Published private(set) var checking = false
    @Published private(set) var stage = "页面显示时自动识别客户端。"
    @Published private(set) var stale = false
    @Published private(set) var failure: String?

    private enum AttemptOutcome {
        case completed, cancelled, invalidated
        var stage: String {
            switch self {
            case .completed: return "检测完成；结果仅反映本次检查时的状态。"
            case .cancelled: return "本次检测已取消；相同版本不会自动重试，仍继续本地观察。"
            case .invalidated: return "本次结果已失效；可手动重新检测，仍继续本地观察。"
            }
        }
    }
    private var attemptOutcome: AttemptOutcome?
    private var stopped = false
    private let sampler: VPNPageSampler
    private let inspection: Inspection
    private let pause: () async throws -> Void
    private var task: Task<Void, Never>?
    private var reviewTask: Task<Void, Never>?
    private var generation = 0
    private var reviewGeneration = 0
    private var visible = false
    private var visibilityOwner: UUID?
    private var visibilityNeedsReview = false
    private var currentRevision: VPNPageRevision?
    private var confirmedRevision: VPNPageRevision?
    private var attemptedRevision: VPNPageRevision?
    private var cachedReport: VPNPageReport?
    private var lastSample: VPNPageSample?
    private var observedTransport: NetworkTransport?
    private var hasObservedTransport = false
    private var observedIP: String?

    init(sample: @escaping () async -> VPNPageSample = { await VPNPageInspector.sample() },
         settings: @escaping () async -> VPNPageSavedSettings = { await VPNPageInspector.savedSettings() },
         inspection: @escaping Inspection = { initial, sample, settings in
             await VPNPageInspector.inspect(initial: initial, sample: sample, settings: settings)
         }, pause: @escaping () async throws -> Void = { try await Task.sleep(nanoseconds: 5_000_000_000) }) {
        sampler = VPNPageSampler(sample, settings: settings)
        self.inspection = inspection
        self.pause = pause
    }
    deinit { task?.cancel(); reviewTask?.cancel() }

    var client: VPNPageClient? { stale ? nil : report?.client }
    var subtitle: String {
        switch client {
        case .noLock: return "检查 NoLock 的代理、TUN 与 DNS，保持网络配置不变。"
        case .akClash: return "检查 AKClash 的运行状态、系统接管与连通性。"
        default: return "自动识别 NoLock 或 AKClash，只读检查运行状态与实际接管。"
        }
    }
    var title: String {
        if stale { return "正在重新识别代理客户端" }
        if checking { return "正在检测 \(client?.name ?? "代理客户端") 状态…" }
        return report?.summary ?? "等待识别代理客户端"
    }
    // Entry may schedule this while hidden; only actual page visibility starts work.
    func startAutomatically() { if visible { startReview() } }

    /// Registration never publishes during a Representable update. Only the latest mounted
    /// observer may deliver visibility, so a detached instance cannot hide its replacement.
    func registerVisibilityOwner(_ owner: UUID) {
        visibilityOwner = owner
        visibilityNeedsReview = true
    }
    func windowVisibilityChanged(_ owner: UUID, _ value: Bool) {
        guard visibilityOwner == owner else { return }
        if value, visibilityNeedsReview {
            visibilityNeedsReview = false
            if visible { setVisible(false) }
        }
        setVisible(value)
    }
    func setVisible(_ value: Bool) {
        guard (!stopped || !value), visible != value else { return }
        visible = value
        if value { startReview() }
        else {
            stopReview()
            if checking { attemptedRevision = nil; attemptOutcome = nil }
            stopInspection()
            currentRevision = nil; confirmedRevision = nil
            report = nil; stale = true
            stage = "页面已隐藏；再次显示时先复核本地状态。"
        }
    }
    /// Manual recheck explicitly allows another inspection of the same stable version.
    func start() {
        guard visible else { return }
        stopInspection(); stopReview()
        attemptedRevision = nil; attemptOutcome = nil; cachedReport = nil
        currentRevision = nil; confirmedRevision = nil
        report = nil; stale = true; failure = nil
        startReview()
    }
    /// Page button: stop this inspection, but continue local discovery.
    func cancelInspection() {
        attemptedRevision = confirmedRevision ?? currentRevision
        stopInspection()
        cachedReport = nil
        report = lastSample.map(VPNPageInspector.localReport)
        stale = false; failure = nil
        attemptOutcome = .cancelled
        stage = AttemptOutcome.cancelled.stage
    }
    /// App shutdown: stop both the observer and the full task.
    func cancel() {
        stopped = true
        setVisible(false)
        stopReview(); stopInspection()
        stage = "检测已停止"
    }
    private func stopInspection() {
        generation += 1
        task?.cancel(); task = nil; checking = false
    }
    private func stopReview() {
        reviewGeneration += 1
        reviewTask?.cancel(); reviewTask = nil
    }
    private func startReview() {
        guard visible, reviewTask == nil else { return }
        let current = reviewGeneration
        reviewTask = Task { [weak self, sampler, pause] in
            while !Task.isCancelled {
                let next = await sampler.sample()
                guard !Task.isCancelled, self?.visible == true, self?.reviewGeneration == current else { return }
                // A new candidate gets a separate immediate local confirmation, not a five-second UI delay.
                if self?.observe(next) == true {
                    let confirmation = await sampler.sample()
                    guard !Task.isCancelled, self?.visible == true, self?.reviewGeneration == current else { return }
                    _ = self?.observe(confirmation)
                }
                do { try await pause() } catch { return }
            }
        }
    }
    /// Returns true only when an independent confirmation of a new active candidate is needed.
    private func observe(_ sample: VPNPageSample) -> Bool {
        let next = VPNPageInspector.localReport(sample)
        lastSample = sample
        if currentRevision != sample.revision {
            stopInspection()
            currentRevision = sample.revision; confirmedRevision = nil
            report = nil; stale = true; failure = nil
            stage = "正在重新识别代理客户端；旧结果已失效。"
            if next.client == nil {
                report = next; stale = false
                stage = "仅本地观察；确认一个客户端核心后自动检测。"
                // A conflict is a new ownership epoch, even if the previous core later remains.
                if next.state == .conflict { attemptedRevision = nil; attemptOutcome = nil; cachedReport = nil }
                return false
            }
            return true
        }
        guard next.client != nil else {
            report = next; stale = false
            return false
        }
        confirmedRevision = sample.revision
        if report == nil {
            report = cachedReport?.revision == sample.revision ? cachedReport : next
            stale = false
        }
        if !checking {
            if attemptedRevision != sample.revision { begin(sample) }
            else { stage = (attemptOutcome ?? .invalidated).stage }
        }
        return false
    }
    private func begin(_ sample: VPNPageSample) {
        stopInspection()
        let current = generation
        let revision = sample.revision
        attemptedRevision = revision
        attemptOutcome = nil
        checking = true; stale = false; failure = nil
        report = VPNPageInspector.localReport(sample)
        stage = sample.revision == confirmedRevision && report?.client == .noLock
            ? "正在核对 NoLock 保存设置与实际接管…" : "正在核对 AKClash 实际接管与本次请求…"
        task = Task { [weak self, inspection, sampler] in
            let result = await inspection(sample, { await sampler.sample() }, { await sampler.settings() })
            guard !Task.isCancelled, let self, self.visible, self.generation == current,
                  self.currentRevision == revision, self.confirmedRevision == revision else { return }
            self.task = nil; self.checking = false
            if result.state == .stale || result.revision != revision {
                self.attemptOutcome = .invalidated
                self.report = nil; self.stale = true; self.cachedReport = nil
                self.currentRevision = nil; self.confirmedRevision = nil
                self.stage = "正在重新识别代理客户端；本次结果已失效。"
            } else {
                self.report = result; self.cachedReport = result; self.stale = false
                self.attemptOutcome = .completed
                self.stage = AttemptOutcome.completed.stage
            }
        }
    }
    func transportChanged(_ transport: NetworkTransport?) {
        let previous = observedTransport
        observedTransport = transport
        defer { hasObservedTransport = true }
        guard hasObservedTransport, previous != transport else { return }
        invalidate("网络路径已变化，正在复核本地状态。")
    }
    func observedIPChanged(_ ip: String?) {
        let previous = observedIP
        observedIP = ip
        guard let previous, previous != ip else { return }
        invalidate("出口 IP 已变化，正在复核本地状态。")
    }
    private func invalidate(_ reason: String) {
        guard visible else { return }
        stopInspection()
        attemptOutcome = .invalidated
        cachedReport = nil; report = nil; stale = true
        currentRevision = nil; confirmedRevision = nil
        failure = reason
    }
}
