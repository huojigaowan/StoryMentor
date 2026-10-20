import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct CreativeWritingServiceTests {
    @Test func retrievalSearchesEpisode49AndReportsUnreadSources() throws {
        let sources = (1...49).map { ordinal in
            CreativeDocumentSnapshot(documentID: UUID(), title: "第\(ordinal)集",
                text: ordinal == 49 ? "她把薄荷徽章藏进匣底。"
                    : (ordinal == 1 ? "她把门关上。" : "无关内容。"))
        }
        let intent = intent(for: sources[0], instruction: "薄荷徽章最后在哪里？")
        let packet = try CreativeWritingContextBuilder.make(
            intent: intent, sources: sources,
            conversation: [.init(role: "user", content: intent.instruction)], currentProposal: nil)
        #expect(packet.readDocumentIDs.contains(sources[48].documentID))
        #expect(packet.excerpts.contains { $0.documentID == sources[48].documentID && $0.text.contains("薄荷徽章") })
        #expect(packet.coverage.totalDocuments == 49)
        #expect(packet.coverage.omittedDocuments > 0)
        let input = try #require(JSONSerialization.jsonObject(with: Data(packet.input.utf8)) as? [String: Any])
        let manifest = try #require(input["sourceManifest"] as? [[String: Any]])
        #expect(manifest.count == 49)
    }

    @Test func longSourceRemainsIntactWhileOnlyTheActualWindowIsSent() throws {
        let original = String(repeating: "前段👩🏽‍⚕️。\n", count: 3_000)
            + "需要修改的台词。"
            + String(repeating: "后段不动。\n", count: 3_000)
        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "长稿", text: original)
        let range = (original as NSString).range(of: "需要修改的台词")
        let intent = intent(for: source, range: range)
        let packet = try CreativeWritingContextBuilder.make(
            intent: intent, sources: [source], conversation: [], currentProposal: "当前手改稿")
        let input = try #require(JSONSerialization.jsonObject(with: Data(packet.input.utf8)) as? [String: Any])
        #expect(input["selectedText"] as? String == "需要修改的台词")
        #expect(input["currentProposal"] as? String == "当前手改稿")
        #expect(packet.coverage.excerptDocuments == 1)
        #expect(packet.coverage.completeDocuments == 0)
        #expect(packet.excerpts.reduce(0) { $0 + $1.text.utf16.count } < CreativeWritingContextBuilder.maximumSourceUTF16)
        for excerpt in packet.excerpts {
            #expect(Range(excerpt.range.nsRange, in: original) != nil)
            #expect((original as NSString).substring(with: excerpt.range.nsRange).utf16.elementsEqual(excerpt.text.utf16))
        }
        #expect(source.text.utf16.elementsEqual(original.utf16))
    }

    @Test func evidenceMustMatchASentWindowExactlyAndUniquely() throws {
        let original = "👩🏽‍⚕️ 说：cafe\u{0301}。\n关门。关门。\n繁體證詞。"
        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "证据", text: original)
        let excerpt = CreativeContextExcerpt(source: source, range: NSRange(location: 0, length: original.utf16.count))
        let verified = try #require(CreativeWritingContextBuilder.verifiedEvidence(
            sourceID: excerpt.id, quote: "cafe\u{0301}", note: "原句", excerpts: [excerpt]))
        #expect(verified.sourceHash == source.contentHash)
        #expect((original as NSString).substring(with: verified.range.nsRange).utf16.elementsEqual("cafe\u{0301}".utf16))
        #expect(CreativeWritingContextBuilder.verifiedEvidence(
            sourceID: excerpt.id, quote: "café", note: "不能规范化后冒充逐字引文", excerpts: [excerpt]) == nil)
        #expect(CreativeWritingContextBuilder.verifiedEvidence(
            sourceID: excerpt.id, quote: "关门。", note: "重复无法定位", excerpts: [excerpt]) == nil)
        #expect(CreativeWritingContextBuilder.verifiedEvidence(
            sourceID: "不存在的片段", quote: "繁體證詞。", note: "伪造来源", excerpts: [excerpt]) == nil)
        #expect(CreativeWritingContextBuilder.verifiedEvidence(
            sourceID: excerpt.id, quote: "繁体证词。", note: "不能改字形", excerpts: [excerpt]) == nil)
    }

    @Test func evidenceOutsideTheSentWindowCannotBeClaimedAsRead() throws {
        let text = "前句。真实秘密在这里。结尾。"
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: text)
        let excerpt = CreativeContextExcerpt(source: source, range: (text as NSString).range(of: "前句。"))
        #expect(CreativeWritingContextBuilder.verifiedEvidence(
            sourceID: excerpt.id, quote: "真实秘密在这里。", note: "未读取", excerpts: [excerpt]) == nil)
    }

    @Test func overlappingQuotesAreAmbiguousAndProtectedSourcesCountInCoverage() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "第1集", text: "哈哈哈")
        let last = CreativeDocumentSnapshot(documentID: UUID(), title: "第49集 · 终局", text: "锁定原句。其他正文。")
        let excerpt = CreativeContextExcerpt(source: source, range: NSRange(location: 0, length: 3))
        #expect(CreativeWritingContextBuilder.verifiedEvidence(
            sourceID: excerpt.id, quote: "哈哈", note: "重叠重复", excerpts: [excerpt]) == nil)
        let protected = try CreativeRevisionPolicy.protectedSpan(document: last,
            range: CreativeTextRange((last.text as NSString).range(of: "锁定原句")))
        let intent = CreativeIntent(projectID: UUID(), instruction: "试写当前动作",
            scope: [.init(documentID: source.documentID, range: .init(location: 0, length: 3))],
            protectedSpans: [protected])
        let packet = try CreativeWritingContextBuilder.make(intent: intent,
            sources: [source, last], conversation: [], currentProposal: nil)
        #expect(packet.readDocumentIDs.contains(last.documentID))
        #expect(packet.coverage.omittedDocuments == 0)
        #expect(packet.excerpts.contains { $0.documentID == last.documentID && $0.text.contains("锁定原句") })
    }

    @Test func mentioningAnEpisodeNumberFindsItsTitledDocument() throws {
        let sources = (1...49).map { ordinal in
            CreativeDocumentSnapshot(documentID: UUID(), title: "第\(ordinal)集 · 标题",
                                     text: "完全不同的材料。")
        }
        let packet = try CreativeWritingContextBuilder.make(
            intent: intent(for: sources[0], instruction: "请看看第49集"),
            sources: sources, conversation: [.init(role: "user", content: "请看看第49集")],
            currentProposal: nil)
        #expect(packet.readDocumentIDs.contains(sources[48].documentID))
    }

    @Test func oversizedAndBrokenRangesAreRejectedWithoutTruncatingSelection() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: String(repeating: "文", count: 20_000))
        #expect(throws: (any Error).self) {
            try CreativeWritingContextBuilder.make(intent: intent(for: source),
                sources: [source], conversation: [], currentProposal: nil)
        }
        let unicode = CreativeDocumentSnapshot(documentID: UUID(), text: "😀台词")
        for range in [NSRange(location: 1, length: 1), NSRange(location: NSNotFound, length: 1),
                      NSRange(location: 1, length: Int.max)] {
            #expect(throws: (any Error).self) {
                try CreativeWritingContextBuilder.make(intent: intent(for: unicode, range: range),
                    sources: [unicode], conversation: [], currentProposal: nil)
            }
        }
    }

    @Test func emptyDocumentSupportsInsertionWithoutInventedPrerequisites() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "")
        let packet = try CreativeWritingContextBuilder.make(
            intent: intent(for: source, instruction: "先写两个人在车站告别"), sources: [source],
            conversation: [], currentProposal: nil)
        #expect(packet.coverage.completeDocuments == 1)
        let result = try CreativeWritingService.decode(
            #"{"reply":"先从动作开始。","proposal":"外. 车站 - 夜\n\n她把车票折了两次。","evidence":[]}"#,
            packet: packet)
        #expect(result.replacement?.contains("车站") == true)
    }

    @Test func continuationRetrievesEarlierCurrentEpisodeFactsFromGoalAndStoryNotes() throws {
        let projectID = UUID()
        let text = "她把薄荷徽章交给守门人。\n"
            + String(repeating: "经过一条走廊。\n", count: 3_000)
            + "铁盒主人是多年前失踪的姐姐。\n"
            + String(repeating: "他继续赶路。👩🏽‍⚕️\n", count: 5_000)
            + "现在，她推开地下室的门。"
        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "长篇当前集", text: text)
        let note = CreativeStoryNote(projectID: projectID, scope: .document(source.documentID),
            kind: .question, text: "铁盒主人究竟是谁？")
        let goal = CreativeWritingGoal(kind: .continuation, stopAt: "她发现薄荷徽章")
        let intent = CreativeIntent(projectID: projectID, instruction: "接着写",
            scope: [.init(documentID: source.documentID, range: .init(location: text.utf16.count, length: 0))],
            writingGoal: goal, storyNotes: [note])
        let packet = try CreativeWritingContextBuilder.make(intent: intent, sources: [source],
            conversation: [], currentProposal: nil)
        #expect(packet.excerpts.contains { $0.text.contains("薄荷徽章交给守门人") })
        #expect(packet.excerpts.contains { $0.text.contains("铁盒主人是多年前失踪的姐姐") })
        #expect(packet.excerpts.contains { $0.text.hasSuffix("现在，她推开地下室的门。") })
        #expect(packet.excerpts.reduce(0) { $0 + $1.text.utf16.count } <= CreativeWritingContextBuilder.maximumSourceUTF16)
        #expect(packet.coverage.completeDocuments == 0)
        #expect(packet.coverage.excerptDocuments == 1)
        #expect(packet.readDocumentIDs == [source.documentID])
        for excerpt in packet.excerpts {
            #expect(try CreativeScopeCapture.excerpt(in: text, range: excerpt.range.nsRange).utf16.elementsEqual(excerpt.text.utf16))
        }
    }

    @Test func storyMemoryIsScopedAndItsRemovalChangesTheActualRequestFingerprint() throws {
        let projectID = UUID()
        let intentID = UUID()
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "灯亮了。")
        let planned = CreativeStoryNote(projectID: projectID, scope: .project(projectID),
            kind: .planned, text: "考虑让她在结局离开家乡。")
        let question = CreativeStoryNote(projectID: projectID, scope: .document(source.documentID),
            kind: .question, text: "此刻是否让他坦白？")
        let unrelated = CreativeStoryNote(projectID: projectID, scope: .document(UUID()),
            kind: .planned, text: "其他集的未定计划。")
        let foreign = CreativeStoryNote(projectID: UUID(), scope: .document(source.documentID),
            kind: .question, text: "其他项目的问题。")
        func packet(_ notes: [CreativeStoryNote]) throws -> CreativeWritingContextPacket {
            let intent = CreativeIntent(id: intentID, projectID: projectID, instruction: "接着写",
                scope: [.init(documentID: source.documentID, range: .init(location: source.text.utf16.count, length: 0))],
                writingGoal: .init(kind: .continuation), storyNotes: notes)
            return try CreativeWritingContextBuilder.make(intent: intent, sources: [source],
                conversation: [], currentProposal: nil)
        }
        let before = try packet([planned, question, unrelated, foreign])
        let after = try packet([question])
        let input = try #require(JSONSerialization.jsonObject(with: Data(before.input.utf8)) as? [String: Any])
        let notes = try #require(input["storyNotes"] as? [[String: Any]])
        #expect(Set(notes.compactMap { $0["text"] as? String }) == Set([planned.text, question.text]))
        #expect((input["authorDecisions"] as? [Any])?.isEmpty == true)
        #expect(input["selectedText"] as? String == "")
        #expect((input["writingGoal"] as? [String: Any])?["kind"] as? String == "continuation")
        #expect(before.fingerprint != after.fingerprint)
        #expect(!after.input.contains(planned.text))
        #expect(!before.input.contains(unrelated.text))
        #expect(!before.input.contains(foreign.text))
    }

    @Test func replyDistinguishesDiscussionDeletionAndIncompleteOutput() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "原稿")
        let packet = try CreativeWritingContextBuilder.make(intent: intent(for: source),
            sources: [source], conversation: [], currentProposal: nil)
        #expect(try CreativeWritingService.decode(
            #"{"reply":"先讨论","proposal":null,"evidence":[]}"#, packet: packet).replacement == nil)
        #expect(try CreativeWritingService.decode(
            #"{"reply":"删除这句","proposal":"","evidence":[]}"#, packet: packet).replacement == "")
        for invalid in [
            #"{"reply":"缺少候选字段","evidence":[]}"#,
            #"{"reply":"缺少引用字段","proposal":null}"#,
            #"{"reply":"","proposal":"新稿","evidence":[]}"#,
            #"{"reply":"截断","proposal":"新稿""#
        ] {
            #expect(throws: (any Error).self) {
                try CreativeWritingService.decode(invalid, packet: packet)
            }
        }
    }

    @Test func unverifiableModelEvidenceIsExcludedAndDisclosed() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "她没有看到信。")
        let packet = try CreativeWritingContextBuilder.make(intent: intent(for: source),
            sources: [source], conversation: [], currentProposal: nil)
        let item: [String: Any] = ["reply": "需要核对", "proposal": NSNull(), "evidence": [
            ["sourceID": packet.excerpts[0].id, "quote": "她已经看过信。", "note": "伪引文"]
        ]]
        let content = String(decoding: try JSONSerialization.data(withJSONObject: item), as: UTF8.self)
        let reply = try CreativeWritingService.decode(content, packet: packet)
        #expect(reply.evidence.isEmpty)
        #expect(reply.reply.contains("1 条模型引用未能"))
    }

    @Test func currentProviderIsCalledOnceWithoutTemplateGate() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "她放下杯子。")
        let client = CreativeWritingTestClient()
        let result = try await CreativeWritingService.respond(intent: intent(for: source),
            sources: [source], conversation: [.init(role: "user", content: "更克制一些")],
            currentProposal: nil, store: store, client: client, requestID: UUID())
        #expect(client.calls == 1)
        #expect(client.task == .creativeWriting)
        #expect(result.replacement == "她把杯沿转向墙。")
        let prompt = try PromptAssembler.prepare(task: .creativeWriting, input: "{}", store: store)
        #expect(prompt.preview.contains("不强制短剧"))
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func cancellationAfterProviderReplyDoesNotReturnACandidate() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = LockedBundleStore(root: root)
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "原稿")
        let client = CreativeWritingTestClient(ignoreCancellationDelay: true)
        let task = Task { @MainActor in
            try await CreativeWritingService.respond(intent: intent(for: source),
                sources: [source], conversation: [], currentProposal: nil, store: store,
                client: client, requestID: UUID())
        }
        while client.calls == 0 { await Task.yield() }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func creativeRequestUsesJSONAndPreservesScreenplayLanguage() throws {
        let client = DeepSeekClient(configuration: AIConfiguration(apiKey: "fixture-key",
            baseURL: URL(string: "https://api.deepseek.com")!, model: "fixture-model",
            thinkingEnabled: false, provider: .deepSeek))
        let request = try client.makeRequest(messages: [.init(role: "user", content: "繁體與English")],
            maxTokens: 1_000, jsonMode: true, task: .creativeWriting)
        let body = try #require(request.httpBody)
        let payload = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect((payload["response_format"] as? [String: Any])?["type"] as? String == "json_object")
        let messages = try #require(payload["messages"] as? [[String: String]])
        #expect(messages.last?["content"]?.contains("保持原稿的语言") == true)
        #expect(try DeepSeekClient.normalizedCompletionContent(
            #"{"reply":"保持字形","proposal":"繁體","evidence":[]}"#,
            provider: .deepSeek, jsonMode: true, preserveSourceText: true).contains("繁體"))
    }

    private func intent(for source: CreativeDocumentSnapshot, range: NSRange? = nil,
                        instruction: String = "让动作更克制") -> CreativeIntent {
        CreativeIntent(projectID: UUID(), instruction: instruction,
            scope: [.init(documentID: source.documentID,
                          range: CreativeTextRange(range ?? NSRange(location: 0, length: source.text.utf16.count)))])
    }
}

@MainActor
private final class CreativeWritingTestClient: StoryAICompleting {
    var calls = 0
    var task: StoryAITask?
    let ignoreCancellationDelay: Bool

    init(ignoreCancellationDelay: Bool = false) {
        self.ignoreCancellationDelay = ignoreCancellationDelay
    }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        calls += 1
        self.task = task
        if ignoreCancellationDelay { try? await Task.sleep(for: .milliseconds(100)) }
        return StoryAICompletion(content: #"{"reply":"用动作代替解释。","proposal":"她把杯沿转向墙。","evidence":[]}"#,
                                 usage: .zero, task: task)
    }
}
