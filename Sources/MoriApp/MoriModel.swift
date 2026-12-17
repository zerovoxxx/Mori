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
        case .environmentGate: return "环境检测"
        case .settings: return "检测规则"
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
}

enum MoriSimulationScenario: String, CaseIterable, Identifiable, Sendable {
    case networkTimeout, multiTargetMismatch, restrictedRegion, ipMismatch, proxyDisconnected, nicDNSAnomaly

    var id: Self { self }

    var title: String {
        switch self {
        case .networkTimeout: return "网络超时"
        case .multiTargetMismatch: return "多站点出口不一致"
        case .restrictedRegion: return "出口位于受限地区"
        case .ipMismatch: return "出口 IP 不匹配"
        case .proxyDisconnected: return "代理中断"
        case .nicDNSAnomaly: return "网卡 DNS 异常"
        }
    }

    var subtitle: String {
        switch self {
        case .networkTimeout: return "首次超时立即复测，连续两次失败就急停"
        case .multiTargetMismatch: return "出口地区不一致时停止 Claude 并锁定"
        case .restrictedRegion: return "发现受限出口时停止 Claude 并锁定"
        case .ipMismatch: return "出口与指定地址不同时停止 Claude 并锁定"
        case .proxyDisconnected: return "代理断开时停止 Claude 并锁定"
        case .nicDNSAnomaly: return "网卡 DNS 异常时停止 Claude 并锁定，修复后手动解锁"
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
        case .audit: return "环境检测"
        case .gate: return "启动与解锁"
        case .policy: return "规则变更"
        case .process: return "应用进程"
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
    var exit: ((NetworkTransport) async -> ExitHealth)?
    var runtimeConsistency: ((NetworkTransport) async -> EgressConsistencyObservation)?
    var stop: ([ProcessIdentity], StopAuthorization) async -> StopReport = { await ProcessStopper.stop($0, authorization: $1) }
    var auditProbes: GateAuditRunner.Probes? = nil

    @MainActor func inspectPair(on path: NetworkTransport) async -> EgressConsistencyObservation {
        if let runtimeConsistency { return await runtimeConsistency(path) }
        return await EgressConsistencyInspector(transport: path).inspectConsistency(includeDomesticReference: false)
    }

    @MainActor func comparisonReference(on path: NetworkTransport) async -> EgressConsistencyObservation {
        let unavailable = EgressConsistencyObservation(cloudflare: .notChecked, claude: .notChecked)
        guard await connection().transport == path, !Task.isCancelled else { return unavailable }
        let pair = await inspectPair(on: path)
        guard !Task.isCancelled, await connection().transport == path else { return unavailable }
        return pair
    }
}

/// A display-only summary. No address or gate decision can be recovered from it.
struct GRPCProbeResult {
    enum Status: Equatable {
        case consistent(String)
        case different
        case unavailable
        case expired
    }

    private let outcome: Status
    private let expiresAt: Date
    let date: Date
    var status: Status { status(at: Date()) }

    func status(at now: Date) -> Status {
        now <= expiresAt ? outcome : .expired
    }

    init(_ pairs: [EgressConsistencyObservation], now: Date = Date()) {
        date = now
        let samples = pairs.flatMap { [$0.cloudflare.value, $0.claude.value] }.compactMap { $0 }
        guard samples.count == 2 * pairs.count, let first = samples.first,
              samples.allSatisfy({ $0.isFresh(at: now) }) else {
            outcome = .unavailable
            expiresAt = now.addingTimeInterval(25)
            return
        }
        expiresAt = samples.reduce(now) { min($0, $1.timestamp) }.addingTimeInterval(25)
        outcome = samples.allSatisfy { $0.ip == first.ip && $0.country == first.country }
            ? .consistent(first.country) : .different
    }
}

/// Display only. Admission and recovery continue to use the complete audit report.
struct GatePresentation {
    let report: AuditReport
    let lockReason: String?
    let reputationEnabled: Bool
    let processSampled: Bool

    func isStoredLock(_ item: AuditCheckResult) -> Bool {
        item.id == .gateStatePermit && lockReason != nil && item.status == .fail
    }

    private func isPendingIPChange(_ item: AuditCheckResult) -> Bool {
        lockReason != nil && item.id == .egressIPChurn && item.status == .fail && item.metadata["changed"] == "true"
    }

    var awaitingManualUnlock: Bool {
        report.blockingFailures.contains(where: isStoredLock) &&
            report.blockingFailures.allSatisfy { isStoredLock($0) || isPendingIPChange($0) }
    }

    func waitsForNetwork(_ item: AuditCheckResult) -> Bool {
        guard report.transport == nil, item.status == .unknown, item.metadata["timedOut"] == nil,
              report.check(.netTransport)?.isBlocking == true else { return false }
        switch item.id {
        case .netPathStability, .egressCountry, .egressRestricted, .egressIPPin, .egressConsistency,
             .egressIPChurn, .egressEcosystem, .leakDNS, .leakWebRTCUDP:
            return true
        case .ipTrustScore, .ipRiskFlags, .ipNetworkType:
            return reputationEnabled
        default: return false
        }
    }

    private func needsAttention(_ item: AuditCheckResult) -> Bool {
        guard item.status != .pass, item.status != .skip, !waitsForNetwork(item) else { return false }
        guard item.status == .unknown, !report.isCompleteL2 else { return true }
        // Live network and process samples can precede the first targeted or full audit.
        if item.id == .netTransport || (item.id == .gateProcessIntegrity && processSampled) { return true }
        return item.metadata["timedOut"] != nil || (item.isBlocking && report.inspectedChecks.contains(item.id))
    }

    var attention: [AuditCheckResult] {
        let items = report.checks.filter(needsAttention)
        guard items.contains(where: { $0.isBlocking && !isStoredLock($0) }) else { return items }
        return items.filter { !isStoredLock($0) }
    }

    var reminderCount: Int {
        guard report.isCompleteL2 else { return report.nonBlockingIssueCount }
        return attention.filter { !$0.isBlocking }.count
    }

    var currentIssue: AuditCheckResult? {
        let issues = report.blockingFailures.filter { !isStoredLock($0) && needsAttention($0) }
        // Recovery can accept a new baseline, but only after every other check succeeds.
        let required = issues.filter { !isPendingIPChange($0) }
        let failures = required.filter { $0.status == .fail }
        // Preserve the runtime priority when one exit violates several fixed rules.
        for id in [CheckID.netTransport, .netPathStability, .egressRestricted, .egressIPPin] {
            if let failure = failures.first(where: { $0.id == id }) { return failure }
        }
        if let failure = failures.first { return failure }
        return required.first
    }

    var blockingSummary: String {
        let blockers = report.checks.filter { $0.isBlocking && !isStoredLock($0) }
        let failed = blockers.filter { $0.status == .fail && !isPendingIPChange($0) }.count
        let waiting = blockers.filter(waitsForNetwork).count
        let unknown = blockers.count - failed - waiting
        var parts = ["阻断项 \(report.blockingPassCount)/\(report.blockingTotalCount) 通过"]
        if failed > 0 { parts.append("\(failed) 项失败") }
        if unknown > 0 { parts.append("\(unknown) 项待确认") }
        if waiting > 0 { parts.append("\(waiting) 项等待网络") }
        if awaitingManualUnlock { parts.append("等待手动解锁") }
        return parts.joined(separator: " · ")
    }

    func label(_ item: AuditCheckResult) -> String {
        if isStoredLock(item) { return "已锁定" }
        return waitsForNetwork(item) ? "等待网络" : item.id.statusLabel(item.status)
    }

    func lockSummary(_ reason: String) -> String {
        let current: String
        if let issue = currentIssue {
            current = "当前需检查「\(issue.id.title)」"
        } else if awaitingManualUnlock {
            current = report.blockingFailures.contains(where: isPendingIPChange)
                ? "出口 IP 已变化，点击「检查并解锁」确认新出口" : "当前没有其他阻断，等待手动解锁"
        } else {
            current = "等待重新检查阻断项"
        }
        return "\(current)。锁定时 · \(reason)"
    }

    func summary(_ item: AuditCheckResult) -> String {
        if isStoredLock(item), let lockReason { return lockSummary(lockReason) }
        return waitsForNetwork(item) ? "等待网络 · 确认代理或隧道连接后再检测" : item.summary
    }
}

@MainActor
final class MoriModel: ObservableObject {
    @Published private(set) var state = ProtectionState()
    @Published private(set) var local: LocalHealth = .unknown("正在检测网络连接…")
    @Published private(set) var processHealth: ProcessHealth = .unknown("正在读取受保护进程…")
    @Published private(set) var transport: NetworkTransport?
    @Published private(set) var udpTransport: NetworkTransport?
    var usesManualUDP: Bool {
        if case .systemHTTPS = udpTransport { return true }
        return false
    }
    var hasProxyAndTunnel: Bool {
        if case .systemHTTPS = transport, case .tunnel = udpTransport { return true }
        return false
    }

    var connectionSummary: String {
        if hasProxyAndTunnel, case .healthy(let label) = local { return label }
        return transport?.summary ?? networkStatus.summary
    }

    var lastManualUDPAt: Date? { lastAuditSnapshot.lastManualUDPTest?.result.checkedAt }
    @Published private(set) var desktopAvailable: Bool?
    @Published private(set) var cliAvailable: Bool?
    @Published private(set) var exit: ExitHealth = .unknown("正在检测出口…")
    @Published var events: [MoriEvent] = []
    @Published private(set) var notice = ""
    @Published private(set) var noticeIsError = false
    @Published private(set) var noticeDialog: MoriDialogContent?
    @Published private(set) var checking = false
    @Published private(set) var grpcObservation: GRPCProbeResult?
    @Published private(set) var grpcComparison: GRPCProbeResult?
    @Published private(set) var comparingGRPC = false
    @Published private(set) var stopping = false
    @Published private(set) var savingError: String?
    @Published var simulationOutput: [String] = []

    // Unified 22-item gate audit state (absorbed from legacy diagnostic models)
    @Published private(set) var auditReport: AuditReport
    @Published private(set) var auditRunning = false
    @Published private(set) var validating = false
    @Published private(set) var lastFullAuditAt: Date?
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
    // Only two consecutive, accepted samples on the same path and policy can trip.
    private var exitRetryPending = false
    private var revision = 0 { didSet { invalidateExitProbes() } }
    private var pathRevision = 0 { didSet { invalidateExitProbes() } }
    private var auditRevision = 0
    private var auditGeneration = 0
    private var processGeneration = 0
    private var recovering = false
    private var nextPatrol: [CheckID: Instant] = [:]
    private var patrolTask: Task<Void, Never>?
    private var cacheInvalidation: Task<Void, Never>?
    private var consecutiveEcosystemFailures = 0
    private var lastSampledIP: String?
    private var previousIPForSample: String?
    private var localTask: Task<Void, Never>?
    private var networkTask: Task<Void, Never>?
    private var grpcTask: Task<Void, Never>?
    private var nextGRPCProbe: Instant?
    private var processLoop: Task<Void, Never>?
    private var auditTask: Task<Void, Never>?
    private var lastAuditSnapshot = AuditObservationSnapshot()

    /// Waiters have a deadline even if a mounted installation volume stops responding.
    /// A deadline releases waiters. Only whole-sample invalidation cancels the worker.
    @MainActor private final class Sample {
        let start: Instant
        private var worker: Task<Void, Never>?
        private var deadline: Task<Void, Never>?
        private var result: Bool?
        private var waiting: [CheckedContinuation<Bool, Never>] = []

        init(start: Instant, limit: Duration, operation: @escaping @MainActor () async -> Bool) {
            self.start = start
            deadline = Task {
                do { try await Task.sleep(until: start.advanced(by: limit), clock: .continuous) }
                catch { return }
                finish(false)
            }
            worker = Task {
                let value = await operation()
                finish(value)
            }
        }

        func cancel() {
            worker?.cancel()
            finish(false)
        }

        func value() async -> Bool {
            if let result { return result }
            return await withCheckedContinuation { waiting.append($0) }
        }

        private func finish(_ value: Bool) {
            guard result == nil else { return }
            deadline?.cancel()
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
    private var verifyingTransportSwitch = false
    private var transportVerifyTask: Task<Void, Never>?
    private static let transportSwitchLock = "系统代理已切换，运行中的 Claude 可能仍在使用旧代理，请检查并解锁。"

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
            guard let localBrowserProbe else { return .failure("浏览器检测已中断，请重试") }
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
            let message: String
            if let posix = error as? POSIXError, writer == nil, [.EWOULDBLOCK, .EAGAIN].contains(posix.code) {
                message = "无法保存保护状态，请使用已打开的 Mori 窗口。"
            } else if writer == nil {
                message = "无法保存保护状态，请检查磁盘空间和目录权限后重试。"
            } else {
                message = "原有设置需要修复，请重新保存设置后检查并解锁。"
            }
            state.lockedReason = message
            savingError = message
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
            showNotice(
                "无法读取事件记录，原文件已保留。本次记录仅在窗口中显示。",
                isError: true,
                dialog: MoriDialogContent(
                    tone: .fail,
                    icon: .error,
                    title: "无法读取事件记录",
                    message: "原文件已保留，本次记录仅在窗口内显示。"
                )
            )
        }

        self.auditReport = AuditEvaluator.evaluate(settings: state.settings, snapshot: makeAuditBaseSnapshot())

        guard let writer else { return }
        record("Mori 已启动（观察模式，暂不自动停止 Claude）", category: .policy, level: .info)
        guard startMonitoring else { return }
        do {
            gate = try SessionGate(store: store, writer: writer, terminalOverride: { [weak self] permit, pid in
                self?.terminalEnvironmentViolation(permit, pid: pid)
            }, confirm: { [weak self] permit, pid in
                self?.confirmCLI(permit, pid: pid) == true
            }) { [weak self] pid in
                await self?.authorizeCLI(pid: pid)
            }
        } catch {
            showNotice(
                "Claude Code 保护启动失败，重启应用后再试。",
                isError: true,
                dialog: MoriDialogContent(
                    tone: .fail,
                    icon: .error,
                    title: "Claude Code 保护启动失败",
                    message: "无法建立本地保护监听。请重启应用后再试。"
                )
            )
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
                if self?.observingGRPC == true {
                    self?.startGRPCProbe(compare: false)
                } else if self?.exitDue == true, await self?.sampleExit() == true, self?.exitRetryPending == true {
                    continue
                }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        // Observe the active local rules on first opening the app.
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
        transportVerifyTask?.cancel()
        verifyingTransportSwitch = false
        patrolTask?.cancel()
        localTask?.cancel()
        processLoop?.cancel()
        networkTask?.cancel()
        grpcTask?.cancel()
        auditTask?.cancel()
        stopAuthorization.cancel()
        if let wakeObserver { wakeNotificationCenter?.removeObserver(wakeObserver) }
        if let launcher { try? FileManager.default.removeItem(at: launcher) }
        // The owner releases its directory only after every queued rename has finished.
        journal.finish()
        disk.sync {}
    }

    private var exitDue: Bool { exitRetryPending || (nextExit.map { clock.now >= $0 } ?? true) }

    var grpcPortConflict: Bool {
        guard case .systemHTTPS(let actual) = transport,
              actual.port == state.settings.grpcProbeEndpoint?.port else { return false }
        return actual.host == "localhost" || actual.host == "::1" || actual.host.hasPrefix("127.")
    }

    var observingGRPC: Bool {
        !state.enabled && state.settings.grpcProbeEndpoint != nil && !grpcPortConflict
    }

    private func resetGRPCProbe() {
        guard grpcTask != nil || nextGRPCProbe != nil else { return }
        grpcTask?.cancel()
        grpcTask = nil
        nextGRPCProbe = nil
        grpcObservation = nil
        grpcComparison = nil
        comparingGRPC = false
    }

    func compareGRPCExit() { startGRPCProbe(compare: true) }

    // Never await this worker in the guard loop. Enabling protection must be able
    // to start the actual path immediately, even when the other port is hung.
    private func startGRPCProbe(compare: Bool) {
        guard let endpoint = state.settings.grpcProbeEndpoint, !grpcPortConflict,
              let actual = transport, case .healthy = networkStatus, !comparingGRPC else { return }
        if compare {
            grpcTask?.cancel()
            comparingGRPC = true
            grpcComparison = nil
        } else {
            guard grpcTask == nil, nextGRPCProbe.map({ clock.now >= $0 }) ?? true else { return }
        }
        nextGRPCProbe = clock.now.advanced(by: .seconds(10))
        grpcTask = Task { [weak self, probes] in
            async let reference = compare ? probes.comparisonReference(on: actual) : nil
            let independent = await probes.inspectPair(on: .systemHTTPS(endpoint))
            let baseline = await reference
            guard !Task.isCancelled, let self else { return }
            self.grpcTask = nil
            self.comparingGRPC = false
            if self.observingGRPC {
                self.grpcObservation = GRPCProbeResult([independent])
            }
            if let baseline {
                self.grpcComparison = GRPCProbeResult([independent, baseline])
            } else {
                // The next scheduled observation can reflect a different upstream
                // even when the local listener and the country stayed the same.
                self.grpcComparison = nil
            }
        }
    }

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

    func navigateToGate(checkID: CheckID? = nil) {
        focusedCheckID = checkID
        activePage = .environmentGate
        focusRequestToken &+= 1
    }

    func navigateToOverview() {
        activePage = .overview
    }

    func followNotice(_ target: MoriDialogJumpTarget) {
        switch target {
        case .overview: navigateToOverview()
        case .environmentGate: navigateToGate(checkID: gatePresentation.currentIssue?.id)
        case .check(let id): navigateToGate(checkID: id)
        }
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
            invalidateAuditCache()
            record("已更新自定义 IP 信誉服务的密钥。", category: .policy, level: .info)
            return true
        } catch {
            let detail = (error as? StateStoreError)?.errorDescription ?? "请检查目录权限后重试。"
            showNotice(
                (error as? StateStoreError)?.errorDescription ?? "无法保存服务密钥，请检查目录权限后重试。",
                isError: true,
                dialog: MoriDialogContent(
                    tone: .fail,
                    icon: .error,
                    title: "无法保存服务密钥",
                    message: detail
                )
            )
            return false
        }
    }

    func clearCustomAPIKey() {
        do {
            try secretStore.clear()
            invalidateAuditCache()
            record("已清除自定义 IP 信誉服务的密钥。", category: .policy, level: .warn)
        } catch {
            showNotice(
                "无法清除服务密钥，请检查目录权限后重试。",
                isError: true,
                dialog: MoriDialogContent(
                    tone: .fail,
                    icon: .error,
                    title: "无法清除服务密钥",
                    message: "请检查目录权限后重试。"
                )
            )
        }
    }

    var networkStatus: LocalHealth {
        if case .unsafe = local { return local }
        return recent(localChecked, seconds: 8) ? local : .unknown("代理连接待检测")
    }

    var processStatus: ProcessHealth {
        recent(processChecked, seconds: 8) ? processHealth : .unknown("进程检查结果已过期，等待重新检测。")
    }

    var decision: Decision {
        if verifyingTransportSwitch { return auditReport.l1Decision }
        let connection = connectionDecision()
        if case .trip = connection { return connection }
        // HTTPS-only mode has no automatic UDP patrol to enforce a newly enabled rule.
        if usesManualUDP, let udp = auditReport.check(.leakWebRTCUDP), udp.isBlocking, udp.status == .fail {
            return .trip("\(udp.id.title)：\(udp.summary)")
        }
        return connection
    }

    private func connectionDecision(acceptCurrentIP: Bool = false, fallback: ExitObservation? = nil) -> Decision {
        let exitIsRecent = recent(exitChecked, seconds: 25)
        // The consistency pair already covers both primary sites. Check a parallel fallback
        // against the same fixed rules without replacing the displayed exit or Claude baseline.
        let observed = exitIsRecent ? (fallback.map(ExitHealth.known) ?? exit) : .unknown("出口待检测")
        return MoriPolicy.evaluate(settings: state.settings, local: networkStatus, exit: observed,
                                   processes: processStatus, previousIP: acceptCurrentIP ? nil : state.lastIP,
                                   consistency: exitIsRecent ? lastAuditSnapshot.consistency : nil,
                                   now: Date())
    }

    var detectionTimeText: String {
        if auditRunning || checking || validating { return "正在检测…" }
        if let lastFullAuditAt {
            let time = Self.detectionTimeFormat.string(from: lastFullAuditAt)
            return "上次检测 \(time)" + (auditStale ? " · 建议重新检测" : "")
        }
        guard localChecked != nil else { return "待检测" }
        let time = Self.detectionTimeFormat.string(from: auditReport.completedAt)
        return "快速检查 \(time)"
    }

    private static let detectionTimeFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "HH:mm:ss"
        return format
    }()

    var protectionStatusDescription: String {
        if state.lockedReason != nil { return "保护已锁定" }
        return state.enabled ? "正在后台监测" : "仅监测，不停止 Claude"
    }

    var displayedHistory: [ExitHistoryEntry] {
        ExitHistoryStore.displayedEntries(from: exitHistory)
    }

    var distinctIPCount48h: Int {
        ExitHistoryStore.distinctIPCount(in: exitHistory, including: currentObservation?.ip)
    }

    var currentObservation: ExitObservation? {
        guard recent(exitChecked, seconds: 25), case .known(let result) = exit,
              result.isFresh(at: Date()) else { return nil }
        return result
    }

    var desktopInstallationText: String {
        guard let desktopAvailable else { return "正在查找…" }
        return desktopAvailable ? "已找到" : "未找到"
    }

    var cliInstallationText: String {
        guard let cliAvailable else { return "正在查找…" }
        return cliAvailable ? "已找到" : "未找到"
    }

    var hasConfirmedL2Block: Bool {
        state.lockedReason == nil && decision.mayLaunch && !launchBlockers.isEmpty
    }

    var gatePresentation: GatePresentation {
        // A write/repair failure on this same row is itself actionable.
        GatePresentation(report: auditReport, lockReason: savingError == nil && !needsRepair ? state.lockedReason : nil,
                         reputationEnabled: state.settings.auditPolicy.providerKind != .disabled,
                         processSampled: recent(processChecked, seconds: 8))
    }

    private var launchBlockers: [AuditCheckResult] {
        auditReport.confirmedBlockingFailures
    }

    var l2BlockReason: String? {
        guard hasConfirmedL2Block else { return nil }
        if auditReport.isCompleteL2 {
            if case .wait(let reason) = auditReport.l2Decision { return reason }
            if case .trip(let reason) = auditReport.l2Decision { return reason }
        }
        if let blocker = launchBlockers.first {
            return "\(blocker.id.title)：\(blocker.summary)"
        }
        return nil
    }

    var canLaunchManaged: Bool {
        guard writer != nil, state.enabled, state.lockedReason == nil, savingError == nil,
              !verifyingTransportSwitch, !checking, !stopping, !validating else { return false }
        guard decision.mayLaunch else { return false }
        if auditReport.isCompleteL2 {
            return auditReport.l2Decision.mayLaunch
        }
        return launchBlockers.isEmpty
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
            return .warning(max(1, gatePresentation.attention.count))
        }
        let issues = gatePresentation.reminderCount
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
        enterEnvironmentGateTab()
    }

    private func makeAuditBaseSnapshot(ignoreLockForRecovery: Bool = false) -> AuditObservationSnapshot {
        var snapshot = lastAuditSnapshot
        snapshot.blockingOnly = true
        snapshot.now = Date()
        snapshot.configFingerprint = currentConfigFingerprint
        snapshot.local = networkStatus
        snapshot.transport = transport
        snapshot.udpTransport = udpTransport
        snapshot.lastConfirmedTransport = lastConfirmedTransport
        snapshot.verifyingTransportSwitch = verifyingTransportSwitch
        if recent(exitChecked, seconds: 25) {
            snapshot.exit = exit
        } else {
            snapshot.exit = .unknown("出口待检测")
            snapshot.consistency = nil
        }
        snapshot.confirmCurrentIPAsBaselineForRecovery = ignoreLockForRecovery
        snapshot.consecutiveEcosystemFailures = consecutiveEcosystemFailures
        snapshot.previousIP = state.settings.auditPolicy.configurableAction(for: .egressIPChurn) == .warn
            ? previousIPForSample ?? state.lastIP : state.lastIP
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

    private static let lockTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    func showNotice(_ message: String, isError: Bool = false, dialog: MoriDialogContent? = nil) {
        if message.isEmpty {
            noticeDialog = nil
        } else {
            noticeDialog = dialog ?? Self.fallbackNoticeDialog(message: message, isError: isError)
        }
        noticeIsError = isError
        notice = message
    }

    func clearNotice() {
        showNotice("")
    }

    private static func fallbackNoticeDialog(message: String, isError: Bool) -> MoriDialogContent {
        if message == "设置已保存" {
            return MoriDialogContent(
                tone: .pass,
                icon: .checkmark,
                title: "设置已保存",
                message: "正在重新检测出口。已有锁定仍需手动解锁。"
            )
        }
        if message == "检查通过，已解锁" {
            return MoriDialogContent(
                tone: .pass,
                icon: .checkmark,
                title: "检查通过，已解锁",
                message: "现在可以正常启动 Claude。"
            )
        }
        if let separator = message.range(of: "：") {
            let head = String(message[..<separator.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let tail = String(message[separator.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !head.isEmpty, !tail.isEmpty {
                return MoriDialogContent(
                    tone: isError ? .fail : .pass,
                    icon: isError ? .error : .checkmark,
                    title: head,
                    message: tail
                )
            }
        }
        return MoriDialogContent(
            tone: isError ? .fail : .pass,
            icon: isError ? .error : .checkmark,
            title: isError ? "操作未完成" : message,
            message: isError ? message : ""
        )
    }

    func record(_ text: String, category: MoriEventCategory = .audit, level: MoriEventLevel = .info) {
        guard events.first?.text != text else { return }
        events.insert(MoriEvent(text: String(text.prefix(512)), category: category, level: level), at: 0)
        if events.count > 200 { events.removeLast(events.count - 200) }
        if let writer, !needsRepair, canWriteEvents { journal.submit(events, writer: writer) }
    }

    private func writeFailed(_ error: Error) {
        let message = (error as? StateStoreError)?.errorDescription ?? "保护状态保存失败，请检查磁盘空间和目录权限后重试。"
        savingError = message
        if state.lockedReason == nil {
            cancelTransportVerification()
            lastConfirmedTransport = transport
            state.lockedReason = "保护状态无法保存，Claude 暂时无法启动。"
            revision += 1
            scheduleStop()
        }
        showNotice(
            message,
            isError: true,
            dialog: MoriDialogContent(
                tone: .fail,
                icon: .error,
                title: "无法保存保护状态",
                message: message
            )
        )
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

    private func invalidateProbeCache(udpOnly: Bool = false) {
        let previous = cacheInvalidation
        cacheInvalidation = Task { [auditRunner] in
            await previous?.value
            if udpOnly { await auditRunner.invalidateUDPCache() }
            else { await auditRunner.invalidateCache() }
        }
    }

    private func invalidateAuditCache(exitChanged: Bool = false) {
        auditRevision += 1
        auditStale = true
        var fresh = AuditObservationSnapshot()
        fresh.lastManualUDPTest = lastAuditSnapshot.lastManualUDPTest
        if exitChanged {
            fresh.mergeLocalObservations(from: lastAuditSnapshot)
            fresh.manualResults = lastAuditSnapshot.manualResults.filter { $0.key.frequencyTier == .f3 }
            nextPatrol = nextPatrol.filter { $0.key.frequencyTier == .f3 }
        } else {
            nextPatrol.removeAll()
            lastSampledIP = nil
        }
        lastAuditSnapshot = fresh
        consecutiveEcosystemFailures = 0
        invalidateProbeCache()
        schedulePatrol()
        syncLiveAuditReport()
    }

    func didWake() {
        cancelTransportVerification()
        processGeneration += 1
        revision += 1
        pathRevision += 1
        transport = nil
        udpTransport = nil
        lastAuditSnapshot.invalidateUDPPath()
        localChecked = nil
        exitChecked = nil
        processChecked = nil
        nextExit = nil
        local = .unknown("系统刚刚唤醒，重新检测代理。")
        exit = .unknown("系统刚刚唤醒，重新检测出口。")
        processHealth = .unknown("系统刚刚唤醒，重新检查受保护进程。")
        cancelAudit()
        invalidateAuditCache()
        record("系统已唤醒，正在重新检测环境。", category: .audit, level: .warn)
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
        let pathChanged = transport != connection.transport
        let udpChanged = udpTransport != connection.udpTransport
        if pathChanged || udpChanged { lastAuditSnapshot.invalidateUDPPath() }
        if udpChanged { udpTransport = connection.udpTransport }
        if pathChanged {
            pathRevision += 1
            // Keep the verification requirement even if the path flips back to the old baseline.
            transportVerifyTask?.cancel()
            transportVerifyTask = nil
            transport = connection.transport
            exitChecked = nil
            exit = .unknown("网络连接已变化，等待新的出口检测。")
            nextExit = nil
        }
        let previous = local
        local = connection.health
        localChecked = sampled
        if case .unsafe(let reason) = connection.health, state.enabled {
            trip(reason)
        } else if let path = connection.transport {
            if let baseline = lastConfirmedTransport, path.requiresProcessRestart(after: baseline) || verifyingTransportSwitch {
                if !state.enabled || state.lockedReason != nil {
                    cancelTransportVerification()
                    lastConfirmedTransport = path
                    scheduleStop()
                } else if !cachedTargets.isEmpty || !associated.isEmpty || (processStatus.count ?? 0) > 0 {
                    trip(Self.transportSwitchLock)
                } else if transportVerifyTask == nil {
                    startTransportVerification(to: path)
                }
            } else {
                lastConfirmedTransport = path
            }
        }
        if previous != local {
            let level: MoriEventLevel
            switch local {
            case .healthy: level = .pass
            case .unsafe: level = .fail
            case .unknown: level = .warn
            }
            record("网络检查：\(local.summary)", category: .audit, level: level)
        }
        if pathChanged {
            invalidateAuditCache()
        } else {
            if udpChanged {
                // A TUN toggle with the same HTTPS endpoint only invalidates UDP evidence.
                auditRevision += 1
                invalidateProbeCache(udpOnly: true)
                nextPatrol.removeValue(forKey: .leakWebRTCUDP)
                schedulePatrol()
            }
            syncLiveAuditReport()
        }
    }

    private func cancelTransportVerification() {
        transportVerifyTask?.cancel()
        transportVerifyTask = nil
        verifyingTransportSwitch = false
    }

    private func startTransportVerification(to path: NetworkTransport) {
        verifyingTransportSwitch = true
        let version = revision
        let pathVersion = pathRevision
        // A scan begun while the network probe was in flight can still describe the old path.
        let boundary = clock.now
        transportVerifyTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let fresh = await self?.sampleProcesses(after: boundary)
            guard !Task.isCancelled, let self else { return }
            self.transportVerifyTask = nil
            guard self.pathRevision == pathVersion, self.transport == path,
                  self.state.enabled, self.state.lockedReason == nil else { return }
            guard self.revision == version else {
                self.startTransportVerification(to: path)
                return
            }
            self.verifyingTransportSwitch = false
            self.lastConfirmedTransport = path
            guard fresh == true, self.processStatus == .healthy(count: 0),
                  self.cachedTargets.isEmpty, self.associated.isEmpty else {
                self.trip(Self.transportSwitchLock)
                return
            }
            self.record("系统代理已切换，当前未运行 Claude，正在重新检测出口。", category: .audit, level: .info)
            self.syncLiveAuditReport()
            await self.refreshExit(after: boundary)
        }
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

    private func invalidateExitProbes() {
        exitRetryPending = false
        resetGRPCProbe()
        guard let obsolete = exitWork else { return }
        exitWork = nil
        checking = false
        obsolete.cancel()
    }

    func refreshExit(after boundary: ContinuousClock.Instant? = nil) async { _ = await sampleExit(after: boundary) }

    private func sampleExit(after boundary: Instant? = nil) async -> Bool {
        let version = revision
        let pathVersion = pathRevision
        if let work = exitWork {
            let ok = await work.value()
            // A completed sample may itself have tripped protection while we waited.
            guard revision == version, pathRevision == pathVersion else { return false }
            if boundary.map({ work.start >= $0 }) ?? true { return ok }
            if exitWork === work { return false }
            return await sampleExit(after: boundary)
        }
        guard let path = transport, recent(localChecked, seconds: 8) else { return false }
        let retrying = exitRetryPending
        let start = clock.now
        checking = true
        let limit: Duration = .seconds(18)
        let work = Sample(start: start, limit: limit) { [weak self, probes] in
            let isCurrent = { @MainActor [weak self] in
                !Task.isCancelled && self?.revision == version && self?.pathRevision == pathVersion
            }
            guard isCurrent() else { return false }
            let inspector = EgressConsistencyInspector(transport: path)
            let fallback: @MainActor () async -> ExitHealth? = {
                guard isCurrent() else { return nil }
                if let probe = probes.exit { return await probe(path) }
                return await inspector.inspectFallbackExit()
            }
            // On the retry all three sources can time out in parallel. They still form one sample.
            async let earlyFallback = retrying ? fallback() : nil
            let consistency: EgressConsistencyObservation?
            if probes.runtimeConsistency != nil || probes.exit == nil {
                consistency = await probes.inspectPair(on: path)
            } else {
                consistency = nil
            }
            guard isCurrent() else { return false }
            let primary = consistency?.claude.value ?? consistency?.cloudflare.value
            let retryFallback: ExitHealth?
            // A primary violation can go straight to path revalidation and enforcement.
            // Waiting for the backup here could delay an already confirmed stop.
            if retrying, let primary, let self,
               case .trip = MoriPolicy.evaluate(settings: self.state.settings, local: self.networkStatus,
                                                exit: .known(primary), previousIP: self.state.lastIP,
                                                consistency: consistency) {
                retryFallback = nil
            } else {
                retryFallback = await earlyFallback
            }
            let result: ExitHealth
            if let primary {
                result = .known(primary)
            } else if let retryFallback {
                result = retryFallback
            } else if let backup = await fallback() {
                result = backup
            } else {
                return false
            }
            guard let self, isCurrent() else { return false }
            let received = self.clock.now
            let fresh = await self.sampleLocal(after: received)
            guard isCurrent() else { return false }
            // Detach before publishing. A confirmed violation can itself advance the revision.
            self.exitWork = nil
            defer { self.checking = false }
            guard fresh, self.transport == path else { return false }
            // Sample releases its waiters at the deadline, but its worker can still finish later.
            if case .unknown = result, self.clock.now >= start.advanced(by: limit) { return false }
            let domesticIP = self.lastAuditSnapshot.consistency?.domesticIP
            let hadReputationExit = self.patrolPrerequisitesReady(for: .ipTrustScore)
            self.exit = result
            self.exitChecked = received
            self.nextExit = start.advanced(by: .seconds(10))
            // A fallback source still establishes fixed country, restriction and pin violations.
            // Only comparable Claude samples establish or change the churn baseline.
            let claudeExit = consistency?.claude.value.flatMap { $0.isFresh(at: Date()) ? $0 : nil }
            let sampledIP = consistency == nil ? self.currentObservation?.ip : claudeExit?.ip
            // A newer guard result supersedes both displayed and in-flight comparisons.
            if self.comparingGRPC || self.grpcComparison != nil,
               sampledIP == nil || self.lastSampledIP != sampledIP ||
               consistency?.cloudflare.value?.ip != sampledIP || consistency?.cloudflare.value?.country != claudeExit?.country {
                self.resetGRPCProbe()
            }
            if self.lastSampledIP != sampledIP {
                self.lastSampledIP = sampledIP
                self.lastAuditSnapshot.noteUDPReferenceExit(sampledIP)
                self.invalidateAuditCache(exitChanged: true)
            } else if !hadReputationExit, sampledIP != nil {
                self.schedulePatrol()
            }
            if let consistency {
                self.lastAuditSnapshot.consistency = EgressConsistencyObservation(
                    cloudflare: consistency.cloudflare, claude: consistency.claude,
                    domesticIP: consistency.domesticIP ?? domesticIP, primarySource: consistency.primarySource
                )
                self.lastAuditSnapshot.inspectedChecks.formUnion([.egressCountry, .egressRestricted, .egressIPPin, .egressConsistency, .egressIPChurn])
                self.lastAuditSnapshot.timedOutChecks.remove(.egressConsistency)
            }
            self.enforceExitSample(retryFallback: retryFallback)
            if let observation = claudeExit {
                self.previousIPForSample = self.state.lastIP
                if self.state.lockedReason == nil, self.state.lastIP != observation.ip,
                   self.state.lastIP == nil || self.state.settings.auditPolicy.configurableAction(for: .egressIPChurn) == .warn {
                    if self.state.lastIP != nil {
                        self.record("出口 IP 发生变化，当前地区 \(observation.country)。", category: .audit, level: .warn)
                    }
                    self.state.lastIP = observation.ip
                    self.saveObservation()
                }
                self.recordExitHistory(ip: observation.ip, country: observation.country, city: "")
                let entry = "已检测到出口地区 \(observation.country)。"
                if !self.events.prefix(5).contains(where: { $0.text == entry }) {
                    self.record(entry, category: .audit, level: .info)
                }
            }
            self.syncLiveAuditReport()
            return true
        }
        exitWork = work
        return await work.value()
    }

    private func enforceExitSample(retryFallback: ExitHealth?) {
        let extra: ExitObservation?
        if case .known(let observation) = retryFallback { extra = observation } else { extra = nil }
        // Re-observing a new IP while locked must not trip again and invalidate
        // an in-flight full audit. Only recover() can commit the new baseline.
        if case .trip(let reason) = connectionDecision(acceptCurrentIP: state.lockedReason != nil, fallback: extra) {
            trip(reason)
            return
        }
        guard case .unknown(let reason) = exit else {
            exitRetryPending = false
            return
        }
        if !state.enabled || state.lockedReason != nil {
            record(reason, category: .audit, level: .warn)
        } else if exitRetryPending {
            trip("连续 2 次出口检测失败，\(reason)")
        } else {
            exitRetryPending = true
            record("出口检测失败（1/2），正在复测。\(reason)", category: .audit, level: .warn)
        }
    }

    // MARK: - Unified Environment Gate Execution (Cold-Start & Full L2)

    func runColdStartLocalAudit() async {
        let gen = auditGeneration
        let rev = auditRevision
        let startExitCheck = exitChecked
        let targets = state.settings.auditPolicy.activeBlockingConfigurableChecks.filter { $0.frequencyTier == .f3 }
        await cacheInvalidation?.value
        let output = await auditRunner.runTargetedChecks(targets, settings: state.settings,
                                                        baseSnapshot: makeAuditBaseSnapshot(), installations: latestInstallations)
        guard auditGeneration == gen, auditRevision == rev, !Task.isCancelled else { return }
        _ = publishAudit(output, targets: targets, startExitCheck: startExitCheck, sampleStarted: clock.now)
    }

    /// One timer serves the 60-second local inspections and the individual heavy-probe TTLs.
    /// Exit sampling already supplies both dynamic F4 rules without a second network request.
    private func schedulePatrol() {
        patrolTask?.cancel()
        patrolTask = nil
        guard state.enabled, state.lockedReason == nil, !validating, !auditRunning else { return }
        let targets = state.settings.auditPolicy.activeBlockingConfigurableChecks.filter {
            ($0.frequencyTier == .f3 || $0.probeTTL != nil) && patrolPrerequisitesReady(for: $0)
        }
        let now = clock.now
        guard let next = targets.map({ nextPatrol[$0] ?? now }).min() else { return }
        patrolTask = Task { [weak self] in
            do { try await Task.sleep(until: next, clock: .continuous) } catch { return }
            await self?.runPatrol(targets)
        }
    }

    private func patrolPrerequisitesReady(for id: CheckID) -> Bool {
        switch id {
        case .ipTrustScore, .ipRiskFlags, .ipNetworkType:
            return transport != nil && recent(exitChecked, seconds: 25) && lastSampledIP != nil
        case .leakWebRTCUDP:
            if case .tunnel = udpTransport { return true }
            return false
        case .egressEcosystem, .leakDNS:
            return transport != nil
        default:
            return true
        }
    }

    private func runPatrol(_ targets: Set<CheckID>) async {
        let now = clock.now
        let due = targets.filter { (nextPatrol[$0] ?? now) <= now && patrolPrerequisitesReady(for: $0) }
        guard !due.isEmpty else { schedulePatrol(); return }
        let rev = auditRevision
        let version = revision
        let startExitCheck = exitChecked
        await cacheInvalidation?.value
        guard !Task.isCancelled else { return }
        let output = await auditRunner.runTargetedChecks(due, settings: state.settings, baseSnapshot: makeAuditBaseSnapshot(),
                                                        apiKey: currentAPIKey, installations: latestInstallations)
        guard !Task.isCancelled, rev == auditRevision, version == revision, state.enabled, state.lockedReason == nil else { return }
        _ = publishAudit(output, targets: due, startExitCheck: startExitCheck, sampleStarted: now)
        schedulePatrol()
    }

    func enterEnvironmentGateTab() {
        guard !auditRunning, !validating else { return }
        startFullAudit(forceRefresh: false)
    }

    func startFullAudit(forceRefresh: Bool = true) {
        startAudit(forceRefresh: forceRefresh, udpOnly: false)
    }

    private func startAudit(forceRefresh: Bool, udpOnly: Bool) {
        guard !validating else { return }
        let requestedPath = udpTransport
        cancelAudit()
        auditGeneration += 1
        let gen = auditGeneration
        patrolTask?.cancel()
        auditRunning = true
        auditTask = Task { [weak self] in
            guard let self else { return }
            let localReady = await self.sampleLocal()
            if !udpOnly { _ = await self.sampleProcesses() }
            if self.transport != nil && (!udpOnly || self.lastAuditSnapshot.consistency?.claude.value?.isFresh(at: Date()) != true) {
                _ = await self.sampleExit()
            }
            await self.cacheInvalidation?.value
            guard self.auditGeneration == gen, !Task.isCancelled else { return }
            if udpOnly && (!localReady || self.udpTransport != requestedPath) {
                self.auditRunning = false
                self.schedulePatrol()
                self.showNotice("网络连接已变化，请确认后再手动测试 UDP。", isError: true)
                return
            }
            let startRevision = self.revision
            let startPathRevision = self.pathRevision
            let startAuditRevision = self.auditRevision
            let startFingerprint = self.currentConfigFingerprint
            let startExitIP = self.currentObservation?.ip
            let startExitCheck = self.exitChecked
            let started = self.clock.now
            let targets: Set<CheckID> = udpOnly ? [.leakWebRTCUDP] : Set(CheckID.allCases)
            let output = await self.auditRunner.runTargetedChecks(
                targets,
                settings: self.state.settings,
                baseSnapshot: self.makeAuditBaseSnapshot(),
                apiKey: self.currentAPIKey,
                installations: self.latestInstallations,
                forceRefresh: forceRefresh,
                forceSTUN: udpOnly
            )
            guard self.auditGeneration == gen, !Task.isCancelled else { return }
            self.auditRunning = false
            defer { self.schedulePatrol() }
            guard self.revision == startRevision,
                  self.pathRevision == startPathRevision,
                  self.auditRevision == startAuditRevision,
                  self.currentConfigFingerprint == startFingerprint,
                  self.currentObservation?.ip == startExitIP else {
                self.auditStale = true
                self.syncLiveAuditReport()
                return
            }
            guard let report = self.publishAudit(output, targets: targets, startExitCheck: startExitCheck, sampleStarted: started) else { return }
            self.auditRevision += 1
            if udpOnly { return }
            self.lastFullAuditAt = Date()
            if let ip = report.exitIP, let country = report.exitCountry {
                let city = report.check(.ipNetworkType)?.metadata["city"] ?? ""
                self.recordExitHistory(ip: ip, country: country, city: city)
            }
            let presentation = self.gatePresentation
            let level: MoriEventLevel = presentation.awaitingManualUnlock ? .warn
                : report.blockingFailures.isEmpty ? (presentation.attention.isEmpty ? .pass : .warn) : .fail
            let issue = presentation.currentIssue.map { " · 先检查「\($0.id.title)」" } ?? ""
            let reminders = presentation.reminderCount > 0 ? " · \(presentation.reminderCount) 项提醒" : ""
            self.record(
                "环境检测完成，\(presentation.blockingSummary)\(issue)\(reminders)",
                category: .audit,
                level: level
            )
        }
    }

    private func publishAudit(_ output: GateAuditRunner.RunOutput, targets: Set<CheckID>, startExitCheck: Instant?, sampleStarted: Instant,
                              ignoreLockForRecovery: Bool = false) -> AuditReport? {
        let now = clock.now
        let live = makeAuditBaseSnapshot(ignoreLockForRecovery: ignoreLockForRecovery)
        let routeFailure = targets.contains(.egressCountry) ? output.report.checks.first {
            ($0.id.frequencyTier == .f2 || $0.id == .egressConsistency || $0.id == .egressIPChurn) && $0.isBlocking && $0.status == .fail
        } : nil
        if targets.contains(.egressCountry), exitChecked != startExitCheck,
           output.snapshot.consistency?.claude.value?.ip != live.consistency?.claude.value?.ip {
            // Keep the newer exit and its own evidence. No TTL or debounce can be earned by a different exit.
            lastAuditSnapshot.mergeLocalObservations(from: output.snapshot)
            lastAuditSnapshot.useBrowserForLocalChecks = false
            auditStale = true
            syncLiveAuditReport()
            let localFailure = output.report.checks.first {
                ($0.id.frequencyTier == .f3 || $0.id == .fpHostDevice || $0.id == .fpBrowserRender) &&
                    $0.isBlocking && $0.status == .fail && !output.snapshot.cachedChecks.contains($0.id)
            }
            if let failure = routeFailure ?? localFailure {
                trip(failure.id.isHard ? failure.summary : "\(failure.id.title)：\(failure.summary)")
            }
            return nil
        }
        let ecosystemRecheck = nextPatrol[.egressEcosystem]
        for id in targets where (id.frequencyTier == .f3 || id.probeTTL != nil) && patrolPrerequisitesReady(for: id) {
            if let sampledAt = output.cachedSampleDates[id], let ttl = id.probeTTL {
                let remaining = max(0, sampledAt.addingTimeInterval(ttl).timeIntervalSinceNow)
                nextPatrol[id] = now.advanced(by: .seconds(remaining))
            } else {
                nextPatrol[id] = now.advanced(by: .seconds(id.probeTTL ?? 60))
            }
        }
        if state.enabled, state.settings.auditPolicy.configurableAction(for: .egressEcosystem) == .block,
           targets.contains(.egressEcosystem), !output.snapshot.cachedChecks.contains(.egressEcosystem) {
            if output.report.check(.egressEcosystem)?.status == .fail {
                if consecutiveEcosystemFailures == 0 {
                    consecutiveEcosystemFailures = 1
                    nextPatrol[.egressEcosystem] = now.advanced(by: .seconds(5))
                } else if let ecosystemRecheck, sampleStarted < ecosystemRecheck {
                    nextPatrol[.egressEcosystem] = ecosystemRecheck
                } else {
                    consecutiveEcosystemFailures = 2
                }
            } else {
                consecutiveEcosystemFailures = 0
            }
        }

        var snapshot = output.snapshot
        snapshot.consecutiveEcosystemFailures = consecutiveEcosystemFailures
        // Keep the latest F1/F2 observations during a long probe. A separately sampled
        // pair in a manual audit can itself establish a confirmed fixed-rule violation.
        if exitChecked != startExitCheck && routeFailure == nil {
            snapshot.consistency = live.consistency
            snapshot.exit = live.exit
            snapshot.timedOutChecks.remove(.egressConsistency)
        }
        snapshot.now = Date()
        snapshot.local = live.local
        snapshot.transport = live.transport
        snapshot.udpTransport = live.udpTransport
        snapshot.lastConfirmedTransport = live.lastConfirmedTransport
        snapshot.verifyingTransportSwitch = live.verifyingTransportSwitch
        snapshot.processes = live.processes
        snapshot.statePermit = live.statePermit
        snapshot.previousIP = live.previousIP
        snapshot.confirmCurrentIPAsBaselineForRecovery = ignoreLockForRecovery
        let report = AuditEvaluator.evaluate(settings: state.settings, snapshot: snapshot, ignoreLockForRecovery: ignoreLockForRecovery)
        snapshot.confirmCurrentIPAsBaselineForRecovery = false
        lastAuditSnapshot = snapshot
        auditReport = report
        if targets != [.leakWebRTCUDP] { auditStale = false }
        if case .trip(let reason) = report.l1Decision { trip(reason) }
        return report
    }

    func runForcedSTUNProbe() {
        guard usesManualUDP, !auditRunning else { return }
        startAudit(forceRefresh: false, udpOnly: true)
    }

    func cancelAudit() {
        auditGeneration += 1
        auditTask?.cancel()
        auditTask = nil
        browserProbe.cancel()
        if auditRunning {
            auditRunning = false
            schedulePatrol()
        }
    }

    func updateCheckAction(_ action: ConfigurableAction, for id: CheckID) {
        var policy = state.settings.auditPolicy
        guard action != policy.configurableAction(for: id), policy.setAction(action, for: id) else { return }
        applyAuditPolicy(policy, message: "已将「\(id.title)」设为\(action.label)。")
    }

    func resetAuditPolicyToDefault() {
        var policy = state.settings.auditPolicy
        guard !policy.isDefaultPolicy else { return }
        policy.resetActionsToDefault()
        applyAuditPolicy(policy, message: "已恢复默认阻断与告警策略。")
    }

    private func applyAuditPolicy(_ policy: AuditPolicyConfig, message: String) {
        var candidate = state
        candidate.settings.auditPolicy = policy
        guard commit(candidate) else { return }
        revision += 1
        auditRevision += 1
        cancelAudit()
        nextPatrol.removeAll()
        consecutiveEcosystemFailures = 0
        syncLiveAuditReport()
        if case .trip(let reason) = decision { trip(reason) }
        schedulePatrol()
        record(message, category: .policy, level: .info)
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
            exitHistoryError = "无法保存出口记录，请检查磁盘空间和目录权限"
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
            exitHistoryError = "无法清空出口记录，请检查目录权限后重试"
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
        cancelTransportVerification()
        lastConfirmedTransport = transport
        revision += 1
        guard state.lockedReason == nil else { scheduleStop(); return }
        patrolTask?.cancel()
        state.lockedReason = reason
        scheduleStop()
        saveObservation()
        let lockNote = "\(Self.lockTimeFormatter.string(from: Date())) 锁定"
        showNotice(
            "保护已锁定：\(reason)",
            isError: true,
            dialog: MoriDialogContent(
                tone: .fail,
                icon: .lock,
                title: "保护已锁定",
                message: "解锁前不能启动 Claude。处理下方问题后，点击「检查并解锁」。",
                callout: reason,
                calloutTone: .fail,
                footerNote: lockNote,
                primaryActionTitle: "知道了",
                primaryActionVariant: .danger,
                secondaryActionTitle: "查看详情",
                jumpTarget: .environmentGate
            )
        )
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
            self.record(result.summary, category: .process, level: level)
        }
    }

    func enableProtection() {
        guard writer != nil, !needsRepair, savingError == nil, state.settings.validationError == nil else {
            let detail = savingError ?? state.settings.validationError ?? "请先修复并保存设置。"
            showNotice(
                detail,
                isError: true,
                dialog: MoriDialogContent(
                    tone: .fail,
                    icon: .error,
                    title: "暂无法启用保护",
                    message: detail
                )
            )
            return
        }
        var candidate = state
        candidate.enabled = true
        candidate.observe(decision)
        guard commit(candidate) else { return }
        revision += 1
        scheduleStop()
        nextPatrol.removeAll()
        schedulePatrol()
        record("已启用保护", category: .policy, level: .pass)
        recheck()
    }

    func pauseProtection() {
        cancelTransportVerification()
        lastConfirmedTransport = transport
        revision += 1
        revokeStop()
        state.enabled = false
        consecutiveEcosystemFailures = 0
        schedulePatrol()
        if commit(state) { record("已暂停保护，已有锁定保持不变", category: .policy, level: .warn) }
        syncLiveAuditReport()
    }

    @discardableResult
    func saveSettings(_ settings: MoriSettings, customAPIKey: String? = nil) -> Bool {
        if let error = settings.validationError {
            showNotice(
                error,
                isError: true,
                dialog: MoriDialogContent(
                    tone: .fail,
                    icon: .error,
                    title: "无法保存设置",
                    message: error
                )
            )
            return false
        }
        let old = state.settings
        var candidate = state
        candidate.settings = settings
        // Changing only the observation port must not cancel a stop, a retry or a launch permit.
        if !needsRepair, customAPIKey == nil, old.grpcProbePort != settings.grpcProbePort,
           old.gateSettings == settings.gateSettings {
            guard commit(candidate) else { return false }
            resetGRPCProbe()
            if !state.enabled { nextExit = nil }
            showNotice("设置已保存", dialog: MoriDialogContent(
                tone: .pass, icon: .checkmark, title: "设置已保存",
                message: "已更新独立检测设置。保护始终检查 Claude 实际使用的网络路径。"
            ))
            return true
        }
        guard commitSettings(candidate, customAPIKey: customAPIKey) else { return false }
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
        processHealth = .unknown("设置已更新，正在重新检测进程")
        exit = .unknown("设置已更新，正在重新检测出口")
        invalidateAuditCache()
        showNotice(
            "设置已保存",
            dialog: MoriDialogContent(
                tone: .pass,
                icon: .checkmark,
                title: "设置已保存",
                message: "正在重新检测出口。已有锁定仍需手动解锁。"
            )
        )
        record(notice, category: .policy, level: .info)
        recheck()
        return true
    }

    private func commitSettings(_ candidate: ProtectionState, customAPIKey: String?) -> Bool {
        var stateSaveError: String?
        func saveState() -> Bool {
            revokeStop()
            guard commit(candidate, repair: true) else {
                let message = savingError ?? "无法写入配置文件。请检查目录权限后重试。"
                stateSaveError = message
                showNotice(
                    message,
                    isError: true,
                    dialog: MoriDialogContent(
                        tone: .fail,
                        icon: .error,
                        title: "无法保存设置",
                        message: message
                    )
                )
                scheduleStop()
                return false
            }
            return true
        }

        guard let customAPIKey else { return saveState() }
        do {
            let saved = try secretStore.saveKey(customAPIKey,
                                               for: candidate.settings.auditPolicy.customReputationURL,
                                               committingSettings: saveState)
            if saved {
                record("已更新自定义 IP 信誉服务的密钥。", category: .policy, level: .info)
            } else {
                syncLiveAuditReport()
            }
            return saved
        } catch {
            if let stateSaveError {
                showNotice(
                    "\(stateSaveError)\n设置未保存，原服务密钥也未能恢复。请重新输入密钥后再保存。",
                    isError: true,
                    dialog: MoriDialogContent(
                        tone: .fail,
                        icon: .error,
                        title: "无法保存服务密钥",
                        message: "设置未保存，原服务密钥也未能恢复。请重新输入密钥后再保存。",
                        callout: stateSaveError,
                        calloutTone: .fail
                    )
                )
            } else {
                let detail = (error as? StateStoreError)?.errorDescription ?? "请检查目录权限后重试。"
                showNotice(
                    (error as? StateStoreError)?.errorDescription ?? "无法保存服务密钥，请检查目录权限后重试。",
                    isError: true,
                    dialog: MoriDialogContent(
                        tone: .fail,
                        icon: .error,
                        title: "无法保存服务密钥",
                        message: detail
                    )
                )
            }
            return false
        }
    }

    func recheck() {
        Task { [weak self] in await self?.refreshLocal(); await self?.refreshExit() }
        Task { [weak self] in _ = await self?.sampleProcesses() }
    }

    private func freshCheck(ignoreLockForRecovery: Bool = false) async -> Decision {
        guard writer != nil, savingError == nil, !validating, !verifyingTransportSwitch else { return .wait("暂时无法完成保护检查，请稍后重试。") }
        validating = true
        defer { validating = false; schedulePatrol() }
        patrolTask?.cancel()
        // Cancel any background UI audit so single-instance browserProbe cannot race with launch gate L2 probes.
        cancelAudit()
        let version = revision
        let start = clock.now
        guard await sampleLocal(after: start), revision == version, !verifyingTransportSwitch else { return .wait("网络连接或保护状态已变化。") }
        let path = pathRevision
        async let observation = sampleExit(after: clock.now)
        var inventoryFresh = await sampleProcesses(after: start)
        let active = state.settings.auditPolicy.activeBlockingConfigurableChecks
        // Local rules can confirm a violation independently while the required exits are sampled.
        let localTargets = active.filter { $0.frequencyTier == .f3 }
        var localSnapshot: AuditObservationSnapshot?
        if inventoryFresh, version == revision, !localTargets.isEmpty {
            let localOutput = await auditRunner.runTargetedChecks(localTargets, settings: state.settings,
                                                                 baseSnapshot: makeAuditBaseSnapshot(), installations: latestInstallations)
            guard version == revision, path == pathRevision else { return .wait("网络连接或保护状态已变化。") }
            localSnapshot = localOutput.snapshot
            let failure = localOutput.report.checks.first { localTargets.contains($0.id) && $0.isBlocking && $0.status == .fail }
            // Recovery may end before the exit is known. Keep the freshly rechecked local rows in that case too.
            if ignoreLockForRecovery || failure != nil {
                lastAuditSnapshot.mergeLocalObservations(from: localOutput.snapshot)
                lastAuditSnapshot.useBrowserForLocalChecks = false
            }
            if let failure {
                let reason = "\(failure.id.title)：\(failure.summary)"
                if state.lockedReason == nil { trip(reason) }
                syncLiveAuditReport()
                return .trip(reason)
            }
        }
        let exitFresh = await observation
        if inventoryFresh, exitFresh, version == revision, !recent(processChecked, seconds: 8) {
            inventoryFresh = await sampleProcesses(after: clock.now)
        }
        if let write = pendingSave, !(await write.value()) { return .wait("保护状态尚未成功保存。") }
        guard inventoryFresh, exitFresh, version == revision, path == pathRevision, savingError == nil else {
            return .wait("本次检查未完成或保护状态已变化，请重试。")
        }
        let l1 = connectionDecision(acceptCurrentIP: ignoreLockForRecovery)
        guard l1.mayLaunch else { return l1 }

        // Bind admission to the same policy, path and exit throughout the selected checks.
        let startAuditRevision = auditRevision
        let startFingerprint = currentConfigFingerprint
        let startExitIP = currentObservation?.ip
        let startExitCheck = exitChecked
        var base = makeAuditBaseSnapshot(ignoreLockForRecovery: ignoreLockForRecovery)
        if let localSnapshot { base.mergeLocalObservations(from: localSnapshot) }
        var targets = active.subtracting(localTargets)
        if lastAuditSnapshot.consistency == nil { targets.insert(.egressCountry) }
        await cacheInvalidation?.value
        let started = clock.now
        let output = await auditRunner.runTargetedChecks(targets,
            settings: state.settings,
            baseSnapshot: base,
            apiKey: currentAPIKey,
            installations: latestInstallations,
            forceRefresh: ignoreLockForRecovery,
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
        return publishAudit(output, targets: targets.union(localTargets), startExitCheck: startExitCheck, sampleStarted: started,
                            ignoreLockForRecovery: ignoreLockForRecovery)?.l2Decision ?? .wait("检测期间出口已变化，请重新检查。")
    }

    private func mayLaunch(_ result: Decision) -> Bool {
        writer != nil && state.enabled && state.lockedReason == nil && savingError == nil && pendingSave == nil
            && !verifyingTransportSwitch && result.mayLaunch && decision.mayLaunch && auditReport.l2Decision.mayLaunch
    }

    func authorizeCLI(pid: Int32) async -> SessionPermit? {
        guard state.enabled, state.settings.protectCLI, state.lockedReason == nil,
              let stamp = ProcessInspector.startTime(pid: pid) else { return nil }
        let version = revision
        let result = await freshCheck()
        // A concurrent exit sample can revoke this check while its durable lock is still being written.
        if let write = pendingSave, !(await write.value()) { return nil }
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
        guard validCLIContext(permit), let stamp = ProcessInspector.startTime(pid: pid) else { return false }
        associated[pid] = stamp
        var target = ProcessIdentity(pid: pid, uid: getuid(), started: String(stamp),
                                     executable: permit.target.executable.path, kernelStart: stamp)
        target.script = permit.target.script?.path
        cachedTargets.removeAll { $0.pid == pid }
        cachedTargets.append(target)
        return true
    }

    private func validCLIContext(_ permit: SessionPermit) -> Bool {
        guard revision == permit.revision, pathRevision == permit.pathRevision, auditRevision == permit.auditRevision,
              state.enabled, state.lockedReason == nil, state.settings.protectCLI,
              cli == permit.target, transport == permit.transport, permit.fresh else { return false }
        guard permit.configFingerprint == currentConfigFingerprint else {
            trip("保护规则已变更，请重新检查并解锁。")
            return false
        }
        return mayLaunch(auditReport.l2Decision)
    }

    func terminalEnvironmentViolation(_ permit: SessionPermit, pid: Int32) {
        guard validCLIContext(permit), permit.cliEnvAction == .block, ProcessInspector.startTime(pid: pid) != nil else { return }
        var observation = lastAuditSnapshot.cliEnv ?? HostCLIEnvObservation()
        observation.terminalOverrideDetected = true
        lastAuditSnapshot.cliEnv = observation
        syncLiveAuditReport()
        if case .trip(let reason) = auditReport.l1Decision { trip(reason) }
    }

    func recover() {
        guard !recovering, state.enabled, state.lockedReason != nil else { return }
        recovering = true
        let version = revision
        Task {
            defer {
                recovering = false
                if state.lockedReason != nil, noticeIsError {
                    record(MoriTextMasker.protectionMessage(notice, hideIP: true), category: .gate, level: .fail)
                }
            }
            let result = await freshCheck(ignoreLockForRecovery: true)
            var candidate = state
            guard version == revision, savingError == nil, !stopping, candidate.recover(result) else {
                syncLiveAuditReport()
                let issue = gatePresentation.currentIssue
                let detail: String
                if let issue, issue.status == .fail || issue.id == .netTransport || issue.id == .gateProcessIntegrity {
                    detail = "\(issue.id.title) · \(issue.summary)"
                } else {
                    switch result {
                    case .wait(let r), .trip(let r): detail = r
                    default: detail = "请确认网络、出口和应用进程已通过检测。"
                    }
                }
                showNotice(
                    "暂无法解锁：\(detail)",
                    isError: true,
                    dialog: MoriDialogContent(
                        tone: .fail,
                        icon: .error,
                        title: "暂无法解锁",
                        message: "处理下方问题后，再点击「检查并解锁」。",
                        callout: detail,
                        calloutTone: .fail,
                        secondaryActionTitle: "查看详情",
                        jumpTarget: issue.map { .check($0.id) } ?? .environmentGate
                    )
                )
                return
            }
            guard let confirmed = lastAuditSnapshot.consistency?.claude.value, confirmed.isFresh(at: Date()) else {
                showNotice(
                    "暂无法解锁：正在重新检测 Claude 出口，请稍后再试。",
                    isError: true,
                    dialog: MoriDialogContent(
                        tone: .fail,
                        icon: .error,
                        title: "暂无法解锁",
                        message: "正在重新检测 Claude 出口，请稍后再试。"
                    )
                )
                return
            }
            candidate.lastIP = confirmed.ip
            guard commit(candidate) else { return }
            cancelTransportVerification()
            lastConfirmedTransport = transport
            revision += 1
            revokeStop()
            schedulePatrol()
            showNotice(
                "检查通过，已解锁",
                dialog: MoriDialogContent(
                    tone: .pass,
                    icon: .checkmark,
                    title: "检查通过，已解锁",
                    message: "现在可以正常启动 Claude。"
                )
            )
            record(notice, category: .gate, level: .pass)
            syncLiveAuditReport()
        }
    }

    func realStopTest() {
        guard state.enabled else {
            showNotice(
                "请先在「保护概览」启用保护，再执行测试。",
                isError: true,
                dialog: MoriDialogContent(
                    tone: .fail,
                    icon: .error,
                    title: "需要先启用保护",
                    message: "请先在「保护概览」启用保护，再执行测试。",
                    secondaryActionTitle: "去保护概览",
                    jumpTarget: .overview
                )
            )
            return
        }
        revision += 1
        revokeStop()
        cancelTransportVerification()
        lastConfirmedTransport = transport
        state.lockedReason = "已执行真实急停测试"
        scheduleStop()
        saveObservation()
        record("已执行真实急停测试，保护已锁定", category: .gate, level: .fail)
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
                let blockedByCheck: Bool
                switch result {
                case .wait(let r), .trip(let r):
                    reason = r
                    blockedByCheck = true
                default:
                    reason = "请检查保护状态和安装位置。"
                    blockedByCheck = false
                }
                showNotice(
                    "无法启动 Claude Desktop：\(reason)",
                    isError: true,
                    dialog: MoriDialogContent(
                        tone: .fail,
                        icon: .error,
                        title: "无法启动 Claude Desktop",
                        message: blockedByCheck ? "有阻断项未通过。修复下方问题并重新检测后再启动。" : reason,
                        callout: blockedByCheck ? reason : nil,
                        calloutTone: blockedByCheck ? .fail : nil,
                        secondaryActionTitle: blockedByCheck ? "查看环境检测" : nil,
                        jumpTarget: blockedByCheck ? .environmentGate : nil
                    )
                )
                record("启动拦截（Claude Desktop）：\(reason)", category: .gate, level: .fail)
                return
            }
            do {
                _ = try await NSWorkspace.shared.openApplication(at: desktop, configuration: NSWorkspace.OpenConfiguration())
                record("启动检查通过，已打开 Claude Desktop。", category: .gate, level: .pass)
            } catch {
                showNotice(
                    "无法打开 Claude Desktop，请检查安装位置后重试。",
                    isError: true,
                    dialog: MoriDialogContent(
                        tone: .fail,
                        icon: .error,
                        title: "无法打开 Claude Desktop",
                        message: "请检查安装位置后重试。"
                    )
                )
            }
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
                let blockedByCheck: Bool
                switch result {
                case .wait(let r), .trip(let r):
                    reason = r
                    blockedByCheck = true
                default:
                    reason = "请检查保护状态和 Claude Code 的安装位置。"
                    blockedByCheck = false
                }
                showNotice(
                    "无法启动 Claude Code：\(reason)",
                    isError: true,
                    dialog: MoriDialogContent(
                        tone: .fail,
                        icon: .error,
                        title: "无法启动 Claude Code",
                        message: blockedByCheck ? "有阻断项未通过。修复下方问题并重新检测后再启动。" : reason,
                        callout: blockedByCheck ? reason : nil,
                        calloutTone: blockedByCheck ? .fail : nil,
                        secondaryActionTitle: blockedByCheck ? "查看环境检测" : nil,
                        jumpTarget: blockedByCheck ? .environmentGate : nil
                    )
                )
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
                record("已打开终端，启动 Claude Code 前将再次检查保护状态。", category: .gate, level: .pass)
            } catch {
                showNotice(
                    "无法打开终端，请检查 macOS「终端」应用是否可用。",
                    isError: true,
                    dialog: MoriDialogContent(
                        tone: .fail,
                        icon: .error,
                        title: "无法打开终端",
                        message: "请检查 macOS「终端」应用是否可用。"
                    )
                )
            }
        }
    }

    func simulate(_ scenario: MoriSimulationScenario) {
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
        case .networkTimeout:
            l1Result = MoriPolicy.evaluate(settings: settings, local: healthy, exit: .unknown("模拟网络超时"))
            l2Result = l1Result
        case .multiTargetMismatch:
            let expected = ExitObservation(ip: safeIP, country: settings.country)
            let other = ExitObservation(ip: safeIP, country: settings.country == "JP" ? "US" : "JP")
            l1Result = MoriPolicy.evaluate(settings: settings, local: healthy,
                exit: healthyExit, consistency: EgressConsistencyObservation(cloudflare: .success(expected), claude: .success(other)))
            l2Result = l1Result
        case .ipMismatch:
            settings.pinEnabled = true
            settings.pinnedIP = "8.8.8.8"
            l1Result = MoriPolicy.evaluate(settings: settings, local: healthy,
                exit: .known(ExitObservation(ip: "1.1.1.1", country: settings.country)))
            l2Result = l1Result
        case .restrictedRegion:
            l1Result = MoriPolicy.evaluate(settings: settings, local: healthy,
                exit: .known(ExitObservation(ip: "223.5.5.5", country: "CN")))
            l2Result = l1Result
        case .nicDNSAnomaly:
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
        case .proxyDisconnected:
            l1Result = MoriPolicy.evaluate(settings: settings, local: .unsafe("模拟代理已断开"), exit: healthyExit)
            l2Result = l1Result
        }
        sandbox.observe(l1Result)
        let running: String
        switch l1Result {
        case .allow, .warn: running = "继续运行"
        case .wait(let reason): running = "继续运行，等待重新检测（\(reason)）"
        case .trip(let reason): running = "停止 Claude 并锁定（\(reason)）"
        }
        let launch: String
        switch l2Result {
        case .allow, .warn: launch = "允许启动"
        case .wait(let reason): launch = "暂缓启动和解锁（\(reason)）"
        case .trip: launch = "解锁前不能启动"
        }
        var lines = [
            "场景：\(scenario.title)（目标地区 \(settings.country)）",
            "运行中：\(running)",
            "新启动：\(launch)",
        ]
        if scenario == .networkTimeout {
            lines.append("连续 2 次出口检测失败：立即停止 Claude 并锁定，恢复后需手动解锁")
        }
        if sandbox.lockedReason != nil {
            sandbox.observe(.allow)
            lines.append("网络恢复后：\(sandbox.lockedReason != nil ? "仍保持锁定" : "已解锁")")
            let recovered = sandbox.recover(.allow)
            lines.append("手动解锁复检：\(recovered ? "已解锁" : "暂无法解锁")")
        }
        lines.append("模拟完成，不影响真实保护状态和运行中的 Claude")
        simulationOutput = lines
        record("已完成「\(scenario.title)」演练", category: .audit, level: .info)
    }
}
