import Foundation
import Testing
@testable import StoryMentor

/// Saved trials and controlled model replies, never a real provider connection.
@MainActor @Suite(.serialized)
struct LibraryAISessionTests {
    @Test func readOnlyFeedbackHasHistoryButNoAdoptionPath() async throws {
        let fixture = try NovelSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        session.action = .feedback
        let client = SessionNovelClient(proposal: nil, reply: "这里还没有写出她为什么离开。")
        session.send(snapshot: fixture.snapshot, settings: fixture.settings, client: client)
        try await finish(session)
        #expect(session.reply == "这里还没有写出她为什么离开。")
        #expect(session.trial?.phase == .feedback)
        #expect(!session.hasCandidate)
        #expect(!session.canAdopt)
        var writes = 0
        session.adopt(snapshot: fixture.snapshot) { _, _ in writes += 1; return "不应写入" }
        #expect(writes == 0)
        let reopened = fixture.session()
        #expect(reopened.trial?.id == session.trial?.id)
        #expect(reopened.reply == session.reply)
        #expect(!reopened.canAdopt)
    }

    @Test func stoppedLateReplyCannotReplaceANewerTrial() async throws {
        let fixture = try NovelSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        let delayed = SuspendedNovelClient()
        defer { delayed.release() }
        session.send(snapshot: fixture.snapshot, settings: fixture.settings, client: delayed)
        try await eventually { delayed.isWaiting }
        let stoppedID = try #require(session.trial?.id)
        session.stop()
        #expect(!session.isSending)
        #expect(session.trial?.phase == .interrupted)

        let latest = SessionNovelClient(proposal: "她把灯关了。", reply: "新的这一笔。")
        session.send(snapshot: fixture.snapshot, settings: fixture.settings, client: latest)
        try await finish(session)
        let latestID = try #require(session.trial?.id)
        #expect(latestID != stoppedID)
        delayed.release()
        // The old task resumes after the new candidate is already durable.
        try await Task.sleep(for: .milliseconds(30))
        #expect(session.trial?.id == latestID)
        #expect(session.candidateDraft == "她把灯关了。")
        #expect(session.reply == "新的这一笔。")
        #expect(session.errorMessage.isEmpty)
        let stopped = try #require(try LibraryAITrialStore.load(stoppedID, sheetID: fixture.sheetID, store: fixture.store))
        #expect(stopped.phase == .interrupted)
        #expect(stopped.results.isEmpty)
    }

    @Test func wrongSheetIdentityCannotSendRetryOrAdopt() async throws {
        let fixture = try NovelSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        let client = SessionNovelClient(proposal: "她把灯关了。")
        let other = LibraryAIEditorSnapshot(sheetID: UUID(), text: fixture.text,
                                           selection: fixture.snapshot.selection)
        session.send(snapshot: other, settings: fixture.settings, client: client)
        #expect(session.trial == nil)
        #expect(client.inputs.isEmpty)
        #expect(!session.errorMessage.isEmpty)

        session.send(snapshot: fixture.snapshot, settings: fixture.settings, client: client)
        try await finish(session)
        let id = session.trial?.id
        session.retry(snapshot: other, settings: fixture.settings, client: client)
        #expect(!session.isSending)
        #expect(session.trial?.id == id)
        #expect(client.inputs.count == 1)
        var writes = 0
        session.adopt(snapshot: other) { _, _ in writes += 1; return "不应写入" }
        #expect(writes == 0)
        #expect(session.trial?.phase == .ready)
    }

    @Test func adoptionRechecksTheLiveSourceWithoutWaitingForUIRefresh() async throws {
        let fixture = try NovelSessionFixture()
        defer { fixture.cleanup() }
        let session = try await fixture.ready()
        #expect(session.canAdopt)
        let changed = LibraryAIEditorSnapshot(sheetID: fixture.sheetID,
            text: fixture.text + "作者又写了一句。", selection: fixture.snapshot.selection)
        var writes = 0
        session.adopt(snapshot: changed) { _, _ in writes += 1; return "不应写入" }
        #expect(writes == 0)
        #expect(session.sourceHasChanged)
        #expect(!session.canAdopt)
        #expect(session.trial?.phase == .ready)
        #expect(session.candidateDraft == "她把灯关了。")
        session.noteSourceText(fixture.text)
        #expect(!session.sourceHasChanged)
        #expect(session.canAdopt)
    }

    @Test func handEditsAndComposerSurviveReopeningAndSwitchingAlternatives() async throws {
        let fixture = try NovelSessionFixture()
        defer { fixture.cleanup() }
        let session = try await fixture.ready()
        let firstID = try #require(session.trial?.activeResultID)
        session.updateCandidate("她把灯关了，却没有离开。")
        session.instruction = "留一点犹豫。"
        session.style = "短句，保持第三人称。"
        try session.flush()
        let reopened = fixture.session()
        #expect(reopened.candidateDraft == "她把灯关了，却没有离开。")
        #expect(reopened.instruction == "留一点犹豫。")
        #expect(reopened.style == "短句，保持第三人称。")

        let retry = SessionNovelClient(proposal: "她握着开关，没有按下去。", reply: "第二个走向。")
        reopened.retry(snapshot: fixture.snapshot, settings: fixture.settings, client: retry)
        try await finish(reopened)
        let secondID = try #require(reopened.trial?.activeResultID)
        #expect(reopened.trial?.results.count == 2)
        let input = try #require(retry.inputs.first)
        let payload = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        #expect(payload["currentProposal"] as? String == "她把灯关了，却没有离开。")
        reopened.selectResult(firstID)
        #expect(reopened.candidateDraft == "她把灯关了，却没有离开。")
        reopened.selectResult(secondID)
        #expect(reopened.candidateDraft == "她握着开关，没有按下去。")
        #expect(fixture.session().trial?.activeResultID == secondID)
    }

    @Test func newTrialsKeepOlderResultsAvailableWithoutResending() async throws {
        let fixture = try NovelSessionFixture()
        defer { fixture.cleanup() }
        let session = try await fixture.ready()
        let firstID = try #require(session.trial?.id)
        session.updateCandidate("她迟迟没有关灯。")
        try session.flush()
        let secondClient = SessionNovelClient(proposal: "灯光照着她空空的手。")
        session.send(snapshot: fixture.snapshot, settings: fixture.settings, client: secondClient)
        try await finish(session)
        let secondID = try #require(session.trial?.id)
        #expect(session.history.count == 2)
        session.selectHistory(firstID)
        session.noteSourceText(fixture.text)
        #expect(session.trial?.id == firstID)
        #expect(session.candidateDraft == "她迟迟没有关灯。")
        #expect(session.canAdopt)
        #expect(secondClient.inputs.count == 1)
        session.selectHistory(secondID)
        #expect(session.candidateDraft == "灯光照着她空空的手。")
    }

    @Test func anIncompleteReceiptRecoversWithoutWritingTheCandidateTwice() async throws {
        let fixture = try NovelSessionFixture()
        defer { fixture.cleanup() }
        let session = try await fixture.ready()
        let trialID = try #require(session.trial?.id)
        let path = LibraryAITrialStore.path(trialID, sheetID: fixture.sheetID)
        let file = try fixture.store.url(path)
        let held = file.appendingPathExtension("held")
        var currentText = fixture.text
        var writes = 0
        session.adopt(snapshot: fixture.snapshot) { request, replacement in
            currentText = (currentText as NSString).replacingCharacters(in: request.range.nsRange, with: replacement)
            writes += 1
            // The formal write succeeded, but publishing its completion fails.
            try FileManager.default.moveItem(at: file, to: held)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            return currentText
        }
        #expect(writes == 1)
        #expect(session.needsRecovery)
        #expect(!session.canSend)
        #expect(!session.errorMessage.isEmpty)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: held, to: file)

        let reopened = fixture.session()
        #expect(reopened.needsRecovery)
        reopened.noteSourceText(currentText)
        #expect(reopened.trial?.phase == .applied)
        #expect(reopened.trial?.receipt?.completedAt != nil)
        reopened.adopt(snapshot: fixture.snapshot) { _, _ in writes += 1; return currentText }
        #expect(writes == 1)
        reopened.noteSourceText(fixture.text)
        #expect(reopened.trial?.phase == .reverted)
        reopened.noteSourceText(currentText)
        #expect(reopened.trial?.phase == .applied)
        #expect(writes == 1)
    }

    @Test func failedApplyCanReturnToReadyOnlyAfterTheOriginalTextIsConfirmed() async throws {
        let fixture = try NovelSessionFixture()
        defer { fixture.cleanup() }
        let session = try await fixture.ready()
        session.adopt(snapshot: fixture.snapshot) { _, _ in throw WorkbenchError.message("模拟保存失败") }
        #expect(session.needsRecovery)
        #expect(!session.canAdopt)
        session.noteSourceText("正文出现了第三种内容。")
        #expect(session.needsRecovery)
        session.noteSourceText(fixture.text)
        #expect(!session.needsRecovery)
        #expect(session.trial?.phase == .ready)
        #expect(session.trial?.receipt == nil)
        #expect(session.canAdopt)
    }

    @Test func twoWindowsCannotOverwriteEachOthersSavedCandidate() async throws {
        let fixture = try NovelSessionFixture()
        defer { fixture.cleanup() }
        let first = try await fixture.ready()
        let second = fixture.session()
        let id = try #require(first.trial?.id)
        first.updateCandidate("第一窗口的手改。")
        try first.flush()
        second.updateCandidate("第二窗口尚未保存的手改。")
        #expect(throws: (any Error).self) { try second.flush() }
        #expect(second.candidateDraft == "第二窗口尚未保存的手改。")
        let stored = try #require(try LibraryAITrialStore.load(id, sheetID: fixture.sheetID, store: fixture.store))
        #expect(stored.candidateDraft == "第一窗口的手改。")
        #expect(first.trial?.revision == stored.revision)
    }

    private func finish(_ session: LibraryAISession) async throws {
        try await eventually { !session.isSending }
        #expect(session.errorMessage.isEmpty)
    }

    private func eventually(_ predicate: () -> Bool) async throws {
        let deadline = Date.now.addingTimeInterval(3)
        while !predicate(), Date.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(predicate(), "The controlled request did not reach its expected state.")
    }
}

@MainActor
private final class NovelSessionFixture {
    let sheetID = UUID()
    let text = "她站在灯下。"
    let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let settings: AISettingsStore
    private var sessions: [LibraryAISession] = []
    var snapshot: LibraryAIEditorSnapshot {
        LibraryAIEditorSnapshot(sheetID: sheetID, text: text,
            selection: CreativeTextRange(location: 0, length: text.utf16.count))
    }

    init() throws {
        settings = AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: try #require(URL(string: "https://example.invalid")), model: "test", thinkingEnabled: false))
    }

    func session() -> LibraryAISession {
        let session = LibraryAISession(sheetID: sheetID, title: "临时小说", store: store)
        sessions.append(session)
        return session
    }

    func ready() async throws -> LibraryAISession {
        let session = session()
        session.send(snapshot: snapshot, settings: settings, client: SessionNovelClient(proposal: "她把灯关了。"))
        let deadline = Date.now.addingTimeInterval(3)
        while session.isSending, Date.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!session.isSending)
        #expect(session.errorMessage.isEmpty)
        #expect(session.hasCandidate)
        return session
    }

    func cleanup() {
        for session in sessions {
            session.stop()
            try? session.flush() // Cancel all delayed save tasks before removing the fixture.
        }
        try? FileManager.default.removeItem(at: store.root)
    }
}

@MainActor
private final class SessionNovelClient: StoryAICompleting {
    let proposal: String?
    let reply: String
    var inputs: [String] = []
    init(proposal: String?, reply: String = "把动作落到灯上。") { self.proposal = proposal; self.reply = reply }
    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        #expect(task == .libraryWriting)
        inputs.append(input)
        return try completion(proposal: proposal, reply: reply, task: task)
    }
}

@MainActor
private final class SuspendedNovelClient: StoryAICompleting {
    private var continuation: CheckedContinuation<StoryAICompletion, Never>?
    var isWaiting: Bool { continuation != nil }
    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        await withCheckedContinuation { continuation = $0 }
    }
    func release() {
        let waiting = continuation
        continuation = nil
        waiting?.resume(returning: try! completion(proposal: "迟到的旧稿。", reply: "旧说明。", task: .libraryWriting))
    }
}

private func completion(proposal: String?, reply: String, task: StoryAITask) throws -> StoryAICompletion {
    let value: Any = proposal.map { $0 as Any } ?? NSNull()
    let data = try JSONSerialization.data(withJSONObject: ["reply": reply, "proposal": value])
    return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero,
                             task: task, usageReported: false)
}
