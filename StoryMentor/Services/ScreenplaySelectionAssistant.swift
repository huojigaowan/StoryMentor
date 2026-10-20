import Foundation

/// Immutable UTF-16 selection captured from the live TextKit buffer, not a delayed model binding.
nonisolated struct ScreenplaySelectionSnapshot: Identifiable, Sendable {
    let id = UUID()
    let documentID: UUID
    let title: String
    let baseline: String
    let range: NSRange
    let selectedText: String
    let contextBefore: String
    let contextAfter: String
    let contextIsExcerpt: Bool

    init(documentID: UUID, title: String, text: String, range: NSRange) throws {
        guard range.location != NSNotFound, range.location >= 0, range.length > 0,
              range.location <= text.utf16.count, range.length <= text.utf16.count - range.location,
              let indices = Range(range, in: text), NSRange(indices, in: text) == range else {
            throw WorkbenchError.message("请先选择要修改的剧本内容。")
        }
        let selected = String(text[indices])
        guard selected.utf16.count == range.length, text[..<indices.lowerBound].utf16.count == range.location else {
            throw WorkbenchError.message("选区没有落在完整字符边界，请重新选择。")
        }
        guard selected.count <= 12_000 else {
            throw WorkbenchError.message("这次选中的内容较长，请缩小到 12,000 字以内再与助手讨论。")
        }
        self.documentID = documentID
        self.title = title
        baseline = text
        self.range = range
        selectedText = selected
        let before = text[..<indices.lowerBound]
        let after = text[indices.upperBound...]
        contextBefore = String(before.suffix(12_000))
        contextAfter = String(after.prefix(12_000))
        contextIsExcerpt = before.count > 12_000 || after.count > 12_000
    }

    func validate(documentID: UUID, text: String) throws {
        guard self.documentID == documentID, text.utf16.elementsEqual(baseline.utf16) else {
            throw WorkbenchError.message("原稿已发生变化。请关闭助手，重新选择要修改的内容；本次建议没有写入剧本。")
        }
    }

    func replacing(with proposal: String, documentID: UUID, text: String) throws -> String {
        try validate(documentID: documentID, text: text)
        return (text as NSString).replacingCharacters(in: range, with: proposal)
    }

    func input(conversation: [ChatMessage], proposal: String?) throws -> String {
        let payload = SelectionInput(title: title, contextBefore: contextBefore, selectedText: selectedText,
            contextAfter: contextAfter, contextIsExcerpt: contextIsExcerpt,
            currentProposal: proposal, conversation: Array(conversation.suffix(20)))
        return String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
    }

    private struct SelectionInput: Encodable {
        let title: String
        let contextBefore: String
        let selectedText: String
        let contextAfter: String
        let contextIsExcerpt: Bool
        let currentProposal: String?
        let conversation: [ChatMessage]
    }
}

nonisolated struct ScreenplaySelectionReply: Decodable, Sendable {
    let reply: String
    let proposal: String?

    private enum CodingKeys: String, CodingKey { case reply, proposal }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        reply = try values.decode(String.self, forKey: .reply)
        // Missing output is not permission to erase the selection. Only an explicit empty string is a deletion.
        guard values.contains(.proposal), !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("助手没有返回完整建议，请重试。")
        }
        proposal = try values.decodeIfPresent(String.self, forKey: .proposal)
    }

    static func decode(_ text: String) throws -> Self {
        let json = try GeminiWebBridge.normalizedJSON(text)
        return try JSONDecoder().decode(Self.self, from: Data(json.utf8))
    }
}

struct ScreenplaySelectionAssistantResult: Sendable {
    let reply: String
    let proposal: String?
    let boardFingerprint: String
}

@MainActor
enum ScreenplaySelectionAssistantService {
    static func respond(
        snapshot: ScreenplaySelectionSnapshot,
        conversation: [ChatMessage],
        proposal: String?,
        store: LockedBundleStore,
        client: any StoryAICompleting,
        progress: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws -> ScreenplaySelectionAssistantResult {
        let requestFingerprint = try PromptAssembler.beatBoardContext(store: store).fingerprint
        let input = try snapshot.input(conversation: conversation, proposal: proposal)
        _ = try PromptAssembler.prepare(task: .selectionAssistant, input: input, store: store)
        try Task.checkCancellation()
        progress?("正在请求模型，等待回复…")
        let completion = try await client.perform(task: .selectionAssistant, input: input, store: store, revising: nil)
        try Task.checkCancellation()
        progress?("正在校验修改建议…")
        let currentFingerprint = try PromptAssembler.beatBoardContext(store: store).fingerprint
        guard currentFingerprint == requestFingerprint else {
            throw WorkbenchError.message("节拍板在生成期间发生变化。此次建议已丢弃，请按最新节拍板重新发送。")
        }
        let result = try ScreenplaySelectionReply.decode(completion.content)
        return ScreenplaySelectionAssistantResult(reply: result.reply, proposal: result.proposal, boardFingerprint: currentFingerprint)
    }
}
