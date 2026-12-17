import AppKit
import SwiftUI
import MoriCore

struct MoriDiagnosticsPreviewSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private let pasteboard: NSPasteboard
    private let chooseExportURL: @MainActor () -> URL?
    private let jsonText: String
    private let preview: DiagnosticsExporter.RedactedReport?
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false

    init(exportResult: Result<String, Error>, pasteboard: NSPasteboard = .general,
         chooseExportURL: @escaping @MainActor () -> URL? = MoriDiagnosticsPreviewSheet.selectDestination) {
        self.pasteboard = pasteboard
        self.chooseExportURL = chooseExportURL
        do {
            let text = try exportResult.get()
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            preview = try decoder.decode(DiagnosticsExporter.RedactedReport.self, from: Data(text.utf8))
            jsonText = text
        } catch {
            preview = nil
            jsonText = ""
        }
    }

    @MainActor
    init(model: MoriModel, appVersion: String) {
        self.init(exportResult: Result { try model.exportDiagnosticsJSON(appVersion: appVersion) })
    }

    var body: some View {
        let palette = MoriPalette.resolved(for: colorScheme)

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                MoriDialogIconBadge(tone: .neutral, icon: .document)
                VStack(alignment: .leading, spacing: 2) {
                    Text("诊断报告预览")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(palette.ink)
                    if preview != nil {
                        Text("已隐藏公网 IP 和密钥，可直接分享")
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.ink3)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(palette.dialogBg)

            Rectangle()
                .fill(palette.borderSoft)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 12) {
                if preview == nil {
                    Text("生成诊断报告失败，请重新检测后再试")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.fail)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.failBg, in: RoundedRectangle(cornerRadius: 10))
                } else if let preview {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Mori \(preview.appVersion) · 目标地区 \(preview.configSummary.targetCountry)")
                                .fontWeight(.semibold)
                            ForEach(preview.checks, id: \.id) { check in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(check.id.title) · \(check.id.statusLabel(check.status))")
                                        .fontWeight(.semibold)
                                    Text(check.summary
                                        .replacingOccurrences(of: "[REDACTED_IPv6]", with: "已隐藏")
                                        .replacingOccurrences(of: "[REDACTED_IP]", with: "已隐藏")
                                        .replacingOccurrences(of: "[REDACTED_SECRET]", with: "已隐藏"))
                                }
                            }
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(palette.simInk)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                    }
                    .environment(\.colorScheme, .dark)
                    .frame(minHeight: 320, maxHeight: 380)
                    .background(palette.simBg, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(palette.simBorder, lineWidth: 1)
                    )
                }
            }
            .padding(20)
            .background(palette.dialogBg)

            Rectangle()
                .fill(palette.borderSoft)
                .frame(height: 1)

            HStack(alignment: .center, spacing: 8) {
                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.system(size: 12.5))
                        .foregroundStyle(feedbackIsError ? palette.fail : palette.brand)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("复制报告") {
                    copyToPasteboard()
                }
                .buttonStyle(MoriButtonStyle(variant: .secondary, minWidth: 76))
                .disabled(jsonText.isEmpty)

                Button("导出文件…") {
                    saveToDisk()
                }
                .buttonStyle(MoriButtonStyle(variant: .secondary, minWidth: 76))
                .disabled(jsonText.isEmpty)

                Button("完成") { dismiss() }
                    .buttonStyle(MoriButtonStyle(variant: .primary, minWidth: 76))
                    .keyboardShortcut(.defaultAction)
            }
            .background {
                Button("") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .focusable(false)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(palette.dialogFooterBg)
        }
        .frame(width: 660)
        .background(palette.dialogBg)
        .onExitCommand { dismiss() }
    }

    private func copyToPasteboard() {
        pasteboard.clearContents()
        let copied = pasteboard.setString(jsonText, forType: .string)
        feedbackIsError = !copied
        feedbackMessage = copied ? "已复制" : "复制失败，请重试"
    }

    @MainActor
    private static func selectDestination() -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "mori-redacted-diagnostics.json"
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func saveToDisk() {
        guard !jsonText.isEmpty, let destination = chooseExportURL() else { return }
        do {
            try Data(jsonText.utf8).write(to: destination, options: .atomic)
            feedbackIsError = false
            feedbackMessage = "已保存到 \(destination.lastPathComponent)"
        } catch {
            feedbackIsError = true
            feedbackMessage = "保存失败，请检查文件夹权限后重试"
        }
    }
}
