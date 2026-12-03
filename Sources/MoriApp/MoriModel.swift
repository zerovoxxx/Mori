import AppKit
import Foundation
import MoriCore

enum MoriPage: String, CaseIterable, Sendable {
    case overview
    case environmentGate
    case settings
    case tests
    case activity

    var title: String {
        switch self {
        case .overview: return "保护概览"
        case .environmentGate: return "环境门禁检测"
        case .settings: return "出口与规则"
        case .tests: return "保护测试"
        case .activity: return "事件记录"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .environmentGate: return "checkmark.shield"
        case .settings: return "slider.horizontal.3"
        case .tests: return "testtube.2"
        case .activity: return "clock"
        }
    }

    var subtitle: String {
        switch self {
        case .overview: return "统一启动门禁与持续守卫状态。"
        case .environmentGate: return "6 大域 22 项统一检测与多网卡 DNS 审计。"
        case .settings: return "目标地区、10 国受限防护与 IP 信誉源配置。"
        case .tests: return "隔离演练 L1/L2 边界，或验证真实急停。"
        case .activity: return "门禁判定、策略变更与急停恢复流水。"
        }
    }
}

enum MoriStatusBarDisplayMode: String, CaseIterable, Sendable, Equatable {
    case compact
    case withStatusText

    static let storageKey = "mori.ui.statusBarDisplayMode"
}

enum MoriStatusBarPosture: Equatable, Sendable {
    case protected
    case warning(Int)
    case l2Blocked
    case l1Locked
    case observing
}

enum MoriEventCategory: String, Codable, CaseIterable, Sendable {
    case audit
    case gate
    case policy
    case process

    var label: String {
        switch self {
        case .audit: return "门禁审计"
        case .gate: return "启动许可"
        case .policy: return "策略配置"
        case .process: return "进程监测"
        }
    }
}

enum MoriEventLevel: String, Codable, CaseIterable, Sendable {
    case pass
    case info
    case warn
    case fail
}

struct MoriEvent: Identifiable, Codable, Sendable, Equatable {
    var id = UUID()
    var time = Date()
    var text: String
    var category: MoriEventCategory = .audit
    var level: MoriEventLevel = .info

    init(id: UUID = UUID(), time: Date = Date(), text: String,
         category: MoriEventCategory = .audit, level: MoriEventLevel = .info) {
        self.id = id
        self.time = time
        self.text = text
        self.category = category
        self.level = level
    }

    private enum CodingKeys: String, CodingKey {
        case id, time, text, category, level
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        time = try container.decode(Date.self, forKey: .time)
        text = try container.decode(String.self, forKey: .text)
        category = try container.decodeIfPresent(MoriEventCategory.self, forKey: .category) ?? .audit
        level = try container.decodeIfPresent(MoriEventLevel.self, forKey: .level) ?? .info
    }
}

private final class EventJournal: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "mori.events", qos: .utility)
    private var latest: [MoriEvent]?
    private var writing = false
    func finish() { queue.sync {} }

    func submit(_ events: [MoriEvent], writer: StateWriter) {
        let start = lock.withLock {
            latest = events
            if writing { return false }
            writing = true
            return true
        }
        guard start else { return }
        queue.async {
            defer { withExtendedLifetime(writer) {} }
            let url = writer.directory.appendingPathComponent("events.json")
            while let batch = self.take() {
                if let data = try? JSONEncoder().encode(batch) { try? PrivateFile.write(data, to: url) }
            }
        }
    }

    private func take() -> [MoriEvent]? {
        lock.withLock {
            defer { latest = nil }
            if latest == nil { writing = false }
            return latest
        }
    }
}

struct ProtectionProbes {
    var connection: () async -> NetworkInspection = {
        await LocalInspector.currentConnection()
    }
    var processes: (MoriSettings, [Int32: UInt64]) async -> (ClaudeInstallations, ProcessInspection, LaunchTarget?) = { settings, known in
        await Task.detached {
            let installations = InstallationDiscovery.discover(settings: settings)
            let processes = ProcessInspector.inspect(settings: settings, installations: installations, associated: known)
            return (installations, processes, LaunchTarget.select(installations))
        }.value
    }
    var exit: (NetworkTransport) async -> ExitHealth = { await ExitInspector.inspect(transport: $0) }
    var stop: ([ProcessIdentity], StopAuthorization) async -> StopReport = { await ProcessStopper.stop($0, authorization: $1) }
    var auditProbes: GateAuditRunner.Probes? = nil
}

@MainActor
final class MoriModel: ObservableObject {
    @Published private(set) var state = ProtectionState()
    @Published private(set) var local: LocalHealth = .unknown("正在读取系统代理与路由状态…")
    @Published private(set) var processHealth: ProcessHealth = .unknown("正在读取受保护进程…")
    @Published private(set) var transport: NetworkTransport?
    @Published private(set) var desktopAvailable: Bool?
    @Published private(set) var cliAvailable: Bool?
    @Published private(set) var exit: ExitHealth = .unknown("正在检测出口…")
    @Published var events: [MoriEvent] = []
    @Published var notice = ""
    @Published private(set) var checking = false
    @Published private(set) var stopping = false
    @Published private(set) var savingError: String?
    @Published var simulationOutput: [String] = []

    // Unified 22-item gate audit state (absorbed from legacy diagnostic models)
    @Published private(set) var auditReport: AuditReport
    @Published private(set) var auditRunning = false
    @Published private(set) var validating = false
    @Published private(set) var auditStage = "冷启动将自动完成本机零耗时项与基础出口检查，进入本页或启动时运行完整 22 项探测。"
    @Published private(set) var auditStale = false
    @Published private(set) var exitHistory: [ExitHistoryEntry] = []
    @Published private(set) var exitHistoryError: String?
    @Published var hideIP = false

    // Cross-window navigation route contract (shared with main window & MenuBarExtra)
    @Published var activePage: MoriPage = .overview
    @Published var focusedCheckID: CheckID?
    @Published private(set) var focusRequestToken = 0

    private let store: StateStore
    private let secretStore: AuditSecretStore
    private let historyStore: ExitHistoryStore
    private let browserProbe = BrowserRenderProbe()
    private let auditRunner: GateAuditRunner
    private var writer: StateWriter?
    private var gate: SessionGate?
    private let journal = EventJournal()
    private let disk = DispatchQueue(label: "mori.state")
    private var pendingSave: Sample?
    private var saveSequence = 0
    private var needsRepair = false
    private var canWriteEvents = true
    private var historyNeedsRepair = false
    private let probes: ProtectionProbes
    private let clock = ContinuousClock()
    private typealias Instant = ContinuousClock.Instant
    private var localChecked: Instant?
    private var processChecked: Instant?
    private var exitChecked: Instant?
    private var nextExit: Instant?
    private var revision = 0
    private var pathRevision = 0
    private var auditRevision = 0
    private var auditGeneration = 0
    private var processGeneration = 0
    private var recovering = false
    private var hasTriggeredFullAudit = false
    private var localTask: Task<Void, Never>?
    private var networkTask: Task<Void, Never>?
    private var processLoop: Task<Void, Never>?
    private var auditTask: Task<Void, Never>?
    private var lastAuditSnapshot = AuditObservationSnapshot()

    /// Waiters have a deadline even if a mounted installation volume stops responding.
    /// The outstanding worker remains the sole sampler until it returns.
    @MainActor private final class Sample {
        let start: Instant
        private var result: Bool?
        private var waiting: [CheckedContinuation<Bool, Never>] = []

        init(start: Instant, limit: Duration, operation: @escaping @MainActor () async -> Bool) {
            self.start = start
            let deadline = Task {
                do { try await Task.sleep(until: start.advanced(by: limit), clock: .continuous) }
                catch { return }
                finish(false)
            }
            Task {
                let value = await operation()
                deadline.cancel()
                finish(value)
            }
        }

        func value() async -> Bool {
            if let result { return result }
            return await withCheckedContinuation { waiting.append($0) }
        }

        private func finish(_ value: Bool) {
            guard result == nil else { return }
            result = value
            let observers = waiting
            waiting.removeAll()
            for observer in observers { observer.resume(returning: value) }
        }
    }

    private var localWork: Sample?
    private var processWork: Sample?
    private var exitWork: Sample?
    private var cachedTargets: [ProcessIdentity] = []
    private var associated: [Int32: UInt64] = [:]
    private var stopAuthorization = StopAuthorization()
    private var stopID = 0
    private var desktop: URL?
    private var cli: LaunchTarget?
    private var latestInstallations: ClaudeInstallations?
    private var launcher: URL?
    private var wakeObserver: NSObjectProtocol?
    private var wakeNotificationCenter: NotificationCenter?
    private var lastConfirmedTransport: NetworkTransport?

    init(store: StateStore = StateStore(), startMonitoring: Bool = true,
         notificationCenter: NotificationCenter? = nil, writer initialWriter: StateWriter? = nil,
         probes: ProtectionProbes = ProtectionProbes()) {
        self.store = store
        self.probes = probes
        let resolvedDir = store.directory
        self.secretStore = AuditSecretStore(directory: resolvedDir)
        self.historyStore = ExitHistoryStore(directory: resolvedDir)
        let localBrowserProbe = self.browserProbe
        let resolvedAuditProbes = probes.auditProbes ?? GateAuditRunner.Probes.live(secretDirectory: resolvedDir) { [weak localBrowserProbe] in
            guard let localBrowserProbe else { return .failure("浏览器探测实例已释放") }
            return await localBrowserProbe.inspect()
        }
        self.auditRunner = GateAuditRunner(probes: resolvedAuditProbes)
        self.auditReport = AuditEvaluator.evaluate(settings: ProtectionState().settings, snapshot: AuditObservationSnapshot())

        do {
            writer = try initialWriter ?? store.acquireWriter()
            state = try store.load()
            state.enabled = false
            state.heartbeat = .distantPast
            try writer?.save(state)
        } catch {
            needsRepair = true
            state.lockedReason = writer == nil ? "无法取得保护状态写入权，请使用主实例。" : "原有设置需要修复，请重新保存设置后检查并解锁。"
            savingError = error.localizedDescription
        }

        let loadedHistory = historyStore.load()
        exitHistory = loadedHistory.entries
        exitHistoryError = loadedHistory.error
        historyNeedsRepair = loadedHistory.error != nil

        let log = store.directory.appendingPathComponent("events.json")
        do {
            events = try PrivateFile.readList(log, byteLimit: 512 * 1024, countLimit: 200) { event in
                event.text.utf8.count <= 4096
            }
        } catch let error as POSIXError where error.code == .ENOENT {
            events = []
        } catch {
            canWriteEvents = false
            notice = "事件文件无法读取，原件已保留。本次事件将在窗口中显示。"
        }

        self.auditReport = AuditEvaluator.evaluate(settings: state.settings, snapshot: makeAuditBaseSnapshot())

        guard let writer else { return }
        record("应用已打开。监控处于观察模式，启用保护后才会执行急停。", category: .policy, level: .info)
        guard startMonitoring else { return }
        do {
            gate = try SessionGate(store: store, writer: writer, confirm: { [weak self] permit, pid in
                self?.confirmCLI(permit, pid: pid) == true
            }) { [weak self] pid in
                await self?.authorizeCLI(pid: pid)
            }
        } catch {
            notice = "终端门禁不可用：\(error.localizedDescription)"
        }
        localTask = Task { [weak self] in
            while !Task.isCancelled && self != nil {
                await self?.refreshLocal()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
        processLoop = Task { [weak self] in
            while !Task.isCancelled && self != nil {
                _ = await self?.sampleProcesses()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
        networkTask = Task { [weak self] in
            while !Task.isCancelled && self != nil {
                if self?.exitDue == true { await self?.refreshExit() }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        // Cold-start Plan A: run ONLY zero-latency local L2 checks automatically (zero external heavy probes).
        auditTask = Task { [weak self] in
            await self?.runColdStartLocalAudit()
        }
        let notifications = notificationCenter ?? NSWorkspace.shared.notificationCenter
        wakeNotificationCenter = notifications
        wakeObserver = notifications.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.didWake() }
        }
    }

    deinit {
        localTask?.cancel()
        processLoop?.cancel()
        networkTask?.cancel()
        auditTask?.cancel()
        stopAuthorization.cancel()
        if let wakeObserver { wakeNotificationCenter?.removeObserver(wakeObserver) }
        if let launcher { try? FileManager.default.removeItem(at: launcher) }
        // The owner releases its directory only after every queued rename has finished.
        journal.finish()
        disk.sync {}
    }

    private var exitDue: Bool { nextExit.map { clock.now >= $0 } ?? true }

    private func recent(_ time: Instant?, seconds: Int) -> Bool {
        time.map { $0.duration(to: clock.now) < .seconds(seconds) } ?? false
    }

    var currentConfigFingerprint: String {
        configFingerprint(for: state.settings)
    }

    func configFingerprint(for settings: MoriSettings) -> String {
        let digest = secretStore.secretDigest(for: settings.auditPolicy.customReputationURL)
        return settings.configFingerprint(secretDigest: digest)
    }

    var configFingerprintShort: String {
        String(currentConfigFingerprint.prefix(8))
    }

    var configFingerprint12: String {
        String(currentConfigFingerprint.prefix(12))
    }

    func navigateToGate(checkID: CheckID? = nil) {
        activePage = .environmentGate
        focusedCheckID = checkID
        if checkID != nil {
            focusRequestToken &+= 1
        }
    }

    func navigateToOverview() {
        activePage = .overview
    }

    var currentAPIKey: String? {
        secretStore.loadKey(for: state.settings.auditPolicy.customReputationURL)
    }

    func apiKeyLoadResult(for url: String) -> AuditSecretStore.KeyLoadResult {
        secretStore.loadKeyResult(for: url)
    }

    func hasConfiguredAPIKey(for url: String) -> Bool {
        secretStore.hasConfiguredKey(for: url)
    }

    @discardableResult
    func saveCustomAPIKey(_ apiKey: String, for url: String) -> Bool {
        do {
            try secretStore.saveKey(apiKey, for: url)
            invalidateAuditCache(reason: "自定义信誉源凭据已更新，请重新检测。")
            record("已更新自定义 HTTPS 信誉源 API Key。", category: .policy, level: .info)
            return true
        } catch {
            notice = error.localizedDescription
            return false
        }
    }

    func clearCustomAPIKey() {
        do {
            try secretStore.clear()
            invalidateAuditCache(reason: "已清除自定义信誉源 API Key。")
            record("已清除自定义 HTTPS 信誉源 API Key。", category: .policy, level: .warn)
        } catch {
            notice = error.localizedDescription
        }
    }

    var networkStatus: LocalHealth {
        if case .unsafe = local { return local }
        return recent(localChecked, seconds: 8) ? local : .unknown("等待新的代理检查结果。")
    }

    var processStatus: ProcessHealth {
        recent(processChecked, seconds: 8) ? processHealth : .unknown("进程检查结果已过期，等待重新检测。")
    }

    var decision: Decision {
        let observed = recent(exitChecked, seconds: 25) ? exit : .unknown("等待新的出口检测结果。")
        return MoriPolicy.evaluate(settings: state.settings, local: networkStatus, exit: observed,
                                   processes: processStatus, previousIP: state.lastIP,
                                   now: currentObservation?.timestamp ?? Date())
    }

    var displayedHistory: [ExitHistoryEntry] {
        ExitHistoryStore.displayedEntries(from: exitHistory)
    }

    var distinctIPCount48h: Int {
        ExitHistoryStore.distinctIPCount(in: exitHistory, including: currentObservation?.ip)
    }

    var currentObservation: ExitObservation? {
        if case .known(let result) = exit { return result }
        return nil
    }

    var desktopPathDisplay: String {
        if let desktop { return desktop.path }
        let custom = state.settings.desktopApplicationPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return "\(custom)（未核实）" }
        return desktopAvailable == false ? "未发现安装入口" : "正在发现…"
    }

    var cliPathDisplay: String {
        if let cli { return cli.executable.path }
        if let first = latestInstallations?.cliCommands.first { return first.path }
        let custom = state.settings.cliExecutablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { return "\(custom)（未核实）" }
        return cliAvailable == false ? "未发现安装入口" : "正在发现…"
    }

    var hasConfirmedL2Block: Bool {
        guard state.lockedReason == nil else { return false }
        if auditReport.isCompleteL2 {
            return decision.mayLaunch && !auditReport.l2Decision.mayLaunch
        }
        return decision.mayLaunch && auditReport.blockingFailures.contains { $0.status == .fail && $0.tier == .l2 }
    }

    var l2BlockReason: String? {
        guard hasConfirmedL2Block else { return nil }
        if auditReport.isCompleteL2 {
            if case .wait(let reason) = auditReport.l2Decision { return reason }
            if case .trip(let reason) = auditReport.l2Decision { return reason }
        }
        if let blocker = auditReport.blockingFailures.first(where: { $0.status == .fail && $0.tier == .l2 })
            ?? auditReport.blockingFailures.first(where: { $0.status == .fail }) {
            return "\(blocker.id.title)：\(blocker.summary)"
        }
        return nil
    }

    var canLaunchManaged: Bool {
        guard writer != nil, state.enabled, state.lockedReason == nil, savingError == nil,
              !checking, !stopping, !validating else { return false }
        guard decision.mayLaunch else { return false }
        if auditReport.isCompleteL2 {
            return auditReport.l2Decision.mayLaunch
        }
        return !auditReport.blockingFailures.contains { $0.status == .fail }
    }

    var statusBarPosture: MoriStatusBarPosture {
        if state.lockedReason != nil {
            return .l1Locked
        }
        if !state.enabled {
            return .observing
        }
        if case .trip = decision {
            return .l1Locked
        }
        if hasConfirmedL2Block || auditReport.confirmedBlockingFailures.contains(where: { $0.status == .fail }) {
            return .l2Blocked
        }
        if case .wait = decision {
            return .warning(max(1, auditReport.attentionCount))
        }
        let issues = auditReport.nonBlockingIssueCount
        if issues >= 3 {
            return .warning(issues)
        }
        return .protected
    }

    var verifiedExitCountryCode: String? {
        let raw = auditReport.claudeExit?.country
            ?? auditReport.exitCountry
            ?? currentObservation?.country
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    var statusBarCountryCode: String {
        verifiedExitCountryCode ?? state.settings.country.uppercased()
    }

    /// On-demand L2 audit trigger when the user opens the macOS menu bar popover.
    /// Preserves cold-start zero-external-probe boundary and reuses bound caches.
    func openMenuBarPopover() {
        guard !auditReport.isCompleteL2 else { return }
        enterEnvironmentGateTab()
    }

    private func makeAuditBaseSnapshot(ignoreLockForRecovery: Bool = false) -> AuditObservationSnapshot {
        var snapshot = lastAuditSnapshot
        snapshot.now = currentObservation?.timestamp ?? Date()
        snapshot.configFingerprint = currentConfigFingerprint
        snapshot.local = networkStatus
        snapshot.transport = transport
        snapshot.lastConfirmedTransport = lastConfirmedTransport
        snapshot.exit = recent(exitChecked, seconds: 25) ? exit : .unknown("等待新的出口检测结果。")
        snapshot.previousIP = state.lastIP
        snapshot.distinctIPCount48h = distinctIPCount48h
        snapshot.historyCount = exitHistory.count
        snapshot.processes = processStatus
        snapshot.statePermit = AuditStatePermitObservation(
            hasWriter: writer != nil,
            needsRepair: needsRepair,
            lockedReason: ignoreLockForRecovery ? nil : state.lockedReason,
            savingError: savingError,
            permitFingerprintMatches: true
        )
        return snapshot
    }

    private func syncLiveAuditReport() {
        let base = makeAuditBaseSnapshot()
        let updated = AuditEvaluator.evaluate(settings: state.settings, snapshot: base)
        auditReport = updated
    }

    func record(_ text: String, category: MoriEventCategory = .audit, level: MoriEventLevel = .info) {
        guard events.first?.text != text else { return }
        events.insert(MoriEvent(text: String(text.prefix(512)), category: category, level: level), at: 0)
        if events.count > 200 { events.removeLast(events.count - 200) }
        if let writer, !needsRepair, canWriteEvents { journal.submit(events, writer: writer) }
    }

    private func writeFailed(_ error: Error) {
        savingError = "无法保存保护状态：\(error.localizedDescription)"
        if state.lockedReason == nil {
            state.lockedReason = "保护状态无法保存，启动门禁保持关闭。"
            revision += 1
            scheduleStop()
        }
        notice = savingError ?? ""
        syncLiveAuditReport()
    }

    @discardableResult
    private func commit(_ candidate: ProtectionState, repair: Bool = false) -> Bool {
        guard let writer, !needsRepair || repair else { return false }
        saveSequence += 1
        pendingSave = nil
        do {
            try disk.sync { try writer.save(candidate, preservingOriginal: repair && needsRepair) }
            state = candidate
            needsRepair = false
            savingError = nil
            return true
        } catch { writeFailed(error); return false }
    }

    /// Enqueue automatic writes in observation order. A confirmed hazard revokes the gate before disk I/O.
    private func saveObservation() {
        guard let writer, !needsRepair, savingError == nil else { return }
        saveSequence += 1
        let sequence = saveSequence
        let snapshot = state
        let (stream, completion) = AsyncStream<Error?>.makeStream()
        disk.async {
            do { try writer.save(snapshot); completion.yield(nil) }
            catch { completion.yield(error) }
            completion.finish()
        }
        pendingSave = Sample(start: clock.now, limit: .seconds(2)) { [weak self] in
            for await error in stream {
                guard let self, self.saveSequence == sequence else { return false }
                self.pendingSave = nil
                if let error { self.writeFailed(error); return false }
            }
            return true
        }
    }

    private func invalidateAuditCache(reason: String) {
        auditRevision += 1
        auditStale = true
        auditStage = reason
        lastAuditSnapshot.consistency = nil
        lastAuditSnapshot.ecosystem = nil
        lastAuditSnapshot.intelligence = nil
        lastAuditSnapshot.dnsLeak = nil
        lastAuditSnapshot.stun = nil
        lastAuditSnapshot.cachedChecks = []
        lastAuditSnapshot.isCompleteL2 = false
        Task { await auditRunner.invalidateCache() }
        syncLiveAuditReport()
    }

    func didWake() {
        processGeneration += 1
        revision += 1
        pathRevision += 1
        transport = nil
        localChecked = nil
        exitChecked = nil
        processChecked = nil
        nextExit = nil
        local = .unknown("系统刚刚唤醒，重新检测代理。")
        exit = .unknown("系统刚刚唤醒，重新检测出口。")
        processHealth = .unknown("系统刚刚唤醒，重新检查受保护进程。")
        cancelAudit()
        invalidateAuditCache(reason: "系统唤醒：旧门禁缓存已作废，等待重新检查。")
        record("系统唤醒：旧检测结果已失效，等待重新检查。", category: .audit, level: .warn)
    }

    func refreshLocal() async { _ = await sampleLocal() }

    private func sampleLocal(after boundary: Instant? = nil) async -> Bool {
        if let work = localWork {
            let ok = await work.value()
            if boundary.map({ work.start >= $0 }) ?? true { return ok }
            if localWork === work { return false }
            return await sampleLocal(after: boundary)
        }
        let version = revision
        let start = clock.now
        let work = Sample(start: start, limit: .seconds(8)) { [weak self, probes] in
            let result = await probes.connection()
            guard let self else { return false }
            defer { self.localWork = nil }
            guard self.revision == version else { return false }
            self.publish(result, sampled: start)
            return self.recent(start, seconds: 8)
        }
        localWork = work
        return await work.value()
    }

    private func publish(_ connection: NetworkInspection, sampled: Instant) {
        if transport != connection.transport {
            pathRevision += 1
            transport = connection.transport
            exitChecked = nil
            exit = .unknown("网络路径已变化，等待新的出口检测。")
            nextExit = nil
            invalidateAuditCache(reason: "网络路径已变化，请重新执行全量门禁检测。")
        }
        let previous = local
        local = connection.health
        localChecked = sampled
        if let path = connection.transport {
            if let lastConfirmedTransport, path.requiresProcessRestart(after: lastConfirmedTransport) {
                trip("系统代理路径已切换，已有进程可能仍使用旧代理，请检查并手动恢复。")
            }
            lastConfirmedTransport = path
        }
        if case .unsafe(let reason) = connection.health { trip(reason) }
        if previous != local {
            let level: MoriEventLevel
            switch local {
            case .healthy: level = .pass
            case .unsafe: level = .fail
            case .unknown: level = .warn
            }
            record("网络检查：\(local.summary)", category: .audit, level: level)
        }
        syncLiveAuditReport()
    }

    private func sampleProcesses(after boundary: Instant? = nil) async -> Bool {
        if let work = processWork {
            let ok = await work.value()
            if boundary.map({ work.start >= $0 }) ?? true { return ok }
            if processWork === work { return false }
            return await sampleProcesses(after: boundary)
        }
        let version = processGeneration
        let start = clock.now
        let known = associated
        let settings = state.settings
        let work = Sample(start: start, limit: .seconds(8)) { [weak self, probes] in
            let (installs, result, target) = await probes.processes(settings, known)
            guard let self else { return false }
            defer { self.processWork = nil }
            guard self.processGeneration == version else { return false }
            let added = self.associated.filter { known[$0.key] != $0.value }
            self.associated = result.associated.merging(added) { _, new in new }
            let pids = Set(result.targets.map(\.pid))
            self.cachedTargets = self.cachedTargets.filter { (result.failureReason != nil || added[$0.pid] != nil) && !pids.contains($0.pid)
                && $0.kernelStart != nil && self.associated[$0.pid] == $0.kernelStart } + result.targets
            if self.processHealth != result.health {
                let level: MoriEventLevel = (result.health.blockingReason == nil) ? .info : .warn
                self.record("进程检查：\(result.health.summary)", category: .process, level: level)
            }
            self.processHealth = result.health
            self.processChecked = start
            self.latestInstallations = installs
            self.desktop = installs.desktopApplications.first
            self.cli = target
            self.desktopAvailable = self.desktop != nil
            self.cliAvailable = target != nil
            self.scheduleStop()
            self.syncLiveAuditReport()
            return self.recent(start, seconds: 8)
        }
        processWork = work
        return await work.value()
    }

    func refreshExit() async { _ = await sampleExit() }

    private func sampleExit(after boundary: Instant? = nil) async -> Bool {
        if let work = exitWork {
            let ok = await work.value()
            if boundary.map({ work.start >= $0 }) ?? true { return ok }
            if exitWork === work { return false }
            return await sampleExit(after: boundary)
        }
        guard let path = transport, recent(localChecked, seconds: 8) else { return false }
        let version = revision
        let pathVersion = pathRevision
        let start = clock.now
        checking = true
        let work = Sample(start: start, limit: .seconds(18)) { [weak self, probes] in
            let result = await probes.exit(path)
            guard let self else { return false }
            defer { self.exitWork = nil; self.checking = false }
            let received = self.clock.now
            guard self.revision == version, self.pathRevision == pathVersion,
                  await self.sampleLocal(after: received), self.revision == version,
                  self.pathRevision == pathVersion, self.transport == path else { return false }
            let priorExitIP = self.currentObservation?.ip
            self.exit = result
            self.exitChecked = received
            self.nextExit = received.advanced(by: .seconds(10))
            if case .trip(let reason) = self.decision { self.trip(reason) }
            if case .known(let observation) = result {
                if let priorExitIP, priorExitIP != observation.ip {
                    self.invalidateAuditCache(reason: "出口 IP 已变化，原门禁缓存已作废。")
                }
                if self.state.lastIP != observation.ip {
                    if self.state.lastIP != nil {
                        self.record("出口 IP 发生变化，当前地区 \(observation.country)。", category: .audit, level: .warn)
                    }
                    self.state.lastIP = observation.ip
                    self.saveObservation()
                }
                self.recordExitHistory(ip: observation.ip, country: observation.country, city: "")
                let passed = self.decision.mayLaunch
                let entry = "出口检测完成：\(observation.country) · \(passed ? "规则通过" : "规则未通过")。"
                if !self.events.prefix(5).contains(where: { $0.text == entry }) {
                    self.record(entry, category: .audit, level: passed ? .pass : .fail)
                }
            }
            if case .unknown(let reason) = result { self.record(reason, category: .audit, level: .warn) }
            self.syncLiveAuditReport()
            return true
        }
        exitWork = work
        return await work.value()
    }

    // MARK: - Unified Environment Gate Execution (Cold-Start & Full L2)

    func runColdStartLocalAudit() async {
        let gen = auditGeneration
        let rev = auditRevision
        let output = await auditRunner.runColdStartLocalWithSnapshot(
            settings: state.settings,
            baseSnapshot: makeAuditBaseSnapshot(),
            installations: latestInstallations
        )
        guard auditGeneration == gen, !Task.isCancelled else { return }
        if auditRevision == rev {
            lastAuditSnapshot = output.snapshot
            auditReport = output.report
        } else {
            // Preserve any network invalidations that happened while local probes ran, while keeping fresh local readings.
            lastAuditSnapshot.ipv6 = output.snapshot.ipv6
            lastAuditSnapshot.nicDNS = output.snapshot.nicDNS
            lastAuditSnapshot.hostTimezone = output.snapshot.hostTimezone
            lastAuditSnapshot.hostLocale = output.snapshot.hostLocale
            lastAuditSnapshot.cliEnv = output.snapshot.cliEnv
            syncLiveAuditReport()
        }
        auditStage = "已完成冷启动本机门禁与基础出口检查；进入「环境门禁检测」或点击「立即全检」可运行全量 22 项探测。"
    }

    func enterEnvironmentGateTab() {
        guard !hasTriggeredFullAudit, !auditRunning, !validating else { return }
        hasTriggeredFullAudit = true
        startFullAudit(forceRefresh: false)
    }

    func startFullAudit(forceRefresh: Bool = true, forceSTUN: Bool = false) {
        guard !validating else { return }
        cancelAudit()
        auditGeneration += 1
        let gen = auditGeneration
        auditRunning = true
        auditStage = forceSTUN ? "正在强制实测 UDP STUN 并刷新门禁结果…" : "正在并发执行全量 22 项环境门禁探测…"
        auditTask = Task { [weak self] in
            guard let self else { return }
            _ = await self.sampleLocal()
            _ = await self.sampleProcesses()
            if self.transport != nil {
                _ = await self.sampleExit()
            }
            guard self.auditGeneration == gen, !Task.isCancelled else { return }
            let startRevision = self.revision
            let startPathRevision = self.pathRevision
            let startAuditRevision = self.auditRevision
            let startFingerprint = self.currentConfigFingerprint
            let startExitIP = self.currentObservation?.ip
            let output = await self.auditRunner.runFullL2WithSnapshot(
                settings: self.state.settings,
                baseSnapshot: self.makeAuditBaseSnapshot(),
                apiKey: self.currentAPIKey,
                installations: self.latestInstallations,
                forceRefresh: forceRefresh,
                forceSTUN: forceSTUN
            )
            guard self.auditGeneration == gen, !Task.isCancelled else { return }
            self.auditRunning = false
            guard self.revision == startRevision,
                  self.pathRevision == startPathRevision,
                  self.auditRevision == startAuditRevision,
                  self.currentConfigFingerprint == startFingerprint,
                  self.currentObservation?.ip == startExitIP else {
                self.auditStale = true
                self.auditStage = "检测期间规则、出口或凭据已变化，请重新全检。"
                self.syncLiveAuditReport()
                return
            }
            self.auditStale = false
            self.lastAuditSnapshot = output.snapshot
            self.auditReport = output.report
            self.auditRevision += 1
            if let ip = output.report.exitIP, let country = output.report.exitCountry {
                let city = output.report.check(.ipNetworkType)?.metadata["city"] ?? ""
                self.recordExitHistory(ip: ip, country: country, city: city)
            }
            self.auditStage = "全量 22 项检测完成 · \(self.transport?.summary ?? "未确认网络路径")"
            let level: MoriEventLevel = output.report.blockingFailures.isEmpty ? (output.report.attentionCount > 0 ? .warn : .pass) : .fail
            self.record(
                "L2 统一门禁全检完成：硬门禁 \(output.report.hardPassCount)/\(output.report.hardTotalCount) 通过，通过 \(output.report.passCount) · 告警 \(output.report.warnCount) · 失败 \(output.report.failCount)。",
                category: .audit,
                level: level
            )
        }
    }

    func runForcedSTUNProbe() {
        guard !validating else { return }
        hasTriggeredFullAudit = true
        startFullAudit(forceRefresh: false, forceSTUN: true)
    }

    func cancelAudit() {
        auditGeneration += 1
        auditTask?.cancel()
        auditTask = nil
        browserProbe.cancel()
        if auditRunning {
            auditRunning = false
            auditStage = "环境门禁检测已取消"
        }
    }

    /// Inline strategy switching on the 14 Configurable checks (Hard checks cannot be changed).
    func updateCheckAction(_ action: ConfigurableAction, for id: CheckID) {
        guard !id.isHard else { return }
        var candidate = state
        guard candidate.settings.auditPolicy.setAction(action, for: id) else { return }
        if writer != nil && !needsRepair {
            guard commit(candidate) else { return }
        } else {
            state = candidate
        }
        revision += 1
        auditRevision += 1
        Task { await auditRunner.invalidateCache() }
        // Re-evaluate directly from the retained full observation snapshot via AuditEvaluator
        // so status transitions (e.g. fp.locale_lang / gate.cli_env warn <-> fail) stay exact.
        syncLiveAuditReport()
        record("门禁策略更新：\(id.title) → \(action.label)", category: .policy, level: .info)
    }

    private func recordExitHistory(ip: String, country: String, city: String) {
        guard !historyNeedsRepair else { return }
        let updated = ExitHistoryStore.appending(ip: ip, country: country, city: city, to: exitHistory)
        guard updated != exitHistory else { return }
        exitHistory = updated
        do {
            try historyStore.save(updated)
            exitHistoryError = nil
        } catch {
            exitHistoryError = "检测完成，但无法保存本地出口历史。"
        }
    }

    func clearExitHistory() {
        let previous = exitHistory
        exitHistory = []
        do {
            try historyStore.save([])
            exitHistoryError = nil
            historyNeedsRepair = false
        } catch {
            exitHistory = previous
            exitHistoryError = "无法清除本地出口历史。"
        }
    }

    func exportDiagnosticsJSON(appVersion: String = "unknown") throws -> String {
        let data = try DiagnosticsExporter.encodeJSON(
            settings: state.settings,
            report: auditReport,
            eventCount: events.count,
            appVersion: appVersion,
            customAPIKeyConfigured: hasConfiguredAPIKey(for: state.settings.auditPolicy.customReputationURL),
            extraSecrets: currentAPIKey.map { [$0] } ?? []
        )
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Protection Trip / Stop / Lifecycle

    private func trip(_ reason: String) {
        guard state.enabled else { return }
        revision += 1
        guard state.lockedReason == nil else { scheduleStop(); return }
        state.lockedReason = reason
        scheduleStop()
        saveObservation()
        notice = "已触发保护：\(reason)"
        record(notice, category: .gate, level: .fail)
        NSSound.beep()
        syncLiveAuditReport()
    }

    private func revokeStop() {
        stopAuthorization.cancel()
        stopAuthorization = StopAuthorization()
        stopID += 1
        stopping = false
    }

    private func scheduleStop() {
        guard !stopping, state.enabled, state.lockedReason != nil, !cachedTargets.isEmpty else { return }
        stopping = true
        let token = stopAuthorization
        let targets = cachedTargets
        let identifier = stopID
        let stop = probes.stop
        let work = Task.detached { await stop(targets, token) }
        Task { [weak self] in
            let result = await work.value
            guard let self, self.stopID == identifier else { return }
            self.stopping = false
            let level: MoriEventLevel = result.failed > 0 ? .fail : .warn
            self.record("急停结果：已终止 \(result.stopped)，已退出 \(result.gone)，身份变化 \(result.changed)，待核实 \(result.unreadable)，失败 \(result.failed)。",
                        category: .process, level: level)
        }
    }

    func enableProtection() {
        guard writer != nil, !needsRepair, savingError == nil, state.settings.validationError == nil else {
            notice = savingError ?? state.settings.validationError ?? "请先修复并保存设置。"; return
        }
        var candidate = state
        candidate.enabled = true
        candidate.observe(decision)
        guard commit(candidate) else { return }
        revision += 1
        scheduleStop()
        record("用户启用保护。", category: .policy, level: .pass)
        recheck()
    }

    func pauseProtection() {
        revision += 1
        revokeStop()
        state.enabled = false
        if commit(state) { record("用户暂停保护，已有锁定保持。", category: .policy, level: .warn) }
        syncLiveAuditReport()
    }

    func saveSettings(_ settings: MoriSettings) {
        if let error = settings.validationError { notice = error; return }
        revokeStop()
        let old = state.settings
        var candidate = state
        candidate.settings = settings
        guard commit(candidate, repair: true) else { notice = savingError ?? "无法保存设置。"; scheduleStop(); return }
        revision += 1
        processGeneration += 1
        if (old.protectCLI != settings.protectCLI || old.cliExecutablePath != settings.cliExecutablePath
            || old.protectDesktop != settings.protectDesktop || old.desktopApplicationPath != settings.desktopApplicationPath) {
            cachedTargets = []
            associated = [:]
        }
        cli = nil
        desktop = nil
        processChecked = nil
        exitChecked = nil
        nextExit = nil
        processHealth = .unknown("设置已更新，等待进程复核。")
        exit = .unknown("设置已更新，等待出口复核。")
        invalidateAuditCache(reason: "规则设置已更新，旧门禁缓存已作废。")
        notice = "设置已保存。"
        record(notice, category: .policy, level: .info)
        recheck()
    }

    func recheck() {
        Task { [weak self] in await self?.refreshLocal(); await self?.refreshExit() }
        Task { [weak self] in _ = await self?.sampleProcesses() }
    }

    private func freshCheck(ignoreLockForRecovery: Bool = false) async -> Decision {
        guard writer != nil, savingError == nil, !validating else { return .wait("门禁不可用或正在复核，请稍后重试。") }
        validating = true
        defer { validating = false }
        // Cancel any background UI audit so single-instance browserProbe cannot race with launch gate L2 probes.
        cancelAudit()
        let version = revision
        let start = clock.now
        guard await sampleLocal(after: start), revision == version else { return .wait("网络路径或保护状态已变化。") }
        let path = pathRevision
        async let inventory = sampleProcesses(after: start)
        async let observation = sampleExit(after: clock.now)
        let results = await (inventory, observation)
        var inventoryFresh = results.0
        if inventoryFresh, results.1, version == revision, !recent(processChecked, seconds: 8) {
            inventoryFresh = await sampleProcesses(after: clock.now)
        }
        if let write = pendingSave, !(await write.value()) { return .wait("保护状态尚未成功保存。") }
        guard inventoryFresh, results.1, version == revision, path == pathRevision, savingError == nil else {
            return .wait("本次检查未完成或保护状态已变化，请重试。")
        }
        let l1 = decision
        guard l1.mayLaunch else { return l1 }

        // Run unified L2 gate audit (bound to current fingerprint/transport/exitIP, <= 18s budget).
        hasTriggeredFullAudit = true
        let startAuditRevision = auditRevision
        let startFingerprint = currentConfigFingerprint
        let startExitIP = currentObservation?.ip
        let output = await auditRunner.runFullL2WithSnapshot(
            settings: state.settings,
            baseSnapshot: makeAuditBaseSnapshot(ignoreLockForRecovery: ignoreLockForRecovery),
            apiKey: currentAPIKey,
            installations: latestInstallations,
            forceRefresh: false,
            forceSTUN: false,
            ignoreLockForRecovery: ignoreLockForRecovery
        )
        guard version == revision,
              path == pathRevision,
              startAuditRevision == auditRevision,
              startFingerprint == currentConfigFingerprint,
              currentObservation?.ip == startExitIP,
              savingError == nil else {
            return .wait("本次检查未完成或保护状态、出口或凭据已变化，请重试。")
        }
        lastAuditSnapshot = output.snapshot
        auditReport = output.report
        auditStale = false
        return output.report.l2Decision
    }

    private func mayLaunch(_ result: Decision) -> Bool {
        writer != nil && state.enabled && state.lockedReason == nil && savingError == nil && pendingSave == nil
            && result.mayLaunch && decision.mayLaunch
    }

    func authorizeCLI(pid: Int32) async -> SessionPermit? {
        guard state.enabled, state.settings.protectCLI, state.lockedReason == nil,
              let stamp = ProcessInspector.startTime(pid: pid) else { return nil }
        let version = revision
        let result = await freshCheck()
        guard version == revision, mayLaunch(result), state.settings.protectCLI, let cli,
              let transport, ProcessInspector.startTime(pid: pid) == stamp else { return nil }
        return SessionPermit(
            target: cli,
            transport: transport,
            revision: version,
            pathRevision: pathRevision,
            configFingerprint: currentConfigFingerprint,
            auditRevision: auditRevision,
            cliEnvAction: state.settings.auditPolicy.configurableAction(for: .gateCLIEnv)
        )
    }

    func confirmCLI(_ permit: SessionPermit, pid: Int32) -> Bool {
        guard revision == permit.revision,
              pathRevision == permit.pathRevision,
              permit.configFingerprint == currentConfigFingerprint,
              permit.auditRevision == auditRevision,
              state.settings.protectCLI,
              mayLaunch(auditReport.l2Decision),
              cli == permit.target,
              transport == permit.transport,
              permit.fresh,
              let stamp = ProcessInspector.startTime(pid: pid) else { return false }
        associated[pid] = stamp
        var target = ProcessIdentity(pid: pid, uid: getuid(), started: String(stamp),
                                     executable: permit.target.executable.path, kernelStart: stamp)
        target.script = permit.target.script?.path
        cachedTargets.removeAll { $0.pid == pid }
        cachedTargets.append(target)
        return true
    }

    func recover() {
        guard !recovering, state.enabled, state.lockedReason != nil else { return }
        recovering = true
        let version = revision
        Task {
            defer { recovering = false }
            let result = await freshCheck(ignoreLockForRecovery: true)
            var candidate = state
            guard version == revision, savingError == nil, !stopping, candidate.recover(result) else {
                let detail: String
                switch result {
                case .wait(let r), .trip(let r): detail = r
                default: detail = "请确认本轮网络、出口、进程与门禁检查均已通过。"
                }
                notice = "尚不能解除锁定：\(detail)"
                syncLiveAuditReport()
                return
            }
            guard commit(candidate) else { return }
            revision += 1
            revokeStop()
            notice = "检查通过，已解除锁定。"
            record(notice, category: .gate, level: .pass)
            syncLiveAuditReport()
        }
    }

    func realStopTest() {
        guard state.enabled else { notice = "请先启用保护。"; return }
        revision += 1
        revokeStop()
        state.lockedReason = "用户触发真实急停测试。"
        scheduleStop()
        saveObservation()
        record("用户确认真实急停测试，保护进入锁定。", category: .gate, level: .fail)
        syncLiveAuditReport()
        Task { _ = await sampleProcesses(after: clock.now) }
    }

    func launchDesktop() {
        Task {
            let version = revision
            let result = await freshCheck()
            let path = pathRevision
            guard version == revision, state.settings.protectDesktop, mayLaunch(result), let desktop,
                  await Task.detached(operation: { InstallationDiscovery.validatedDesktopApplication(desktop) }).value == desktop,
                  version == revision, path == pathRevision, mayLaunch(result) else {
                let reason: String
                switch result {
                case .wait(let r), .trip(let r): reason = r
                default: reason = "请检查保护状态和安装位置。"
                }
                notice = "Desktop 门禁未通过：\(reason)"
                record("启动拦截（Claude Desktop）：\(reason)", category: .gate, level: .fail)
                return
            }
            do {
                _ = try await NSWorkspace.shared.openApplication(at: desktop, configuration: NSWorkspace.OpenConfiguration())
                record("启动检查通过，已打开 Claude Desktop。", category: .gate, level: .pass)
            } catch { notice = "无法启动 Claude：\(error.localizedDescription)" }
        }
    }

    func launchCLI() {
        Task {
            let version = revision
            let result = await freshCheck()
            guard version == revision, gate != nil, state.settings.protectCLI, mayLaunch(result),
                  let cli, let executable = Bundle.main.executableURL,
                  let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
                let reason: String
                switch result {
                case .wait(let r), .trip(let r): reason = r
                default: reason = "请检查保护状态及可核实的 CLI 安装位置。"
                }
                notice = "CLI 门禁未通过：\(reason)"
                record("启动拦截（Claude Code）：\(reason)", category: .gate, level: .fail)
                return
            }
            do {
                let pin = try JSONEncoder().encode(cli).base64EncodedString()
                let script = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".command")
                let quoted = "'" + executable.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
                try PrivateFile.write(Data("#!/bin/zsh\n/bin/rm -f -- \"$0\"\nexec \(quoted) \(MoriIdentity.cliArgument) --mori-target \(pin)\n".utf8), to: script, mode: 0o700)
                if let launcher { try? FileManager.default.removeItem(at: launcher) }
                launcher = script
                _ = try await NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
                record("已打开受管终端，执行前将向守护实例再次申请许可。", category: .gate, level: .pass)
            } catch { notice = "无法启动终端：\(error.localizedDescription)" }
        }
    }

    func simulate(_ scenario: String) {
        var settings = state.settings
        var sandbox = ProtectionState()
        sandbox.enabled = true
        sandbox.heartbeat = Date()
        let healthy = LocalHealth.healthy(interface: "演练网卡")
        let safeIP = settings.pinEnabled ? settings.pinnedIP : "8.8.8.8"
        let healthyExit = ExitHealth.known(ExitObservation(ip: safeIP, country: settings.country))
        let l1Result: Decision
        let l2Result: Decision
        switch scenario {
        case "网络超时":
            l1Result = MoriPolicy.evaluate(settings: settings, local: healthy, exit: .unknown("模拟网络超时"))
            l2Result = l1Result
        case "地区漂移":
            l1Result = MoriPolicy.evaluate(settings: settings, local: healthy,
                exit: .known(ExitObservation(ip: safeIP, country: settings.country == "JP" ? "US" : "JP")))
            l2Result = l1Result
        case "IP 不匹配":
            settings.pinEnabled = true
            settings.pinnedIP = "8.8.8.8"
            l1Result = MoriPolicy.evaluate(settings: settings, local: healthy,
                exit: .known(ExitObservation(ip: "1.1.1.1", country: settings.country)))
            l2Result = l1Result
        case "10国受限(CN)", "受限地区 (CN/HK)":
            l1Result = MoriPolicy.evaluate(settings: settings, local: healthy,
                exit: .known(ExitObservation(ip: "223.5.5.5", country: "CN")))
            l2Result = l1Result
        case "L2 可配项阻断":
            settings.auditPolicy.setAction(.block, for: .leakNICDNS)
            var snap = AuditObservationSnapshot()
            snap.local = healthy
            snap.transport = .tunnel(["utun0"])
            snap.exit = healthyExit
            snap.processes = .healthy(count: 1)
            snap.consistency = EgressConsistencyObservation(
                cloudflare: .success(ExitObservation(ip: safeIP, country: settings.country)),
                claude: .success(ExitObservation(ip: safeIP, country: settings.country))
            )
            snap.nicDNS = HostNICDNSObservation(services: [
                RawPhysicalNICDNS(serviceName: "Wi-Fi", hardwarePort: "Wi-Fi", device: "en0",
                                  priority: 1, state: .active, staticDNS: ["223.5.5.5"])
            ])
            let report = AuditEvaluator.evaluate(settings: settings, snapshot: snap)
            l1Result = report.l1Decision
            l2Result = report.l2Decision
        default:
            l1Result = MoriPolicy.evaluate(settings: settings, local: .unsafe("模拟代理路径失效"), exit: healthyExit)
            l2Result = l1Result
        }
        sandbox.observe(l1Result)
        let l1Summary: String = {
            switch l1Result {
            case .allow: return "允许（Decision.allow · L1 硬规则健康）"
            case .warn(let reason): return "提醒（Decision.warn · \(reason)）"
            case .wait(let reason): return "等待确认（Decision.wait · \(reason)）"
            case .trip(let reason): return "L1 硬门禁触发（Decision.trip · \(reason)）"
            }
        }()
        let l2Summary: String = {
            switch l2Result {
            case .allow, .warn: return "允许放行受管启动"
            case .wait(let reason): return "L2 启动门禁阻断（Decision.wait · \(reason)）"
            case .trip(let reason): return "急停并阻断启动与解锁（\(reason)）"
            }
        }()
        var lines = [
            "模拟场景：\(scenario)（目标地区 \(settings.country)）",
            "L1 实时守卫：\(l1Summary)",
            "运行中进程：\(sandbox.lockedReason == nil ? "保留运行中的 Claude 进程，绝不触发 L1 急停" : "立即终止受保护进程（演练不执行）")",
            "L2 启动门禁：\(l2Summary)",
            "锁定状态：\(sandbox.lockedReason == nil ? "未触发急停锁定" : "进入持久化锁定 → 需修复后手动检查并解锁")",
        ]
        if sandbox.lockedReason != nil {
            sandbox.observe(.allow)
            lines.append("网络恢复自动检查：\(sandbox.lockedReason != nil ? "仍保持锁定（fail-closed）" : "已解锁")")
            let recovered = sandbox.recover(.allow)
            lines.append("手动恢复 + 复检通过：\(recovered ? "已解锁" : "失败")")
        }
        lines.append("隔离声明：本演练使用独立沙盒状态，未改变真实设置、锁定状态与运行进程。")
        simulationOutput = lines
        record("执行安全模拟演练「\(scenario)」完成（隔离沙盒，未改动真实状态）。", category: .audit, level: .info)
    }
}
