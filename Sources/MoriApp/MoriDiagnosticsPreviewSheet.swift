import AppKit
import SwiftUI
import MoriCore

struct MoriDiagnosticsPreviewSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private let jsonText: String
    private let preview: DiagnosticsExporter.RedactedReport?
    private let loadError: String?
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false

    init(exportResult: Result<String, Error>) {
        do {
            let text = try exportResult.get()
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            preview = try decoder.decode(DiagnosticsExporter.RedactedReport.self, from: Data(text.utf8))
            jsonText = text
            loadError = nil
        } catch {
            preview = nil
            jsonText = ""
            loadError = error.localizedDescription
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
                VStack(alignment: .leading, spacing: 2) {
                    Text("诊断报告预览")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(palette.ink)
                    Text("已自动隐藏公网 IP、密钥与敏感信息，可安全用于排查问题")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.ink3)
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(MoriButtonStyle(variant: .secondary, compact: true))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(palette.cardBg)

            Rectangle()
                .fill(palette.borderSoft)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 12) {
                if let loadError {
                    Text("无法生成诊断报告（\(loadError)）")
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
                                    Text("\(check.id.title) · \(check.status.label)")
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
            .background(palette.cardBg)

            Rectangle()
                .fill(palette.borderSoft)
                .frame(height: 1)

            HStack(alignment: .center, spacing: 8) {
                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(feedbackIsError ? palette.fail : palette.brand)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("复制报告") {
                    copyToPasteboard()
                }
                .buttonStyle(MoriButtonStyle(variant: .secondary))
                .disabled(jsonText.isEmpty)

                Button("导出文件…") {
                    saveToDisk()
                }
                .buttonStyle(MoriButtonStyle(variant: .secondary))
                .disabled(jsonText.isEmpty)

                Button("完成") { dismiss() }
                    .buttonStyle(MoriButtonStyle(variant: .primary))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(palette.headerBg)
        }
        .frame(width: 660)
        .background(palette.cardBg)
    }

    private func copyToPasteboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let copied = pasteboard.setString(jsonText, forType: .string)
        feedbackIsError = !copied
        feedbackMessage = copied ? "已复制诊断报告" : "无法复制诊断报告"
    }

    private func saveToDisk() {
        guard !jsonText.isEmpty else { return }
        let data = Data(jsonText.utf8)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "mori-redacted-diagnostics.json"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let destination = panel.url {
            do {
                try data.write(to: destination, options: .atomic)
                feedbackIsError = false
                feedbackMessage = "已导出至 \(destination.lastPathComponent)"
            } catch {
                feedbackIsError = true
                feedbackMessage = "导出失败：\(error.localizedDescription)"
            }
        }
    }
}
