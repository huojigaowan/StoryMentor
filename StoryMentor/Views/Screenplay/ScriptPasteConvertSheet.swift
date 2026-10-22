import SwiftUI

/// Sheet for pasting arbitrary screenplay text (novel, outline, mixed-language short drama, unstandardized script)
/// and converting it into standard Final Draft elements.
struct ScriptPasteConvertSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AISettingsStore.self) private var aiSettings

    @State private var pastedText = ""
    @State private var useAIIfAvailable = true
    @State private var isProcessing = false
    @State private var errorMessage = ""
    @State private var showingError = false

    let onConvert: (ScriptFormatEngine.FormattedScriptDelivery) -> Void

    init(onConvert: @escaping (ScriptFormatEngine.FormattedScriptDelivery) -> Void) {
        self.onConvert = onConvert
    }

    private var hasAPIKey: Bool {
        aiSettings.selectedCredentialState == .available && aiSettings.hasSelectedAPIKey
    }

    private var lineCount: Int {
        pastedText.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("粘贴并转换为 Final Draft 标准剧本")
                        .interfaceFont(.title2.weight(.bold))
                    Text("支持任意文本：小说体、大纲体、中英混排短剧、不规范草稿或带时间码的文本。")
                        .interfaceFont(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.glass)
                .accessibilityLabel("关闭转换窗口")
                .disabled(isProcessing)
            }

            Divider()

            ZStack(alignment: .topLeading) {
                TextEditor(text: $pastedText)
                    .interfaceFont(.system(.body, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                    )
                if pastedText.isEmpty {
                    Text("在此粘贴任意剧本文本…\n\n例如：\n内. 宴会大厅 - 夜\nSERAPHINA 哭喊着冲进大厅。\nALPHA: 必须严惩凶手！\n（哭着）\n“我没有碰过她！”")
                        .interfaceFont(.system(.body, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 280)

            HStack {
                Label("\(pastedText.count) 字符 · \(lineCount) 段落", systemImage: "doc.text")
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                if hasAPIKey {
                    Toggle("DeepSeek 结构化识别", isOn: $useAIIfAvailable)
                        .interfaceFont(.caption)
                } else {
                    Text("未配置 API Key，将使用本地快速规则引擎")
                        .interfaceFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Button("清空") {
                        pastedText = ""
                    }
                    .disabled(pastedText.isEmpty || isProcessing)

                    Spacer()

                    Button("取消") {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isProcessing)

                    Button {
                        executeConversion()
                    } label: {
                        if isProcessing {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("转换中…")
                            }
                        } else {
                            Text("转换为标准剧本")
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .disabled(pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isProcessing)
                }
                .buttonStyle(.glass)
            }
        }
        .padding(24)
        .frame(width: 680, height: 520)
        .alert("转换失败", isPresented: $showingError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
    }

    private func executeConversion() {
        isProcessing = true
        let raw = pastedText

        Task {
            let classification = ScriptFormatEngine.parseHeuristically(text: raw)
            let delivery = ScriptFormatEngine.assembleFountainScript(from: classification)

            await MainActor.run {
                isProcessing = false
                onConvert(delivery)
                dismiss()
            }
        }
    }
}
