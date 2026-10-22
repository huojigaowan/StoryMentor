import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct LibraryBrainstormServiceTests {
    @Test func keptRejectedAndFocusedIdeasAreActuallyIncludedWithBoundedMaskedContext() throws {
        let source = "她拿起 ![画像](attachment:private-image)，望向 [[旧友]]。"
        let context = try LibraryAIService.prepare(action: .feedback, sheetID: UUID(), title: "局部小说",
            text: source, range: CreativeTextRange(NSRange(location: 0, length: source.utf16.count)))
        let kept = idea("保留的交换机制")
        let focus = idea("聚焦双方合作")
        let request = try LibraryBrainstormService.prepare(topic: .conflict, seed: "让她更难选择",
            context: context, keptIdeas: [kept], rejectedDirections: ["不采用突然失忆"], focusIdea: focus)
        let input = try LibraryBrainstormService.encodedInput(request: request)
        let json = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        let keepers = try #require(json["keptIdeas"] as? [[String: Any]])
        let focused = try #require(json["focusIdea"] as? [String: Any])
        let providedContext = try #require(json["context"] as? [String: Any])
        #expect(keepers.first?["direction"] as? String == kept.direction)
        #expect(focused["direction"] as? String == focus.direction)
        #expect(json["rejectedDirections"] as? [String] == ["不采用突然失忆"])
        #expect(providedContext["selectedText"] as? String == context.maskedSelection)
        #expect(!input.contains("attachment:private-image"))
        #expect(!input.contains("[[旧友]]"))
        #expect(!input.contains(kept.id.uuidString))
        #expect(!input.contains("protectedObjects"))
        #expect(input.utf16.count <= LibraryBrainstormService.maximumInputUTF16)
    }

    @Test func emptySeedStartsInspirationWithoutARequiredStoryQuestionnaire() throws {
        let request = try LibraryBrainstormService.prepare(topic: .world, seed: " \n ")
        #expect(request.seed == LibraryBrainstormTopic.world.defaultSeed)
        #expect(request.context == nil)
        #expect(request.keptIdeas.isEmpty)
        #expect(throws: (any Error).self) {
            try LibraryBrainstormService.prepare(topic: .custom, seed: String(repeating: "字", count: 6_001))
        }
    }

    @Test func completeIdeasReceiveLocalIDsAndPersistAsPossibilitiesWithoutAProposal() throws {
        let request = try LibraryBrainstormService.prepare(topic: .plot, seed: "她错过最后一班车")
        let modeledID = UUID()
        var items = [item("让她主动停下"), item("改变谁需要赶车"), item("让赶上车有代价")]
        items[0]["id"] = modeledID.uuidString
        let reply = try LibraryBrainstormService.decode(content: json(items), request: request)
        #expect(reply.ideas.count == 3)
        #expect(Set(reply.ideas.map(\.id)).count == 3)
        #expect(reply.ideas[0].id != modeledID)
        #expect(reply.ideas[0].writingInstruction.contains("尚未定案"))
        #expect(reply.ideas[0].writingInstruction.contains("当前选定范围"))
        let data = try JSONEncoder().encode(reply)
        #expect(try JSONDecoder().decode(LibraryBrainstormReply.self, from: data) == reply)
        #expect(!String(decoding: data, as: UTF8.self).contains("proposal"))
    }

    @Test func incompleteDuplicateOrProseOutputsCannotBecomeAnIdeaBatch() throws {
        let request = try LibraryBrainstormService.prepare(topic: .twist, seed: "一封没有寄出的信")
        let valid = [item("改变信的收件人"), item("延迟承认写信"), item("让信本身成为代价")]
        for count in [0, 2, 6] {
            #expect(throws: (any Error).self) {
                try LibraryBrainstormService.decode(content: json((0..<count).map { item("方向\($0)") }), request: request)
            }
        }
        var missingField = valid
        missingField[1].removeValue(forKey: "tradeoff")
        var blankField = valid
        blankField[2]["conflict"] = " \n "
        for content in [json(missingField), json(blankField),
                        json([item("让她等一等。"), item("让她 等一等！"), item("一个不同选择")]),
                        json(valid, proposal: "她拆开了信。"), json(valid, proposal: NSNull()), "她拆开了信。"] {
            #expect(throws: (any Error).self) { try LibraryBrainstormService.decode(content: content, request: request) }
        }
    }

    @Test func normalizedExactRepeatsOfKeptRejectedAndFocusDirectionsAreRejected() throws {
        let kept = idea("先承担失败的责任。")
        let focus = idea("让合作只持续一天。")
        let request = try LibraryBrainstormService.prepare(topic: .character, seed: "怎样面对旧友",
            keptIdeas: [kept], rejectedDirections: ["用偶然失忆解释。"], focusIdea: focus)
        for direction in ["先承担 失败的责任！", "让合作只持续一天", "用偶然失忆解释"] {
            #expect(throws: (any Error).self) {
                try LibraryBrainstormService.decode(content: json([item(direction), item("改变知情顺序"), item("通过小行动试探")]), request: request)
            }
        }
        let fresh = try LibraryBrainstormService.decode(content: json([
            item("让共同任务先暴露双方各自的弱点"), item("让合作需要第三人作证"), item("让合作结束时交换承诺")]), request: request)
        #expect(fresh.ideas.count == 3)
    }

    @Test func independentPromptExplainsPreferenceVersusCanonWithoutReadingScreenplayState() throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.write("broken screenplay plan", to: SeriesStoryPlanStore.path)
        let input = try LibraryBrainstormService.encodedInput(request:
            LibraryBrainstormService.prepare(topic: .custom, seed: "一个奇怪的日常"))
        let prompt = try PromptAssembler.prepare(task: .libraryBrainstorm, input: input, store: store)
        let system = prompt.messages.filter { $0.role == "system" }.map(\.content).joined()
        #expect(system.contains("代表创意偏好，不是已经发生的剧情或正式设定"))
        #expect(system.contains("rejectedDirections"))
        #expect(system.contains("focusIdea"))
        #expect(system.contains("绝不生成可直接替换正文的 proposal"))
        #expect(!system.contains("<全局定案，只读边界>"))
        #expect(system.contains(MindfulWritingPolicy.instruction))
        #expect(prompt.messages.last?.content == input)
    }

    @Test func serviceUsesTheDedicatedTaskAndCancellationDoesNotCallTheClient() async throws {
        let request = try LibraryBrainstormService.prepare(topic: .plot, seed: "她错过最后一班车")
        let client = BrainstormServiceStub(content: json([item("主动留下"), item("向陌生人求助"), item("重新决定目的地")]))
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let reply = try await LibraryBrainstormService.respond(request: request, store: store, client: client, requestID: UUID())
        #expect(reply.ideas.count == 3)
        #expect(client.tasks == [.libraryBrainstorm])
        let cancelled = Task { @MainActor in
            try await LibraryBrainstormService.respond(request: request, store: store, client: client, requestID: UUID())
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; Issue.record("Cancelled request unexpectedly returned.") }
        catch is CancellationError { }
        #expect(client.tasks == [.libraryBrainstorm])
    }

    #if DEBUG
    @Test func previewRespectsKeptRejectedAndFocusInputsAcrossRounds() throws {
        var request = try LibraryBrainstormService.prepare(topic: .plot, seed: "门外来了一个旧友")
        let original = try previewReply(request)
        request = try LibraryBrainstormService.prepare(topic: .plot, seed: request.seed,
            keptIdeas: [original.ideas[0]], rejectedDirections: original.ideas.dropFirst().map(\.direction))
        let another = try previewReply(request)
        #expect(Set(original.ideas.map(\.direction)).isDisjoint(with: Set(another.ideas.map(\.direction))))
        request = try LibraryBrainstormService.prepare(topic: .plot, seed: request.seed,
            keptIdeas: [original.ideas[0]], rejectedDirections: [original.ideas[1].direction], focusIdea: original.ideas[0])
        let focused = try previewReply(request)
        #expect(focused.ideas.allSatisfy { $0.title.contains(original.ideas[0].title) })
        // A focus label must not disguise the old focus or an excluded starter
        // as a fresh mechanism, even if production exact-repeat validation
        // would consider the prefixed string different.
        #expect(focused.ideas.allSatisfy { candidate in
            original.ideas.allSatisfy { !candidate.direction.contains($0.direction) }
        })
        #expect(focused.ideas[0].direction.contains("保留最后签字权"))
        #expect(focused.ideas[1].direction.contains("合作只持续三天"))
        #expect(focused.ideas[2].direction.contains("承担对手第一次尝试失败的责任"))
        #expect(Set(focused.ideas.map(\.direction)).count == 3)

        // Compare the base branch before adding another focus label too.
        let excludedBranch = focused.ideas[0].direction.components(separatedBy: "」：").last!
        request = try LibraryBrainstormService.prepare(topic: .plot, seed: request.seed,
            keptIdeas: [original.ideas[0]], rejectedDirections: [original.ideas[1].direction, excludedBranch],
            focusIdea: original.ideas[0])
        let afterExclusion = try previewReply(request)
        #expect(afterExclusion.ideas.allSatisfy { !$0.direction.contains(excludedBranch) })
        #expect(afterExclusion.ideas.allSatisfy { !$0.direction.contains(original.ideas[1].direction) })
    }

    private func previewReply(_ request: LibraryBrainstormRequest) throws -> LibraryBrainstormReply {
        let input = try LibraryBrainstormService.encodedInput(request: request)
        return try LibraryBrainstormService.decode(content: LibraryBrainstormPreviewClient.previewContent(input: input), request: request)
    }
    #endif

    private func item(_ direction: String) -> [String: String] {
        ["title": "一种可能", "direction": direction, "conflict": "双方想得到不同结果。", "consequence": "合作改变关系。",
         "tradeoff": "人物需要暂时让出控制。", "openQuestion": "谁先承担责任？"]
    }

    private func idea(_ direction: String) -> LibraryBrainstormIdea {
        LibraryBrainstormIdea(title: "一种可能", direction: direction, conflict: "双方想得到不同结果。",
            consequence: "合作改变关系。", tradeoff: "人物需要暂时让出控制。", openQuestion: "谁先承担责任？")
    }

    private func json(_ items: [[String: String]], proposal: Any? = nil) -> String {
        var value: [String: Any] = ["ideas": items]
        if let proposal { value["proposal"] = proposal }
        return String(decoding: try! JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }
}

@MainActor
private final class BrainstormServiceStub: StoryAICompleting {
    var tasks: [StoryAITask] = []
    let content: String
    init(content: String) { self.content = content }
    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        tasks.append(task)
        return StoryAICompletion(content: content, usage: .zero, task: task, usageReported: false)
    }
}
