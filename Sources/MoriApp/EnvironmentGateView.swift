import SwiftUI
import MoriCore

enum MoriGateFilter: String, CaseIterable, Sendable {
    case all
    case attention
    case hard
    case configurable
}

struct EnvironmentGateView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var model: MoriModel
    var onSelectScrollTarget: ((CheckID) -> Void)? = nil

    @State private var filter: MoriGateFilter = .all
    @State private var expandedCheckID: CheckID?
    @State private var lastHandledFocusToken = -1

    init(model: MoriModel,
         initialExpandedCheckID: CheckID? = .leakNICDNS,
         onSelectScrollTarget: ((CheckID) -> Void)? = nil) {
        self.model = model
        self.onSelectScrollTarget = onSelectScrollTarget
        _expandedCheckID = State(initialValue: model.focusedCheckID ?? initialExpandedCheckID)
    }

    private var report: AuditReport { model.auditReport }

    private var filteredChecks: [AuditCheckResult] {
        report.checks.filter { item in
            switch filter {
            case .all: return true
            case .attention: return item.status != .pass && item.status != .skip
            case .hard: return item.enforcement.isHard
            case .configurable: return !item.enforcement.isHard
            }
        }
    }

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)

        VStack(alignment: .leading, spacing: 12) {
            summaryBar(palette: palette)

            MoriGatePulseMatrix(
                report: report,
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
                Text("当前筛选条件下暂无需要处理的异常项。")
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
                lastHandledFocusToken = model.focusRequestToken
                focusCheck(focused)
            }
        }
        .onChange(of: model.focusRequestToken) { token in
            guard token != lastHandledFocusToken else { return }
            lastHandledFocusToken = token
            if let target = model.focusedCheckID {
                focusCheck(target)
            }
        }
        .onChange(of: model.focusedCheckID) { target in
            guard model.focusRequestToken == lastHandledFocusToken, let target else { return }
            focusCheck(target)
        }
    }

    private func focusCheck(_ id: CheckID) {
        filter = .all
        withAnimation(.easeOut(duration: 0.16)) {
            expandedCheckID = id
        }
        onSelectScrollTarget?(id)
    }

    // MARK: - Top Summary Bar (3-Hop Egress + 48pt Trust Ring & 5 Risk Chips)

    private func summaryBar(palette: MoriPalette) -> some View {
        let claudeIP = report.claudeExit?.ip ?? report.exitIP
        let claudeCountry = report.claudeExit?.country ?? report.exitCountry
        let claudeIPColor: Color = {
            if case .trip = report.l1Decision { return palette.fail }
            return palette.brand
        }()
        let claudeGeo = report.exitGeoSummary ?? claudeCountry.map { "地区 \($0)" } ?? "等待出口检测"

        let trustRingData: (progress: Double?, text: String, tone: MoriTone, titlePrefix: String) = {
            if let trust = report.trustScore {
                let tone: MoriTone = trust >= 80 ? .pass : (trust >= 25 ? .warn : .fail)
                return (trust / 100.0, String(format: "%.0f", trust), tone, "信任评分")
            }
            if let risk = report.riskScore {
                let threshold = model.state.settings.auditPolicy.customReputationThreshold
                let tone: MoriTone = (threshold > 0 && risk >= threshold) ? .fail : (risk >= 30 ? .warn : .pass)
                let text = risk.formatted(.number.precision(.fractionLength(0...1)))
                return (risk / 100.0, text, tone, "风险评分")
            }
            return (nil, "—", .neutral, "信任评分")
        }()
        let providerLabel = report.providerName ?? model.state.settings.auditPolicy.providerKind.label
        let netTone: MoriTone = {
            switch report.isResidentialNetwork {
            case true: return .pass
            case false: return .warn
            case nil: return .neutral
            }
        }()
        let asnLine = report.asnCIDRSummary
            .map { MoriTextMasker.maskText($0, hideIP: model.hideIP) }
            ?? "ASN · 网络归属待全检"

        return HStack(spacing: 0) {
            // Left: 3-Hop Egress Comparison
            HStack(alignment: .top, spacing: 10) {
                hopColumn(
                    label: "国内参照",
                    ip: report.domesticIP.map { MoriTextMasker.maskIP($0, hideIP: model.hideIP) } ?? "尚无结果",
                    ipColor: palette.ink,
                    geo: report.domesticIP == nil ? "仅对照展示" : "国内直连参照",
                    palette: palette
                )
                hopColumn(
                    label: "Cloudflare 出口",
                    ip: report.cloudflareExit.map { MoriTextMasker.maskIP($0.ip, hideIP: model.hideIP) } ?? "尚无结果",
                    ipColor: palette.ink,
                    geo: report.cloudflareExit.map { "地区 \($0.country)" } ?? "等待多目标 trace",
                    palette: palette
                )
                hopColumn(
                    label: "Claude AI 出口",
                    ip: claudeIP.map { MoriTextMasker.maskIP($0, hideIP: model.hideIP) } ?? "尚无结果",
                    ipColor: claudeIP == nil ? palette.ink : claudeIPColor,
                    geo: claudeGeo,
                    palette: palette
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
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
                        MoriPill(text: report.networkTypeLabel, tone: netTone, compact: true)
                    }

                    Text(asnLine)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(palette.ink2)
                        .lineLimit(1)
                        .truncationMode(.tail)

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
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.sheetBg)
        }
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
                .minimumScaleFactor(0.82)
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
                filterPill(.all, label: "全部 22 项", palette: palette)
                filterPill(.attention, label: "需关注（\(report.attentionCount)）", palette: palette)
                filterPill(.hard, label: "硬门禁（\(CheckID.hardChecks.count)）", palette: palette)
                filterPill(.configurable, label: "可配置（\(CheckID.configurableChecks.count)）", palette: palette)
            }
            Spacer(minLength: 8)
            Text("按 6 大域固定顺序排列 · 点击任意行原地展开检视")
                .font(.system(size: 12))
                .foregroundStyle(palette.ink3)
                .lineLimit(1)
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
    }

    // MARK: - 6 Domains & Things 3 In-Place Floating Paper Cards

    private func domainSection(domain: CheckDomain, items: [AuditCheckResult], palette: MoriPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(domain.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(palette.ink)
                Spacer(minLength: 8)
                Text(domain.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.ink3)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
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
                    .id(item.id)
                }
            }
        }
    }

    private func checkItemView(item: AuditCheckResult, isExpanded: Bool,
                               showBottomDivider: Bool, palette: MoriPalette) -> some View {
        let tone = MoriTone(status: item.status)
        let summaryColor: Color = {
            switch item.status {
            case .fail: return palette.fail
            case .warn: return palette.warn
            case .unknown: return palette.unknown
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
                    Image(systemName: MoriTheme.statusSymbol(for: item.status))
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(palette.foreground(for: tone))
                }
                .padding(.top, isExpanded ? 2 : 0)

                // Title + Tier + Blocking Pill
                HStack(spacing: 7) {
                    Text(item.id.title)
                        .font(.system(size: 14, weight: isExpanded ? .bold : .semibold))
                        .foregroundStyle(item.status == .skip ? palette.ink3 : palette.ink)
                        .lineLimit(isExpanded ? nil : 1)
                        .fixedSize(horizontal: false, vertical: isExpanded)

                    tierTag(item.tier, palette: palette)

                    if item.isBlocking && (report.isCompleteL2 || item.status == .fail) {
                        MoriPill(text: "正在阻断", tone: .fail, compact: true)
                    }
                }
                .frame(minWidth: 230, maxWidth: .infinity, alignment: .leading)

                // Summary (1-line ellipsis when collapsed; full multi-line wrap when expanded)
                Text(MoriTextMasker.maskText(item.summary, hideIP: model.hideIP))
                    .font(.system(size: 13, weight: item.status == .fail ? .medium : .regular))
                    .foregroundStyle(summaryColor)
                    .lineLimit(isExpanded ? nil : 1)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: isExpanded)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // Right Policy Control
                policyControl(for: item, palette: palette)
                    .fixedSize(horizontal: true, vertical: false)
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

    private func tierTag(_ tier: CheckTier, palette: MoriPalette) -> some View {
        let isL1 = tier == .l1
        return Text(tier.rawValue)
            .font(.system(size: 11.5, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(isL1 ? palette.tierL1Ink : palette.ink2)
            .background(isL1 ? palette.tierL1Bg : palette.sheetBg, in: RoundedRectangle(cornerRadius: 5))
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(isL1 ? palette.tierL1Border : palette.border, lineWidth: 1)
            )
    }

    @ViewBuilder
    private func policyControl(for item: AuditCheckResult, palette: MoriPalette) -> some View {
        if item.enforcement.isHard {
            HStack(spacing: 4) {
                Image(systemName: "lock")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("硬门禁")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(palette.ink2)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(palette.sheetBg, in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(palette.border, lineWidth: 1)
            )
            .help("硬门禁项不可关闭或降级")
        } else {
            let current = model.state.settings.auditPolicy.configurableAction(for: item.id)
            HStack(spacing: 2) {
                ForEach(ConfigurableAction.allCases, id: \.self) { action in
                    let selected = current == action
                    Button {
                        model.updateCheckAction(action, for: item.id)
                    } label: {
                        Text(action.label)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .foregroundStyle(segmentForeground(action: action, selected: selected, palette: palette))
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(segmentBackground(action: action, selected: selected, palette: palette))
                                    .shadow(
                                        color: (selected && action == .warn) ? Color.black.opacity(0.12) : .clear,
                                        radius: 1.5, y: 1
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(palette.sheetBg, in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(palette.border, lineWidth: 1)
            )
        }
    }

    private func segmentForeground(action: ConfigurableAction, selected: Bool, palette: MoriPalette) -> Color {
        guard selected else { return palette.ink3 }
        switch action {
        case .block: return .white
        case .warn: return palette.ink
        case .skip: return palette.ink2
        }
    }

    private func segmentBackground(action: ConfigurableAction, selected: Bool, palette: MoriPalette) -> Color {
        guard selected else { return .clear }
        switch action {
        case .block: return palette.failSolid
        case .warn: return palette.segWarnBg
        case .skip: return palette.segSkipBg
        }
    }

    private func expandedDetail(for item: AuditCheckResult, palette: MoriPalette) -> some View {
        let enforcementDesc: String = {
            if item.enforcement.isHard { return "Hard 硬门禁（不可降级）" }
            let action = model.state.settings.auditPolicy.configurableAction(for: item.id)
            return "Configurable（当前：\(action.label)）"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Text("规则 ID：\(item.id.rawValue)")
                    .font(.system(size: 12, design: .monospaced))
                Text("采样周期：\(item.id.cadence)")
                    .font(.system(size: 12))
                Text("处置级别：\(enforcementDesc)")
                    .font(.system(size: 12))
                if item.fromCache {
                    MoriPill(text: "绑定缓存", tone: .neutral, compact: true)
                }
            }
            .foregroundStyle(palette.ink3)

            Text(item.id.explanation)
                .font(.system(size: 13))
                .foregroundStyle(palette.ink2)
                .fixedSize(horizontal: false, vertical: true)

            // Special 1: Physical Multi-NIC DNS 5-Column Table
            if item.id == .leakNICDNS, item.status != .skip, !item.nicDNSDetails.isEmpty {
                nicDNSTable(details: item.nicDNSDetails, palette: palette)
            }

            // Special 2: .systemHTTPS Inline Forced UDP STUN Action Strip
            if item.id == .leakWebRTCUDP, item.status != .skip, case .systemHTTPS = model.transport {
                HStack(alignment: .center, spacing: 12) {
                    (
                        Text(".systemHTTPS 防盲发保护：")
                            .font(.system(size: 13, weight: .semibold))
                        + Text("系统 HTTPS 代理不接管 UDP，默认未直发 STUN 包。确认需要测试本地防火墙是否阻断 UDP 时再手动触发。")
                            .font(.system(size: 13))
                    )
                    .foregroundStyle(palette.warn)
                    .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 8)

                    Button("强制实测 UDP") {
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
        var lines: [String] = []
        if !item.detail.isEmpty {
            lines.append(contentsOf: item.detail
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty })
        }
        if item.nicDNSDetails.isEmpty && !item.metadata.isEmpty {
            let sorted = item.metadata
                .sorted(by: { $0.key < $1.key })
                .filter { !$0.value.isEmpty }
            for pair in sorted {
                lines.append("\(pair.key)：\(pair.value)")
            }
        }
        if lines.isEmpty {
            lines.append(item.summary)
        }
        return lines
    }

    // MARK: - 5-Column Physical Multi-NIC DNS Table (Non-wrapping "连接状态" column)

    private func nicDNSTable(details: [PhysicalNICDNSDetail], palette: MoriPalette) -> some View {
        VStack(spacing: 0) {
            // Header row
            HStack(alignment: .center, spacing: 10) {
                Text("物理网卡（优先级）")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("连接状态")
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(width: 74, alignment: .leading)
                Text("静态 DNS")
                    .frame(width: 118, alignment: .leading)
                Text("scutil scoped 实时 DNS")
                    .frame(width: 138, alignment: .leading)
                Text("单卡判定")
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
                let stateLabel = isDisabled ? "已停用 (*)" : nic.state.label
                let modeLabel: String = {
                    if isDisabled { return "已停用 (*)" }
                    return nic.staticDNS.isEmpty ? "DHCP 自动获取" : "静态 DNS"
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

                    Text(stateLabel)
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
                    Text("Claude 出口历史")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.ink)
                    Text("最近 6 条 · 24h 去重 · 近 48h 出现 \(model.distinctIPCount48h) 个不同出口 IP")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(palette.ink3)
                }
                Spacer()
                Button("清除历史") {
                    model.clearExitHistory()
                }
                .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                .disabled(model.exitHistory.isEmpty && model.exitHistoryError == nil)
            }

            if model.displayedHistory.isEmpty {
                Text("暂无本地出口历史记录。")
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
