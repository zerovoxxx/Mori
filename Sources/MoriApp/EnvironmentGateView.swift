import AppKit
import SwiftUI
import MoriCore

extension CheckStatus {
    var color: Color {
        switch self {
        case .pass: return .green
        case .warn: return .orange
        case .fail: return .red
        case .unknown: return .orange
        case .skip: return .secondary
        }
    }

    var icon: String {
        switch self {
        case .pass: return "checkmark.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .fail: return "xmark.octagon.fill"
        case .unknown: return "questionmark.circle.fill"
        case .skip: return "minus.circle.fill"
        }
    }
}

struct EnvironmentGateView: View {
    @ObservedObject var model: MoriModel
    let appVersion: String
    @State private var expandedDomains: Set<CheckDomain> = Set(CheckDomain.activeDomains)
    @State private var expandedChecks: Set<CheckID> = [.leakNICDNS]
    @State private var exportStatus: String?

    init(model: MoriModel, appVersion: String = "unknown",
         initialExpandedChecks: Set<CheckID> = [.leakNICDNS]) {
        self.model = model
        self.appVersion = appVersion
        _expandedChecks = State(initialValue: initialExpandedChecks)
    }

    private var report: AuditReport { model.auditReport }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            headerCard
            summaryStrip
            ForEach(CheckDomain.activeDomains) { domain in
                domainCard(domain)
            }
            historyCard
        }
    }

    private var headerCard: some View {
        GateCard("统一环境门禁检测", icon: "shield.lefthalf.filled.badge.checkmark") {
            HStack(alignment: .center, spacing: 12) {
                overallBadge
                VStack(alignment: .leading, spacing: 4) {
                    Text("硬门禁 \(report.hardPassCount)/\(report.hardTotalCount) 通过 · 共 \(report.checks.count) 项")
                        .font(.system(size: 13, weight: .semibold))
                    Text(model.auditStage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button {
                    NSWorkspace.shared.open(NetCoffeeProvider.sourceURL)
                } label: {
                    Label("打开原站", systemImage: "safari")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .font(.caption)
                .help(NetCoffeeProvider.sourceURL.absoluteString)
                Button("导出脱敏诊断") { exportDiagnostics() }
                    .font(.caption)
            }
            HStack(spacing: 12) {
                if model.auditRunning {
                    ProgressView().controlSize(.small)
                    Button("取消检测") { model.cancelAudit() }
                }
                Button {
                    model.startFullAudit(forceRefresh: true)
                } label: {
                    Label("立即全检", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.auditRunning || model.validating)
                Toggle("隐藏 IP", isOn: $model.hideIP)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                Spacer()
                Text("最近更新 \(report.completedAt.formatted(date: .omitted, time: .standard))\(model.auditStale ? " · 结果待刷新" : "")")
                    .font(.caption2)
                    .foregroundStyle(model.auditStale ? Color.orange : .secondary)
            }
            if let exportStatus {
                Text(exportStatus).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var overallBadge: some View {
        let status = report.overallStatus
        return HStack(spacing: 6) {
            Image(systemName: status.icon)
            Text(status.label)
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(status.color)
        .background(status.color.opacity(0.12), in: Capsule())
    }

    private var summaryStrip: some View {
        EqualHeightRow(minimumHeight: 112) {
            GateCard("国内参照 IP", icon: "network") {
                Text(report.domesticIP.map(displayIP) ?? "尚无结果")
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
                Text("仅用于对照展示，不参与门禁判定")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            GateCard("Cloudflare 出口", icon: "cloud") {
                Text(report.cloudflareExit.map { displayIP($0.ip) } ?? "尚无结果")
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
                Text(report.cloudflareExit.map { "地区 \($0.country)" } ?? "等待多目标 trace")
                    .font(.caption).foregroundStyle(.secondary)
            }
            GateCard("Claude AI 出口", icon: "globe.asia.australia") {
                Text((report.claudeExit?.ip ?? report.exitIP).map(displayIP) ?? "尚无结果")
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)
                Text((report.claudeExit?.country ?? report.exitCountry).map { "地区 \($0) · 目标 \(model.state.settings.country)" } ?? "等待检测")
                    .font(.caption).foregroundStyle(.secondary)
            }
            let isRiskOnly = report.trustScore == nil && report.riskScore != nil
            GateCard(isRiskOnly ? "IP 风险评分" : "IP 信誉评分", icon: "gauge.with.dots.needle.50percent") {
                let numericScore = report.trustScore ?? report.riskScore
                let scoreText = numericScore.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "—"
                let scoreStatus = report.check(.ipTrustScore)?.status ?? .unknown
                let directionHint = report.trustScore != nil ? "越高越纯净" : (report.riskScore != nil ? "越低越安全" : "")
                let providerLabel = report.providerName ?? model.state.settings.auditPolicy.providerKind.label
                Text(scoreText)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(scoreStatus.color)
                Text(directionHint.isEmpty ? providerLabel : "\(providerLabel) · \(directionHint)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func domainCard(_ domain: CheckDomain) -> some View {
        let items = report.checks(in: domain)
        let expanded = expandedDomains.contains(domain)
        return GateCard(domain.title, icon: domain.icon, headerTrailing: {
            HStack(spacing: 8) {
                Text("\(items.filter { $0.status == .pass }.count)/\(items.count) 通过")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(expanded ? "收起" : "展开") {
                    if expanded { expandedDomains.remove(domain) }
                    else { expandedDomains.insert(domain) }
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }) {
            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(items) { item in
                        checkRow(item)
                        if item.id != items.last?.id {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func checkRow(_ item: AuditCheckResult) -> some View {
        let isExpanded = expandedChecks.contains(item.id)
        let hasExtra = !item.detail.isEmpty || !item.nicDNSDetails.isEmpty || !item.metadata.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: item.status.icon)
                    .foregroundStyle(item.status.color)
                    .frame(width: 16, height: 16)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.id.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(item.status == .skip ? .secondary : .primary)
                        pill(item.tier.label, color: .secondary)
                        pill(item.status.label, color: item.status.color)
                        if item.fromCache {
                            pill("缓存", color: .blue)
                        }
                    }
                    Text(maskedText(item.summary))
                        .font(.caption)
                        .foregroundStyle(item.status == .skip ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    if item.id == .leakWebRTCUDP, case .systemHTTPS = model.transport {
                        Button("强制实测 UDP") {
                            model.runForcedSTUNProbe()
                        }
                        .font(.caption)
                        .disabled(model.auditRunning || model.validating)
                    }

                    if item.enforcement.isHard {
                        pill("硬门禁", color: .red)
                    } else {
                        configurableControl(for: item.id)
                    }

                    if hasExtra {
                        Button(isExpanded ? "收起明细" : "展开明细") {
                            if isExpanded { expandedChecks.remove(item.id) }
                            else { expandedChecks.insert(item.id) }
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            if isExpanded && hasExtra {
                VStack(alignment: .leading, spacing: 6) {
                    if !item.detail.isEmpty {
                        Text(maskedText(item.detail))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !item.nicDNSDetails.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(item.nicDNSDetails) { nic in
                                nicDetailRow(nic)
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if !item.metadata.isEmpty && item.nicDNSDetails.isEmpty {
                        let visibleMeta = item.metadata
                            .sorted(by: { $0.key < $1.key })
                            .filter { !$0.value.isEmpty }
                        if !visibleMeta.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(visibleMeta, id: \.key) { pair in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text(pair.key).font(.caption2).foregroundStyle(.secondary)
                                        Text(maskedText(pair.value))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                            .padding(8)
                            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .padding(.leading, 26)
            }
        }
    }

    private func nicDetailRow(_ nic: PhysicalNICDNSDetail) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: nic.status.icon)
                    .font(.caption)
                    .foregroundStyle(nic.status.color)
                Text("\(nic.serviceName)（\(nic.device) · \(nic.hardwarePort)）")
                    .font(.system(size: 12, weight: .medium))
                pill(nic.state.label, color: nic.state == .active ? .blue : .secondary)
                pill(nic.status.label, color: nic.status.color)
                Spacer()
            }
            HStack(spacing: 14) {
                Text("静态 DNS：\(nic.staticDNS.isEmpty ? "DHCP 自动" : nic.staticDNS.map(displayIP).joined(separator: ", "))")
                Text("实时 scoped DNS：\(nic.scopedLiveDNS.isEmpty ? "无" : nic.scopedLiveDNS.map(displayIP).joined(separator: ", "))")
            }
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
            Text(maskedText(nic.reason))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func configurableControl(for id: CheckID) -> some View {
        let current = model.state.settings.auditPolicy.configurableAction(for: id)
        return HStack(spacing: 2) {
            ForEach(ConfigurableAction.allCases, id: \.self) { action in
                Button {
                    model.updateCheckAction(action, for: id)
                } label: {
                    Text(action.label)
                        .font(.system(size: 11, weight: current == action ? .semibold : .regular))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .foregroundStyle(current == action ? Color.white : Color.secondary)
                        .background(
                            current == action ? actionColor(action) : Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 5)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func actionColor(_ action: ConfigurableAction) -> Color {
        switch action {
        case .block: return .red
        case .warn: return .orange
        case .skip: return .gray
        }
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: Capsule())
    }

    private var historyCard: some View {
        GateCard("本地出口历史", icon: "clock.arrow.circlepath") {
            HStack {
                Text("最近 6 条（24h 同 IP 去重）· 48h 不同出口 IP：\(model.distinctIPCount48h) 个")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("清除") { model.clearExitHistory() }
                    .disabled(model.exitHistory.isEmpty && model.exitHistoryError == nil)
            }
            if model.displayedHistory.isEmpty {
                Text("暂无出口记录").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(model.displayedHistory) { entry in
                    HStack {
                        Text(entry.time.formatted(date: .numeric, time: .shortened))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(displayIP(entry.ip))
                            .font(.system(size: 12, design: .monospaced))
                        Text("\(entry.country.uppercased()) \(entry.city)")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .textSelection(.enabled)
                }
            }
            if let err = model.exitHistoryError {
                Text(err).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func displayIP(_ raw: String) -> String {
        if model.hideIP && IPAddress.isPublic(raw) { return "••••••••" }
        if model.hideIP && raw.contains(".") && !raw.hasPrefix("192.168.") && !raw.hasPrefix("10.") && !raw.hasPrefix("127.") {
            return "••••••••"
        }
        return raw
    }

    private func maskedText(_ text: String) -> String {
        guard model.hideIP else { return text }
        return DiagnosticsExporter.redact(text)
            .replacingOccurrences(of: "[REDACTED_IP]", with: "••••••••")
            .replacingOccurrences(of: "[REDACTED_IPv6]", with: "••••••••")
    }

    private func exportDiagnostics() {
        do {
            let data = try model.exportRedactedDiagnosticsJSON(appVersion: appVersion)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "mori-redacted-diagnostics.json"
            panel.canCreateDirectories = true
            if panel.runModal() == .OK, let dest = panel.url {
                try data.write(to: dest, options: .atomic)
                exportStatus = "已导出脱敏诊断报告至 \(dest.lastPathComponent)（已擦除公网 IP 与密钥）。"
            }
        } catch {
            exportStatus = "导出诊断报告失败：\(error.localizedDescription)"
        }
    }
}

private struct GateCard<Content: View, Trailing: View>: View {
    let title: String
    let icon: String
    let trailing: Trailing
    let content: Content

    init(_ title: String, icon: String,
         @ViewBuilder headerTrailing: () -> Trailing = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.trailing = headerTrailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 16, height: 16)
                Text(title)
                Spacer()
                trailing
            }
            .font(.system(size: 13, weight: .semibold))
            .accessibilityElement(children: .combine)
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(Color.primary.opacity(0.06), lineWidth: 1))
    }
}
