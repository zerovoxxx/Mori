import SwiftUI
import MoriCore

/// Signature 22-cell unified gate pulse matrix shared by "保护概览", "环境门禁检测", and the macOS menu bar popover:
/// Left 8 cells (with centered white dot) = non-overridable Hard checks (L1×7 + L2×1);
/// Hairline vertical separator; Right 14 cells = Configurable checks.
struct MoriGatePulseMatrix: View {
    @Environment(\.colorScheme) private var colorScheme
    let report: AuditReport
    var selectedCheckID: CheckID? = nil
    var showExpandAllButton: Bool = false
    var compactMini: Bool = false
    var onSelectCheck: (CheckID) -> Void
    var onExpandAll: (() -> Void)? = nil

    private var hardItems: [AuditCheckResult] {
        CheckID.hardChecks.compactMap { report.check($0) }
    }

    private var configurableItems: [AuditCheckResult] {
        CheckID.configurableChecks.compactMap { report.check($0) }
    }

    private var blockingCount: Int {
        report.confirmedBlockingFailures.count
    }

    private var headerPill: (text: String, tone: MoriTone) {
        if blockingCount > 0 {
            return ("\(blockingCount) 项阻断", .fail)
        }
        let tone: MoriTone = (report.nonBlockingIssueCount > 0 || report.unknownCount > 0) ? .warn : .pass
        return ("硬门禁 \(report.hardPassCount)/\(report.hardTotalCount) 通过", tone)
    }

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)

        if compactMini {
            matrixStrip(palette: palette)
        } else {
            let pill = headerPill

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("22 项统一门禁全景矩阵")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.ink)
                        MoriPill(text: pill.text, tone: pill.tone)
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 12) {
                        Text("通过 \(report.passCount)")
                        Text("告警 \(report.warnCount)")
                        Text("失败 \(report.failCount)")
                        if report.unknownCount > 0 {
                            Text("未知 \(report.unknownCount)")
                        }
                        if report.skipCount > 0 {
                            Text("跳过 \(report.skipCount)")
                        }
                        if showExpandAllButton, let onExpandAll {
                            Button("展开全部 22 项", action: onExpandAll)
                                .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
                        }
                    }
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(palette.ink2)
                }

                matrixStrip(palette: palette)

                HStack(alignment: .center, spacing: 10) {
                    Text("左 8 格带白点为不可关闭硬门禁（L1×7 + L2×1），右 14 格为可配置项；点击任意格直达检视")
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.ink3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.86)
                        .truncationMode(.tail)

                    Spacer(minLength: 6)

                    HStack(spacing: 9) {
                        legendItem(color: palette.pmPass, label: "通过", palette: palette)
                        legendItem(color: palette.pmWarn, label: "告警", palette: palette)
                        legendItem(color: palette.pmFail, label: "失败", palette: palette)
                        legendItem(color: palette.pmUnknown, label: "未知", palette: palette)
                        legendItem(color: palette.pmSkip, label: "跳过", palette: palette)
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
            ForEach(hardItems) { item in
                matrixCell(item: item, isHard: true, palette: palette)
            }
            RoundedRectangle(cornerRadius: 1)
                .fill(palette.border)
                .frame(width: compactMini ? 1.5 : 2, height: compactMini ? 14 : 20)
                .padding(.horizontal, compactMini ? 1.5 : 3)
                .accessibilityHidden(true)
            ForEach(configurableItems) { item in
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
                    .fill(palette.matrixColor(for: item.status))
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
        .help("\(item.id.title)（\(item.tier.rawValue) · \(isHard ? "硬门禁" : "可配") · \(item.status.label)）")
        .accessibilityLabel("\(item.id.title)，\(item.status.label)")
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
