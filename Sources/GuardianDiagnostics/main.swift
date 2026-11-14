import Foundation
import GuardianCore

let connection = LocalInspector.inspectConnection()
print("代理与路由：\(connection.health.summary)")
let settings = (try? StateStore().load().settings) ?? GuardianSettings()
let inspection = ProcessInspector.inspect(settings: settings)
print("进程检查：\(inspection.health.summary)")
if CommandLine.arguments.contains("--list-processes") {
    for target in inspection.targets {
        print("已识别 PID \(target.pid)：\(target.executable)")
    }
}
let installations = InstallationDiscovery.discover(settings: settings)
print("安装发现：Desktop \(installations.desktopApplications.count) 处 · CLI 命令 \(installations.cliCommands.count) 个 · 原生文件 \(installations.nativeExecutables.count) 个")
if CommandLine.arguments.contains("--list-installations") {
    for app in installations.desktopApplications { print("Desktop 安装：\(app.path)") }
    for command in installations.cliCommands { print("CLI 入口：\(command.path)") }
}
print("Claude Code：\(installations.cliCommands.isEmpty ? "未找到" : "已找到")")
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
        ? "默认出口探针未执行；以下运行独立的 coffee 检测。"
        : "未发送网络探测；使用 --network 启用 Cloudflare 出口查询。")
}
if CommandLine.arguments.contains("--coffee") {
    if let transport = connection.transport {
        let report = await CoffeeInspector.inspect(transport: transport)
        print("coffee 检测：\(transport.summary)")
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
        print("WebRTC 与设备信息请在应用的 coffee检测 页面查看。")
        print("coffee 结果仅展示与提醒，不参与启动门禁或急停。")
    } else { print("coffee 检测未执行：没有可确认的代理或隧道路径。") }
}
print("诊断结束：未启动或终止任何 Claude 进程，未更改保护状态。")
