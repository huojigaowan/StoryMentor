import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkshopEpisodeGenerationTests {
    private func session(ready: Bool = true) throws -> WorkshopSession {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let session = try WorkshopSession(projectID: UUID(), store: store)
        var spec = session.document.spec; spec.episodeCount = 3; spec.targetBodyCharacters = 700
        try session.saveSpec(spec)
        if ready {
            let premise = try session.add(.premise)
            try session.edit(premise, text: "姐妹在照相馆追查父亲留下的信。")
            try session.lock(premise)
            for ordinal in 1...3 {
                let id = try session.add(.outline, ordinal: ordinal)
                try session.edit(id, text: "第\(ordinal)集：许照和沈芸在照相馆确认信件的来源，最后选择继续追查。")
                try session.lock(id)
            }
        }
        return session
    }
    private func idle(_ session: WorkshopSession) async throws {
        for _ in 0..<3000 {
            if !session.busy { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        Issue.record("分集任务没有结束")
    }

    @Test func manuscriptCardsStayOutOfTheSharedBoardPrompt() throws {
        let session = try session(ready: false)
        defer { try? FileManager.default.removeItem(at: session.store.root) }
        let input = "写第1集"
        _ = try session.prepareEpisode(1, sourceText: "这是当前正文的唯一标记，不应作为节拍板卡片注入。")
        let prompt = try PromptAssembler.prepare(task: .workshopManuscript, input: input, store: session.store)
        #expect(!prompt.preview.contains("这是当前正文的唯一标记"))
        #expect(prompt.preview.contains("<完整节拍板>"))
    }

    @Test func directlyWritesOnlySelectedEpisodesFromLocksWithoutScenePrerequisites() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let client = EpisodeWorkshopClient()
        session.generateEpisodes([3, 1, 3], sourceTexts: [:], client: client)
        try await idle(session)
        #expect(session.error.isEmpty)
        #expect(client.ordinals == [1, 3])
        #expect(client.tasks == [.workshopManuscript, .workshopManuscript])
        #expect(session.document.cards(in: .scenes).isEmpty)
        #expect(session.document.cards(in: .manuscript).map(\.episodeOrdinal) == [1, 3])
        #expect(session.completedEpisodeOrdinals == [1, 3])
        for card in session.document.cards(in: .manuscript) {
            #expect(!card.draft.isEmpty)
            #expect(card.proposal == nil)
            #expect(card.activeLockID == nil)
            #expect(card.messages.count == 2)
            #expect(card.links.contains { $0.role == .basis })
        }
        let restored = try WorkshopSession(projectID: session.document.projectID, store: session.store)
        #expect(restored.document.cards(in: .manuscript).count == 2)
    }
    @Test func anExistingDraftBecomesARevisionCandidateAndKeepsItsDiscussion() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try session.prepareEpisode(1, sourceText: "作者在编辑器写下的原稿")
        let client = EpisodeWorkshopClient()
        session.generateEpisodes([1], sourceTexts: [1: "作者在编辑器写下的原稿"], client: client)
        try await idle(session)
        #expect(session.error.isEmpty)
        #expect(session.card(id)?.draft == "作者在编辑器写下的原稿")
        #expect(session.card(id)?.proposal?.contains("第1集") == true)
        #expect(session.card(id)?.messages.count == 2)
    }
    @Test func perEpisodeDiscussionCanReturnARevisionWithoutReplacingTheDraft() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let original = EpisodeWorkshopClient.manuscript(1)
        let id = try session.prepareEpisode(1, sourceText: original)
        let client = EpisodeWorkshopClient()
        session.start(id, message: "把开场动作改得更紧凑。", drafting: false, sourceText: original, client: client)
        try await idle(session)
        #expect(session.error.isEmpty)
        #expect(client.tasks == [.workshopEpisodeEdit])
        #expect(session.card(id)?.draft == original)
        #expect(session.card(id)?.proposal != nil)
        #expect(session.card(id)?.activeLockID == nil)
    }
    @Test func aRepeatedlyOverlongAPIResultIsKeptForRevisionAndCannotBeLocked() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let client = EpisodeWorkshopClient(); client.overlong = true
        session.generateEpisodes([1], sourceTexts: [:], client: client)
        try await idle(session)
        let card = try #require(session.document.cards(in: .manuscript).first)
        #expect(!card.draft.isEmpty)
        #expect(card.messages.last?.text.contains("篇幅不合格") == true)
        #expect(client.ordinals == [1, 1, 1])
        #expect(client.inputs.last?.components(separatedBy: "<上次未合规格的正文>").count == 2)
        #expect(throws: WorkbenchError.self) { try session.lock(card.id) }
    }
    @Test func revisionReviewUsesNewlyAdoptedOtherEpisodesRatherThanTheOldBatchSnapshot() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let original = EpisodeWorkshopClient.manuscript(3)
        let id = try session.prepareEpisode(3, sourceText: original)
        let client = EpisodeWorkshopClient(); let reviewer = PlotCheckClient()
        let sources = [1: "刚采用到编辑器的第一集新稿"]
        session.start(id, message: "修订这集对白。", drafting: false, sourceText: original, client: client,
            sourceTexts: sources, reviewClient: reviewer)
        try await idle(session)
        #expect(session.error.isEmpty)
        #expect(reviewer.lastInput.contains("刚采用到编辑器的第一集新稿"))
        let card = try #require(session.card(id)); let proposal = try #require(card.proposal)
        try WorkshopPlotReviewService.requireApproval(card, text: proposal, document: session.document, store: session.store, sourceTexts: sources)
    }
    @Test func missingLocksStopBeforeAnyAPICall() async throws {
        let session = try session(ready: false); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let client = EpisodeWorkshopClient()
        session.generateEpisodes([1], sourceTexts: [:], client: client)
        #expect(!session.busy)
        #expect(!session.error.isEmpty)
        #expect(client.tasks.isEmpty)
    }
    @Test func failureKeepsCompletedDraftsAndCanResumeOnlyTheRemainingEpisode() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let client = EpisodeWorkshopClient(); client.failOrdinal = 3
        session.generateEpisodes([1, 3], sourceTexts: [:], client: client)
        try await idle(session)
        #expect(!session.error.isEmpty)
        #expect(session.completedEpisodeOrdinals == [1])
        let first = try #require(session.document.cards(in: .manuscript).first { $0.episodeOrdinal == 1 })
        #expect(!first.draft.isEmpty)
        client.failOrdinal = nil
        session.generateEpisodes([3], sourceTexts: [:], client: client)
        try await idle(session)
        #expect(session.error.isEmpty)
        #expect(client.ordinals == [1, 3, 3])
        #expect(session.card(first.id)?.draft == first.draft)
    }
    @Test func aLateResponseCannotOverwriteAnAuthorsNewDraft() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let client = EpisodeWorkshopClient()
        client.onCall = { ordinal in
            let card = try #require(session.document.cards(in: .manuscript).first { $0.episodeOrdinal == ordinal })
            try session.edit(card.id, text: "作者在等待时写下的新稿")
        }
        session.generateEpisodes([1], sourceTexts: [:], client: client)
        try await idle(session)
        #expect(!session.error.isEmpty)
        #expect(session.document.cards(in: .manuscript).first?.draft == "作者在等待时写下的新稿")
        #expect(session.completedEpisodeOrdinals.isEmpty)
    }
    @Test func existingLegacyOpeningAndOutlineCanBeUsedDirectly() async throws {
        let session = try session(ready: false); defer { try? FileManager.default.removeItem(at: session.store.root) }
        _ = try session.store.lock(.opening, text: "许照与沈芸在照相馆收到父亲的信。")
        _ = try session.store.lock(.outline, text: "## 第1集\n姐妹发现信。\n## 第2集\n追查信件来源。\n## 第3集\n确认真相。")
        try session.reload()
        let client = EpisodeWorkshopClient()
        session.generateEpisodes([2], sourceTexts: [:], client: client)
        try await idle(session)
        #expect(session.error.isEmpty)
        #expect(client.ordinals == [2])
        #expect(client.inputs.first?.contains("追查信件来源") == true)
    }
    @Test func confirmedEpisodesAreNotAutomaticallyUnlockedOrRegenerated() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let id = try session.prepareEpisode(1, sourceText: EpisodeWorkshopClient.manuscript(1))
        try session.lock(id)
        let client = EpisodeWorkshopClient()
        session.generateEpisodes([1], sourceTexts: [:], client: client)
        #expect(!session.error.isEmpty)
        #expect(session.card(id)?.activeLockID != nil)
        #expect(client.tasks.isEmpty)
    }
}

@MainActor
private final class EpisodeWorkshopClient: StoryAICompleting {
    var tasks: [StoryAITask] = []
    var ordinals: [Int] = []
    var inputs: [String] = []
    var overlong = false
    var failOrdinal: Int?
    var onCall: ((Int) throws -> Void)?
    static func manuscript(_ ordinal: Int) -> String {
        let action = "她把信封推到桌沿又推回去抬手挡住妹妹伸来的手门外有人敲门。"
        let line = "这封信我等了很多年你今天必须说清楚。"
        return "第\(ordinal)集\n\n内. 照相馆 - 夜\n\n" + Array(repeating: "\(action)\n\n@许照\n\(line)", count: 14).joined(separator: "\n\n")
    }
    func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?) async throws -> StoryAICompletion {
        if task == .workshopReview { return try await PlotCheckClient().perform(task: task, input: input, store: store, revising: revising) }
        let line = input.components(separatedBy: "当前唯一元素：").last?.components(separatedBy: "\n").first ?? ""
        let ordinal = (1...120).first { line.hasPrefix("第\($0)集") } ?? 1
        tasks.append(task); ordinals.append(ordinal); inputs.append(input)
        let prompt = try PromptAssembler.prepare(task: task, input: input, store: store)
        #expect(prompt.preview.contains("锁定"))
        try onCall?(ordinal)
        if failOrdinal == ordinal { throw WorkbenchError.message("验收用连接中断") }
        let reply = WorkshopAIReply(reply: "已按本集大纲完成草案，等待作者审阅。", proposal: Self.manuscript(ordinal) + (overlong ? String(repeating: "\n\n她推开门又把门关上。", count: 90) : ""))
        return StoryAICompletion(content: String(decoding: try JSONEncoder().encode(reply), as: UTF8.self), usage: .zero, task: task)
    }
}
