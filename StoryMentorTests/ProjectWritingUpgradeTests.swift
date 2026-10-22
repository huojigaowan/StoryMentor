import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@Suite @MainActor
struct ProjectWritingUpgradeTests {
    @Test func unrelatedEditsRebaseWhileTargetAndAmbiguousAnchorsRemainProtected() throws {
        let before = String(repeating: "很远的前文。", count: 40)
        let nearby = String(repeating: "近处的灯。", count: 30)
        let selected = "她放下了钥匙。"
        let text = before + nearby + selected + String(repeating: "窗外下着雨。", count: 30)
        let range = (text as NSString).range(of: selected)
        let request = try LibraryAIService.prepare(action: .rewrite, sheetID: UUID(), title: "章节",
            text: text, range: CreativeTextRange(range))
        let changed = "新加的前言。" + text
        let relocated = try LibraryAISelectionAnchor.resolve(request, in: changed)
        #expect((changed as NSString).substring(with: relocated.nsRange) == selected)
        #expect(relocated.location == range.location + "新加的前言。".utf16.count)
        #expect(throws: WorkbenchError.self) {
            try LibraryAISelectionAnchor.resolve(request, in: text.replacingOccurrences(of: selected, with: "她带走了钥匙。"))
        }
        #expect(throws: WorkbenchError.self) { try LibraryAISelectionAnchor.resolve(request, in: text + text) }
    }

    @Test func chunksReassembleUnicodeWithoutSplittingComposedCharacters() {
        let text = String(repeating: "    诗行👩🏽‍💻e\u{301}。\n\n", count: 2_000)
        let chunks = ProjectWritingContextIndex.chunks(text, limit: 333)
        #expect(chunks.map(\.text).joined() == text)
        #expect(chunks.allSatisfy { $0.range.length <= 333 })
        for chunk in chunks {
            #expect((text as NSString).rangeOfComposedCharacterSequences(for: chunk.range.nsRange) == chunk.range.nsRange)
        }
    }

    @Test func projectContextIncludesPinnedEvidenceAndRejectsMissingOrOversizedPins() async throws {
        let projectID = UUID()
        let currentID = UUID()
        let chapter = snapshot(projectID: projectID, title: "第三章", text: "林舟从未学会游泳。")
        let world = snapshot(projectID: projectID, title: "人物设定", text: "林舟怕水。", material: true)
        let other = snapshot(projectID: UUID(), title: "其他项目", text: "林舟是游泳冠军。")
        let index = ProjectWritingContextIndex()
        let packet = try await index.prepare(projectID: projectID, documents: [chapter, world, other],
            currentDocumentID: currentID, query: "林舟落水", pinnedIDs: [world.id])
        #expect(packet.excerpts.contains { $0.documentID == world.id && $0.pinned && $0.complete })
        #expect(packet.excerpts.contains { $0.documentID == chapter.id })
        #expect(!packet.excerpts.contains { $0.documentID == other.id })
        #expect(packet.changedSources(in: [chapter, world]).isEmpty)
        #expect(packet.changedSources(in: [chapter]) == [world.title])
        await #expect(throws: WorkbenchError.self) {
            try await index.prepare(projectID: projectID, documents: [chapter], currentDocumentID: currentID,
                                    query: "", pinnedIDs: [world.id])
        }
        await #expect(throws: WorkbenchError.self) {
            try await index.prepare(projectID: projectID, documents: [world], currentDocumentID: currentID,
                                    query: "", pinnedIDs: [world.id], budget: 1)
        }
    }

    @Test func formsReachActualPromptAndForgedEvidenceIsDiscarded() throws {
        let text = "雨\n\n    落在空杯里。"
        let request = try LibraryAIService.prepare(action: .feedback, sheetID: UUID(), title: "诗",
            text: text, range: .init(location: 0, length: text.utf16.count), form: .poetry)
        let input = try LibraryAIService.encodedInput(request: request)
        #expect(input.contains("诗歌"))
        #expect(input.contains("留白"))
        let output = #"{"reply":"留白形成停顿。","proposal":null,"evidence":[{"sourceID":"selection","quote":"落在空杯里。","note":"意象"},{"sourceID":"selection","quote":"不存在的句子","note":"错误"},{"sourceID":"unknown","quote":"雨","note":"错误来源"}]}"#
        let reply = try LibraryAIService.decode(content: output, request: request)
        #expect(reply.evidence?.count == 1)
        #expect(reply.evidence?.first?.quote == "落在空杯里。")
    }

    @Test func reviewResumesFromCheckpointsAndOnlyChangedDocumentsNeedNewLocalSteps() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = UUID()
        let document = snapshot(projectID: project, title: "第一章", text: String(repeating: "林舟停在河边。\n", count: 1_200))
        let second = snapshot(projectID: project, title: "第二章", text: "林舟没有下水。")
        let store = LockedBundleStore(root: root)
        let session = ProjectReviewSession(projectID: project, store: store)
        session.requestBudget = 1
        try session.prepare(documents: [document, second])
        let client = UpgradeReviewClient()
        let settings = try settings()
        session.start(documents: [document, second], settings: settings, client: client)
        try await finish(session)
        #expect(client.calls == 1)
        #expect(session.job?.phase == .paused)
        #expect(session.job?.completedCount == 1)
        let reopened = ProjectReviewSession(projectID: project, store: store)
        #expect(reopened.job?.completedCount == 1)
        #expect(!reopened.isSending)
        reopened.requestBudget = 20
        reopened.start(documents: [document, second], settings: settings, client: client)
        try await finish(reopened)
        #expect(reopened.job?.phase == .complete)
        let previousCalls = client.calls
        let changed = UnifiedDocumentSnapshot(reference: second.reference, title: second.title, text: second.text + "他转身回家。")
        try reopened.prepare(documents: [document, changed])
        #expect(reopened.job?.steps.filter { $0.documentID == document.id }.allSatisfy(\.finished) == true)
        #expect(reopened.job?.steps.filter { $0.documentID == changed.id }.allSatisfy { !$0.finished } == true)
        #expect(client.calls == previousCalls)
    }

    @Test func reviewDoesNotResumeAgainstChangedSources() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let project = UUID()
        let source = snapshot(projectID: project, title: "正文", text: "原文。")
        let session = ProjectReviewSession(projectID: project, store: .init(root: root))
        try session.prepare(documents: [source])
        let changed = UnifiedDocumentSnapshot(reference: source.reference, title: source.title, text: "新原文。")
        let client = UpgradeReviewClient()
        session.start(documents: [changed], settings: try settings(), client: client)
        #expect(!session.isSending)
        #expect(!session.error.isEmpty)
        #expect(client.calls == 0)
    }

    @Test func longEpisodeDigestUsesDurableChunksInsteadOfRejectingTheManuscript() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let episode = StoryDigestEpisode(id: UUID(), title: "长章", ordinal: 1,
            text: String(repeating: "林舟停在河边。\n", count: 10_000))
        let client = UpgradeReviewClient()
        let store = LockedBundleStore(root: root)
        let digest = try await StoryDigestService.run(episode: episode, materials: [], client: client,
            store: store, requestID: UUID(), provider: "test", model: "test")
        #expect(digest.isCurrent(for: episode.text))
        #expect(client.calls > 1)
        let previousCalls = client.calls
        _ = try await StoryDigestService.run(episode: episode, materials: [], client: client,
            store: store, requestID: UUID(), provider: "test", model: "test")
        #expect(client.calls == previousCalls)
    }

    @Test func explicitSceneTypesAgreeInAIScopeAndStoryMemory() throws {
        let text = "自定义开场\n\n她推开门。\n\nINT. ROOM - DAY\n\n这一行只是墙上的字。\n\n第二个自定义场景\n\n雨停了。\n"
        let paragraphs = FountainParser.paragraphs(in: text)
        let overrides = try ["自定义开场", "INT. ROOM - DAY", "第二个自定义场景"].map { heading in
            let paragraph = try #require(paragraphs.first { $0.trimmedText == heading })
            return FountainSceneHeadingOverride(lineIndex: paragraph.index, textFingerprint: heading,
                isSceneHeading: !heading.hasPrefix("INT."))
        }
        var source = CreativeDocumentSnapshot(documentID: UUID(), title: "剧本", text: text)
        source.sceneHeadingOverrides = overrides
        let memory = try CreativeStoryMemoryIndex.scenes(in: [source])
        #expect(memory.map(\.heading) == ["自定义开场", "第二个自定义场景"])
        let caret = (text as NSString).range(of: "这一行").location
        let scope = try CreativeScopeCapture.range(in: text, selection: NSRange(location: caret, length: 0),
            scope: .scene, overrides: overrides)
        #expect(CreativeTextRange(scope) == memory.first?.range)
        #expect(try CreativeStoryMemoryIndex.text(for: #require(memory.first), source: source)
            == (text as NSString).substring(with: scope))
    }

    @Test func failedScreenplayAutosavePreservesOtherWindowsPendingAuthorEdits() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let project = StoryProject(title: "剧本")
        context.insert(project)
        let sheet = LibraryStore.createSheet(in: LibraryStore.inbox(in: context), text: "旧笔记", in: context)
        try context.save()
        project.screenplayText = "作者刚写的剧本。"
        sheet.setText("另一窗口刚写的笔记。")
        #expect(throws: WorkbenchError.self) {
            try ProjectPersistenceStore.savePendingChanges(in: context) {
                throw WorkbenchError.message("模拟磁盘写入失败")
            }
        }
        #expect(project.screenplayText == "作者刚写的剧本。")
        #expect(sheet.text == "另一窗口刚写的笔记。")
        #expect(context.hasChanges)
        try ProjectPersistenceStore.savePendingChanges(in: context)
        #expect(!context.hasChanges)
    }

    private func snapshot(projectID: UUID, title: String, text: String, material: Bool = false) -> UnifiedDocumentSnapshot {
        .init(reference: .init(kind: .librarySheet, documentID: UUID(), projectID: projectID),
              title: title, text: text, isMaterial: material)
    }
    private func settings() throws -> AISettingsStore {
        AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: try #require(URL(string: "https://example.invalid")), model: "test", thinkingEnabled: false))
    }
    private func finish(_ session: ProjectReviewSession) async throws {
        let deadline = Date.now.addingTimeInterval(5)
        while session.isSending, Date.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!session.isSending)
        #expect(session.error.isEmpty)
    }
}

@MainActor
private final class UpgradeReviewClient: StoryAICompleting {
    var calls = 0
    func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?) async throws -> StoryAICompletion {
        calls += 1
        let content = task == .storyDigest
            ? #"{"items":[{"group":"characters","title":"林舟","text":"停在河边。","quote":"林舟停在河边。"}],"conflicts":[]}"#
            : #"{"reply":"核对林舟与水的关系，现有片段无法确认全书情况。","proposal":null,"evidence":[]}"#
        return .init(content: content, usage: .zero, task: task, usageReported: false)
    }
}
