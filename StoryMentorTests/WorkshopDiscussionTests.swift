import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkshopDiscussionTests {
    /// A 资料 discussion used to stop before the model whenever the local
    /// method library was missing, leaving the author's message unanswered.
    @Test func worldCardDiscussionIsAnsweredWithoutAnyLibrary() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try WorkshopSession(projectID: UUID(), store: LockedBundleStore(root: root))
        let id = try session.add(.world)
        let client = WorkshopDiscussionSpyClient()
        session.start(id, message: "我准备写一个角色扮演的游戏剧本，这个世界充满魔法。", drafting: false,
                      sourceText: "", client: client)
        for _ in 0..<2000 {
            if !session.busy { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(session.error.isEmpty)
        #expect(client.tasks == [.workshopDiscuss])
        #expect(session.card(id)?.messages.map(\.role) == ["user", "assistant"])
    }

    @Test func boardChangeDuringRequestInvalidatesProposal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let session = try WorkshopSession(projectID: UUID(), store: store)
        let id = try session.add(.conflict)
        let client = WorkshopDiscussionSpyClient(proposal: "候选")
        client.onCall = {
            // Only a card put on the timeline changes what the model is given.
            var plan = ScreenplayStoryPlan()
            let beat = ScreenplayBeat(title: "请求中新增节拍", body: "改变故事")
            plan.beats = [beat]
            plan.place(beat.id, episode: 1, lane: "beats")
            try store.write(String(decoding: JSONEncoder().encode(plan), as: UTF8.self), to: SeriesStoryPlanStore.path)
        }
        session.start(id, message: "整理一下", drafting: true, sourceText: "", client: client)
        for _ in 0..<2000 {
            if !session.busy { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(session.card(id)?.proposal == nil)
        #expect(session.error.contains("节拍板") == true)
    }
}

@MainActor
private final class WorkshopDiscussionSpyClient: StoryAICompleting {
    var tasks: [StoryAITask] = []
    var onCall: (() throws -> Void)?
    let proposal: String?

    init(proposal: String? = nil) { self.proposal = proposal }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        try await perform(task: task, input: input, store: store, revising: revising, context: nil, requestID: nil)
    }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?,
                 context: WorkshopContextPacket?, requestID: UUID?) async throws -> StoryAICompletion {
        tasks.append(task)
        // The real prompt must assemble as well; it used to refuse workshop tasks without a library excerpt.
        _ = try PromptAssembler.prepare(task: task, input: input, store: store, revising: revising, context: context)
        try onCall?()
        let content = String(decoding: try JSONEncoder().encode(WorkshopAIReply(reply: "收到", proposal: proposal)), as: UTF8.self)
        return StoryAICompletion(content: content, usage: .zero, task: task)
    }
}
