import SwiftUI
import GuardianCore

extension NoLockLevel {
    var color: Color {
        switch self {
        case .pass: return .green
        case .failure: return .red
        case .warning: return .orange
        case .unknown: return .secondary
        case .info: return .blue
        }
    }

    var label: String {
        switch self {
        case .pass: return "通过"
        case .failure: return "异常"
        case .warning: return "提醒"
        case .unknown: return "未确认"
        case .info: return "说明"
        }
    }

    var icon: String {
        switch self {
        case .pass: return "checkmark.circle.fill"
        case .failure: return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.circle"
        case .info: return "info.circle.fill"
        }
    }
}

struct NoLockView: View {
    @ObservedObject var model: NoLockModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            card("NoLock 只读诊断", icon: "network") {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.report?.summary ?? "等待检测")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(model.stale ? Color.secondary : (model.report?.overallLevel.color ?? .secondary))
                        Text("System proxy 和 TUN 必须同时开启。")
                            .font(.system(size: 13, weight: .medium))
                        Text("只读取配置与连接状态，不切换 NoLock、不修改 DNS，也不参与启动门禁或自动急停。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.checking { ProgressView().controlSize(.small) }
                }
                Text(model.stage).font(.caption).foregroundStyle(.secondary)
                if let report = model.report {
                    HStack(spacing: 16) {
                        ForEach([NoLockLevel.pass, .failure, .warning, .unknown], id: \.rawValue) { level in
                            let count = report.checks.filter { $0.level == level }.count
                            Label("\(level.label) \(count)", systemImage: level.icon)
                                .foregroundStyle(model.stale ? Color.secondary : level.color)
                        }
                    }.font(.caption)
                }
                if let checkedAt = model.report?.checkedAt {
                    Text("最近检测 \(checkedAt.formatted(date: .numeric, time: .standard))\(model.stale ? " · 结果已失效" : "")")
                        .font(.caption).foregroundStyle(model.stale ? Color.orange : .secondary)
                }
                if let failure = model.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            }

            if let report = model.report {
                card("检查结果", icon: "checklist") {
                    ForEach(Array(report.checks.enumerated()), id: \.element.id) { index, check in
                        if index > 0 { Divider() }
                        checkRow(check)
                    }
                }
            } else {
                card("检查范围", icon: "list.bullet.clipboard") {
                    Text("网卡 DNS 设置、NoLock 保存的 DNS 复写与 redir-host、Cloudflare DoH 主上游和引导 DNS 设置、实际系统代理与隧道，以及 ChatGPT 连通性。")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }

            card("如何理解 DNS 结果", icon: "info.circle") {
                Text("本页核对保存的主 DNS 是否配置为 Cloudflare DoH。Default nameserver 和 Proxy nameserver 用于引导与代理节点解析，阿里 DoH 的 #DIRECT 仍采用 HTTPS，不等于网站 DNS 泄露。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Text("保存设置不代表核心实际加载的 DNS，也不能证明实际查询的上游或 DoH。网络检查仅验证 Guardian 经确认路径对 ChatGPT 的 HTTP 请求，不代表 Safari、Claude 或所有应用的路径。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Text("校内网模式是组合开关，至少联动 DNS 复写与 Use hosts；关闭会同时关闭两项。本页不由此推断校内网模式当前状态，也不切换开关。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                HStack(spacing: 16) {
                    Link("手动验证 Cloudflare", destination: URL(string: "https://one.one.one.one/help/")!)
                    Link("手动验证 Coffee DNS", destination: URL(string: "https://ip.net.coffee/dns/")!)
                }.font(.caption)
            }
        }
    }

    private func checkRow(_ check: NoLockCheck) -> some View {
        let color = model.stale ? Color.secondary : check.level.color
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: check.level.icon).foregroundStyle(color)
                .font(.system(size: 15)).frame(width: 20).padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(check.title).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    Text(check.level.label).font(.system(size: 11, weight: .medium))
                        .foregroundStyle(color)
                }
                Text(check.summary).font(.system(size: 13)).foregroundStyle(color)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !check.detail.isEmpty {
                    Text(check.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
        }.accessibilityElement(children: .combine)
    }

    private func card<Content: View>(_ title: String, icon: String,
                                    @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: icon).font(.system(size: 13, weight: .semibold))
            content()
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }
}
