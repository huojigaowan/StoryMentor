import AppKit
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct LibraryAIEditorTests {
    @Test func captureReadsTheMarkdownOfOnlyTheCaretSheet() throws {
        let first = UUID(), second = UUID()
        let source = "# 夜雨\n她查看 [[林乔|那个人]] 和 ![钥匙](attachment:photo)。[^不要遗失]\n"
        let editor = NovelEditorHarness(segments: [.init(sheetID: first, text: "第一篇"), .init(sheetID: second, text: source)])
        defer { editor.close() }
        let start = try #require(editor.session.sheetStart?(second))
        let range = (source as NSString).range(of: "她查看")
        editor.view.setSelectedRange(NSRange(location: start + range.location, length: range.length))
        let captured = try editor.session.captureAIContext()
        #expect(captured.sheetID == second)
        #expect(captured.text == source)
        #expect(captured.selection == CreativeTextRange(range))
        #expect(captured.contentHash == LockedBundleStore.hash(source))
    }

    @Test func captureRejectsJoinedSelectionsAndMarkedText() throws {
        let editor = NovelEditorHarness(segments: [.init(sheetID: UUID(), text: "第一篇"), .init(sheetID: UUID(), text: "第二篇")])
        defer { editor.close() }
        editor.view.setSelectedRange(NSRange(location: 0, length: editor.view.string.utf16.count))
        #expect(throws: (any Error).self) { try editor.session.captureAIContext() }
        editor.view.setSelectedRange(NSRange(location: 0, length: 0))
        editor.perform {
            editor.view.setMarkedText("lin", selectedRange: NSRange(location: 3, length: 0),
                                      replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        #expect(editor.view.hasMarkedText())
        #expect(throws: (any Error).self) { try editor.session.captureAIContext() }
        editor.perform { editor.view.unmarkText() }
    }

    @Test func keepingAProposalIsOneUndoableEditAndPreservesObjects() throws {
        let source = "她看着 [[林乔]]，等他回答。\n![门](attachment:door)\n[^只在此处]\n"
        let editor = NovelEditorHarness(source)
        defer { editor.close() }
        let range = (source as NSString).range(of: "她看着 [[林乔]]，等他回答。")
        editor.view.setSelectedRange(range)
        let snapshot = try editor.session.captureAIContext()
        let replacement = "她挡住 [[林乔]]，没有让路。"
        var persisted: [String] = []
        let after = try editor.session.applyAIReplacement(snapshot: snapshot, range: snapshot.selection,
            replacement: replacement) { _, text in persisted.append(text) }
        #expect(after == source.replacingOccurrences(of: "她看着 [[林乔]]，等他回答。", with: replacement))
        #expect(editor.view.string == after)
        #expect(persisted == [after])
        #expect(editor.undo.canUndo)
        editor.undo.undo()
        #expect(editor.view.string == source)
        #expect(!editor.undo.canUndo)
        editor.undo.redo()
        #expect(editor.view.string == after)
        #expect(editor.state.published.last?.1 == after)
        editor.undo.undo()
        #expect(editor.view.string == source)
        #expect(!editor.undo.canUndo)
    }

    @Test func failedPersistenceRestoresPaperWithoutPublishingTrialOrLosingEarlierUndo() throws {
        let editor = NovelEditorHarness("她等。")
        defer { editor.close() }
        editor.perform { editor.view.insertText("雨停了。", replacementRange: NSRange(location: 3, length: 0)) }
        let baseline = editor.view.string
        editor.view.setSelectedRange(NSRange(location: 0, length: 3))
        let captured = try editor.session.captureAIContext()
        editor.state.published = []
        #expect(throws: (any Error).self) {
            try editor.session.applyAIReplacement(snapshot: captured, range: captured.selection,
                replacement: "她转身离开。") { _, _ in throw WorkbenchError.message("模拟保存失败") }
        }
        #expect(editor.view.string == baseline)
        #expect(editor.view.selectedRange() == NSRange(location: 0, length: 3))
        #expect(editor.state.published.allSatisfy { !$0.1.contains("转身") })
        #expect(editor.sync.latest(for: editor.sheetID)?.text == baseline)
        editor.undo.undo()
        #expect(editor.view.string == "她等。")
        #expect(!editor.undo.canUndo)
    }

    @Test func siblingEditsCannotBeOverwrittenByAnOldProposal() throws {
        let sheetID = UUID(), sync = LibraryEditorSync()
        let first = NovelEditorHarness("她等。", sheetID: sheetID, sync: sync)
        let second = NovelEditorHarness("她等。", sheetID: sheetID, sync: sync)
        defer { first.close(); second.close() }
        second.view.setSelectedRange(NSRange(location: 0, length: 3))
        let old = try second.session.captureAIContext()
        first.perform { first.view.insertText("天亮了。", replacementRange: NSRange(location: 3, length: 0)) }
        first.session.publishNow()
        var writes = 0
        #expect(throws: (any Error).self) {
            try second.session.applyAIReplacement(snapshot: old, range: old.selection,
                replacement: "她离开。") { _, _ in writes += 1 }
        }
        #expect(writes == 0)
        #expect(second.view.string == first.view.string)
        #expect(second.view.string.contains("天亮"))
    }

    @Test(arguments: [false, true])
    func pendingPeerEditsCannotBeOverwrittenByAIUndoOrRedo(redo: Bool) throws {
        let sheetID = UUID(), sync = LibraryEditorSync()
        let first = NovelEditorHarness("她等。", sheetID: sheetID, sync: sync)
        let peer = NovelEditorHarness("她等。", sheetID: sheetID, sync: sync)
        defer { first.close(); peer.close() }
        first.view.setSelectedRange(NSRange(location: 0, length: 3))
        let snapshot = try first.session.captureAIContext()
        try first.session.applyAIReplacement(snapshot: snapshot, range: snapshot.selection,
            replacement: "她把钥匙收起来。") { _, _ in }
        if redo { first.undo.undo() }
        let beforePeerEdit = first.view.string
        peer.session.adoptNow()
        #expect(peer.view.string == beforePeerEdit)
        peer.perform {
            peer.view.insertText("另一窗格刚补的正文。",
                replacementRange: NSRange(location: peer.view.string.utf16.count, length: 0))
        }
        peer.session.publishNow()
        let authoritative = peer.view.string
        let writesBefore = first.state.published.count
        // This view still holds the expected local text, but has not yet
        // received the peer's newer publication through deferred adoption.
        #expect(first.view.string == beforePeerEdit)
        #expect(sync.latest(for: sheetID)?.text == authoritative)
        if redo { first.undo.redo() } else { first.undo.undo() }
        #expect(first.view.string == beforePeerEdit)
        #expect(first.state.published.count == writesBefore)
        #expect(sync.latest(for: sheetID)?.text == authoritative)
        #expect(first.session.objectEditError != nil)

        first.session.adoptNow()
        #expect(first.view.string == authoritative)
        #expect(peer.view.string == authoritative)
        #expect(!first.undo.canUndo)
    }

    @Test func aPeerUpdateDuringCompositionRemainsPending() throws {
        let sheetID = UUID(), sync = LibraryEditorSync()
        let editor = NovelEditorHarness("她等。", sheetID: sheetID, sync: sync)
        defer { editor.close() }
        editor.view.setSelectedRange(NSRange(location: 0, length: 0))
        editor.perform {
            editor.view.setMarkedText("lin", selectedRange: NSRange(location: 3, length: 0),
                                      replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        sync.publish("她离开。", sheet: sheetID, origin: UUID())
        editor.session.adoptNow()
        #expect(editor.view.hasMarkedText())
        editor.perform { editor.view.unmarkText() }
        editor.session.adoptNow()
        #expect(editor.view.string == "她离开。")
    }

    @Test func anObjectMustRemainExactAndCannotBeSplitOrIntroduced() throws {
        let source = "她看着 [[林乔|那个人]] 和 ![门](attachment:door)。[^记住]\n| 人 | 地点 |\n| --- | --- |\n| 林乔 | 车站 |\n"
        let whole = CreativeTextRange(NSRange(location: 0, length: source.utf16.count))
        try LibraryAIObjectPolicy.validate(text: source, range: whole,
                                           replacement: source.replacingOccurrences(of: "她看着", with: "她避开"))
        for replacement in [source.replacingOccurrences(of: "attachment:door", with: "attachment:wrong"),
                            source.replacingOccurrences(of: "[^记住]", with: ""),
                            source + "[[新人物]]", source.replacingOccurrences(of: "车站", with: "机场")] {
            #expect(throws: (any Error).self) { try LibraryAIObjectPolicy.validate(text: source, range: whole, replacement: replacement) }
        }
        let inside = (source as NSString).range(of: "林乔|那个人")
        #expect(throws: (any Error).self) {
            try LibraryAIObjectPolicy.objects(text: source, range: CreativeTextRange(inside))
        }
        #expect(throws: (any Error).self) {
            try LibraryAIObjectPolicy.objects(text: source, range: CreativeTextRange(NSRange(location: inside.location, length: 0)))
        }
    }

    @Test func objectChecksRespectCodeAndGraphemeBoundaries() throws {
        let source = "```\n[[这是代码]]\n```\n\n她看着 👩🏽‍💻。"
        let code = (source as NSString).range(of: "[[这是代码]]")
        #expect(try LibraryAIObjectPolicy.objects(text: source, range: CreativeTextRange(code)).isEmpty)
        let emoji = (source as NSString).range(of: "👩🏽‍💻")
        #expect(throws: (any Error).self) {
            try LibraryAIObjectPolicy.validateRange(NSRange(location: emoji.location + 1, length: 0), in: source as NSString)
        }
        let justText = "她站在门口。"
        #expect(throws: (any Error).self) {
            try LibraryAIObjectPolicy.validate(text: justText,
                range: CreativeTextRange(NSRange(location: justText.utf16.count, length: 0)), replacement: "\n```\n")
        }
        let boundary = "``X\n普通正文\n另一段正文\n[[远处链接]]"
        #expect(throws: (any Error).self) {
            try LibraryAIObjectPolicy.validate(text: boundary,
                range: CreativeTextRange((boundary as NSString).range(of: "X")), replacement: "`")
        }
    }

    @Test func anAuthorCanDeletePlainProseWithOneUndoButCannotDeleteAnObject() throws {
        let editor = NovelEditorHarness("她站在门口。")
        defer { editor.close() }
        editor.view.setSelectedRange(NSRange(location: 0, length: editor.view.string.utf16.count))
        let snapshot = try editor.session.captureAIContext()
        var saved: String?
        try editor.session.applyAIReplacement(snapshot: snapshot, range: snapshot.selection,
            replacement: "") { _, text in saved = text }
        #expect(saved == "")
        #expect(editor.view.string.isEmpty)
        editor.undo.undo()
        #expect(editor.view.string == snapshot.text)
        #expect(!editor.undo.canUndo)
        editor.undo.redo()
        #expect(editor.view.string.isEmpty)
        editor.undo.undo()
        #expect(editor.view.string == snapshot.text)

        let object = "[[林乔]]"
        #expect(throws: (any Error).self) {
            try LibraryAIObjectPolicy.validate(text: object,
                range: CreativeTextRange(NSRange(location: 0, length: object.utf16.count)), replacement: "")
        }
    }
}

@MainActor
@Suite(.serialized)
struct LibraryHistoryEditorTests {
    @Test func restoringHistoricalObjectsIsUndoableAndPersistenceFailureRollsBack() throws {
        let source = "新稿 [[新人物]]。"
        let historical = "旧稿 [[旧人物]]。\n![照片](attachment:old)"
        let editor = NovelEditorHarness(source)
        defer { editor.close() }
        let snapshot = try editor.session.captureAIContext()
        let handler = try #require(editor.session.historyCommitHandler)
        let range = CreativeTextRange(location: 0, length: source.utf16.count)
        #expect(throws: (any Error).self) {
            try handler(LibraryDocumentRestoreCommit(snapshot: snapshot, range: range, replacement: historical) { _, _ in
                throw WorkbenchError.message("simulated disk failure")
            })
        }
        #expect(editor.view.string == source)
        #expect(!editor.undo.canUndo)
        var saved = ""
        _ = try handler(LibraryDocumentRestoreCommit(snapshot: snapshot, range: range, replacement: historical) { _, text in saved = text })
        #expect(saved == historical)
        #expect(editor.view.string == historical)
        editor.undo.undo()
        #expect(editor.view.string == source)
        editor.undo.redo()
        #expect(editor.view.string == historical)
    }

    @Test func continuousInputPublishesBeforeTheDebounceCanFire() async throws {
        let editor = NovelEditorHarness("原稿")
        defer { editor.close() }
        editor.coordinator.maximumPublishDelay = .milliseconds(60)
        for _ in 0..<8 {
            editor.perform {
                editor.view.insertText("字", replacementRange: NSRange(location: editor.view.string.utf16.count, length: 0))
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!editor.state.published.isEmpty)
        #expect(editor.state.published.contains { $0.1.hasPrefix("原稿字") })
    }

    @Test func deadlinePublishesCommittedTextWithoutEndingComposition() async throws {
        let editor = NovelEditorHarness("原稿")
        defer { editor.close() }
        editor.coordinator.maximumPublishDelay = .milliseconds(60)
        editor.perform {
            editor.view.insertText("新", replacementRange: NSRange(location: editor.view.string.utf16.count, length: 0))
            editor.view.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        try await Task.sleep(for: .milliseconds(130))
        #expect(editor.view.hasMarkedText())
        #expect(editor.state.published.last?.1 == "原稿新")
        editor.perform { editor.view.unmarkText() }
    }
}

/// Opt-in regression budgets, not product latency guarantees. Real IME,
/// window-system scheduling and human scrolling still require manual checks.
@MainActor
@Suite(.serialized)
struct WritingWorkflowPerformanceTests {
    nonisolated static let enabled = ProcessInfo.processInfo.environment["STORYMENTOR_WORKFLOW_BENCHMARK"] == "1"

    @Test(.enabled(if: enabled)) func twoPanesKeepTheSameLongDocumentWithoutBlockingEachKeystroke() async throws {
        let source = String(repeating: "雨落在窗沿，她把书放回桌上。\n", count: 40_000)
        let id = UUID(), sync = LibraryEditorSync()
        let first = NovelEditorHarness(source, sheetID: id, sync: sync)
        let second = NovelEditorHarness(source, sheetID: id, sync: sync)
        defer { first.close(); second.close() }
        var longest = Duration.zero
        for index in 0..<12 {
            longest = max(longest, ContinuousClock().measure {
                first.perform {
                    first.view.insertText("字", replacementRange: NSRange(location: 100 + index, length: 0))
                }
            })
            try await Task.sleep(for: .milliseconds(10))
        }
        first.coordinator.publishNow(force: true)
        second.session.adoptNow()
        #expect(first.view.string.utf16.elementsEqual(second.view.string.utf16))
        #expect(first.view.string.utf16.count == source.utf16.count + 12)
        // A broad portable Debug ceiling detects repeated full-document work;
        // production input targets must be profiled on the shipping hardware.
        #expect(longest < .milliseconds(400))
        print("WORKFLOW_BENCH two-pane typing max=\(longest) sourceUTF16=\(source.utf16.count)")
    }

    @Test(.enabled(if: enabled)) func typingContinuesWhileImmutableBackupIsEncoded() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let source = String(repeating: "这一段正文用于后台备份期间的连续输入。\n", count: 70_000)
        let sheet = LibrarySheet(text: source)
        context.insert(sheet)
        // A small multi-document project keeps serialization and checksumming
        // measurable without sleeping or slowing down the backup operation.
        for index in 1..<4 {
            context.insert(LibrarySheet(text: "第\(index)篇\n" + source))
        }
        let attachment = LibraryAttachment(kind: .file, fileName: "fixture.bin", typeIdentifier: "public.data",
            data: Data(repeating: 0x42, count: 8_000_000))
        context.insert(attachment); attachment.sheet = sheet
        let editor = NovelEditorHarness(source)
        defer { editor.close() }
        let started = ContinuousClock.now
        let captured = try WorkspaceBackupSnapshot.captureValues(context)
        let captureTime = started.duration(to: .now)
        let progress = WritingBackupBenchmarkProgress()
        let backup = Task.detached(priority: .utility) {
            progress.begin()
            defer { progress.finish() }
            let stage = try WorkspaceBackupArchive.stage(captured, dataRoot: root.appendingPathComponent("data"), stagingRoot: root)
            _ = try WorkspaceBackupArchive.seal(stage)
            return stage
        }
        defer { backup.cancel() }
        while progress.snapshot().started == nil {
            try await Task.sleep(for: .milliseconds(1))
        }
        var longest = Duration.zero
        var inputIntervals: [(ContinuousClock.Instant, ContinuousClock.Instant)] = []
        for _ in 0..<12 {
            let inputStart = ContinuousClock.now
            longest = max(longest, ContinuousClock().measure {
                editor.perform {
                    editor.view.insertText("续", replacementRange: NSRange(location: editor.view.string.utf16.count, length: 0))
                }
            })
            inputIntervals.append((inputStart, .now))
            try await Task.sleep(for: .milliseconds(10))
        }
        let stage = try await backup.value
        let interval = progress.snapshot()
        let backupStart = try #require(interval.started)
        let backupEnd = try #require(interval.finished)
        let overlapCount = inputIntervals.filter { $0.0 < backupEnd && $0.1 > backupStart }.count
        let saved = try WorkspaceBackupArchive.readSnapshot(stage)
        #expect(saved.sheets.first { $0.id == sheet.id }?.text == source)
        #expect(saved.sheets.count == 4)
        #expect(editor.view.string.utf16.count == source.utf16.count + 12)
        #expect(overlapCount > 0, "No keystroke overlapped backup work; this run did not cover concurrent typing.")
        #expect(captureTime < .seconds(2))
        #expect(longest < .milliseconds(500))
        print("WORKFLOW_BENCH backup capture=\(captureTime) concurrent typing max=\(longest) overlapCount=\(overlapCount) backupDuration=\(backupStart.duration(to: backupEnd)) sheets=\(saved.sheets.count)")
    }
}

nonisolated private final class WritingBackupBenchmarkProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var started: ContinuousClock.Instant?
    private var finished: ContinuousClock.Instant?

    func begin() { lock.withLock { started = .now } }
    func finish() { lock.withLock { finished = .now } }
    func snapshot() -> (started: ContinuousClock.Instant?, finished: ContinuousClock.Instant?) {
        lock.withLock { (started, finished) }
    }
}

@MainActor
@Suite(.serialized)
struct LibraryMultiWindowDurabilityTests {
    @Test func terminationRefusesMarkedTextWithoutCommittingOrPublishingIt() throws {
        let editor = NovelEditorHarness("已提交正文")
        defer { editor.close() }
        editor.perform {
            editor.view.setMarkedText("pin", selectedRange: .init(location: 3, length: 0),
                replacementRange: .init(location: NSNotFound, length: 0))
        }
        let buffer = editor.view.string
        let markedRange = editor.view.markedRange()
        let publications = editor.state.published.count
        #expect(throws: (any Error).self) { try LibraryEditorSync.requireCommittedInputBeforeTermination() }
        #expect(editor.view.hasMarkedText())
        #expect(editor.view.markedRange() == markedRange)
        #expect(editor.view.string == buffer)
        #expect(editor.state.published.count == publications)
        editor.perform { editor.view.unmarkText() }
        try LibraryEditorSync.requireCommittedInputBeforeTermination()
    }

    @Test func forcedPeerFlushAndCloseCannotBroadcastTheOldText() throws {
        let shared = LibraryEditorSync()
        let firstModel = LibraryWorkspaceModel(sync: shared)
        let secondModel = LibraryWorkspaceModel(sync: shared)
        #expect(firstModel.sync === secondModel.sync)
        let id = UUID()
        let first = NovelEditorHarness("旧正文", sheetID: id, sync: firstModel.sync)
        let second = NovelEditorHarness("旧正文", sheetID: id, sync: secondModel.sync)
        defer { first.close(); second.close() }
        first.perform { first.view.insertText("新", replacementRange: .init(location: 0, length: 0)) }
        first.coordinator.publishNow(force: true)
        second.coordinator.publishNow(force: true)
        #expect(second.view.string == "新旧正文")
        #expect(shared.latest(for: id)?.text == "新旧正文")
        second.close()
        #expect(shared.latest(for: id)?.text == "新旧正文")
    }

    @Test func joinedPeerAdoptionPublishesOtherDirtySheetsWithoutRebroadcastingTheOldTarget() throws {
        let shared = LibraryEditorSync()
        let firstID = UUID(), secondID = UUID()
        let joined = NovelEditorHarness(segments: [.init(sheetID: firstID, text: "甲稿"), .init(sheetID: secondID, text: "乙稿")], sync: shared)
        defer { joined.close() }
        let secondStart = try #require(joined.session.sheetStart?(secondID))
        joined.perform { joined.view.insertText("本机", replacementRange: .init(location: secondStart, length: 0)) }
        shared.publish("来自另一窗的甲稿", sheet: firstID, origin: UUID())
        joined.session.adoptNow()
        #expect(shared.latest(for: firstID)?.text == "来自另一窗的甲稿")
        #expect(shared.latest(for: secondID)?.text == "本机乙稿")
        #expect(joined.view.string == "来自另一窗的甲稿" + LibraryTextEditor.separator + "本机乙稿")
    }

    @Test func simultaneousLocalDraftIsDurableBeforePeerReplacement() async throws {
        let id = UUID(), shared = LibraryEditorSync()
        let editor = NovelEditorHarness("共同原稿", sheetID: id, sync: shared)
        defer { editor.close() }
        editor.perform { editor.view.insertText("本机未发", replacementRange: .init(location: 0, length: 0)) }
        shared.publish("远端新稿", sheet: id, origin: UUID())
        editor.session.adoptNow()
        #expect(editor.view.string == "远端新稿")
        #expect(editor.session.objectEditError != nil)
        let versions = try await LibraryDocumentHistory.shared.versions(sheetID: id)
        let conflict = try #require(versions.first { $0.reason == "另一窗口更新前的本机草稿" })
        #expect(try await LibraryDocumentHistory.shared.text(for: conflict) == "本机未发共同原稿")
    }

    @Test func registryPublishesEveryOpenOwnerAndRejectsComposingPeerConflicts() throws {
        let firstID = UUID(), secondID = UUID(), shared = LibraryEditorSync()
        let first = NovelEditorHarness("第一篇", sheetID: firstID, sync: shared)
        let second = NovelEditorHarness("第二篇", sheetID: secondID, sync: shared)
        defer { first.close(); second.close() }
        first.perform { first.view.insertText("改", replacementRange: .init(location: 0, length: 0)) }
        second.perform { second.view.insertText("改", replacementRange: .init(location: 0, length: 0)) }
        try LibraryEditorSync.publishOpenEditors(sheetIDs: [firstID, secondID])
        #expect(shared.latest(for: firstID)?.text == "改第一篇")
        #expect(shared.latest(for: secondID)?.text == "改第二篇")
        first.perform {
            first.view.setMarkedText("pin", selectedRange: .init(location: 3, length: 0), replacementRange: .init(location: NSNotFound, length: 0))
        }
        shared.publish("另一窗第一篇", sheet: firstID, origin: UUID())
        #expect(throws: (any Error).self) { try LibraryEditorSync.publishOpenEditors(sheetIDs: [firstID]) }
        #expect(first.view.hasMarkedText())
        #expect(shared.latest(for: firstID)?.text == "另一窗第一篇")
        first.perform { first.view.unmarkText() }
    }

    @Test func nativeUndoDoesNotOverwriteANewerUnadoptedPeer() throws {
        let shared = LibraryEditorSync(), id = UUID()
        let editor = NovelEditorHarness("原稿", sheetID: id, sync: shared)
        defer { editor.close() }
        editor.perform { editor.view.insertText("本机", replacementRange: .init(location: 0, length: 0)) }
        editor.view.breakUndoCoalescing()
        editor.coordinator.publishNow(force: true)
        shared.publish("另一窗口的新正文", sheet: id, origin: UUID())
        editor.undo.undo()
        editor.coordinator.publishNow(force: true)
        #expect(shared.latest(for: id)?.text == "另一窗口的新正文")
        #expect(editor.view.string == "另一窗口的新正文")
    }
}

@MainActor
private final class NovelEditorHarness {
    final class State { var published: [(UUID, String)] = [] }
    let state = State()
    let view: LibraryTextView
    let coordinator: LibraryTextEditor.Coordinator
    let session = LibraryEditorSession()
    let sync: LibraryEditorSync
    let undo: UndoManager
    let sheetID: UUID

    convenience init(_ text: String, sheetID: UUID = UUID(), sync: LibraryEditorSync = LibraryEditorSync()) {
        self.init(segments: [.init(sheetID: sheetID, text: text)], sync: sync)
    }

    init(segments: [LibraryTextEditor.Segment], sync: LibraryEditorSync = LibraryEditorSync()) {
        self.sync = sync
        sheetID = segments[0].sheetID
        session.sheetIDs = segments.map(\.sheetID)
        let state = self.state
        let style = LibraryTextStyle(theme: .d26, isDark: false, fontName: "", fontSize: 15,
            lineHeight: 1.5, paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 70)
        let editor = LibraryTextEditor(segments: segments, style: style, isEditable: true,
            session: session, sync: sync, linkTitles: { _ in [] },
            onPublish: { id, text, _ in state.published.append((id, text)) }, onFocus: {}, onOpenLink: { _ in })
        coordinator = LibraryTextEditor.Coordinator(editor)
        view = LibraryTextView.make(text: segments.map(\.text).joined(separator: LibraryTextEditor.separator))
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        coordinator.attach(view)
        undo = coordinator.undoManager(for: view)!
        undo.groupsByEvent = false
        undo.removeAllActions()
    }

    func perform(_ action: () -> Void) {
        undo.beginUndoGrouping()
        action()
        undo.endUndoGrouping()
    }

    func close() { coordinator.close() }
}
