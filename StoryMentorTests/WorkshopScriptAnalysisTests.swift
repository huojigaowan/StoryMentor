import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkshopScriptAnalysisTests {
    @Test func partialCardsIgnoresTruncatedTailAndKeepsValidCardsAfterBadCard() throws {
        let text = "第1集\n**1-1 日 外 庭院**\n证据：她说“停下”。\n"
        let document = ScriptIntake.analyze(fileName: "增量.fountain", text: text)
        let valid = #"{"area":"outline","title":"第一集大纲","episodeOrdinal":1,"draft":"证据：她说“停下”。","sources":[{"episode":1,"scene":1,"quote":"证据：她说“停下”。"}]}"#
        let bad = #"{"area":"不存在","title":"坏卡","episodeOrdinal":1,"draft":"坏","sources":[]}"#
        let tail = #"{"area":"scenes","title":"第一集场景","episodeOrdinal":1,"draft":"未完成""#
        let result = try WorkshopScriptAnalysis.partialCards(raw: "{\"cards\":[\(bad),\(valid),\(tail)", document: document)
        #expect(result.cards.count == 1)
        #expect(result.cards.first?.area == .outline)
        #expect(result.warnings.count == 1)
        #expect(result.warnings.first?.contains("坏卡") == true)
    }

    @Test func partialCardsHandlesEscapedBracesAndStableIDs() throws {
        let text = "第1集\n**1-1 日 外 庭院**\n证据：她说“停下”。\n"
        let document = ScriptIntake.analyze(fileName: "稳定.fountain", text: text)
        let card = #"{"area":"outline","title":"第一集大纲","episodeOrdinal":1,"draft":"字段含 {大括号}、markdown ```json``` 与 \"引号\"。","sources":[{"episode":1,"scene":1,"quote":"证据：她说“停下”。"}]}"#
        let raw = "{\"metadata\":{\"cards\":[{\"area\":\"bad\"}]},\"cards\":[\(card)]}"
        let first = try WorkshopScriptAnalysis.partialCards(raw: raw, document: document)
        let second = try WorkshopScriptAnalysis.partialCards(raw: raw, document: document)
        #expect(first.warnings.isEmpty)
        #expect(first.cards.map(\.id) == second.cards.map(\.id))
    }

    @Test func wholeBookIsSentOnceWithoutDroppingBeginningMiddleOrEnd() async throws {
        let text = "第1集\n首段独有。\n" + String(repeating: "中段记录。", count: 5_000) + "\n第2集\n末段独有。"
        let document = ScriptIntake.analyze(fileName: "整本.fountain", text: text)
        let store = LockedBundleStore(root: temporaryRoot())
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = WholeBookClient(document: document)
        _ = try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        #expect(client.calls == 1)
        #expect(client.inputs.count == 1)
        #expect(client.inputs[0].contains("首段独有。"))
        #expect(client.inputs[0].contains("中段记录。"))
        #expect(client.inputs[0].contains("末段独有。"))
        #expect(client.inputs[0].components(separatedBy: text).count == 2)
    }

    @Test func completeWholeBookCardsIncludeEveryAreaAndEpisode() async throws {
        let document = makeDocument()
        let store = LockedBundleStore(root: temporaryRoot())
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = WholeBookClient(document: document)
        let cards = try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        #expect(cards.count == WorkshopArea.allCases.filter { $0 != .manuscript }.count + 2)
        #expect(Set(cards.filter { $0.area == .outline }.map(\.episodeOrdinal)) == Set(document.parts.map(\.ordinal)))
        #expect(Set(cards.filter { $0.area == .scenes }.map(\.episodeOrdinal)) == Set(document.parts.map(\.ordinal)))
        #expect(cards.contains { $0.draft.contains("末集证据") })
    }

    @Test func validatedCacheAvoidsSecondModelCall() async throws {
        let document = makeDocument(); let store = LockedBundleStore(root: temporaryRoot()); defer { try? FileManager.default.removeItem(at: store.root) }
        let client = WholeBookClient(document: document)
        _ = try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        _ = try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        #expect(client.calls == 1)
    }

    @Test func validUnvalidatedCacheIsPromotedWithoutModelCall() async throws {
        let document = makeDocument(); let store = LockedBundleStore(root: temporaryRoot()); defer { try? FileManager.default.removeItem(at: store.root) }
        let first = WholeBookClient(document: document)
        _ = try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: first)
        let cacheRoot = store.root.appendingPathComponent("research/import-analysis-cache")
        let files = (FileManager.default.enumerator(at: cacheRoot, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
        let validated = try #require(files.first { $0.pathExtension == "json" })
        let unvalidated = validated.deletingPathExtension().appendingPathExtension("txt").deletingLastPathComponent().appendingPathComponent(validated.deletingPathExtension().lastPathComponent + "-unvalidated.txt")
        try FileManager.default.moveItem(at: validated, to: unvalidated)
        let second = WholeBookClient(document: document)
        _ = try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: second)
        #expect(second.calls == 0)
        #expect(FileManager.default.fileExists(atPath: validated.path))
    }

    @Test(arguments: [WholeBookClient.Failure.missingArea, .missingFinalEpisode, .duplicateEpisodeCard, .wrongScene, .forgedQuote, .uncertaintyWithFakeFact])
    fileprivate func invalidWholeBookResultsAreRejected(failure: WholeBookClient.Failure) async throws {
        let document = makeDocument(); let store = LockedBundleStore(root: temporaryRoot()); defer { try? FileManager.default.removeItem(at: store.root) }
        let client = WholeBookClient(document: document, failure: failure)
        try await #expect(throws: (any Error).self) {
            try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        }
        #expect(client.calls == 1)
    }

    @Test func exactUnknownCardMayHaveNoSource() async throws {
        let document = makeDocument(); let store = LockedBundleStore(root: temporaryRoot()); defer { try? FileManager.default.removeItem(at: store.root) }
        let client = WholeBookClient(document: document, failure: .exactUnknownAllowed)
        let cards = try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        #expect(cards.contains { $0.area == .theme && $0.draft.contains("原文未交代，待作者确认") })
    }

    @Test func traditionalTitleAndDraftAreSimplifiedButQuoteRemainsVerbatim() async throws {
        let document = ScriptIntake.analyze(fileName: "繁體.fountain", text: "第1集\n內. 房間 - 日\n\n繁體引用。")
        let store = LockedBundleStore(root: temporaryRoot()); defer { try? FileManager.default.removeItem(at: store.root) }
        let client = WholeBookClient(document: document, failure: .traditionalOutput)
        let cards = try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        let card = try #require(cards.first { $0.area == .characters })
        #expect(card.title.contains("剧本角色"))
        #expect(card.draft.contains("这是繁体草案"))
        #expect(card.draft.contains("繁體引用"))
    }

    @Test func omittedSpeakerActionIsRecoveredFromSameSceneVerbatim() async throws {
        let text = "第1集\n**1-1 日 外 庭院**\n沈清晏（摇头）：因为他，也因为我自己。\n"
        let document = ScriptIntake.analyze(fileName: "动作括注.fountain", text: text)
        let store = LockedBundleStore(root: temporaryRoot()); defer { try? FileManager.default.removeItem(at: store.root) }
        let client = WholeBookClient(document: document, failure: .omittedActionQuote)
        let cards = try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        #expect(cards.contains { $0.area == .theme && $0.draft.contains("沈清晏（摇头）：因为他，也因为我自己。") })
    }

    @Test func ambiguousSpeakerActionCandidatesAreRejected() async throws {
        let text = "第1集\n**1-1 日 外 庭院**\n沈清晏（摇头）：因为他，也因为我自己。\n沈清晏（叹气）：因为他，也因为我自己。\n"
        let document = ScriptIntake.analyze(fileName: "动作歧义.fountain", text: text)
        let store = LockedBundleStore(root: temporaryRoot()); defer { try? FileManager.default.removeItem(at: store.root) }
        let client = WholeBookClient(document: document, failure: .ambiguousActionQuote)
        try await #expect(throws: (any Error).self) {
            try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        }
        #expect(client.calls == 1)
    }

    @Test func rewrittenDialogueIsRejectedEvenWhenSpeakerMatches() async throws {
        let text = "第1集\n**1-1 日 外 庭院**\n沈清晏（摇头）：因为他，也因为我自己。\n"
        let document = ScriptIntake.analyze(fileName: "对白改写.fountain", text: text)
        let store = LockedBundleStore(root: temporaryRoot()); defer { try? FileManager.default.removeItem(at: store.root) }
        let client = WholeBookClient(document: document, failure: .rewrittenDialogue)
        try await #expect(throws: (any Error).self) {
            try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        }
        #expect(client.calls == 1)
    }

    @Test func numberedProductionHeadingsBecomeCanonicalPerEpisodeSceneDirectory() async throws {
        let text = "第1集\n**1-1荒郊雪地 日 外**\n首场证据。\n**1-2 顾府·偏院 日 内**\n次场证据。\n第2集\n**10-1 日 内 顾府·偏院**\n末集证据。"
        let document = ScriptIntake.analyze(fileName: "旧编号.fountain", text: text)
        let store = LockedBundleStore(root: temporaryRoot())
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = DirectoryCaptureClient()
        try await #expect(throws: (any Error).self) {
            try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        }
        #expect(client.calls == 1)
        #expect(client.input.contains("第1场：1-1荒郊雪地 日 外"))
        #expect(client.input.contains("第2场：1-2 顾府·偏院 日 内"))
        #expect(client.input.contains("第1场：10-1 日 内 顾府·偏院"))
        #expect(!client.input.contains("第1场：未建立场景标题"))
    }

    @Test func productionAnalyzeBuildsAll241CanonicalSceneLabels() async throws {
        let counts = [2, 3, 2, 2, 2, 4, 3, 4, 2, 4, 5, 5, 3, 5, 3, 4, 5, 4, 5, 5, 4, 4, 5, 4, 1, 5, 5, 6, 6, 5, 5, 5, 5, 8, 6, 7, 7, 7, 8, 7, 8, 6, 2, 6, 7, 7, 7, 8, 8]
        let text = counts.enumerated().map { episode, count in
            let scenes = (1...count).map { scene in
                "**\(max(1, episode - 3))-\(scene) 日 内 场景\(episode)-\(scene)**\n第\(episode + 1)集第\(scene)场证据。"
            }.joined(separator: "\n")
            return "第\(episode + 1)集\n\(scenes)"
        }.joined(separator: "\n")
        let document = ScriptIntake.analyze(fileName: "241场.fountain", text: text)
        #expect(document.parts.count == 49)
        let store = LockedBundleStore(root: temporaryRoot())
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = DirectoryCaptureClient()
        try await #expect(throws: (any Error).self) {
            try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        }
        let directory = try #require(between(client.input, "场景目录（仅辅助定位，来源仍须引用下方原文）：\n", "<完整原稿>"))
        let allLabels = directory.components(separatedBy: "场：").count - 1
        let preambleLabels = directory.components(separatedBy: "第0场：").count - 1
        #expect(allLabels - preambleLabels == 241)
        #expect(directory.contains("第8场：45-8 日 内 场景48-8"))
    }

    @Test func wholeBookPromptBudgetsAndOrdersFortyNineEpisodes() async throws {
        let text = (1...49).map { episode in
            "第\(episode)集\n**\(episode)-1 日 内 场景\(episode)**\n第\(episode)集证据。"
        }.joined(separator: "\n")
        let document = ScriptIntake.analyze(fileName: "预算.fountain", text: text)
        let store = LockedBundleStore(root: temporaryRoot())
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = DirectoryCaptureClient()
        try await #expect(throws: (any Error).self) {
            try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: client)
        }
        #expect(client.calls == 1)
        #expect(client.input.contains("完整 JSON 不超过42000字符"))
        #expect(client.input.contains("18种全剧模板的所有卡合计不超过12000字符"))
        #expect(client.input.contains("98张分集卡合计不超过30000字符"))
        #expect(client.input.contains("每张分集卡 draft 不超过150字"))
        #expect(client.input.contains("先按模板顺序输出18种全剧模板的所有卡"))
        #expect(client.input.contains("再按集数升序逐集输出 outline 后 scenes"))
        #expect(client.input.contains("第49集证据。"))
        #expect(client.input.components(separatedBy: text).count == 2)
    }

    @Test func secondSceneQuoteMustMatchItsCanonicalScene() async throws {
        let text = "第1集\n**1-1荒郊雪地 日 外**\n第一场证据。\n**1-2 顾府·偏院 日 内**\n第二场证据。"
        let document = ScriptIntake.analyze(fileName: "双场.fountain", text: text)
        let store = LockedBundleStore(root: temporaryRoot())
        defer { try? FileManager.default.removeItem(at: store.root) }
        let valid = SceneCitationClient(document: document, mislabel: false)
        let cards = try await WorkshopScriptAnalysis.analyze(document: document, store: store, client: valid)
        #expect(cards.contains { $0.area == .scenes && $0.draft.contains("第二场证据") })

        let invalidStore = LockedBundleStore(root: temporaryRoot())
        defer { try? FileManager.default.removeItem(at: invalidStore.root) }
        let mislabel = SceneCitationClient(document: document, mislabel: true)
        try await #expect(throws: (any Error).self) {
            try await WorkshopScriptAnalysis.analyze(document: document, store: invalidStore, client: mislabel)
        }
    }

    private func makeDocument() -> ScriptIntake.Document {
        ScriptIntake.analyze(fileName: "两集.fountain", text: "第1集\n内. 厨房 - 日\n\n首集证据。\n第2集\n内. 走廊 - 夜\n\n末集证据。")
    }

    private func temporaryRoot() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
}

@MainActor
private final class WholeBookClient: StoryAICompleting {
    enum Failure { case missingArea, missingFinalEpisode, duplicateEpisodeCard, wrongScene, forgedQuote, uncertaintyWithFakeFact, exactUnknownAllowed, traditionalOutput, omittedActionQuote, ambiguousActionQuote, rewrittenDialogue }
    let document: ScriptIntake.Document; let failure: Failure?
    var calls = 0; var inputs: [String] = []
    init(document: ScriptIntake.Document, failure: Failure? = nil) { self.document = document; self.failure = failure }
    func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?) async throws -> StoryAICompletion {
        calls += 1; inputs.append(input)
        var cards = makeCards()
        if let failure {
            switch failure {
            case .missingArea: cards.removeAll { $0.area == WorkshopArea.theme.rawValue }
            case .missingFinalEpisode: cards.removeAll { $0.area == WorkshopArea.outline.rawValue && $0.episodeOrdinal == 2 }
            case .duplicateEpisodeCard: cards.append(cards.first { $0.area == WorkshopArea.outline.rawValue && $0.episodeOrdinal == 1 }!)
            case .wrongScene: cards[0].sources = [WorkshopSourceCitation(episode: 1, scene: 99, quote: "首集证据")]
            case .forgedQuote: cards[0].sources = [WorkshopSourceCitation(episode: 1, scene: 1, quote: "伪造")]
            case .uncertaintyWithFakeFact: cards[0].sources = []; cards[0].draft = "原文未交代，待作者确认；事实：凭空添加"
            case .exactUnknownAllowed:
                if let index = cards.firstIndex(where: { $0.area == WorkshopArea.theme.rawValue }) {
                    cards[index].draft = "原文未交代，待作者确认"; cards[index].sources = []
                }
            case .traditionalOutput:
                if let index = cards.firstIndex(where: { $0.area == WorkshopArea.characters.rawValue }) {
                    cards[index].title = "劇本角色"; cards[index].draft = "這是繁體草案"; cards[index].sources = [WorkshopSourceCitation(episode: 1, scene: 1, quote: "繁體引用。")]
                }
            case .omittedActionQuote, .ambiguousActionQuote, .rewrittenDialogue:
                if let index = cards.firstIndex(where: { $0.area == WorkshopArea.theme.rawValue }) {
                    switch failure {
                    case .omittedActionQuote:
                        cards[index].sources = [WorkshopSourceCitation(episode: 1, scene: 1, quote: "沈清晏：因为他，也因为我自己。")]
                    case .ambiguousActionQuote:
                        cards[index].sources = [WorkshopSourceCitation(episode: 1, scene: 1, quote: "沈清晏：因为他，也因为我自己。")]
                    case .rewrittenDialogue:
                        cards[index].sources = [WorkshopSourceCitation(episode: 1, scene: 1, quote: "沈清晏：因为她，也因为我自己。")]
                    default: break
                    }
                }
            }
        }
        let data = try JSONEncoder().encode(TestPayload(cards: cards))
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }
    private func makeCards() -> [Fragment] {
        func quote(for part: EpisodeMarkerPart) -> String {
            let line = document.scenes.first { $0.episode == part.ordinal }?.text
                .split(separator: "\n").last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }).map(String.init) ?? part.body
            return String(line.prefix(80))
        }
        let quoteByEpisode = Dictionary(uniqueKeysWithValues: document.parts.map { ($0.ordinal, quote(for: $0)) })
        let firstEpisode = document.parts.first?.ordinal ?? 1
        var result = WorkshopArea.allCases.filter { $0 != .manuscript && $0 != .outline && $0 != .scenes }.map { area in
            Fragment(area: area.rawValue, title: area.title, episodeOrdinal: firstEpisode, draft: "已核对草案", sources: [WorkshopSourceCitation(episode: firstEpisode, scene: 1, quote: quoteByEpisode[firstEpisode] ?? "")])
        }
        for part in document.parts {
            let quote = quoteByEpisode[part.ordinal] ?? part.body
            result += [WorkshopArea.outline, .scenes].map { area in Fragment(area: area.rawValue, title: "第\(part.ordinal)集\(area.title)", episodeOrdinal: part.ordinal, draft: quote, sources: [WorkshopSourceCitation(episode: part.ordinal, scene: 1, quote: quote)]) }
        }
        return result
    }
}

private struct Fragment: Codable { var area: String; var title: String; var episodeOrdinal: Int; var draft: String; var sources: [WorkshopSourceCitation] }
private struct TestPayload: Codable { let cards: [Fragment] }
private func between(_ text: String, _ start: String, _ end: String) -> String? { guard let a = text.range(of: start), let b = text.range(of: end, range: a.upperBound..<text.endIndex) else { return nil }; return String(text[a.upperBound..<b.lowerBound]) }

@MainActor
private final class DirectoryCaptureClient: StoryAICompleting {
    var calls = 0
    var input = ""

    func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?) async throws -> StoryAICompletion {
        calls += 1
        self.input = input
        return StoryAICompletion(content: "{\"cards\":[]}", usage: .zero, task: task)
    }
}

@MainActor
private final class SceneCitationClient: StoryAICompleting {
    let document: ScriptIntake.Document
    let mislabel: Bool

    init(document: ScriptIntake.Document, mislabel: Bool) {
        self.document = document
        self.mislabel = mislabel
    }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?) async throws -> StoryAICompletion {
        let firstQuote = "第一场证据。"
        let secondQuote = "第二场证据。"
        let first = WorkshopSourceCitation(episode: 1, scene: 1, quote: firstQuote)
        let second = WorkshopSourceCitation(episode: 1, scene: mislabel ? 1 : 2, quote: secondQuote)
        let fragments = WorkshopArea.allCases.filter { $0 != .manuscript && $0 != .outline && $0 != .scenes }.map {
            Fragment(area: $0.rawValue, title: $0.title, episodeOrdinal: 1, draft: "事实", sources: [first])
        } + [
            Fragment(area: WorkshopArea.outline.rawValue, title: "第1集大纲", episodeOrdinal: 1, draft: "第一集", sources: [second]),
            Fragment(area: WorkshopArea.scenes.rawValue, title: "第1集场景", episodeOrdinal: 1, draft: "第二场证据。", sources: [second])
        ]
        let data = try JSONEncoder().encode(TestPayload(cards: fragments))
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }
}
