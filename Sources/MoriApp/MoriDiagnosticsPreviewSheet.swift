import AppKit
import SwiftUI

/// Modal preview sheet for strictly redacted diagnostics JSON produced by `DiagnosticsExporter`.
struct MoriDiagnosticsPreviewSheet: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private let jsonText: String
    private let loadError: String?
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false

    init(exportResult: Result<String, Error>) {
        switch exportResult {
        case .success(let text):
            self.jsonText = text
            self.loadError = nil
        case .failure(let error):
            self.jsonText = ""
            self.loadError = error.localizedDescription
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
                    Text("脱敏诊断报告预览（DiagnosticsExporter）")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(palette.ink)
                    Text("已自动擦除公网 IPv4/IPv6、CIDR、API Key 与环境变量值")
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
                    Text("生成脱敏诊断报告失败：\(loadError)")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.fail)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.failBg, in: RoundedRectangle(cornerRadius: 10))
                } else {
                    ScrollView(.vertical) {
                        Text(jsonText)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(palette.simInk)
                            .fixedSize(horizontal: false, vertical: true)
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
                Button("复制 JSON") {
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
        pasteboard.setString(jsonText, forType: .string)
        feedbackIsError = false
        feedbackMessage = "已复制脱敏诊断 JSON"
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
