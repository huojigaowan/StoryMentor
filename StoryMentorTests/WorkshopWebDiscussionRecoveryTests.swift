import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkshopWebDiscussionRecoveryTests {
    private func fixture(response: String = #"{"reply":"回答"},"proposal":null}"#, provider: AIProvider = .deepSeekWeb,
                         status: DeepSeekWebRequestStatus = .completed, hashPrompt: Bool = true) throws -> (WorkshopSession, UUID, UUID) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = LockedBundleStore(root: root)
        let session = try WorkshopSession(projectID: UUID(), store: store)
        let cardID = try session.add(.characters)
        try session.edit(cardID, title: "女儿", text: "寻找真相")
        try session.change { value in
            guard let index = value.cards.firstIndex(where: { $0.id == cardID }) else { return }
            value.cards[index].messages.append(.init(role: "user", text: "继续讨论她的选择。"))
        }
        let card = try #require(session.card(cardID))
        let input = WorkshopAIService.input(card: card, document: session.document, drafting: false)
        let context = try PromptAssembler.workshopContext(document: session.document, store: store,
                                                          targetIDs: [cardID], focusText: input + "\n").text
        let prompt = input + "\n" + context
        let requestID = UUID()
        let hash = hashPrompt ? LockedBundleStore.hash(prompt) : "bad"
        let now = Date()
        let record = DeepSeekWebRequestRecord(id: requestID, promptHash: hash, prompt: prompt, response: response,
            status: status, createdAt: now, updatedAt: now, safariTabURL: nil, safariSessionID: nil,
            provider: provider.rawValue, transport: .independentBrowser)
        let requestURL = try store.url("web-requests/\(requestID.uuidString).json")
        try FileManager.default.createDirectory(at: requestURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: requestURL)
        return (session, cardID, requestID)
    }

    @Test func malformedSavedReplyIsRecoveredWithoutDraftChanges() throws {
        let (session, cardID, requestID) = try fixture()
        defer { try? FileManager.default.removeItem(at: session.store.root) }
        let before = try #require(session.card(cardID))
        let recovered = try #require(try session.savedWebDiscussion(cardID))
        #expect(recovered.requestID == requestID)
        _ = try #require(try session.recoverSavedWebDiscussion(cardID, requestID: requestID))
        let after = try #require(session.card(cardID))
        #expect(after.messages.last?.text == "回答")
        #expect(after.draft == before.draft)
        #expect(after.proposal == before.proposal)
    }

    @Test func recoveryIsIdempotentAndRejectsHashStatusAndProvider() throws {
        let valid = try fixture(); defer { try? FileManager.default.removeItem(at: valid.0.store.root) }
        _ = try valid.0.recoverSavedWebDiscussion(valid.1, requestID: valid.2)
        _ = try valid.0.recoverSavedWebDiscussion(valid.1, requestID: valid.2)
        #expect(valid.0.card(valid.1)?.messages.filter { $0.role == "assistant" }.count == 1)

        for (provider, status, hash) in [(AIProvider.deepSeek, DeepSeekWebRequestStatus.completed, true),
                                         (.deepSeekWeb, .submitted, true), (.deepSeekWeb, .completed, false)] {
            let item = try fixture(provider: provider, status: status, hashPrompt: hash)
            defer { try? FileManager.default.removeItem(at: item.0.store.root) }
            #expect(try item.0.savedWebDiscussion(item.1) == nil)
        }
    }

    @Test func proposalResponseAndDuplicateTitleAreNeverRestored() throws {
        let proposal = try fixture(response: #"{"reply":"回答","proposal":"草案"}"#)
        defer { try? FileManager.default.removeItem(at: proposal.0.store.root) }
        #expect(try proposal.0.savedWebDiscussion(proposal.1) == nil)

        let duplicate = try fixture()
        defer { try? FileManager.default.removeItem(at: duplicate.0.store.root) }
        _ = try duplicate.0.add(.characters)
        let second = try #require(duplicate.0.document.cards.last?.id)
        try duplicate.0.edit(second, title: "女儿", text: "另一张")
        #expect(try duplicate.0.savedWebDiscussion(duplicate.1) == nil)
    }

    @Test func lastTurnAndBoardChangesInvalidateTheSavedRecord() throws {
        let lastTurn = try fixture()
        defer { try? FileManager.default.removeItem(at: lastTurn.0.store.root) }
        try lastTurn.0.change { value in
            value.cards[0].messages.append(.init(role: "user", text: "换一个问题。"))
        }
        #expect(try lastTurn.0.savedWebDiscussion(lastTurn.1) == nil)

        // An idea left on the board is brainstorming: the model never saw it.
        let idea = try fixture()
        defer { try? FileManager.default.removeItem(at: idea.0.store.root) }
        var ideaPlan = ScreenplayStoryPlan()
        ideaPlan.beats = [ScreenplayBeat(title: "只是灵感", body: "还没决定")]
        try idea.0.store.write(String(decoding: try JSONEncoder().encode(ideaPlan), as: UTF8.self), to: SeriesStoryPlanStore.path)
        #expect(try idea.0.savedWebDiscussion(idea.1) != nil)

        let board = try fixture()
        defer { try? FileManager.default.removeItem(at: board.0.store.root) }
        var changedPlan = ScreenplayStoryPlan()
        let beat = ScreenplayBeat(title: "新加入的节拍", body: "改变因果的事实")
        changedPlan.beats = [beat]
        changedPlan.place(beat.id, episode: 1, lane: "beats")
        try board.0.store.write(String(decoding: try JSONEncoder().encode(changedPlan), as: UTF8.self), to: SeriesStoryPlanStore.path)
        #expect(try board.0.savedWebDiscussion(board.1) == nil)
    }

    @Test func lockAndCurrentDraftChangesInvalidateTheSavedRecord() throws {
        let locked = try fixture()
        defer { try? FileManager.default.removeItem(at: locked.0.store.root) }
        try locked.0.store.lock(.opening, text: "新的锁定开局")
        #expect(try locked.0.savedWebDiscussion(locked.1) == nil)

        let edited = try fixture()
        defer { try? FileManager.default.removeItem(at: edited.0.store.root) }
        try edited.0.edit(edited.1, text: "草案已变化")
        #expect(try edited.0.savedWebDiscussion(edited.1) == nil)
    }
}
