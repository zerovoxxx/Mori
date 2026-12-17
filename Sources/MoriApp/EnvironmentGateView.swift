import SwiftUI
import MoriCore

enum MoriGateFilter: String, CaseIterable, Sendable {
    case all
    case attention
    case blocking
    case warning
}

struct MoriGateRowAnchor: Hashable {
    let checkID: CheckID
}

struct EnvironmentGateView: View {
    static let titleColumnWidth: CGFloat = 250
    static let policyColumnMinWidth: CGFloat = 92

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var model: MoriModel
    var onRequestEnableProtection: (() -> Void)?
    var onSelectScrollTarget: ((MoriGateRowAnchor) -> Void)? = nil

    @State private var filter: MoriGateFilter = .all
    @State private var expandedCheckID: CheckID?

    init(model: MoriModel,
         initialExpandedCheckID: CheckID? = nil,
         onRequestEnableProtection: (() -> Void)? = nil,
         onSelectScrollTarget: ((MoriGateRowAnchor) -> Void)? = nil) {
        self.model = model
        self.onRequestEnableProtection = onRequestEnableProtection
        self.onSelectScrollTarget = onSelectScrollTarget
        _expandedCheckID = State(initialValue: model.focusedCheckID ?? initialExpandedCheckID)
    }

    private var report: AuditReport { model.auditReport }
    private var presentation: GatePresentation { model.gatePresentation }

    private var filteredChecks: [AuditCheckResult] {
        switch filter {
        case .all: return report.checks
        case .attention: return presentation.attention
        case .blocking: return report.checks.filter(\.isBlockingStrategy)
        case .warning: return report.checks.filter { !$0.isBlockingStrategy }
        }
    }

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)

        VStack(alignment: .leading, spacing: 12) {
            if model.state.lockedReason != nil {
                lockActions(model.state.enabled ? "保护已锁定，确认环境正常后点击解锁" : "保护已锁定，先启用保护再解锁",
                            issue: presentation.currentIssue, palette: palette)
            }
            summaryBar(palette: palette)

            MoriGatePulseMatrix(
                presentation: presentation,
                selectedCheckID: expandedCheckID,
                showExpandAllButton: false,
                onSelectCheck: { id in
                    focusCheck(id)
                }
            )

            filterToolbar(palette: palette)

            let visibleDomains = CheckDomain.activeDomains.compactMap { domain -> (CheckDomain, [AuditCheckResult])? in
                // Fixed canonical 6-domain and 22-check order (no re-sorting toggle).
                let items = CheckID.checks(in: domain).compactMap { id in
                    filteredChecks.first(where: { $0.id == id })
                }
                return items.isEmpty ? nil : (domain, items)
            }

            if visibleDomains.isEmpty {
                Text("当前筛选下没有检测项")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.ink3)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 36)
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(visibleDomains, id: \.0.id) { domain, items in
                        domainSection(domain: domain, items: items, palette: palette)
                    }
                }
                .padding(.top, 2)
            }

            historyLedger(palette: palette)
        }
        .onAppear {
            if let focused = model.focusedCheckID {
                focusCheck(focused)
            }
        }
        .onChange(of: model.focusRequestToken) { _ in
            if let target = model.focusedCheckID {
                focusCheck(target)
            } else {
                filter = .all
                expandedCheckID = nil
            }
        }
    }

    private func focusCheck(_ id: CheckID) {
        filter = .all
        expandedCheckID = id
        onSelectScrollTarget?(MoriGateRowAnchor(checkID: id))
    }

    private func lockActions(_ message: String, issue: AuditCheckResult? = nil, palette: MoriPalette) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.state.enabled ? issue.map { "保护已锁定 · 先检查「\($0.id.title)」" } ?? message : message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.fail)
                if let issue {
                    Text(MoriTextMasker.protectionMessage(issue.summary, hideIP: model.hideIP))
                        .font(.system(size: 13))
                        .foregroundStyle(palette.ink)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let issue {
                Button("查看详情") { focusCheck(issue.id) }
                    .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
            }
            Button(model.state.enabled ? "检查并解锁" : "启用保护") {
                if model.state.enabled { model.recover() } else { onRequestEnableProtection?() }
            }
            .buttonStyle(MoriButtonStyle(variant: .primary, compact: true))
            .disabled(model.state.enabled && (model.checking || model.stopping || model.validating))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(palette.failBg, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.failBorder, lineWidth: 1))
    }

    // MARK: - Top Summary Bar (3-Hop Egress + 48pt Trust Ring & 5 Risk Chips)

    private func summaryBar(palette: MoriPalette) -> some View {
        let claudeIP = report.claudeExit?.ip
        let claudeCountry = report.claudeExit?.country
        let claudeIPColor: Color = {
            if case .trip = report.l1Decision { return palette.fail }
            return palette.brand
        }()
        let claudeGeo = claudeCountry.map { "地区 \($0)" } ?? "待检测"

        let trustRingData: (progress: Double?, text: String, tone: MoriTone, titlePrefix: String) = {
            if let trust = report.trustScore {
                let tone: MoriTone = trust >= 80 ? .pass : (trust >= 25 ? .warn : .fail)
                return (trust / 100.0, String(format: "%.0f", trust), tone, "IP 信任分")
            }
            if let risk = report.riskScore {
                let threshold = model.state.settings.auditPolicy.customReputationThreshold
                let tone: MoriTone = (risk >= threshold) ? .fail : (risk >= 30 ? .warn : .pass)
                let text = risk.formatted(.number.precision(.fractionLength(0...1)))
                return (risk / 100.0, text, tone, "IP 风险分")
            }
            return (nil, "—", .neutral, "IP 信任分")
        }()
        let providerLabel = report.providerName ?? model.state.settings.auditPolicy.providerKind.label
        let netTone: MoriTone = {
            switch report.isResidentialNetwork {
            case true: return .pass
            case false: return .warn
            case nil: return .neutral
            }
        }()
        return HStack(alignment: .top, spacing: 0) {
            // Left: 3-Hop Egress Comparison
            HStack(alignment: .top, spacing: 10) {
                hopColumn(
                    label: "国内出口",
                    ip: report.domesticIP.map { MoriTextMasker.maskIP($0, hideIP: model.hideIP) } ?? "待检测",
                    ipColor: palette.ink,
                    geo: "本地参考",
                    palette: palette
                )
                hopColumn(
                    label: "Cloudflare 出口",
                    ip: report.cloudflareExit.map { MoriTextMasker.maskIP($0.ip, hideIP: model.hideIP) } ?? "待检测",
                    ipColor: palette.ink,
                    geo: report.cloudflareExit.map { "地区 \($0.country)" } ?? "待检测",
                    palette: palette
                )
                hopColumn(
                    label: "Claude 出口",
                    ip: claudeIP.map { MoriTextMasker.maskIP($0, hideIP: model.hideIP) } ?? "待检测",
                    ipColor: claudeIP == nil ? palette.ink : claudeIPColor,
                    geo: claudeGeo,
                    palette: palette
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.cardBg)

            Rectangle()
                .fill(palette.border)
                .frame(width: 1)

            // Right: 48pt Trust Ring + Provider + ASN + 5 Single-Line Risk Flags
            HStack(alignment: .center, spacing: 14) {
                MoriTrustRing(
                    progress: trustRingData.progress,
                    displayText: trustRingData.text,
                    tone: trustRingData.tone,
                    size: 48,
                    lineWidth: 4.5
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text("\(trustRingData.titlePrefix) · \(providerLabel)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)
                        MoriPill(text: report.networkTypeLabel, tone: netTone, compact: true, prefix: "IP 属性 · ")
                    }

                    HStack(spacing: 4) {
                        ForEach(report.riskFlags) { flag in
                            let isHit = flag.state == .hit
                            Text(flag.chipText)
                                .font(.system(size: 11.5, weight: isHit ? .semibold : .regular))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .foregroundStyle(isHit ? palette.fail : palette.ink2)
                                .background(
                                    isHit ? palette.failBg : palette.cardBg,
                                    in: RoundedRectangle(cornerRadius: 5)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5)
                                        .stroke(isHit ? palette.failBorder : palette.border, lineWidth: 1)
                                )
                        }
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.sheetBg)
        }
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(palette.border, lineWidth: 1)
        )
    }

    private func hopColumn(label: String, ip: String, ipColor: Color, geo: String, palette: MoriPalette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(palette.ink3)
                .lineLimit(1)
            Text(ip)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(ipColor)
                .lineLimit(1)
                .minimumScaleFactor(0.76)
                .truncationMode(.tail)
                .textSelection(.enabled)
            Text(geo)
                .font(.system(size: 12))
                .foregroundStyle(palette.ink2)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 4-Filter Toolbar (Fixed Canonical Order, No Sort Toggle)

    private func filterToolbar(palette: MoriPalette) -> some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 6) {
                filterPill(.all, label: "全部（\(report.checks.count)）", palette: palette)
                filterPill(.attention, label: "需关注（\(presentation.attention.count)）", palette: palette)
                filterPill(.blocking, label: "阻断策略（\(report.blockingStrategyCount)）", palette: palette)
                filterPill(.warning, label: "告警策略（\(report.warningStrategyCount)）", palette: palette)
            }
            Spacer(minLength: 8)
            if !model.state.settings.auditPolicy.isDefaultPolicy {
                Button("恢复默认") { model.resetAuditPolicyToDefault() }
                    .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
            }
        }
        .padding(.vertical, 2)
    }

    private func filterPill(_ value: MoriGateFilter, label: String, palette: MoriPalette) -> some View {
        let active = filter == value
        return Button {
            filter = value
        } label: {
            Text(label)
                .font(.system(size: 13, weight: active ? .semibold : .medium))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .foregroundStyle(active ? palette.windowBg : palette.ink2)
                .background(active ? palette.ink : palette.btnBg, in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(active ? palette.ink : palette.border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: - 6 Domains & Things 3 In-Place Floating Paper Cards

    private func domainSection(domain: CheckDomain, items: [AuditCheckResult], palette: MoriPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(domain.title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(palette.ink)
                .padding(.horizontal, 4)
                .padding(.bottom, 8)

            Rectangle()
                .fill(palette.ink)
                .frame(height: 1.5)
                .padding(.bottom, 2)

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    let isExpanded = expandedCheckID == item.id
                    let nextExpanded = (index + 1 < items.count) && expandedCheckID == items[index + 1].id
                    checkItemView(
                        item: item,
                        isExpanded: isExpanded,
                        showBottomDivider: !isExpanded && !nextExpanded && index < items.count - 1,
                        palette: palette
                    )
                    .id(MoriGateRowAnchor(checkID: item.id))
                }
            }
        }
    }

    private func checkItemView(item: AuditCheckResult, isExpanded: Bool,
                               showBottomDivider: Bool, palette: MoriPalette) -> some View {
        let waiting = presentation.waitsForNetwork(item)
        let tone = waiting ? MoriTone.neutral : MoriTone(status: item.status)
        let summaryColor: Color = {
            switch item.status {
            case .fail: return palette.fail
            case .warn: return palette.warn
            case .unknown: return waiting ? palette.ink3 : palette.unknown
            case .skip: return palette.ink3
            case .pass: return palette.ink2
            }
        }()

        return VStack(alignment: .leading, spacing: 0) {
            // Main clickable row
            HStack(alignment: isExpanded ? .top : .center, spacing: 12) {
                // Status Icon
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(palette.background(for: tone))
                        .frame(width: 20, height: 20)
                    Image(systemName: waiting ? "clock" : MoriTheme.statusSymbol(for: item.status))
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(palette.foreground(for: tone))
                }
                .padding(.top, isExpanded ? 2 : 0)

                // Title and current blocking status
                HStack(spacing: 7) {
                    Text(item.id.title)
                        .font(.system(size: 14, weight: isExpanded ? .bold : .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(isExpanded ? nil : 1)
                        .fixedSize(horizontal: false, vertical: isExpanded)

                    if case .heavy = item.id.blockingToggleNotice {
                        MoriPill(text: item.id.domain == .fingerprint ? "较耗时" : "需联网", tone: .neutral, compact: true)
                    }
                    if presentation.isStoredLock(item) {
                        MoriPill(text: "已锁定", tone: .fail, compact: true)
                    } else if item.isBlocking && item.status == .fail {
                        MoriPill(text: "正在阻断", tone: .fail, compact: true)
                    } else if item.isBlocking && !waiting && (report.isCompleteL2 || item.id == .netTransport) {
                        MoriPill(text: "待确认", tone: .unknown, compact: true)
                    }
                }
                .frame(width: Self.titleColumnWidth, alignment: .leading)

                // Summary (1-line ellipsis when collapsed; full multi-line wrap when expanded)
                Text(MoriTextMasker.protectionMessage(presentation.summary(item), hideIP: model.hideIP))
                    .font(.system(size: 13, weight: item.status == .fail ? .medium : .regular))
                    .foregroundStyle(summaryColor)
                    .lineLimit(isExpanded ? nil : 1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: isExpanded)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // Right Policy Control
                MoriCheckPolicyControl(item: item) { action in
                    model.updateCheckAction(action, for: item.id)
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: Self.policyColumnMinWidth, alignment: .trailing)
            }
            .padding(.horizontal, isExpanded ? 16 : 8)
            .padding(.top, isExpanded ? 14 : 11)
            .padding(.bottom, isExpanded ? 10 : 11)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeOut(duration: 0.16)) {
                    expandedCheckID = isExpanded ? nil : item.id
                }
            }

            // Expanded Detail Body
            if isExpanded {
                expandedDetail(for: item, palette: palette)
            }

            if showBottomDivider {
                Rectangle()
                    .fill(palette.borderSoft)
                    .frame(height: 1)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: isExpanded ? 14 : 8)
                .fill(isExpanded ? palette.elevatedBg : Color.clear)
                .shadow(color: isExpanded ? palette.elevatedShadowAmbient : .clear, radius: 4, y: 2)
                .shadow(color: isExpanded ? palette.elevatedShadowPrimary : .clear, radius: 18, y: 9)
        )
        .overlay(
            RoundedRectangle(cornerRadius: isExpanded ? 14 : 8)
                .stroke(isExpanded ? palette.border : Color.clear, lineWidth: 1)
        )
        .padding(.top, isExpanded ? 10 : 0)
        .padding(.bottom, isExpanded ? 14 : 0)
    }

    private func expandedDetail(for item: AuditCheckResult, palette: MoriPalette) -> some View {
        let isUDP = item.id == .leakWebRTCUDP
        let manualUDP = isUDP && model.usesManualUDP
        let cadence: String = {
            if manualUDP { return "仅在点击「手动测试 UDP」时检查，重新检测不会覆盖结果。" }
            if isUDP, case .tunnel(let names) = model.udpTransport {
                let frequency = item.isBlockingStrategy ? item.id.cadenceLabel : "全检时自动检测"
                return "检测到 TUN（\(names.joined(separator: "、"))），\(frequency)。"
            }
            return item.isBlockingStrategy ? "自动检查：\(item.id.cadenceLabel)" : "检查方式：仅手动检测"
        }()
        let condition: String = {
            if manualUDP {
                let prefix = item.isBlockingStrategy ? "手动检测发现" : "当前仅提醒。设为阻断后，手动检测发现"
                return prefix + item.id.blockingCondition + "。"
            }
            return item.isBlockingStrategy ? "触发阻断：\(item.id.blockingCondition)" : "当前仅提醒，设为阻断后（\(item.id.cadenceLabel)）：\(item.id.blockingCondition)"
        }()
        return VStack(alignment: .leading, spacing: 12) {
            Text(cadence)
                .font(.system(size: 12))
                .foregroundStyle(palette.ink3)
            Text(condition)
                .font(.system(size: 12))
                .foregroundStyle(palette.ink2)

            Text(item.id.explanation)
                .font(.system(size: 13))
                .foregroundStyle(palette.ink2)
                .fixedSize(horizontal: false, vertical: true)

            if item.id == .gateStatePermit, model.state.lockedReason != nil {
                lockActions(model.state.enabled ? "锁定后不会自动解除，修复异常后手动解锁" : "当前为观察模式，先启用保护再解锁", palette: palette)
            }

            // Special 1: Physical Multi-NIC DNS 5-Column Table
            if item.id == .leakNICDNS, !item.nicDNSDetails.isEmpty {
                nicDNSTable(details: item.nicDNSDetails, palette: palette)
            }

            // Special 2: .systemHTTPS Inline Forced UDP STUN Action Strip
            if manualUDP {
                if let testedAt = model.lastManualUDPAt {
                    Text("上次手动测试 · \(testedAt.formatted(date: .abbreviated, time: .standard))")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.ink3)
                }
                HStack(alignment: .center, spacing: 12) {
                    Text("HTTPS 代理无法保护 UDP 流量，手动测试可能暴露真实 IP。")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.warn)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8)

                    Button("手动测试 UDP") {
                        model.runForcedSTUNProbe()
                    }
                    .buttonStyle(MoriButtonStyle(variant: .warnOutline, compact: true))
                    .disabled(model.auditRunning || model.validating)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.warnBg, in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(palette.warnBorder, lineWidth: 1)
                )
            }

            // Evidence box
            let evidenceLines = buildEvidenceLines(for: item)
            if !evidenceLines.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(evidenceLines.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(palette.brand)
                                .frame(width: 5, height: 5)
                                .padding(.top, 6)
                            Text(MoriTextMasker.maskText(line, hideIP: model.hideIP))
                                .font(.system(size: 13))
                                .foregroundStyle(palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.sheetBg, in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(palette.borderSoft, lineWidth: 1)
                )
            }
        }
        .padding(.leading, 48)
        .padding(.trailing, 16)
        .padding(.top, 4)
        .padding(.bottom, 16)
    }

    private func buildEvidenceLines(for item: AuditCheckResult) -> [String] {
        var lines = item.detail.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if item.nicDNSDetails.isEmpty {
            lines += Self.evidenceFields.compactMap { key, label in
                guard let value = item.metadata[key], !value.isEmpty else { return nil }
                return "\(label)：\(value)"
            }
        }
        return lines
    }

    private static let evidenceFields: [(String, String)] = [
        ("exitIP", "出口 IP"), ("country", "出口地区"), ("city", "城市"), ("targetCountry", "目标地区"),
        ("domesticIP", "国内出口 IP"), ("cloudflareIP", "Cloudflare 出口 IP"),
        ("cloudflareCountry", "Cloudflare 出口地区"), ("claudeIP", "Claude 出口 IP"),
        ("claudeCountry", "Claude 出口地区"), ("distinct48h", "近 48 小时的不同 IP 数"),
        ("provider", "信誉服务"), ("score", "信任分"), ("riskScore", "风险分"), ("threshold", "风险阈值"),
        ("vpn", "VPN"), ("proxy", "代理"), ("tor", "Tor"), ("crawler", "爬虫"), ("abuser", "滥用"),
        ("blacklist", "风险名单命中数"), ("organization", "网络运营商"), ("isp", "网络服务商"),
        ("activeServices", "活跃连接"), ("resolverCount", "DNS 服务器数量"),
        ("resolverIPs", "DNS 服务器地址"), ("mappedIPs", "UDP 出口 IP"),
        ("systemTimeZone", "系统时区"), ("browserTimeZone", "浏览器时区"), ("expectedTimeZone", "出口参考时区"),
        ("appleLocale", "系统地区"), ("systemLanguages", "系统语言"),
        ("desktopLanguages", "Claude Desktop 语言"), ("browserLanguages", "浏览器语言"),
        ("chineseFonts", "检测到的中文字体"), ("resolution", "屏幕分辨率"),
        ("gpu", "图形设备"), ("webglRenderer", "浏览器绘图设备"), ("cookies", "网站存储权限"),
        ("targetCount", "受保护的进程数"), ("cliInstallCount", "Claude Code 安装数量"),
    ]

    // MARK: - 5-Column Physical Multi-NIC DNS Table (Non-wrapping "连接状态" column)

    private func nicDNSTable(details: [PhysicalNICDNSDetail], palette: MoriPalette) -> some View {
        VStack(spacing: 0) {
            // Header row
            HStack(alignment: .center, spacing: 10) {
                Text("网卡")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("连接状态")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(width: 74, alignment: .leading)
                Text("静态 DNS")
                    .frame(width: 118, alignment: .leading)
                Text("当前生效 DNS")
                    .frame(width: 138, alignment: .leading)
                Text("结果")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(palette.ink2)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(palette.sheetBg)

            Rectangle()
                .fill(palette.border)
                .frame(height: 1)

            ForEach(Array(details.enumerated()), id: \.element.id) { index, nic in
                let isDisabled = nic.state == .disabled
                let modeLabel: String = {
                    if isDisabled { return "已停用" }
                    return nic.staticDNS.isEmpty ? "自动获取" : "静态 DNS"
                }()
                let staticText = nic.staticDNS.isEmpty
                    ? "—"
                    : nic.staticDNS.map { MoriTextMasker.maskIP($0, hideIP: model.hideIP) }.joined(separator: ", ")
                let scopedText = nic.scopedLiveDNS.isEmpty
                    ? "—"
                    : nic.scopedLiveDNS.map { MoriTextMasker.maskIP($0, hideIP: model.hideIP) }.joined(separator: ", ")

                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(nic.serviceName)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(isDisabled ? palette.ink3 : palette.ink)
                            Text("(\(nic.device))")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(palette.ink3)
                        }
                        Text(modeLabel)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.ink3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(nic.state.label)
                        .font(.system(size: 13))
                        .foregroundStyle(isDisabled ? palette.ink3 : palette.ink)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(width: 74, alignment: .leading)

                    Text(staticText)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(isDisabled ? palette.ink3 : palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .frame(width: 118, alignment: .leading)

                    Text(scopedText)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(isDisabled ? palette.ink3 : palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .frame(width: 138, alignment: .leading)

                    VStack(alignment: .leading, spacing: 4) {
                        MoriPill(text: nic.status.label, tone: MoriTone(status: nic.status), compact: true)
                        Text(MoriTextMasker.maskText(nic.reason, hideIP: model.hideIP))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.ink3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(isDisabled ? palette.nicDisabledBg : palette.elevatedBg)

                if index < details.count - 1 {
                    Rectangle()
                        .fill(palette.borderSoft)
                        .frame(height: 1)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(palette.border, lineWidth: 1)
        )
    }

    // MARK: - Bottom Exit History Ledger

    private func historyLedger(palette: MoriPalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("最近出口记录")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.ink)
                    Text("近 48 小时共 \(model.distinctIPCount48h) 个不同 IP")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(palette.ink3)
                }
                Spacer()
                Button("清空记录") {
                    model.clearExitHistory()
                }
                .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                .disabled(model.exitHistory.isEmpty && model.exitHistoryError == nil)
            }

            if model.displayedHistory.isEmpty {
                Text("还没有出口记录")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.ink3)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(model.displayedHistory.enumerated()), id: \.element.id) { index, entry in
                        HStack(alignment: .center, spacing: 12) {
                            Text(entry.time.formatted(date: .numeric, time: .shortened))
                                .font(.system(size: 12.5))
                                .monospacedDigit()
                                .foregroundStyle(palette.ink3)
                                .frame(width: 130, alignment: .leading)

                            Text(MoriTextMasker.maskIP(entry.ip, hideIP: model.hideIP))
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(palette.ink)
                                .frame(width: 160, alignment: .leading)
                                .textSelection(.enabled)

                            Text(entry.city.isEmpty ? entry.country.uppercased() : "\(entry.country.uppercased()) · \(entry.city)")
                                .font(.system(size: 13))
                                .foregroundStyle(palette.ink2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 8)

                        if index < model.displayedHistory.count - 1 {
                            Rectangle()
                                .fill(palette.borderSoft)
                                .frame(height: 1)
                        }
                    }
                }
            }

            if let err = model.exitHistoryError {
                Text(err)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.warn)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(palette.border, lineWidth: 1)
        )
        .padding(.top, 8)
    }
}
