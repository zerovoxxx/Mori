import Foundation
import MoriCore
import Darwin

let arguments = Set(CommandLine.arguments.dropFirst())
if arguments.contains("--help") || arguments.contains("-h") {
    print("""
    mori-diagnostics [--network] [--coffee] [--show-ip]
                         [--list-processes] [--list-installations]
                         [--nolock [--local-only]]

    --nolock      运行独立的只读 NoLock 检测；System proxy 与 TUN 必须同时开启。
    --local-only  NoLock 仅检查本机设置、端口和路由，不执行 ChatGPT HTTP 探测。
    --coffee      运行 Net.Coffee HTTP/DNS 检测。
    --network     运行原有的 Cloudflare 出口查询。
    --show-ip     显示原有网络/Coffee 检测取得的公网 IP。

    NoLock 退出码：0=未发现失败/未知，1=存在失败，2=存在未知。
    所有诊断均不会修改代理、DNS、NoLock 或保护状态，也不会启动/终止 Claude。
    """)
    exit(0)
}
if arguments.contains("--local-only") &&
    (!arguments.contains("--nolock") || !arguments.isDisjoint(with: ["--network", "--coffee"])) {
    fputs("--local-only 必须与 --nolock 一起使用，不能与 --network 或 --coffee 混用。\n", stderr)
    exit(64)
}

var noLockExitCode: Int32 = 0
let runStandard = !arguments.contains("--nolock") ||
    !arguments.isDisjoint(with: ["--network", "--coffee", "--list-processes", "--list-installations"])

if runStandard {
    let connection = LocalInspector.inspectConnection()
    print("代理与路由：\(connection.health.summary)")
    do {
        let store = StateStore()
        let settings = try store.load().settings
        print(FileManager.default.fileExists(atPath: store.url.path) ? "保护规则来源：已保存的用户设置" : "保护规则来源：首次运行默认设置")
        let installations = InstallationDiscovery.discover(settings: settings)
        let inspection = ProcessInspector.inspect(settings: settings, installations: installations)
        print("进程检查：\(inspection.health.summary)")
        if CommandLine.arguments.contains("--list-processes") {
            for target in inspection.targets {
                print("已识别 PID \(target.pid)：\(target.executable)")
            }
        }
        print("安装发现：Desktop \(installations.desktopApplications.count) 处 · CLI 命令 \(installations.cliCommands.count) 个 · 原生文件 \(installations.nativeExecutables.count) 个")
        if CommandLine.arguments.contains("--list-installations") {
            for app in installations.desktopApplications { print("Desktop 安装：\(app.path)") }
            for command in installations.cliCommands { print("CLI 入口：\(command.path)") }
        }
        print("Claude Code：\(installations.cliCommands.isEmpty ? "未找到" : "已找到")")
    } catch {
        print("保护设置读取失败：\(error.localizedDescription)；安装范围与进程检查结果未知。")
    }
    if CommandLine.arguments.contains("--network") {
        let result: ExitHealth
        if let transport = connection.transport {
            result = await ExitInspector.inspect(transport: transport)
        } else {
            result = .unknown("没有可确认的代理或隧道路径，未发送出口请求。")
        }
        switch result {
        case .known(let observation):
            print("出口探针：有效；地区 \(observation.country)；地址默认隐藏")
            if CommandLine.arguments.contains("--show-ip") { print("出口 IP：\(observation.ip)") }
        case .unknown(let reason): print("出口探针：\(reason)")
        }
    } else {
        print(CommandLine.arguments.contains("--coffee")
            ? "默认出口探针未执行；以下运行独立的 Coffee 检测。"
            : "未发送网络探测；使用 --network 启用 Cloudflare 出口查询。")
    }
    if CommandLine.arguments.contains("--coffee") {
        if let transport = connection.transport {
            let report = await CoffeeInspector.inspect(transport: transport)
            print("Coffee 检测：\(transport.summary)")
            print("Cloudflare 出口：\(report.cloudflare.value?.country ?? report.cloudflare.error ?? "未知")")
            print("Claude 出口：\(report.claude.value?.country ?? report.claude.error ?? "未知")")
            let verdict = CoffeeRules.score(ip: report.claude.value?.ip, risk: report.risk.value)
            let score = CoffeeRules.displayedScore(ip: report.claude.value?.ip, risk: report.risk.value).map { String($0) } ?? "无数据"
            print("Net.Coffee 信任分：\(score) · \(verdict.text)")
            if let error = report.risk.error { print("风险接口：\(error)") }
            if let resolvers = report.dns.value {
                let verdict = CoffeeRules.dns(resolvers, claudeCountry: report.risk.value?.country)
                print("DNS：\(verdict.text) · \(resolvers.count) 个解析器")
            } else { print("DNS：\(report.dns.error ?? "未知")") }
            for probe in report.availability {
                print("连通性 \(probe.host)：\(CoffeeRules.availability(probe, risk: report.risk.value).text)")
            }
            if let service = report.service.value { print("服务状态：\(CoffeeRules.service(service.indicator).text)") }
            if CommandLine.arguments.contains("--show-ip"), let observation = report.claude.value {
                print("Claude 出口 IP：\(observation.ip)")
            }
            print("WebRTC 与设备信息请在应用的 Coffee检测 页面查看。")
            print("Coffee 结果仅展示与提醒，不参与启动门禁或急停。")
        } else { print("Coffee 检测未执行：没有可确认的代理或隧道路径。") }
    }
}

if arguments.contains("--nolock") {
    let localOnly = arguments.contains("--local-only")
    let report = await NoLockInspector.inspect(includeNetwork: !localOnly)
    print("NoLock 检测：\(report.summary)")
    print("检测时间：\(report.checkedAt.formatted(date: .numeric, time: .standard))")
    print(localOnly ? "范围：仅本机设置、端口和路由；未执行 ChatGPT HTTP 探测。"
                    : "范围：本机配置、端口、路由及已确认路径的 ChatGPT 连通性；不写入 NoLock 设置。")
    for check in report.checks {
        let label: String
        switch check.level {
        case .pass: label = "通过"
        case .warning: label = "提醒"
        case .failure: label = "失败"
        case .unknown: label = "未知"
        case .info: label = "说明"
        }
        print("[\(label)] \(check.title)：\(check.summary)")
        if !check.detail.isEmpty { print("  \(check.detail)") }
    }
    if report.checks.contains(where: { $0.level == .failure }) { noLockExitCode = 1 }
    else if report.checks.contains(where: { $0.level == .unknown }) { noLockExitCode = 2 }
    print("NoLock 结果仅用于展示与提醒，不参与启动门禁或自动急停。")
}

print("诊断结束：未启动或终止任何 Claude 进程，未修改代理、DNS、NoLock 或保护状态。")
exit(noLockExitCode)
