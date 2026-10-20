#if DEBUG
import Foundation

/// UI preview only (`--ui-preview-data --ui-preview-fake-ai`): a canned stroke,
/// so the paper flow can be exercised without a model connection or quota.
/// Never compiled into Release; it never reaches a real project store.
@MainActor
final class CreativePreviewClient: StoryAICompleting {
    /// UI harness tests switch the canned stroke on without a launch argument.
    static var isForcedForTesting = false
    /// A flow test can choose what the canned 起稿 writes (for example the
    /// scene-heading forms a real model uses). nil: the usual sample.
    static var beginningForTesting: String?

    static var isEnabled: Bool {
        AppRuntime.usesIsolatedData
            && (isForcedForTesting || CommandLine.arguments.contains("--ui-preview-fake-ai"))
    }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        try await Task.sleep(for: .milliseconds(1_200))
        if task == .storyDigest { return Self.digest(input: input, task: task) }
        if task == .materialWriting { return Self.material(input: input, task: task) }
        let request = (try? JSONDecoder().decode(Request.self, from: Data(input.utf8)))
        let proposal: String
        switch request?.writingGoal?.kind {
        case "beginning":
            proposal = Self.beginningForTesting
                ?? "INT. 车站 - 夜\n\n雨很大。林乔把伞递给一个陌生人。\n\n陌生人\n你不认识我。\n\n林乔\n所以才给你。\n"
        case "continuation":
            proposal = "林乔把伞柄塞进他手里，自己走进雨里。\n"
        case "insertion":
            proposal = "林乔\n（不看他）\n我不走。\n"
        default:
            proposal = Self.revised(request?.selectedText ?? "")
        }
        let body: [String: Any] = ["reply": "预览模式的示例试稿：没有调用任何模型。", "proposal": proposal, "evidence": []]
        let data = try JSONSerialization.data(withJSONObject: body)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// A canned 资料 trial: an empty entry gets a first paragraph, empty
    /// headings of an older entry get a line, anything else one line more.
    private static func material(input: String, task: StoryAITask) -> StoryAICompletion {
        struct MaterialRequest: Decodable {
            struct Entry: Decodable { let text: String }
            let entry: Entry
            let currentProposal: String?
        }
        let request = try? JSONDecoder().decode(MaterialRequest.self, from: Data(input.utf8))
        let base = request?.currentProposal ?? request?.entry.text ?? ""
        var lines = base.components(separatedBy: "\n")
        var filled = false
        for index in lines.indices {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.hasSuffix("：") || line.hasSuffix(":") {
                lines[index] += "（预览示例）一处具体的细节。"
                filled = true
            }
        }
        if base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines = ["（预览示例）第一版：一段具体、能变成戏的设定。"]
        } else if !filled {
            lines.append("预览示例：补充的一句。")
        }
        let body: [String: Any] = ["reply": "预览模式的示例试稿：没有调用任何模型。", "proposal": lines.joined(separator: "\n")]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// Two separate changes, so "keep only this one" has something to choose.
    private static func revised(_ text: String) -> String {
        var lines = ProposalDiff.lines(text)
        let filled = lines.indices.filter { !lines[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let first = filled.first else { return "林乔把钥匙放在桌上。\n" }
        let firstBreak = lines[first].hasSuffix("\n") ? "\n" : ""
        lines[first] = lines[first].trimmingCharacters(in: .newlines) + "（停顿）" + firstBreak
        if let last = filled.last, last != first {
            let lastBreak = lines[last].hasSuffix("\n") ? "\n" : ""
            lines[last] = "她转身离开，门没有关。" + lastBreak
        }
        return lines.joined()
    }

    /// A canned 正文整理: the episode's first line as its summary's evidence.
    private static func digest(input: String, task: StoryAITask) -> StoryAICompletion {
        struct DigestRequest: Decodable {
            struct Episode: Decodable { let title: String; let text: String }
            let episode: Episode
        }
        let request = try? JSONDecoder().decode(DigestRequest.self, from: Data(input.utf8))
        let firstLine = request?.episode.text.components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let body: [String: Any] = [
            "items": [["group": "episodes", "title": (request?.episode.title ?? "本集") + "梗概",
                       "text": "预览模式的示例整理：没有调用任何模型。", "quote": firstLine]],
            "conflicts": [],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    private struct Request: Decodable {
        struct Goal: Decodable { let kind: String }
        let writingGoal: Goal?
        let selectedText: String?
    }
}
#endif
