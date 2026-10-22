import Foundation

/// Optional craft rules; selecting a form never converts or rewrites the source.
nonisolated enum WritingForm: String, Codable, CaseIterable, Identifiable, Sendable {
    case freeText, novel, poetry, fable, screenplay, notes

    var id: Self { self }
    var title: String {
        switch self {
        case .freeText: "自由文本"
        case .novel: "小说"
        case .poetry: "诗歌"
        case .fable: "寓言"
        case .screenplay: "剧本"
        case .notes: "笔记"
        }
    }
    var guidance: String {
        switch self {
        case .freeText:
            "尊重作者自定的形式、字形和排版。不要强加人物、情节、戏剧冲突或结论。未要求格式转换时保留分行、缩进和符号。"
        case .novel:
            "保持叙述视角、时态、人物声音与已确认的故事事实。心理、感官与叙述均可使用；检查因果、时间线与伏笔，不擅自推进未要求的后续章节。"
        case .poetry:
            "以诗行、诗节、节奏、意象和留白为单位观察；默认保持分行、空行与缩进，作者明确要求重排时才改变。押韵、格律均为可选要求，不强加情节冲突，不把含混意象改成解释句。"
        case .fable:
            "注意象征关系、叙事尺度和寓意的表达方式。保持语言及人物选择的具体性；不默认添加说教结尾，不把简短寓言扩写成长篇设定。"
        case .screenplay:
            "保留原稿的场景、人物、对白与动作元素及已有场号。动作须可表达，人物台词保持声音；没有要求时不改页码、标题或制作标记。文库不执行专业剧本排版。"
        case .notes:
            "区分原始事实、来源、作者判断与待核实项。归纳不能虚构出处、数据或引文；保留链接和引用，不把资料改成故事，不为完整性猜测缺失事实。"
        }
    }
    func instruction(for action: LibraryAIAction) -> String {
        if self == .novel { return action.defaultInstruction }
        let task: String = switch action {
        case .rewrite: "在选段范围内打磨表达，保留作者原意及必要信息。"
        case .continueWriting: "在光标处接着写一小段，与已有前后文衔接；不要替换其他文字。"
        case .expand: "按作者当前文体补充必要细节，保持原意与尺度。"
        case .shorten: "压缩重复和冗余，保留核心信息、声音和必要结构。"
        case .feedback: "只读检查所提供的内容，引用原句并给出具体可选建议；不生成替换稿。"
        }
        return task + "\n" + guidance
    }
}
