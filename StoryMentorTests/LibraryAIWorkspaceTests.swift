import AppKit
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct LibraryAIWorkspaceTests {
    @Test func adoptionSavesTheSheetAndOneNativeUndoRestoresItAcrossPanes() throws {
        let f = try NovelWorkspaceHarness()
        defer { f.close() }
        let peer = f.editor()
        defer { peer.close() }
        let session = try f.readySession()
        var saves = 0
        f.workspace.adopt(session, editor: f.primary.session, sheet: f.sheet, model: f.model, context: f.context) { context in
            saves += 1
            try LibraryStore.save(context)
        }
        #expect(saves == 2)
        #expect(session.trial?.phase == .applied)
        #expect(f.sheet.text == f.proposal)
        #expect(f.primary.view.string == f.proposal)
        peer.session.adoptNow()
        #expect(peer.view.string == f.proposal)
        #expect(f.primary.undo.canUndo)

        f.primary.undo.undo()
        f.workspace.refresh(session, editor: f.primary.session)
        peer.session.adoptNow()
        #expect(f.sheet.text == f.original)
        #expect(peer.view.string == f.original)
        #expect(session.trial?.phase == .reverted)
        #expect(!f.primary.undo.canUndo)

        f.primary.undo.redo()
        f.workspace.refresh(session, editor: f.primary.session)
        #expect(f.sheet.text == f.proposal)
        #expect(session.trial?.phase == .applied)
    }

    @Test func failedSaveRestoresOnlyTheAttemptedAIWriteAndItsGoalMetadata() throws {
        let f = try NovelWorkspaceHarness()
        defer { f.close() }
        f.group.goal = WritingGoal(comparison: .perDay, target: 1_000)
        f.sheet.goal = WritingGoal(comparison: .perDay, target: 100)
        let groupGoal = f.group.goalData, sheetGoal = f.sheet.goalData
        let counts = f.sheet.statistics, date = f.sheet.updatedAt
        let session = try f.readySession()
        var saves = 0
        f.workspace.adopt(session, editor: f.primary.session, sheet: f.sheet, model: f.model, context: f.context) { context in
            saves += 1
            if saves == 2 { throw WorkbenchError.message("模拟磁盘不可写") }
            try LibraryStore.save(context)
            // A different author's edit after the baseline save must not be
            // lost to a broad ModelContext.rollback in the failure path.
            f.other.replaceText(with: "另一篇文稿刚刚输入的新内容。")
        }
        #expect(saves == 2)
        #expect(f.sheet.text == f.original)
        #expect(f.primary.view.string == f.original)
        #expect(f.sheet.statistics == counts)
        #expect(f.sheet.updatedAt == date)
        #expect(f.sheet.goalData == sheetGoal)
        #expect(f.group.goalData == groupGoal)
        #expect(f.other.text == "另一篇文稿刚刚输入的新内容。")
        #expect(!f.primary.undo.canUndo)
        #expect(session.trial?.phase == .ready)
        #expect(session.trial?.receipt == nil)
        #expect(!session.errorMessage.isEmpty)
        #expect(f.model.sync.latest(for: f.sheet.id)?.text != f.proposal)
    }

    @Test func staleTextFromAnotherPaneStopsBeforeTheAISave() throws {
        let f = try NovelWorkspaceHarness()
        defer { f.close() }
        let session = try f.readySession()
        let peer = f.editor()
        defer { peer.close() }
        peer.perform {
            peer.view.insertText("雨停了。", replacementRange: NSRange(location: f.original.utf16.count, length: 0))
        }
        peer.session.publishNow()
        let authorText = peer.view.string
        var saves = 0
        f.workspace.adopt(session, editor: f.primary.session, sheet: f.sheet, model: f.model, context: f.context) { context in
            saves += 1
            try LibraryStore.save(context)
        }
        #expect(saves == 1) // The author baseline is saved; no AI write follows.
        #expect(f.primary.view.string == authorText)
        #expect(f.sheet.text == authorText)
        #expect(session.sourceHasChanged)
        #expect(session.trial?.phase == .ready)
        #expect(!f.primary.undo.canUndo)
    }

    @Test func aFailedFinalReceiptCanBeRecoveredAfterReopeningWithoutReapplying() throws {
        let f = try NovelWorkspaceHarness()
        defer { f.close() }
        let session = try f.readySession()
        let trial = try #require(session.trial)
        let file = try session.store.url(LibraryAITrialStore.path(trial.id, sheetID: f.sheet.id))
        let held = file.appendingPathExtension("held")
        var blocked = false, saves = 0
        defer {
            if blocked {
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.moveItem(at: held, to: file)
            }
        }
        f.workspace.adopt(session, editor: f.primary.session, sheet: f.sheet, model: f.model, context: f.context) { context in
            saves += 1
            try LibraryStore.save(context)
            if saves == 2 {
                // Keep the pending receipt intact, but make the final receipt
                // write fail after the exact document change has been saved.
                try FileManager.default.moveItem(at: file, to: held)
                try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
                blocked = true
            }
        }
        #expect(saves == 2)
        #expect(f.sheet.text == f.proposal)
        #expect(session.needsRecovery)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: held, to: file)
        blocked = false

        let reopened = LibraryAIWorkspace(isolatedRoot: f.root)
        let restored = try reopened.session(for: f.sheet)
        #expect(restored.needsRecovery)
        reopened.refresh(restored, editor: f.primary.session)
        #expect(restored.trial?.phase == .applied)
        #expect(restored.trial?.receipt?.completedAt != nil)
        #expect(f.sheet.text == f.proposal)
        #expect(f.primary.view.string == f.proposal)
        #expect(saves == 2)
    }
}

@MainActor
private final class NovelWorkspaceHarness {
    let original = "她站在门口。"
    let proposal = "她把钥匙放在门边，等里面的人开口。"
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let group: LibraryGroup
    let sheet: LibrarySheet
    let other: LibrarySheet
    let model = LibraryWorkspaceModel()
    let workspace: LibraryAIWorkspace
    let primary: WorkspaceNativeEditor

    init() throws {
        container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        group = LibraryGroup(title: "隔离小说", kind: .project)
        sheet = LibrarySheet(text: original)
        other = LibrarySheet(text: "另一篇文稿的原内容。")
        context.insert(group)
        context.insert(sheet)
        context.insert(other)
        sheet.group = group
        other.group = group
        try LibraryStore.save(context)
        workspace = LibraryAIWorkspace(isolatedRoot: root)
        primary = WorkspaceNativeEditor(sheet: sheet, model: model, context: context)
    }

    func editor() -> WorkspaceNativeEditor { WorkspaceNativeEditor(sheet: sheet, model: model, context: context) }

    func readySession() throws -> LibraryAISession {
        primary.view.setSelectedRange(NSRange(location: 0, length: original.utf16.count))
        let request = try LibraryAIService.prepare(action: .rewrite, sheetID: sheet.id, title: sheet.title,
            text: original, range: CreativeTextRange(NSRange(location: 0, length: original.utf16.count)))
        var trial = LibraryAITrial(request: request)
        let result = LibraryAITrial.Result(id: UUID(), createdAt: .now, reply: "改为具体行动。",
            proposal: proposal, provider: "test", model: "test")
        trial.results = [result]
        trial.activeResultID = result.id
        trial.candidateDraft = proposal
        trial.phase = .ready
        let store = LockedBundleStore(root: root.appendingPathComponent(sheet.id.uuidString))
        _ = try LibraryAITrialStore.save(trial, expectedRevision: nil, store: store)
        return try workspace.session(for: sheet)
    }

    func close() {
        primary.close()
        try? FileManager.default.removeItem(at: root)
        withExtendedLifetime(container) {}
    }
}

@MainActor
private final class WorkspaceNativeEditor {
    let view: LibraryTextView
    let coordinator: LibraryTextEditor.Coordinator
    let session = LibraryEditorSession()
    let undo: UndoManager

    init(sheet: LibrarySheet, model: LibraryWorkspaceModel, context: ModelContext) {
        session.sheetIDs = [sheet.id]
        let style = LibraryTextStyle(theme: .d26, isDark: false, fontName: "", fontSize: 15,
            lineHeight: 1.5, paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 70)
        let editor = LibraryTextEditor(segments: [.init(sheetID: sheet.id, text: sheet.text)], style: style,
            isEditable: true, session: session, sync: model.sync, linkTitles: { _ in [] },
            onPublish: { id, text, counts in
                model.publish(text, statistics: counts, sheetID: id, context: context, sheet: sheet)
            }, onFocus: {}, onOpenLink: { _ in })
        coordinator = LibraryTextEditor.Coordinator(editor)
        view = LibraryTextView.make(text: sheet.text)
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
