#if DEBUG
import Foundation

/// Only chosen by the isolated preview route. No connection or quota is used.
@MainActor
struct LibraryAIPreviewClient: StoryAICompleting {
    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        guard task == .libraryWriting, AppRuntime.usesIsolatedData else {
            throw WorkbenchError.message("小说示例仅用于隔离预览。")
        }
        try await Task.sleep(for: .milliseconds(600))
        struct Input: Decodable {
            let action: LibraryAIAction
            let selectedText: String
            let currentProposal: String?
        }
        let request = try JSONDecoder().decode(Input.self, from: Data(input.utf8))
        let proposal: String?
        let reply: String
        if request.action == .feedback {
            proposal = nil
            reply = "预览示例：这段的行动已经清楚，可以检查人物回应是否足以承接下一步。仅查看当前片段，未检查其他章节；没有调用真实模型。"
        } else if request.action == .continueWriting {
            proposal = "她停在门前，听见里面有人轻轻放下了杯子。\n"
            reply = "预览示例：只在光标处增加一个动作与回应，没有调用真实模型。"
        } else {
            // Keeping the entire masked passage preserves all protected tokens.
            proposal = (request.currentProposal ?? request.selectedText) + "\n她终于听见了自己迟疑的呼吸。"
            reply = "预览示例：给选段加一处反应，保留文稿对象；没有调用真实模型。"
        }
        // Encode a JSON null rather than omitting the read-only proposal field.
        let proposalValue: Any = proposal.map { $0 as Any } ?? NSNull()
        let body: [String: Any] = ["reply": reply, "proposal": proposalValue]
        let data = try JSONSerialization.data(withJSONObject: body)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero,
                                 task: task, usageReported: false)
    }
}
#endif
