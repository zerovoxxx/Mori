import SwiftUI
import MoriCore

extension CoffeeLevel {
    var color: Color {
        switch self {
        case .safe: return .green
        case .info: return .blue
        case .warning: return .orange
        case .danger: return .red
        case .unknown: return .secondary
        }
    }
}

struct CoffeeView: View {
    @ObservedObject var model: CoffeeModel
    @State private var hideIP: Bool

    init(model: CoffeeModel, hideIP: Bool = false) {
        self.model = model
        _hideIP = State(initialValue: hideIP)
    }

    private var report: CoffeeReport? { model.report }
    private var risk: CoffeeRisk? { report?.risk.value }
    private var ip: String? { report?.claude.value?.ip }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            CoffeeCard("Net.Coffee 网络检测", icon: "cup.and.saucer.fill") {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 7) {
                        Label("结果仅用于展示与提醒，不参与启动门禁或自动急停。", systemImage: "info.circle")
                        Text("直接查询网站 API，沿用网站的评分分档与判断规则。")
                            .foregroundStyle(.secondary)
                    }.font(.system(size: 12))
                    Spacer()
                    Link("打开原站", destination: CoffeeInspector.sourceURL).font(.caption)
                }
                HStack(spacing: 10) {
                    if model.checking { ProgressView().controlSize(.small) }
                    Text(model.stage).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Toggle("隐藏 IP", isOn: $hideIP).toggleStyle(.checkbox).font(.caption)
                }
                if let completed = report?.completedAt {
                    Text("最近检测 \(completed.formatted(date: .numeric, time: .standard))\(model.stale ? " · 结果已失效" : "")")
                        .font(.caption).foregroundStyle(model.stale ? Color.orange : .secondary)
                }
                if let failure = model.failure {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            }

            if model.stale {
                Label("以下为上次检测结果，请重新检测后再参考。", systemImage: "clock.badge.exclamationmark")
                    .font(.caption).foregroundStyle(.orange)
            }

            EqualHeightRow(minimumHeight: 128) {
                exitCard("国内出口 IPv4", icon: "network", value: report?.domestic.value, error: report?.domestic.error)
                exitCard("Cloudflare 出口", icon: "cloud", value: report?.cloudflare.value?.ip, error: report?.cloudflare.error)
                exitCard("Claude AI 出口", icon: "globe.asia.australia", value: ip, error: report?.claude.error)
            }

            EqualHeightRow {
                CoffeeCard("信任评分 · Trust Score", icon: "gauge.with.dots.needle.50percent") {
                    let verdict = CoffeeRules.score(ip: ip, risk: risk)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(CoffeeRules.displayedScore(ip: ip, risk: risk).map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—")
                            .font(.system(size: 42, weight: .semibold, design: .rounded))
                            .foregroundStyle(color(verdict))
                        Text(verdict.text).font(.system(size: 14, weight: .medium)).foregroundStyle(color(verdict))
                    }
                    Text(verdict.detail).font(.caption).foregroundStyle(.secondary)
                    if let error = report?.risk.error { Text(error).font(.caption).foregroundStyle(.orange) }
                    Divider()
                    row("Claude 支持地区", CoffeeRules.region(ip: ip, risk: risk))
                    Text("分数与地区结论来自 Net.Coffee，不能保证账号可用或不受限制。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                CoffeeCard("Claude 出口属性", icon: "info.square") {
                    plainRow("地区", report?.geolocation[ip ?? ""]?.country ?? risk?.country)
                    plainRow("城市", report?.geolocation[ip ?? ""]?.city ?? risk?.city)
                    row("IP 属性", CoffeeRules.residential(risk))
                    plainRow("ASN", risk?.asn.map { "AS\($0)" })
                    plainRow("运营商", risk?.organization)
                    plainRow("数据范围", hideIP && risk?.cidr != nil ? "••••••••" : risk?.cidr)
                }
            }

            CoffeeCard("IP 安全检测", icon: "checkmark.shield") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 14) {
                    row("VPN", CoffeeRules.flag(risk?.isVPN, yes: "VPN", no: "未检测到"))
                    row("代理 Proxy", CoffeeRules.flag(risk?.isProxy, yes: "代理", no: "未检测到"))
                    row("Tor", CoffeeRules.flag(risk?.isTor, yes: "Tor", no: "未检测到"))
                    row("机器人 Crawler", CoffeeRules.flag(risk?.isCrawler))
                    row("滥用记录", CoffeeRules.flag(risk?.isAbuser, yes: "有记录", no: "无记录"))
                }
            }

            CoffeeCard("Claude 可用性与服务状态", icon: "waveform.path.ecg") {
                if let report {
                    ForEach(report.availability, id: \.host) { probe in
                        let verdict = CoffeeRules.availability(probe, risk: risk)
                        row(probe.host, CoffeeVerdict(verdict.text + (probe.reachable && CoffeeRules.restrictedName(risk) == nil ? " · \(probe.milliseconds) ms" : ""),
                                                     verdict.level))
                    }
                    if let service = report.service.value {
                        row("Claude 服务状态", CoffeeRules.service(service.indicator))
                    } else { row("Claude 服务状态", CoffeeVerdict(report.service.error ?? "尚未检测", .unknown)) }
                } else {
                    row("claude.ai", CoffeeVerdict("尚未检测", .unknown))
                    row("anthropic.com", CoffeeVerdict("尚未检测", .unknown))
                    row("Claude 服务状态", CoffeeVerdict("尚未检测", .unknown))
                }
                Text("沿用原站的连通性判断；请求能够完成不代表账号已获授权，也不代表模型调用成功。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            EqualHeightRow {
                CoffeeCard("DNS 泄露检测", icon: "point.3.connected.trianglepath.dotted") {
                    if let resolvers = report?.dns.value {
                        let verdict = CoffeeRules.dns(resolvers, claudeCountry: risk?.country)
                        row("状态", verdict)
                        ForEach(Array(resolvers.enumerated()), id: \.offset) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(displayIP(item.element.ip)).font(.system(size: 12, design: .monospaced))
                                if let geo = item.element.geo { Text(geo.summary).font(.caption2).foregroundStyle(.secondary) }
                            }.textSelection(.enabled)
                        }
                        if !verdict.detail.isEmpty { Text(verdict.detail).font(.caption).foregroundStyle(.secondary) }
                    } else { row("状态", CoffeeVerdict(report?.dns.error ?? "尚未检测", .unknown)) }
                }
                CoffeeCard("WebRTC / UDP 检测", icon: "antenna.radiowaves.left.and.right") {
                    if let browser = model.browser.value, browser.webRTCError == nil {
                        let verdict = CoffeeRules.udp(browser.candidates, claudeIP: ip)
                        row("状态", verdict)
                        ForEach(CoffeeRules.publicUDPAddresses(browser.candidates), id: \.self) { address in
                            Text(displayIP(address)).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        }
                        if !verdict.detail.isEmpty { Text(verdict.detail).font(.caption).foregroundStyle(.secondary) }
                    } else {
                        row("状态", CoffeeVerdict(model.browser.value?.webRTCError ?? model.browser.error ?? "尚未检测", .unknown))
                    }
                    Text("检测 WebKit 的 UDP 路径。HTTPS 代理不代理 UDP，此结果不是 Claude Code 流量证明。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            CoffeeCard("浏览器设备信息", icon: "desktopcomputer") {
                if let browser = model.browser.value {
                    let timezone = CoffeeRules.timezone(browser, risk: risk)
                    row("时区", timezone)
                    Text(timezone.detail).font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    let language = CoffeeRules.language(browser.languages, risk: risk)
                    row("语言", language)
                    if !language.detail.isEmpty {
                        Text(language.detail).font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    plainRow("平台", browser.platform)
                    plainRow("Cookie", browser.cookiesEnabled ? "已启用" : "已禁用")
                    plainRow("网络类型", browser.networkType)
                    plainRow("触屏", browser.touchPoints > 0 ? "是" : "否")
                    plainRow("Do Not Track", browser.doNotTrack)
                    plainRow("WebGL 渲染器", browser.webglRenderer)
                    plainRow("Canvas 指纹", browser.canvasHash)
                    plainRow("WebGL 指纹", browser.webglHash)
                    Text(browser.userAgent).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                } else { Text(model.browser.error ?? "尚未检测").font(.caption).foregroundStyle(.secondary) }
                Text("这些信息属于应用内 WebKit 浏览器环境，不是 Claude Code 进程指纹；仅本地展示，不上报设备信息。")
                    .font(.caption).foregroundStyle(.secondary)
            }

            CoffeeCard("Claude 出口历史", icon: "clock.arrow.circlepath") {
                HStack {
                    Text("最近 6 条，仅保存在本机；同一 IP 在 24 小时内不重复记录。").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("清除") { model.clearHistory() }.disabled(model.history.isEmpty && model.historyError == nil)
                }
                if model.history.isEmpty { Text("暂无记录").font(.caption).foregroundStyle(.secondary) }
                ForEach(model.history) { entry in
                    HStack {
                        Text(entry.time.formatted(date: .numeric, time: .shortened)).foregroundStyle(.secondary)
                        Spacer()
                        Text(displayIP(entry.ip)).font(.system(size: 12, design: .monospaced))
                        Text("\(entry.country.uppercased()) \(entry.city)").foregroundStyle(.secondary)
                    }.font(.caption).textSelection(.enabled)
                }
                if let error = model.historyError { Text(error).font(.caption).foregroundStyle(.orange) }
            }
        }
    }

    private func color(_ verdict: CoffeeVerdict) -> Color { model.stale ? .secondary : verdict.level.color }

    private func displayIP(_ value: String) -> String {
        if hideIP { return "••••••••" }
        return value
    }

    private func row(_ title: String, _ verdict: CoffeeVerdict) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(verdict.text).fontWeight(.medium).foregroundStyle(color(verdict)).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }.font(.system(size: 12)).accessibilityElement(children: .combine)
    }

    private func plainRow(_ title: String, _ value: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value.flatMap { $0.isEmpty ? nil : $0 } ?? "未知").multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }.font(.system(size: 12))
    }

    private func exitCard(_ title: String, icon: String, value: String?, error: String?) -> some View {
        CoffeeCard(title, icon: icon) {
            Text(value.map(displayIP) ?? (model.checking ? "正在检测…" : "尚无结果"))
                .font(.system(size: 14, weight: .medium, design: .monospaced)).textSelection(.enabled)
                .foregroundStyle(model.stale ? Color.secondary : .primary)
            if let value, let geo = report?.geolocation[value] {
                Text(geo.summary).font(.caption).foregroundStyle(.secondary)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.orange) }
        }
    }
}

private struct CoffeeCard<Content: View>: View {
    let title: String
    let icon: String
    let content: Content

    init(_ title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 16, height: 16)
                Text(title)
            }.font(.system(size: 13, weight: .semibold)).accessibilityElement(children: .combine)
            content
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }
}
