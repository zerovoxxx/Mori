import Darwin
import Foundation
import MoriCore

let rawArguments = Array(CommandLine.arguments.dropFirst())
let allowedFlags: Set<String> = [
    "--help", "-h", "--audit", "--json", "--show-ip",
    "--network", "--list-processes", "--list-installations",
]
let removedFlags: Set<String> = ["--nolock", "--coffee", "--local-only"]

for arg in rawArguments {
    if removedFlags.contains(arg) {
        fputs("参数 \(arg) 已移除，请改用 --audit [--json] [--show-ip]。\n", stderr)
        exit(64)
    }
    if !allowedFlags.contains(arg) {
        fputs("未知参数：\(arg)。使用 --help 查看支持的选项。\n", stderr)
        exit(64)
    }
}

let arguments = Set(rawArguments)
if arguments.contains("--help") || arguments.contains("-h") {
    print("""
    mori-diagnostics [--audit [--json] [--show-ip]] [--network [--show-ip]]
                     [--list-processes] [--list-installations]

    --audit               运行统一 L1+L2 环境门禁审计（全量 22 项，含多物理网卡 DNS 明细）。
    --json                与 --audit 联用，输出 JSON（默认脱敏隐藏公网 IP，绝不输出 API Key）。
    --network             运行多源受控出口 trace 查询。
    --show-ip             显示检测取得的公网 IP（与 --audit 或 --network 联用，绝不输出任何 API Key）。
    --list-processes      列出已识别的受保护进程。
    --list-installations  列出已发现的 Desktop 与 CLI 安装路径。

    --audit 退出码：0=门禁可放行，1=存在阻断 fail，2=存在阻断 unknown。
    所有诊断均不会修改代理、DNS 或保护状态，也不会启动或终止 Claude。
    """)
    exit(0)
}

if arguments.contains("--json") && !arguments.contains("--audit") {
    fputs("--json 必须与 --audit 一起使用。\n", stderr)
    exit(64)
}

if arguments.contains("--show-ip") && !arguments.contains("--audit") && !arguments.contains("--network") {
    fputs("--show-ip 必须与 --audit 或 --network 一起使用。\n", stderr)
    exit(64)
}

if arguments.contains("--audit") {
    let conflicting = ["--network", "--list-processes", "--list-installations"].filter { arguments.contains($0) }
    if !conflicting.isEmpty {
        fputs("--audit 不能与 \(conflicting.joined(separator: " / ")) 同时使用。\n", stderr)
        exit(64)
    }
}

let store = StateStore()
let secretStore = AuditSecretStore(directory: store.directory)
let historyStore = ExitHistoryStore(directory: store.directory)

if arguments.contains("--audit") {
    let showIP = arguments.contains("--show-ip")
    let jsonMode = arguments.contains("--json")
    let connection = LocalInspector.inspectConnection()

    var state = ProtectionState()
    var loadError: String?
    do {
        state = try store.load()
    } catch {
        loadError = error.localizedDescription
    }
    let settings = state.settings
    let installations = InstallationDiscovery.discover(settings: settings)
    let processes = ProcessInspector.inspect(settings: settings, installations: installations)

    let exitResult: (health: ExitHealth, source: String?)
    if let transport = connection.transport {
        exitResult = await ExitInspector.inspectWithSource(transport: transport)
    } else {
        exitResult = (.unknown("没有可确认的代理或隧道路径，未发送出口请求。"), nil)
    }

    let keyResult = secretStore.loadKeyResult(for: settings.auditPolicy.customReputationURL)
    let apiKey: String? = {
        switch keyResult {
        case .configured(let key): return key
        case .notConfigured: return nil
        case .unreadable(let err):
            fputs("警告：\(err)\n", stderr)
            return nil
        }
    }()
    let secretDigest = secretStore.secretDigest(for: settings.auditPolicy.customReputationURL)
    let history = historyStore.load().entries
    let currentExitIP: String? = {
        if case .known(let obs) = exitResult.health { return obs.ip }
        return nil
    }()

    var baseSnapshot = AuditObservationSnapshot()
    baseSnapshot.configFingerprint = settings.configFingerprint(secretDigest: secretDigest)
    baseSnapshot.local = connection.health
    baseSnapshot.transport = connection.transport
    baseSnapshot.exit = exitResult.health
    baseSnapshot.previousIP = state.lastIP
    baseSnapshot.distinctIPCount48h = ExitHistoryStore.distinctIPCount(in: history, including: currentExitIP)
    baseSnapshot.historyCount = history.count
    baseSnapshot.processes = processes.health
    baseSnapshot.statePermit = AuditStatePermitObservation(
        hasWriter: true,
        needsRepair: loadError != nil,
        lockedReason: state.lockedReason,
        savingError: loadError,
        permitFingerprintMatches: true
    )

    let probes = GateAuditRunner.Probes.live(secretDirectory: store.directory) {
        .failure("CLI 诊断不包含 WebKit，请在应用「环境门禁检测」页查看渲染指纹。")
    }
    let runner = GateAuditRunner(probes: probes)
    let report = await runner.runFullL2(
        settings: settings,
        baseSnapshot: baseSnapshot,
        apiKey: apiKey,
        installations: installations,
        environment: ProcessInfo.processInfo.environment
    )

    if jsonMode {
        do {
            // Unified JSON schema regardless of --show-ip; --show-ip only toggles IP redaction while always scrubbing secrets.
            let data = try DiagnosticsExporter.encodeJSON(
                settings: settings,
                report: report,
                customAPIKeyConfigured: apiKey != nil,
                extraSecrets: apiKey.map { [$0] } ?? [],
                redactPublicIPs: !showIP
            )
            if let text = String(data: data, encoding: .utf8) {
                print(text)
            }
        } catch {
            fputs("生成 JSON 诊断报告失败：\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    } else {
        let mask: (String) -> String = { text in
            DiagnosticsExporter.redact(text, secrets: apiKey.map { [$0] } ?? [], redactPublicIPs: !showIP)
        }
        let displayedFingerprint = showIP
            ? report.configFingerprint
            : DiagnosticsExporter.redactedConfigFingerprint(settings: settings, customAPIKeyConfigured: apiKey != nil)
        print("统一环境门禁审计（共 \(report.checks.count) 项）")
        print("配置指纹：\(displayedFingerprint.prefix(24))…")
        print("硬门禁：\(report.hardPassCount)/\(report.hardTotalCount) 通过 · 总状态：\(report.overallStatus.label)")
        if let ip = report.exitIP, let country = report.exitCountry {
            print("出口：\(country) · \(showIP ? ip : "••••••••")")
        }
        for domain in CheckDomain.activeDomains {
            print("\n[\(domain.title)]")
            for item in report.checks(in: domain) {
                print("  [\(item.status.label)] [\(item.tier.rawValue)/\(item.enforcement.label)] \(item.id.title)：\(mask(item.summary))")
                if !item.nicDNSDetails.isEmpty {
                    for nic in item.nicDNSDetails {
                        let dnsList = nic.effectiveDNS.isEmpty ? "DHCP 自动" : nic.effectiveDNS.map(mask).joined(separator: ", ")
                        print("    - \(nic.serviceName) (\(nic.device), \(nic.state.label)): [\(nic.status.label)] \(dnsList) · \(mask(nic.reason))")
                    }
                }
            }
        }
        print("\n诊断结束：未启动或终止任何 Claude 进程，未修改代理、DNS 或保护状态。")
    }

    if report.l2Decision.mayLaunch {
        exit(0)
    } else if case .trip = report.l1Decision {
        exit(1)
    } else if report.blockingFailures.contains(where: { $0.status == .fail }) {
        exit(1)
    } else {
        exit(2)
    }
}

// Standard non-audit summary mode
let connection = LocalInspector.inspectConnection()
print("代理与路由：\(connection.health.summary)")
do {
    let settings = try store.load().settings
    print(FileManager.default.fileExists(atPath: store.url.path) ? "保护规则来源：已保存的用户设置" : "保护规则来源：首次运行默认设置")
    let installations = InstallationDiscovery.discover(settings: settings)
    let inspection = ProcessInspector.inspect(settings: settings, installations: installations)
    print("进程检查：\(inspection.health.summary)")
    if arguments.contains("--list-processes") {
        for target in inspection.targets {
            print("已识别 PID \(target.pid)：\(target.executable)")
        }
    }
    print("安装发现：Desktop \(installations.desktopApplications.count) 处 · CLI 命令 \(installations.cliCommands.count) 个 · 原生文件 \(installations.nativeExecutables.count) 个")
    if arguments.contains("--list-installations") {
        for app in installations.desktopApplications { print("Desktop 安装：\(app.path)") }
        for command in installations.cliCommands { print("CLI 入口：\(command.path)") }
    }
    print("Claude Code：\(installations.cliCommands.isEmpty ? "未找到" : "已找到")")
} catch {
    print("保护设置读取失败：\(error.localizedDescription)；安装范围与进程检查结果未知。")
}
if arguments.contains("--network") {
    let result: ExitHealth
    if let transport = connection.transport {
        result = await ExitInspector.inspect(transport: transport)
    } else {
        result = .unknown("没有可确认的代理或隧道路径，未发送出口请求。")
    }
    switch result {
    case .known(let observation):
        print("出口探针：有效；地区 \(observation.country)；地址默认隐藏")
        if arguments.contains("--show-ip") { print("出口 IP：\(observation.ip)") }
    case .unknown(let reason):
        print("出口探针：\(reason)")
    }
} else {
    print("未发送网络探测；使用 --network 或 --audit 启用统一门禁探测。")
}
print("诊断结束：未启动或终止任何 Claude 进程，未修改代理、DNS 或保护状态。")
exit(0)
