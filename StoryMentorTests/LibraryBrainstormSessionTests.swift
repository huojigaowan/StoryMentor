import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// Controlled replies and an isolated vault: these tests never contact a model.
@MainActor @Suite(.serialized)
struct LibraryBrainstormSessionTests {
    @Test func keepingExcludingAndFollowingAnIdeaChangesTheNextModelRequest() async throws {
        let fixture = try BrainstormSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        session.seed = "一个失踪的邮差留下了未寄出的信。"
        let first = BrainstormSessionClient(prefix: "初轮")
        session.generate(context: nil, settings: fixture.settings, client: first)
        try await finish(session)
        let kept = try #require(session.ideas.first)
        let rejected = session.ideas[1]
        let focus = session.ideas[2]
        session.keep(kept.id)
        session.exclude(rejected.id)

        let next = BrainstormSessionClient(prefix: "分支")
        session.generate(context: nil, settings: fixture.settings, focusID: focus.id, client: next)
        try await finish(session)
        let payload = try input(next)
        let keptPayload = try #require(payload["keptIdeas"] as? [[String: Any]])
        let rejectedPayload = try #require(payload["rejectedDirections"] as? [String])
        let focusPayload = try #require(payload["focusIdea"] as? [String: Any])
        #expect(keptPayload.count == 1)
        #expect(keptPayload.first?["direction"] as? String == kept.direction)
        #expect(rejectedPayload.count == 1)
        #expect(rejectedPayload[0].contains(rejected.direction))
        #expect(focusPayload["direction"] as? String == focus.direction)
        #expect(session.ideas.allSatisfy { $0.title.hasPrefix("分支") })
        #expect(session.keepers == [kept])
        #expect(session.excluded == [rejected])
        #expect(session.lastRequest?.focusIdea == focus)
        #expect(session.resultRequest == session.lastRequest)
    }

    @Test func restoredDirectionsLeaveExclusionsAndReopenedProjectsKeepTheAuthorsChoices() async throws {
        let fixture = try BrainstormSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        session.topic = .character
        session.seed = "他很想回家，又不肯承认自己失败。"
        session.generate(context: nil, settings: fixture.settings, client: BrainstormSessionClient(prefix: "人物"))
        try await finish(session)
        let kept = session.ideas[0], rejected = session.ideas[1], restored = session.ideas[2]
        session.keep(kept.id)
        session.exclude(rejected.id)
        session.exclude(restored.id)
        // Refresh replaces the visible batch, but not choices from older batches.
        session.generate(context: nil, settings: fixture.settings, client: BrainstormSessionClient(prefix: "新人物"))
        try await finish(session)
        session.restore(restored.id)
        #expect(session.ideas.contains(restored))
        #expect(session.keepers == [kept])
        #expect(session.excluded == [rejected])
        try session.flush()

        let reopened = fixture.session()
        #expect(reopened.topic == .character)
        #expect(reopened.seed == session.seed)
        #expect(reopened.ideas == session.ideas)
        #expect(reopened.keepers == [kept])
        #expect(reopened.excluded == [rejected])
        #expect(reopened.lastRequest == session.lastRequest)
        #expect(reopened.resultRequest == session.resultRequest)
        #expect(!reopened.isSending)
        let client = BrainstormSessionClient(prefix: "恢复后")
        reopened.generate(context: nil, settings: fixture.settings, client: client)
        try await finish(reopened)
        let directions = try #require(try input(client)["rejectedDirections"] as? [String])
        #expect(directions.count == 1)
        #expect(directions[0].contains(rejected.direction))
        #expect(!directions.contains { $0.contains(restored.direction) })
    }

    @Test func onlyRecentPreferencesAreSentButTheWholeCreativePoolSurvivesReopening() async throws {
        let fixture = try BrainstormSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        session.seed = "探索几种彼此不同的选择。"
        for round in 0..<4 {
            session.generate(context: nil, settings: fixture.settings,
                             client: BrainstormSessionClient(prefix: "第\(round)轮", count: 5))
            try await finish(session)
            for idea in session.ideas.prefix(2) { session.keep(idea.id) }
            for idea in session.ideas.suffix(3) { session.exclude(idea.id) }
        }
        let allKept = session.keepers, allRejected = session.excluded
        #expect(allKept.count == 8)
        #expect(allRejected.count == 12)
        let client = BrainstormSessionClient(prefix: "有界参考")
        session.generate(context: nil, settings: fixture.settings, client: client)
        try await finish(session)
        let request = try #require(session.lastRequest)
        #expect(request.keptIdeas == Array(allKept.suffix(4)))
        #expect(request.rejectedDirections.count == 10)
        for (direction, idea) in zip(request.rejectedDirections, allRejected.suffix(10)) {
            #expect(direction.contains(idea.direction))
        }
        let payload = try input(client)
        #expect((payload["keptIdeas"] as? [[String: Any]])?.count == 4)
        #expect((payload["rejectedDirections"] as? [String])?.count == 10)
        #expect(session.keepers == allKept)
        #expect(session.excluded == allRejected)
        let reopened = fixture.session()
        #expect(reopened.keepers == allKept)
        #expect(reopened.excluded == allRejected)
    }

    @Test func stoppingALateReplyCannotOverwriteANewerBatchOrSavedChoices() async throws {
        let fixture = try BrainstormSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        session.seed = "钥匙为什么没有交到收信人手中？"
        session.generate(context: nil, settings: fixture.settings, client: BrainstormSessionClient(prefix: "原有"))
        try await finish(session)
        let kept = session.ideas[0], rejected = session.ideas[1]
        let originalIdeas = session.ideas
        let originalRequest = try #require(session.resultRequest)
        session.keep(kept.id)
        session.exclude(rejected.id)
        let delayed = SuspendedBrainstormClient()
        defer { delayed.release() }
        session.generate(context: nil, settings: fixture.settings, focusID: kept.id, client: delayed)
        try await eventually { delayed.isWaiting }
        #expect(session.lastRequest?.focusIdea == kept)
        #expect(session.resultRequest == originalRequest)
        session.stop()
        #expect(!session.isSending)
        #expect(session.ideas == originalIdeas)
        #expect(session.resultRequest == originalRequest)
        let stopped = fixture.session()
        #expect(stopped.resultRequest == originalRequest)
        #expect(stopped.lastRequest?.focusIdea == kept)
        #expect(session.keepers == [kept])
        #expect(session.excluded == [rejected])

        session.generate(context: nil, settings: fixture.settings, client: BrainstormSessionClient(prefix: "最新"))
        try await finish(session)
        let newest = session.ideas, requestID = session.lastRequest?.id
        #expect(session.resultRequest?.id == requestID)
        delayed.release()
        try await Task.sleep(for: .milliseconds(30))
        #expect(session.ideas == newest)
        #expect(session.lastRequest?.id == requestID)
        #expect(session.resultRequest?.id == requestID)
        #expect(session.error.isEmpty)
        #expect(session.keepers == [kept])
        #expect(session.excluded == [rejected])
        let reopened = fixture.session()
        #expect(reopened.ideas == newest)
        #expect(reopened.resultRequest?.id == requestID)
        #expect(reopened.keepers == [kept])
        #expect(reopened.excluded == [rejected])
    }

    @Test func failedFocusedRequestKeepsThePreviousBatchAndItsActualContextAfterReopening() async throws {
        let fixture = try BrainstormSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        session.seed = "她为什么把信藏起来？"
        session.useContext = true
        let context = try fixture.context()
        session.generate(context: context, settings: fixture.settings, client: BrainstormSessionClient(prefix: "成功"))
        try await finish(session)
        let successful = try #require(session.resultRequest)
        let original = session.ideas
        #expect(successful.context == context)

        session.useContext = false
        session.seed = "只沿第一条继续探索。"
        session.generate(context: nil, settings: fixture.settings, focusID: original[0].id,
                         client: BrainstormSessionClient(prefix: "无效数量", count: 2))
        try await eventually { !session.isSending }
        #expect(!session.error.isEmpty)
        #expect(session.lastRequest?.id != successful.id)
        #expect(session.lastRequest?.focusIdea == original[0])
        #expect(session.lastRequest?.context == nil)
        #expect(session.ideas == original)
        #expect(session.resultRequest == successful)
        #expect(session.contextDescription.contains(context.title))
        #expect(!session.contextDescription.contains("沿选中的想法继续发散"))

        let reopened = fixture.session()
        #expect(reopened.ideas == original)
        #expect(reopened.resultRequest == successful)
        #expect(reopened.lastRequest == session.lastRequest)
        #expect(reopened.error.isEmpty)
    }

    @Test func olderRecordsWithoutResultRequestRemainReadableWithoutInventingBatchAttribution() async throws {
        let fixture = try BrainstormSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        session.seed = "一封尚未寄出的信。"
        session.generate(context: nil, settings: fixture.settings, client: BrainstormSessionClient(prefix: "旧记录"))
        try await finish(session)
        let path = "library-brainstorm/session.json"
        var oldState = try #require(JSONSerialization.jsonObject(with: Data(fixture.store.read(path).utf8)) as? [String: Any])
        oldState.removeValue(forKey: "resultRequest")
        try fixture.store.write(String(decoding: JSONSerialization.data(withJSONObject: oldState), as: UTF8.self), to: path)

        let reopened = fixture.session()
        #expect(reopened.error.isEmpty)
        #expect(reopened.ideas == session.ideas)
        #expect(reopened.lastRequest == session.lastRequest)
        #expect(reopened.resultRequest == nil)
        try reopened.flush()
        #expect(fixture.session().ideas == session.ideas)
    }

    @Test func freeBrainstormingDoesNotReadEvenASuppliedManuscriptContext() async throws {
        let fixture = try BrainstormSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        let context = try fixture.context()
        let client = BrainstormSessionClient(prefix: "自由")
        #expect(!session.useContext)
        session.seed = "只讨论一个雨夜的选择。"
        session.generate(context: context, settings: fixture.settings, client: client)
        try await finish(session)
        #expect(session.lastRequest?.context == nil)
        #expect(try input(client)["context"] == nil)
        #expect(client.inputs.allSatisfy { !$0.contains(fixture.manuscript) && !$0.contains(context.title) })
        #expect(!fixture.session().useContext)
    }

    @Test func enablingManuscriptReferenceRequiresAndSendsTheExplicitLocalContext() async throws {
        let fixture = try BrainstormSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        let client = BrainstormSessionClient(prefix: "正文参考")
        session.seed = "探索她下一步会做什么。"
        session.useContext = true
        session.generate(context: nil, settings: fixture.settings, client: client)
        #expect(!session.isSending)
        #expect(!session.error.isEmpty)
        #expect(client.inputs.isEmpty)
        #expect(session.lastRequest == nil)

        let context = try fixture.context()
        session.generate(context: context, settings: fixture.settings, client: client)
        try await finish(session)
        #expect(session.lastRequest?.context == context)
        let sentContext = try #require(try input(client)["context"] as? [String: Any])
        #expect(sentContext["documentTitle"] as? String == context.title)
        #expect(sentContext["selectedText"] as? String == context.maskedSelection)
        #expect(fixture.session().useContext)
    }

    @Test func transferringAnIdeaOnlyReturnsAnInstructionAndNeverChangesTheManuscript() async throws {
        let fixture = try BrainstormSessionFixture()
        defer { fixture.cleanup() }
        let container = try LibraryStore.makeContainer(inMemory: true)
        let sheet = LibrarySheet(text: fixture.manuscript)
        container.mainContext.insert(sheet)
        try LibraryStore.save(container.mainContext)
        let originalDate = sheet.updatedAt, originalCounts = sheet.statistics
        let session = fixture.session()
        session.seed = "一个仍未定案的方向。"
        session.generate(context: nil, settings: fixture.settings, client: BrainstormSessionClient(prefix: "待定"))
        try await finish(session)
        let idea = session.ideas[0]
        session.keep(idea.id)
        try session.flush()
        let savedBefore = try fixture.store.read("library-brainstorm/session.json")
        let directionsBefore = session.ideas

        let instruction = try #require(session.writingDirection(idea.id))
        #expect(instruction.contains(idea.title))
        #expect(instruction.contains(idea.direction))
        #expect(instruction.contains(idea.conflict))
        #expect(instruction.contains(idea.tradeoff))
        #expect(instruction.contains(idea.openQuestion))
        #expect(instruction.contains("尚未定案"))
        #expect(session.writingDirection(UUID()) == nil)
        #expect(sheet.text == fixture.manuscript)
        #expect(sheet.updatedAt == originalDate)
        #expect(sheet.statistics == originalCounts)
        #expect(!container.mainContext.hasChanges)
        #expect(session.ideas == directionsBefore)
        #expect(session.keepers == [idea])
        #expect(try fixture.store.read("library-brainstorm/session.json") == savedBefore)
    }

    private func input(_ client: BrainstormSessionClient) throws -> [String: Any] {
        let input = try #require(client.inputs.last)
        return try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
    }

    private func finish(_ session: LibraryBrainstormSession) async throws {
        try await eventually { !session.isSending }
        #expect(session.error.isEmpty)
        #expect((3...5).contains(session.ideas.count))
    }

    private func eventually(_ predicate: () -> Bool) async throws {
        let deadline = Date.now.addingTimeInterval(3)
        while !predicate(), Date.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(predicate(), "The controlled brainstorm request did not reach its expected state.")
    }
}

@MainActor
private final class BrainstormSessionFixture {
    let projectID = UUID()
    let manuscript = "只供正文参考的秘密片段：她把蓝色信封放进抽屉。"
    let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let settings: AISettingsStore
    private var sessions: [LibraryBrainstormSession] = []

    init() throws {
        settings = AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: try #require(URL(string: "https://example.invalid")), model: "test", thinkingEnabled: false))
    }

    func session() -> LibraryBrainstormSession {
        let session = LibraryBrainstormSession(projectID: projectID, store: store)
        sessions.append(session)
        return session
    }

    func context() throws -> LibraryAIRequest {
        try LibraryAIService.prepare(action: .feedback, sheetID: UUID(), title: "秘密参考文稿",
            text: manuscript, range: CreativeTextRange(location: 0, length: manuscript.utf16.count))
    }

    func cleanup() {
        for session in sessions {
            session.stop()
            try? session.flush() // Cancels deferred saves before deleting the isolated vault.
        }
        try? FileManager.default.removeItem(at: store.root)
    }
}

@MainActor
private final class BrainstormSessionClient: StoryAICompleting {
    let prefix: String
    let count: Int
    var inputs: [String] = []
    init(prefix: String, count: Int = 3) { self.prefix = prefix; self.count = count }
    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        #expect(task == .libraryBrainstorm)
        inputs.append(input)
        return try brainstormCompletion(prefix: prefix, count: count)
    }
}

@MainActor
private final class SuspendedBrainstormClient: StoryAICompleting {
    private var continuation: CheckedContinuation<StoryAICompletion, Never>?
    var isWaiting: Bool { continuation != nil }
    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        #expect(task == .libraryBrainstorm)
        return await withCheckedContinuation { continuation = $0 }
    }
    func release() {
        let waiting = continuation
        continuation = nil
        waiting?.resume(returning: try! brainstormCompletion(prefix: "迟到", count: 3))
    }
}

private func brainstormCompletion(prefix: String, count: Int) throws -> StoryAICompletion {
    let ideas = (0..<count).map { index in
        ["title": "\(prefix)想法\(index)",
         "direction": "\(prefix)方向\(index)：让人物在第\(index)封信里作出不同选择。",
         "conflict": "公开信件会失去收信人的信任。",
         "consequence": "人物必须承担说明真相的责任。",
         "tradeoff": "推动情节更快，但需要提前写出人物犹豫的原因。",
         "openQuestion": "应当由谁先打开这封信？"]
    }
    let data = try JSONSerialization.data(withJSONObject: ["ideas": ideas])
    return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero,
                             task: .libraryBrainstorm, usageReported: false)
}
