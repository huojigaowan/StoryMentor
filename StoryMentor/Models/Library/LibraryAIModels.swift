import Foundation

/// Author-facing intentions share one bounded novel-writing request format.
nonisolated enum LibraryAIAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case rewrite, continueWriting, expand, shorten, feedback

    var id: Self { self }
    var title: String {
        switch self {
        case .rewrite: "改写选段"
        case .continueWriting: "从光标续写"
        case .expand: "展开选段"
        case .shorten: "压缩选段"
        case .feedback: "只读反馈"
        }
    }
    var requiresSelection: Bool { self != .continueWriting && self != .feedback }
    var isReadOnly: Bool { self == .feedback }
    var defaultInstruction: String {
        switch self {
        case .rewrite: "保持原有情节、人物和叙述视角，打磨这段文字，让表达更自然、具体。"
        case .continueWriting: "承接光标前的情境，写一个动作及回应，与已有后文自然衔接，在下一个情节展开前停下。"
        case .expand: "保持事件与人物关系，补足动作、反应和具体细节；不重复解释，不预支后文。"
        case .shorten: "压缩重复说明和冗余措辞，保留关键事实、因果、人物声音与情绪变化。"
        case .feedback: "只分析本次提供的选段，指出最值得调整的表达、人物动机或衔接问题，给出原句依据与可选建议；不改写正文。"
        }
    }
}

/// Source syntax stays local while an opaque token takes its place in the
/// editable selection. No attachment bytes are read or sent to a provider.
nonisolated struct LibraryAIProtectedObject: Codable, Equatable, Sendable {
    let token: String
    let source: String
    let kind: String
}

/// A durable receipt contains only the selected passage and bounded context.
/// The full live manuscript remains in the editor and is represented by hash.
nonisolated struct LibraryAIRequest: Codable, Equatable, Identifiable, Sendable {
    var schemaVersion = 1
    let id: UUID
    let sheetID: UUID
    let title: String
    var sourceHash: String
    var sourceUTF16Count: Int
    var range: CreativeTextRange
    let action: LibraryAIAction
    let instruction: String
    let style: String
    let selectedText: String
    let before: String
    let after: String
    let beforeRange: CreativeTextRange
    let afterRange: CreativeTextRange
    let protectedObjects: [LibraryAIProtectedObject]
    let maskedSelection: String
    var form: WritingForm? = nil
    var projectContext: ProjectWritingContextPacket? = nil

    var omittedBeforeUTF16: Int { beforeRange.location }
    var omittedAfterUTF16: Int { max(0, sourceUTF16Count - afterRange.location - afterRange.length) }
    var contextSummary: String {
        let scope = action == .continueWriting ? "光标前后文" : "选段及前后文"
        let objects = protectedObjects.isEmpty ? "" : " 选段中的文稿对象以保留标记提供，未读取其附件内容。"
        if let projectContext {
            return "本次参考当前文稿的\(scope)，另提供项目中的 \(projectContext.excerpts.count) 处原文。参考清单列出实际范围；没有提供的正文不视为已读。" + objects
        }
        if omittedBeforeUTF16 == 0 && omittedAfterUTF16 == 0 {
            return "本次仅参考当前文稿的\(scope)，已覆盖这篇文稿的文字范围；没有读取其他章节或素材。" + objects
        }
        return "本次仅参考当前文稿的\(scope)，其余正文、其他章节和素材没有提供。" + objects
    }
}

nonisolated struct LibraryAIReply: Codable, Equatable, Sendable {
    let reply: String
    let proposal: String?
    let request: LibraryAIRequest
    var evidence: [LibraryAIEvidence]? = nil
}

nonisolated struct LibraryAIEvidence: Codable, Equatable, Sendable {
    let sourceID: String
    let quote: String
    let note: String
}
