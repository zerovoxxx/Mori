import SwiftUI
import MoriCore

/// NoLock-only saved DNS contract. AKClash never renders this component.
struct NoLockView: View {
    let report: VPNPageReport
    var body: some View {
        VPNPageResults(title: "客户端身份与实际接管", checks: report.liveChecks)
        VPNPageResults(title: "ChatGPT 本次请求", checks: report.networkChecks)
        VPNPageResults(title: "物理网卡 DNS 设置", checks: report.physicalDNSChecks)
        VPNPageCard(title: "NoLock 保存设置", icon: "checklist") {
            Text("保存设置不等于当前生效配置；下列颜色只评价保存约定，不证明 NoLock 正在运行。")
                .font(.caption).foregroundStyle(.secondary)
            if let date = report.savedCheckedAt {
                Text("保存设置采集 \(date.formatted(date: .numeric, time: .standard))；本地复核不会重读配置或 DNS。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("等待本次完整检测读取保存设置。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            VPNPageRows(checks: report.configurationChecks)
        }
        VPNPageCard(title: "如何理解 DNS 结果", icon: "info.circle") {
            Text("本页核对保存的主 DNS 是否配置为 Cloudflare DoH。Default nameserver 和 Proxy nameserver 用于引导与代理节点解析，阿里 DoH 的 #DIRECT 仍采用 HTTPS，不等于网站 DNS 泄露。")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Text("保存设置不代表核心实际加载的 DNS，也不能证明实际查询的上游或 DoH。网络检查仅验证 Mori 经确认路径对 ChatGPT 的 HTTP 请求，不代表 Safari、Claude 或所有应用的路径。")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Text("校内网模式是组合开关，至少联动 DNS 复写与 Use hosts；关闭会同时关闭两项。本页不由此推断校内网模式当前状态，也不切换开关。")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Link("手动验证 Cloudflare", destination: URL(string: "https://one.one.one.one/help/")!)
                Link("手动验证 Coffee DNS", destination: URL(string: "https://ip.net.coffee/dns/")!)
            }.font(.caption)
        }
        VPNPageScope()
    }
}
