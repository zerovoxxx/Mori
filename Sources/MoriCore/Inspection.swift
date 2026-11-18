import Foundation
import Darwin

public struct CommandResult {
    public let status: Int32
    let outputData: Data
    public var output: String { String(decoding: outputData, as: UTF8.self) }

    init(status: Int32, output: String) {
        self.status = status
        self.outputData = Data(output.utf8)
    }

    init(status: Int32, outputData: Data) {
        self.status = status
        self.outputData = outputData
    }
}

public struct ProcessIdentity: Equatable {
    public let pid: Int32
    public let uid: UInt32
    public let started: String
    public let executable: String
    public let executableVerified: Bool
    public let kernelStart: UInt64?
    public var script: String?

    public init(pid: Int32, uid: UInt32, started: String, executable: String, executableVerified: Bool = true,
                kernelStart: UInt64? = nil) {
        self.pid = pid
        self.uid = uid
        self.started = started
        self.executable = executable
        self.executableVerified = executableVerified
        self.kernelStart = kernelStart
    }

    func resolvingExecutable(_ path: String?, kernelStart: UInt64? = nil) -> ProcessIdentity {
        guard let path, path.hasPrefix("/") else { return self }
        return ProcessIdentity(pid: pid, uid: uid, started: started, executable: path, kernelStart: kernelStart)
    }

    public static func parse(_ line: String) -> ProcessIdentity? {
        let fields = line.split(maxSplits: 7, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
        guard fields.count == 8, let pid = Int32(fields[0]), let uid = UInt32(fields[1]) ?? Int32(fields[1]).map(UInt32.init(bitPattern:)), pid > 1 else { return nil }
        return ProcessIdentity(pid: pid, uid: uid, started: fields[2...6].joined(separator: " "),
                               executable: String(fields[7]).trimmingCharacters(in: .whitespaces), executableVerified: false)
    }
}

public struct ProcessInspection {
    public let targets: [ProcessIdentity]
    public var failureReason: String?
    public var associated: [Int32: UInt64] = [:]

    public init(targets: [ProcessIdentity], failureReason: String? = nil) {
        self.targets = targets
        self.failureReason = failureReason
    }

    public var health: ProcessHealth {
        guard let failureReason else { return .healthy(count: targets.count) }
        return targets.isEmpty ? .unknown(failureReason) : .partial(count: targets.count, reason: failureReason)
    }
}

public enum ProcessInspector {
    public static func snapshot() -> [ProcessIdentity]? {
        let rows = systemRows()
        return rows.complete ? rows.processes : nil
    }

    static func parseRows(_ result: CommandResult) -> (processes: [ProcessIdentity], complete: Bool) {
        var rows: [ProcessIdentity] = []
        var complete = result.status == 0 && result.outputData.last == 10
        guard result.status == 0 else { return ([], false) }
        for line in result.output.split(separator: "\n") {
            let pid = line.split(maxSplits: 1, whereSeparator: { $0.isWhitespace }).first.flatMap { Int32($0) }
            if pid == 0 || pid == 1 { continue }
            if let process = ProcessIdentity.parse(String(line)) { rows.append(process) }
            else { complete = false }
        }
        return (rows, complete && !rows.isEmpty)
    }

    private static func systemRows() -> (processes: [ProcessIdentity], complete: Bool) {
        let parsed = parseRows(Command.run("/bin/ps", ["-axo", "pid=,uid=,lstart=,comm="]))
        let processes = parsed.processes.map { identity -> ProcessIdentity in
            guard identity.uid == getuid(), identity.pid != getpid(),
                  let info = info(pid: identity.pid), info.pbi_uid == identity.uid else { return identity }
            return identity.resolvingExecutable(executablePath(pid: identity.pid), kernelStart: start(info))
        }
        return (processes, parsed.complete)
    }

    static func info(pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = MemoryLayout<proc_bsdinfo>.size
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(size)) == size else { return nil }
        return info
    }

    static func start(_ info: proc_bsdinfo) -> UInt64 {
        info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    public static func startTime(pid: Int32) -> UInt64? { info(pid: pid).map(start) }

    public static func executablePath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let count = buffer.withUnsafeMutableBytes { bytes in
            proc_pidpath(pid, bytes.baseAddress, UInt32(bytes.count))
        }
        guard count > 0 else { return kernelExecutablePath(pid: pid) }
        let path = String(cString: buffer)
        return path.hasPrefix("/") ? path : kernelExecutablePath(pid: pid)
    }

    private static func kernelArgumentsData(pid: Int32) -> Data? {
        var request = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&request, u_int(request.count), nil, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size, size < 2_097_152 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, u_int(request.count), &buffer, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size, size <= buffer.count else { return nil }
        return Data(buffer.prefix(size))
    }

    static func executablePath(fromKernelArguments data: Data) -> String? {
        let bytes = [UInt8](data)
        let start = MemoryLayout<Int32>.size
        guard bytes.count > start,
              let end = bytes[start...].firstIndex(of: 0), end > start,
              let path = String(bytes: bytes[start..<end], encoding: .utf8), path.hasPrefix("/") else { return nil }
        return path
    }

    private static func kernelExecutablePath(pid: Int32) -> String? {
        // KERN_PROCARGS2 starts with the kernel's executable path, before argv/env.
        // Use only that path as fallback; never use mutable argv[0] to verify identity.
        guard let data = kernelArgumentsData(pid: pid) else { return nil }
        return executablePath(fromKernelArguments: data)
    }

    private static func desktopPath(_ path: String) -> Bool {
        InstallationDiscovery.desktopApplication(containingExecutable: path) != nil
    }

    static func hasUnresolvedCandidate(_ identity: ProcessIdentity, settings: MoriSettings,
                                       uid: UInt32 = getuid(), cliExecutable: String? = nil,
                                       arguments: [String] = [], installations: ClaudeInstallations? = nil,
                                       workingDirectory: String? = nil) -> Bool {
        guard identity.uid == uid, identity.pid != getpid(), !identity.executableVerified else { return false }
        let name = URL(fileURLWithPath: identity.executable).lastPathComponent.lowercased()
        let desktop = installations?.containsDesktopExecutable(identity.executable) ?? desktopPath(identity.executable)
        if settings.protectDesktop, desktop || name == "claude" { return true }
        guard settings.protectCLI else { return false }
        if name == "claude" || identity.executable == cliExecutable { return true }
        if let installations, installations.nativeExecutables.contains(InstallationDiscovery.canonical(identity.executable)) { return true }
        return ["node", "bun"].contains(name) && isCLIEntrypoint(arguments, cliExecutable: cliExecutable,
            installations: installations, workingDirectory: workingDirectory)
    }

    static func isCLIEntrypoint(_ arguments: [String], cliExecutable: String?,
                               installations: ClaudeInstallations? = nil, workingDirectory: String? = nil) -> Bool {
        guard let entry = InstallationDiscovery.scriptArgument(arguments, workingDirectory: workingDirectory) else { return false }
        if let installations, installations.scriptEntrypoints.contains(entry) { return true }
        if let cliExecutable, entry == InstallationDiscovery.canonical(cliExecutable) { return true }
        // The manifest declares the package identity and CLI bin entry, independent of installation location/name.
        return InstallationDiscovery.packageEntrypoint(containing: entry) == entry
    }

    public static func arguments(pid: Int32) -> [String] {
        guard let data = kernelArgumentsData(pid: pid) else { return [] }
        let buffer = [UInt8](data)
        let size = buffer.count
        let count = data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard count > 0, count < 8192 else { return [] }
        var position = MemoryLayout<Int32>.size
        while position < size && buffer[position] != 0 { position += 1 }
        while position < size && buffer[position] == 0 { position += 1 }
        var arguments: [String] = []
        for _ in 0..<count {
            let start = position
            while position < size && buffer[position] != 0 { position += 1 }
            guard position < size else { return [] }
            arguments.append(String(decoding: buffer[start..<position], as: UTF8.self))
            position += 1
        }
        return arguments
    }

    public static func claudeCommand(settings: MoriSettings = MoriSettings()) -> URL? {
        InstallationDiscovery.discover(settings: settings).cliCommands.first
    }

    public static func workingDirectory(pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = MemoryLayout<proc_vnodepathinfo>.size
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(size)) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.hasPrefix("/") ? path : nil
    }

    public static func isProtected(_ identity: ProcessIdentity, settings: MoriSettings,
                                   uid: UInt32 = getuid(), cliExecutable: String? = nil,
                                   arguments: [String] = [], installations: ClaudeInstallations? = nil,
                                   workingDirectory: String? = nil) -> Bool {
        guard identity.uid == uid, identity.pid != getpid(), identity.executableVerified else { return false }
        let desktop = installations?.containsDesktopExecutable(identity.executable) ?? desktopPath(identity.executable)
        if settings.protectDesktop, desktop { return true }
        guard settings.protectCLI else { return false }
        if identity.executable == cliExecutable { return true }
        if let installations, installations.nativeExecutables.contains(InstallationDiscovery.canonical(identity.executable)) { return true }
        let name = URL(fileURLWithPath: identity.executable).lastPathComponent.lowercased()
        return ["node", "bun"].contains(name) && isCLIEntrypoint(arguments, cliExecutable: cliExecutable,
            installations: installations, workingDirectory: workingDirectory)
    }

    enum ProcessLifecycle {
        case running, gone, unknown
    }

    static func lifecycle(pid: Int32) -> ProcessLifecycle {
        var info = proc_bsdinfo()
        let size = MemoryLayout<proc_bsdinfo>.size
        errno = 0
        let count = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(size))
        if count == size { return info.pbi_status == UInt32(SZOMB) ? .gone : .running }
        return errno == ESRCH ? .gone : .unknown
    }

    static func evaluate(_ processes: [ProcessIdentity], settings: MoriSettings,
                         uid: UInt32 = getuid(), cliExecutable: String? = nil,
                         installations: ClaudeInstallations? = nil,
                         arguments: (Int32) -> [String], lifecycle: (Int32) -> ProcessLifecycle,
                         workingDirectory: (Int32) -> String? = { _ in nil },
                         associated: [Int32: UInt64] = [:]) -> ProcessInspection {
        var targets: [ProcessIdentity] = []
        var unresolved = 0
        for identity in processes where identity.uid == uid && identity.pid != getpid() {
            let name = URL(fileURLWithPath: identity.executable).lastPathComponent.lowercased()
            let entryArguments = settings.protectCLI && ["node", "bun"].contains(name) ? arguments(identity.pid) : []
            let runtime = settings.protectCLI && ["node", "bun"].contains(name)
            let directory = runtime ? workingDirectory(identity.pid) : nil
            let entry = runtime ? InstallationDiscovery.scriptArgument(entryArguments, workingDirectory: directory) : nil
            let packageCandidate = runtime && entry == nil && installations?.scriptEntrypoints.contains { script in
                let package = URL(fileURLWithPath: script).deletingLastPathComponent().path
                return directory == package || entryArguments.dropFirst().contains(script)
            } == true
            if isProtected(identity, settings: settings, uid: uid, cliExecutable: cliExecutable,
                           arguments: entryArguments, installations: installations, workingDirectory: directory) {
                var target = identity
                if identity.kernelStart != nil {
                    target.script = entry
                }
                targets.append(target)
            } else if packageCandidate || (associated[identity.pid] != nil
                        && (identity.kernelStart == nil || associated[identity.pid] == identity.kernelStart))
                        || hasUnresolvedCandidate(identity, settings: settings, uid: uid,
                                             cliExecutable: cliExecutable, arguments: entryArguments,
                                             installations: installations, workingDirectory: directory) {
                // A process that has exited cannot send traffic and must not keep the gate closed.
                if case .gone = lifecycle(identity.pid) { continue }
                unresolved += 1
            }
        }
        let reason = unresolved == 0 ? nil : "有 \(unresolved) 个 Claude 候选进程暂时无法核实，启动门禁保持关闭；已核实目标仍可执行急停。"
        return ProcessInspection(targets: targets, failureReason: reason)
    }

    public static func inspect(settings: MoriSettings, installations: ClaudeInstallations? = nil,
                               associated: [Int32: UInt64] = [:]) -> ProcessInspection {
        let rows = systemRows()
        var result = inspect(rows.processes, settings: settings, installations: installations, associated: associated)
        if !rows.complete { result.failureReason = "系统进程列表不完整，等待重新检查。" }
        // Retain unresolved associations across incomplete samples, but never across PID reuse.
        result.associated = associated.filter { pid, stamp in
            if let info = info(pid: pid) { return start(info) == stamp && info.pbi_status != UInt32(SZOMB) }
            return lifecycle(pid: pid) != .gone
        }
        if !result.associated.isEmpty {
            let listed = Set(rows.processes.map(\.pid))
            if result.associated.keys.contains(where: { !listed.contains($0) }) {
                result.failureReason = "有仍在运行的受管进程缺少枚举记录，等待复核。"
            }
        }
        for target in result.targets {
            if let stamp = target.kernelStart { result.associated[target.pid] = stamp }
        }
        return result
    }

    static func inspect(_ processes: [ProcessIdentity]?, settings: MoriSettings,
                        installations: ClaudeInstallations?, associated: [Int32: UInt64] = [:]) -> ProcessInspection {
        guard let processes else {
            return ProcessInspection(targets: [], failureReason: "无法读取系统进程列表，启动门禁保持关闭。")
        }
        let matchingInstallations = installations?.includingRunningDesktopApplications(from: processes)
            ?? InstallationDiscovery.discover(settings: settings, processes: processes)
        var result = evaluate(processes, settings: settings, installations: matchingInstallations,
                              arguments: arguments, lifecycle: lifecycle, workingDirectory: workingDirectory,
                              associated: associated)
        if settings.protectCLI && matchingInstallations.incomplete {
            result.failureReason = "安装目录未能完整检查，启动门禁保持关闭。"
        }
        return result
    }
}

public struct StopReport {
    public var stopped = 0
    public var failed = 0
    public var gone = 0
    public var changed = 0
    public var unreadable = 0
    public var inspectionFailed: Bool { unreadable > 0 }
    public init() {}
}

/// Revocation and the actual signal are ordered under the same lock.
public final class StopAuthorization: @unchecked Sendable {
    private let lock = NSLock()
    private var active = true
    public init() {}
    public func cancel() { lock.withLock { active = false } }
    fileprivate func signal(_ pid: Int32, _ number: Int32) -> Bool {
        lock.withLock { active && (kill(pid, number) == 0 || errno == ESRCH) }
    }
    fileprivate var valid: Bool { lock.withLock { active } }
}

public enum ProcessStopper {
    private enum Status { case matches, gone, changed, unreadable }

    private static func status(_ target: ProcessIdentity) -> Status {
        guard target.executableVerified, target.uid == getuid(), target.pid > 1, target.pid != getpid(),
              let stamp = target.kernelStart else { return .unreadable }
        guard let info = ProcessInspector.info(pid: target.pid) else {
            return ProcessInspector.lifecycle(pid: target.pid) == .gone ? .gone : .unreadable
        }
        if info.pbi_status == UInt32(SZOMB) { return .gone }
        guard info.pbi_uid == target.uid, ProcessInspector.start(info) == stamp else { return .changed }
        guard let path = ProcessInspector.executablePath(pid: target.pid) else { return .unreadable }
        guard path == target.executable else { return .changed }
        if let script = target.script {
            let args = ProcessInspector.arguments(pid: target.pid)
            guard let live = InstallationDiscovery.scriptArgument(args, workingDirectory: ProcessInspector.workingDirectory(pid: target.pid)) else { return .unreadable }
            if live != script { return .changed }
        }
        return ProcessInspector.startTime(pid: target.pid) == stamp ? .matches : .unreadable
    }

    public static func stop(_ targets: [ProcessIdentity], authorization: StopAuthorization = StopAuthorization()) async -> StopReport {
        var report = StopReport()
        var pending = targets
        for signal in [SIGTERM, SIGKILL, 0] {
            var next: [ProcessIdentity] = []
            for target in pending {
                guard authorization.valid, !Task.isCancelled else { return report }
                switch status(target) {
                case .gone:
                    if signal == SIGTERM { report.gone += 1 } else { report.stopped += 1 }
                case .changed: report.changed += 1
                case .unreadable: report.unreadable += 1
                case .matches:
                    if signal != 0 && authorization.signal(target.pid, signal) { next.append(target) }
                    else if authorization.valid { report.failed += 1 }
                }
            }
            guard !next.isEmpty else { break }
            pending = next
            do { try await Task.sleep(nanoseconds: signal == SIGTERM ? 800_000_000 : 150_000_000) }
            catch { return report }
        }
        return report
    }
}

public enum ExitInspector {
    public static func inspect(transport: NetworkTransport) async -> ExitHealth {
        do {
            let response = try await ProbeHTTP.request(URL(string: "https://www.cloudflare.com/cdn-cgi/trace")!,
                transport: transport, timeout: 10, maximumBytes: 16_383, noCache: true)
            guard response.status == 200, response.url.host == "www.cloudflare.com",
                  let text = String(data: response.data, encoding: .utf8), let result = ExitObservation.parse(text) else {
                return .unknown("出口服务未返回有效 IP 和地区；继续检测，不急停。")
            }
            return .known(result)
        } catch {
            return .unknown("网络不通或出口检测超时；继续检测，不急停。")
        }
    }
}
