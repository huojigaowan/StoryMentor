import Foundation
import Testing
@testable import StoryMentor

@Suite @MainActor
struct ProjectReviewIntegrityTests {
    @Test func oversizedComposedCharacterNeverDropsTheRemainder() throws {
        let text = "a" + String(repeating: "\u{301}", count: 300) + "\n后续正文必须保留。"
        let chunks = ProjectWritingContextIndex.chunks(text, limit: 128)
        #expect(chunks.map(\.text).joined() == text)
        #expect(chunks.first?.range.length == 301)
        #expect(chunks.last?.text.contains("后续正文") == true)

        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = UUID()
        let source = snapshot(project, "组合字", "a" + String(repeating: "\u{301}", count: 12_001) + "结尾")
        let session = ProjectReviewSession(projectID: project, store: .init(root: root))
        #expect(throws: WorkbenchError.self) { try session.prepare(documents: [source]) }
        #expect(session.job == nil)
    }

    @Test func addedChapterInvalidatesCoverageBeforeAnyRequest() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = UUID(), client = IntegrityReviewClient()
        let first = snapshot(project, "第一章", "原有正文。")
        let session = ProjectReviewSession(projectID: project, store: .init(root: root))
        try session.prepare(documents: [first])
        session.start(documents: [first, snapshot(project, "新增章", "不能假装已经读过。")],
                      settings: try settings(), client: client)
        #expect(!session.isSending)
        #expect(!session.error.isEmpty)
        #expect(client.inputs.isEmpty)
        #expect(session.job?.phase == .ready)
    }

    @Test(arguments: [false, true])
    func changedRequirementsOrFormNeverStartThePreviouslyPreparedJob(changesForm: Bool) throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = UUID(), client = IntegrityReviewClient()
        let source = snapshot(project, "第一章", "原有正文。")
        let session = ProjectReviewSession(projectID: project, store: .init(root: root))
        try session.prepare(documents: [source])
        let preparedID = session.job?.id
        if changesForm { session.form = .poetry }
        else { session.instruction = "作者新的审阅要求。" }
        session.start(documents: [source], settings: try settings(), client: client)
        #expect(!session.isSending)
        #expect(session.error.contains("更新任务"))
        #expect(client.inputs.isEmpty)
        #expect(session.job?.id == preparedID)
        #expect(session.job?.phase == .ready)
    }

    @Test func malformedPersistedRangesFailWithoutReadingOutsideSource() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = UUID(), client = IntegrityReviewClient()
        let document = snapshot(project, "原稿", "完整的原稿。")
        let store = LockedBundleStore(root: root)
        let session = ProjectReviewSession(projectID: project, store: store)
        try session.prepare(documents: [document])
        var job = try #require(session.job)
        let step = try #require(job.steps.first)
        job.steps[0] = .init(id: step.id, documentID: step.documentID, title: step.title,
                            sourceHash: step.sourceHash, range: .init(location: Int.max, length: 1))
        try write(job, store: store, path: "project-review/current.json")
        let reopened = ProjectReviewSession(projectID: project, store: store)
        reopened.start(documents: [document], settings: try settings(), client: client)
        #expect(!reopened.isSending)
        #expect(!reopened.error.isEmpty)
        #expect(client.inputs.isEmpty)

        job.steps = [step, step]
        try write(job, store: store, path: "project-review/current.json")
        let duplicate = ProjectReviewSession(projectID: project, store: store)
        #expect(duplicate.job == nil)
        #expect(!duplicate.error.isEmpty)
    }

    @Test func corruptFinishedCheckpointIsRetriedOnlyAfterExplicitResume() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = UUID(), client = IntegrityReviewClient()
        let documents = [snapshot(project, "第一章", "她从未离开小镇。"), snapshot(project, "第二章", "她到过远方。")]
        let store = LockedBundleStore(root: root)
        let session = ProjectReviewSession(projectID: project, store: store)
        session.requestBudget = 2
        try session.prepare(documents: documents)
        session.start(documents: documents, settings: try settings(), client: client)
        try await finish(session)
        #expect(session.job?.completedCount == 2)
        let damaged = try #require(session.job?.steps.first)
        let original = try session.result(damaged.id)
        #expect(original.isIntact)
        #expect(original.reviewProjectID == project)
        try store.write("{}", to: "project-review/results/\(damaged.id).json")

        let reopened = ProjectReviewSession(projectID: project, store: store)
        #expect(reopened.job?.completedCount == 1)
        #expect(!reopened.isSending)
        #expect(client.inputs.count == 2)
        reopened.requestBudget = 10
        reopened.start(documents: documents, settings: try settings(), client: client)
        try await finish(reopened)
        #expect(reopened.job?.phase == .complete)
        #expect(client.inputs.count == 4, "Only the damaged step and synthesis need new requests.")
        #expect(try reopened.result(damaged.id).sourceText == original.sourceText)
    }

    @Test func resultChecksumCoversReplySourceAndReviewScope() throws {
        let reference = UnifiedDocumentReference(kind: .librarySheet, documentID: UUID(), projectID: UUID())
        let result = ProjectReviewResult(stepID: String(repeating: "a", count: 64), title: "原文",
            referenceURL: reference.stableURL, sourceHash: LockedBundleStore.hash("原句"), sourceText: "原句",
            reply: "未经修改的观察", evidence: [], createdAt: Date(timeIntervalSince1970: 100),
            reviewProjectID: UUID())
        let sealed = try result.sealed()
        #expect(sealed.isIntact)
        let encoded = String(decoding: try JSONEncoder().encode(sealed), as: UTF8.self)
        let altered = encoded.replacingOccurrences(of: "未经修改的观察", with: "另一个观察")
        let decoded = try JSONDecoder().decode(ProjectReviewResult.self, from: Data(altered.utf8))
        #expect(!decoded.isIntact)
        #expect(!result.isIntact, "A legacy receipt without an integrity field must be re-read.")
    }

    @Test func readOnlyReviewCoversCodeTablesAndMaximumLengthInstruction() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = UUID(), client = IntegrityReviewClient()
        let text = "```text\n" + String(repeating: "这也是作者的文字。\n", count: 1_500)
            + "```\n\n| 原句 | 解释 |\n| --- | --- |\n| 雨 | [[雨夜]] |\n"
        let source = snapshot(project, "技术笔记", text)
        let session = ProjectReviewSession(projectID: project, store: .init(root: root))
        session.instruction = String(repeating: "读", count: 4_000)
        try session.prepare(documents: [source])
        session.start(documents: [source], settings: try settings(), client: client)
        try await finish(session)
        #expect(session.job?.phase == .complete)
        let steps = try #require(session.job?.steps)
        let readText = try steps.sorted { $0.range.location < $1.range.location }.map { try session.result($0.id).sourceText }.joined()
        #expect(readText == text)
        #expect(source.text == text)
    }

    @Test func pauseBeforeTaskStartsDoesNotSendARequest() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = UUID(), client = IntegrityReviewClient()
        let documents = [snapshot(project, "正文", "在发出请求前暂停。")]
        let session = ProjectReviewSession(projectID: project, store: .init(root: root))
        try session.prepare(documents: documents)
        session.start(documents: documents, settings: try settings(), client: client)
        session.pause()
        try await finish(session)
        #expect(client.inputs.isEmpty)
        #expect(session.job?.completedCount == 0)
        #expect(session.job?.phase == .paused)
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("review-integrity-" + UUID().uuidString)
    }
    private func snapshot(_ projectID: UUID, _ title: String, _ text: String) -> UnifiedDocumentSnapshot {
        .init(reference: .init(kind: .librarySheet, documentID: UUID(), projectID: projectID), title: title, text: text)
    }
    private func settings() throws -> AISettingsStore {
        AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test", baseURL: try #require(URL(string: "https://example.invalid")),
                                                           model: "test", thinkingEnabled: false))
    }
    private func write(_ job: ProjectReviewJob, store: LockedBundleStore, path: String) throws {
        try store.write(String(decoding: JSONEncoder().encode(job), as: UTF8.self), to: path)
    }
    private func finish(_ session: ProjectReviewSession) async throws {
        let deadline = Date.now.addingTimeInterval(5)
        while session.isSending, Date.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!session.isSending)
        #expect(session.error.isEmpty)
    }
}

@MainActor
private final class IntegrityReviewClient: StoryAICompleting {
    var inputs: [String] = []
    func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?) async throws -> StoryAICompletion {
        inputs.append(input)
        return .init(content: #"{"reply":"这只是提供片段的观察，不能据此声称已核验全书。","proposal":null,"evidence":[]}"#,
                     usage: .zero, task: task, usageReported: false)
    }
}
