import Foundation
import MoriCore

struct CoffeeHistoryEntry: Identifiable, Codable {
    var id: String { "\(time.timeIntervalSince1970)-\(ip)" }
    let ip: String
    let country: String
    let city: String
    let time: Date
}

/// Independent diagnostic state: this model never writes protection state or stops processes.
@MainActor
final class CoffeeModel: ObservableObject {
    @Published private(set) var report: CoffeeReport?
    @Published private(set) var browser: CoffeeResult<CoffeeBrowserSnapshot> = .notChecked
    @Published private(set) var checking = false
    @Published private(set) var stage = "应用启动时自动检测，也可手动重新检测。"
    @Published private(set) var failure: String?
    @Published private(set) var stale = false
    @Published private(set) var history: [CoffeeHistoryEntry] = []
    @Published private(set) var historyError: String?
    private let browserProbe = CoffeeBrowserProbe()
    private let explicitDirectory: URL?
    private var directory: URL { explicitDirectory ?? StateStore().directory }
    private var task: Task<Void, Never>?
    private var generation = 0
    private var activeTransport: NetworkTransport?
    private var historyNeedsRepair = false
    private var didStartAutomatically = false
    private var observedIP: String?

    init(directory: URL? = nil) {
        self.explicitDirectory = directory
        do {
            history = try PrivateFile.readList(self.directory.appendingPathComponent("coffee-history.json"),
                                               byteLimit: 32_768, countLimit: 6) { entry in
                IPAddress.normalized(entry.ip) != nil && entry.city.utf8.count <= 512 && entry.country.utf8.count <= 64
            }
        } catch let error as POSIXError where error.code == .ENOENT {
            history = []
        } catch {
            historyNeedsRepair = true
            historyError = "历史文件无法读取，原件已保留。可使用“清除”重新开始记录。"
        }
    }

    func startAutomatically() {
        guard !didStartAutomatically else { return }
        didStartAutomatically = true
        guard !checking, report == nil else { return }
        start()
    }

    func observedIPChanged(_ ip: String?) {
        let previous = observedIP
        observedIP = ip
        // The first observation establishes a baseline; it is not an IP change.
        guard let previous, previous != ip else { return }
        invalidate("出口 IP 已变化，请重新检测。")
    }

    func start() {
        cancel()
        generation += 1
        let current = generation
        checking = true
        stale = report != nil
        failure = nil
        stage = "正在确认检测使用的代理或隧道…"
        task = Task { [weak self] in
            guard let self else { return }
            let connection = await LocalInspector.currentConnection()
            guard self.generation == current, !Task.isCancelled else { return }
            guard let transport = connection.transport else {
                self.checking = false
                self.failure = connection.health.summary
                self.stage = "未发送检测请求"
                return
            }
            self.activeTransport = transport
            async let browser = self.browserProbe.inspect()
            let report = await CoffeeInspector.inspect(transport: transport) { [weak self] stage in
                await self?.updateStage(stage, generation: current)
            }
            let browserResult = await browser
            guard self.generation == current, !Task.isCancelled else { return }
            let confirmed = await LocalInspector.currentConnection()
            guard self.generation == current, !Task.isCancelled else { return }
            self.checking = false
            self.activeTransport = nil
            guard confirmed.transport == transport else {
                self.stale = true
                self.failure = "检测期间网络路径发生变化，请重新检测。"
                self.stage = "本次结果未采用"
                return
            }
            self.report = report
            self.browser = browserResult
            self.stale = false
            self.stage = "检测完成 · \(transport.summary)"
            self.saveHistory(report)
        }
    }

    private func updateStage(_ stage: String, generation: Int) {
        guard self.generation == generation else { return }
        self.stage = stage
    }

    func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        browserProbe.cancel()
        activeTransport = nil
        if checking { stage = "检测已取消" }
        checking = false
    }

    func transportChanged(_ transport: NetworkTransport?) {
        let previous = activeTransport ?? report?.transport
        guard let previous, previous != transport else { return }
        invalidate("网络路径已变化，请重新检测。")
    }

    func invalidate(_ reason: String) {
        guard report != nil || checking else { return }
        cancel()
        stale = true
        failure = reason
    }

    func clearHistory() {
        let previous = history
        history = []
        do { try persistHistory(); historyError = nil; historyNeedsRepair = false }
        catch { history = previous; historyError = "无法清除本地检测历史。" }
    }

    static func recorded(_ ip: String, at time: Date, in history: [CoffeeHistoryEntry]) -> Bool {
        history.contains { $0.ip == ip && (0..<(24 * 60 * 60)).contains(time.timeIntervalSince($0.time)) }
    }

    private func saveHistory(_ report: CoffeeReport) {
        // Same history rules as the website: six entries, same IP within 24 hours is deduplicated.
        guard !historyNeedsRepair, let observation = report.claude.value, let risk = report.risk.value else { return }
        if Self.recorded(observation.ip, at: report.completedAt, in: history) { return }
        history.insert(CoffeeHistoryEntry(ip: observation.ip, country: String((risk.countryCode ?? "").prefix(8)),
                                         city: String((risk.city ?? "").prefix(64)), time: report.completedAt), at: 0)
        history = Array(history.prefix(6))
        do { try persistHistory(); historyError = nil }
        catch { historyError = "检测完成，但无法保存本地历史。" }
    }

    private func persistHistory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent("coffee-history.json")
        try PrivateFile.write(JSONEncoder().encode(history), to: url)
    }
}
