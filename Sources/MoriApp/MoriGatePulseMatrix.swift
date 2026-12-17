import SwiftUI
import MoriCore

/// The seven fixed blocking checks have a white dot. The remaining cells represent configurable checks.
struct MoriGatePulseMatrix: View {
    @Environment(\.colorScheme) private var colorScheme
    let presentation: GatePresentation
    private var report: AuditReport { presentation.report }
    var selectedCheckID: CheckID? = nil
    var showExpandAllButton: Bool = false
    var compactMini: Bool = false
    var onSelectCheck: (CheckID) -> Void
    var onExpandAll: (() -> Void)? = nil

    private var hardItems: [AuditCheckResult] {
        report.fixedBlockingChecks
    }

    private var configurableItems: [AuditCheckResult] {
        CheckID.configurableChecks.compactMap { report.check($0) }
    }

    private var headerTone: MoriTone {
        if report.blockingFailures.contains(where: { $0.status == .fail }) { return .fail }
        return report.nonBlockingIssueCount > 0 || report.unknownCount > 0 ? .warn : .pass
    }

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)

        if compactMini {
            matrixStrip(palette: palette)
        } else {
            let waiting = report.checks.filter(presentation.waitsForNetwork).count
            let locks = report.checks.filter(presentation.isStoredLock).count

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("环境检测总览")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.ink)
                        MoriPill(text: presentation.blockingSummary, tone: headerTone)
                    }

                    Spacer(minLength: 8)

                    if showExpandAllButton, let onExpandAll {
                        Button("查看全部", action: onExpandAll)
                            .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                    }
                }

                matrixStrip(palette: palette)

                HStack(alignment: .center, spacing: 10) {
                    Text("白点为固定阻断项（不可改为告警） · 点击色块查看详情")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.ink3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.86)
                        .truncationMode(.tail)

                    Spacer(minLength: 6)

                    HStack(spacing: 9) {
                        if waiting > 0 {
                            Text("全部 \(report.checks.count) 项")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.ink2)
                        }
                        legendItem(color: palette.pmPass, label: "通过 \(report.passCount)", palette: palette)
                        legendItem(color: palette.pmWarn, label: "告警 \(report.warnCount)", palette: palette)
                        if locks > 0 { legendItem(color: palette.pmFail, label: "已锁定", palette: palette) }
                        if locks == 0 || report.failCount > locks {
                            legendItem(color: palette.pmFail, label: "失败 \(report.failCount - locks)", palette: palette)
                        }
                        legendItem(color: palette.pmUnknown, label: "未知 \(report.unknownCount - waiting)", palette: palette)
                        if waiting > 0 { legendItem(color: palette.pmSkip, label: "等待网络 \(waiting)", palette: palette) }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(palette.cardBg, in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(palette.border, lineWidth: 1)
            )
        }
    }

    private func matrixStrip(palette: MoriPalette) -> some View {
        HStack(spacing: compactMini ? 2.5 : 4) {
            ForEach(hardItems, id: \.id.rawValue) { item in
                matrixCell(item: item, isHard: true, palette: palette)
            }
            RoundedRectangle(cornerRadius: 1)
                .fill(palette.border)
                .frame(width: compactMini ? 1.5 : 2, height: compactMini ? 14 : 20)
                .padding(.horizontal, compactMini ? 1.5 : 3)
                .accessibilityHidden(true)
            ForEach(configurableItems, id: \.id.rawValue) { item in
                matrixCell(item: item, isHard: false, palette: palette)
            }
        }
    }

    private func matrixCell(item: AuditCheckResult, isHard: Bool, palette: MoriPalette) -> some View {
        let isSelected = selectedCheckID == item.id
        let cellHeight: CGFloat = compactMini ? 15 : 22
        let cornerRadius: CGFloat = compactMini ? 3.5 : 5
        let dotSize: CGFloat = compactMini ? 3 : 4
        let outlinePad: CGFloat = compactMini ? -1 : -2

        return Button {
            onSelectCheck(item.id)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(presentation.waitsForNetwork(item) ? palette.pmSkip : palette.matrixColor(for: item.status))
                    .frame(maxWidth: .infinity)
                    .frame(height: cellHeight)
                if isHard {
                    Circle()
                        .fill(palette.pmHardDot)
                        .frame(width: dotSize, height: dotSize)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius + 1)
                    .stroke(isSelected ? palette.ink : Color.clear, lineWidth: 2)
                    .padding(outlinePad)
            )
        }
        .buttonStyle(.plain)
        .help("\(item.id.title)（\(item.enforcement.label) · \(presentation.label(item))）")
        .accessibilityLabel("\(item.id.title)，\(presentation.label(item))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func legendItem(color: Color, label: String, palette: MoriPalette) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 9, height: 9)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(palette.ink3)
        }
    }
}
