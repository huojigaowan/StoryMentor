import SwiftUI

/// An invitation on an empty page, while the native manuscript editor stays mounted.
struct CreativeWritingStartCard: View {
    let isAvailable: Bool
    let hasExistingDraft: Bool
    @Binding var seed: String
    let onStart: (String) -> Void
    let onResume: () -> Void
    let onWriteDirectly: () -> Void

    private var trimmedSeed: String { seed.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("从你想看见的一场戏开始")
                .font(.title3.weight(.semibold))
            Text("一个画面、一句对白，或一个人的困境都可以。")
                .font(.callout).foregroundStyle(.secondary)
            if hasExistingDraft {
                Button("打开已有试稿", systemImage: "doc.text", action: onResume)
                    .help("继续阅读、亲手修改或讨论已经生成的试稿")
            }
            TextField("例如：婚礼开始前，她收到一条来自自己的短信。", text: $seed, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("起戏的想法")
            HStack(spacing: 12) {
                Button("我直接写", action: onWriteDirectly)
                Spacer(minLength: 0)
                // ⌘↩ arrives through the 创作 menu, which sends this seed.
                Button("试写这一场") { onStart(trimmedSeed) }
                    .buttonStyle(.glassProminent)
                    .help("⌘↩")
                    .disabled(trimmedSeed.isEmpty || !isAvailable)
            }
            Text("先得到一份可以亲手改的试稿，喜欢后再采用到正文。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(maxWidth: 460)
        .studioGlassSurface(cornerRadius: 16)
        .padding(24)
        .writingToolsBehavior(.disabled)
        .accessibilityIdentifier("creative.writing-start")
    }
}
