import SwiftUI
import MoriCore

/// AKClash's live contract: no NoLock preferences, DNS compliance or saved switches.
struct AKClashView: View {
    let report: VPNPageReport
    var body: some View {
        VPNPageResults(title: "AKClash 身份与实际接管", checks: report.liveChecks)
        VPNPageResults(title: "ChatGPT 本次请求", checks: report.networkChecks)
        VPNPageCard(title: "AKClash 双开约定", icon: "info.circle") {
            Text("本页约定 System proxy 与 TUN 同时开启，并各自关联 AKClash 核心。单一路径或 HTTPS 成功不能抵消另一项缺失；这不是 AKClash 产品自身的强制要求。")
            Text("GUI 未检出不代表服务核心未运行；不要求 GUI 直接父子关系，也不要求 TCP 控制器。仅描述已观察到的核心事实，不推断具体服务启动方式。")
            Text("本页只读当前实际接管，不读取保存配置或订阅；实际 DNS/DoH 未验证，没有据此给出 DNS 安全通过。")
        }.font(.system(size: 12)).foregroundStyle(.secondary)
        VPNPageScope()
    }
}
