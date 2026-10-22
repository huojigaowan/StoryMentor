import SwiftUI

/// The author supplies a seed or a destination; a screenplay questionnaire is unnecessary.
struct CreativeWritingComposer: View {
    let goal: CreativeWritingGoal
    @Binding var instruction: String
    @Binding var stopAt: String
    @Binding var preservations: String
    @State private var showsPreservations = false

    private var isBeginning: Bool { goal.kind == .beginning }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(isBeginning ? "想看见什么画面、人物或对白？" : "下一段想发生什么？也可以直接接着写",
                      text: $instruction, axis: .vertical)
                .lineLimit(2...5).textFieldStyle(.roundedBorder)
                .accessibilityLabel(isBeginning ? "起戏的想法" : "接着写的方向，可留空")
            TextField("写到哪里停？例如：她终于发现那封信（可留空）", text: $stopAt, axis: .vertical)
                .lineLimit(1...3).textFieldStyle(.roundedBorder)
                .accessibilityLabel("本次写作的情节终点，可留空")
            Text(stopAt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                 ? "先试一小场。你随时可以亲手写、调整或换个走向。"
                 : "本次围绕这个情节点起草，可以跨场推进；未写到时会在说明中交代。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            DisclosureGroup("有特别想保留的东西？", isExpanded: $showsPreservations) {
                TextField("例如一句对白、人物关系或结尾", text: $preservations, axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("新写时希望保留的内容，可留空")
                    .padding(.top, 6)
            }
            .interfaceFont(.callout)
        }
        .writingToolsBehavior(.disabled)
        .accessibilityIdentifier("creative.writing-composer")
    }
}
