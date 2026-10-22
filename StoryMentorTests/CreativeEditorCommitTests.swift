import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
struct CreativeEditorCommitTests {
    @Test(arguments: [EpisodeScriptFormat.fdx, .plainText])
    func literalImportedTextOutsideTheAISelectionSurvivesAdoptionAndUndo(format: EpisodeScriptFormat) throws {
        let before = "@这是作者的字面文字\n\nINT. ROOM - DAY\n\n她等待。\n\n  保留缩进😀。"
        let fixture = try CreativeCommitFixture(text: before)
        defer { fixture.cleanup() }
        fixture.episode.sourceFormat = format
        let prepared = try fixture.preparedChange()
        let expected = try #require(prepared.resultTexts[fixture.episode.id])
        #expect(try CreativeEditorCommit.apply(prepared, session: fixture.session, store: fixture.store) == expected)
        #expect(fixture.view.string.hasPrefix("@这是作者的字面文字\n"))
        #expect(fixture.view.string.hasSuffix("  保留缩进😀。"))
        fixture.coordinator.screenplayUndoManager.undo()
        _ = fixture.controller.flushEditing()
        #expect(fixture.view.string.utf16.elementsEqual(before.utf16))
    }

    @Test func adoptionUsesTheLiveEditorAndNativeUndoRestoresDocumentMetadata() throws {
        let fixture = try CreativeCommitFixture()
        defer { fixture.cleanup() }
        let before = fixture.project.screenplayText
        let beforeScenes = fixture.workspace.sceneRecordsData
        let beforeRevision = fixture.episode.activeRevisionID
        let beforeAnchors = fixture.episode.adoptedScenesData
        let prepared = try fixture.preparedChange()
        let expected = try #require(prepared.resultTexts[fixture.episode.id])

        #expect(try CreativeEditorCommit.apply(prepared, session: fixture.session, store: fixture.store) == expected)
        #expect(fixture.view.string == expected)
        #expect(fixture.project.screenplayText == expected)
        #expect(fixture.episode.bodyText == expected)
        let adoptedRevision = try #require(fixture.episode.activeRevisionID)
        let adoptedScenes = fixture.workspace.sceneRecordsData
        #expect(adoptedRevision != beforeRevision)
        #expect(adoptedScenes != beforeScenes)
        #expect(fixture.workspace.revisions.first?.source.hasPrefix("creative-snapshot:") == true)
        #expect(fixture.coordinator.screenplayUndoManager.canUndo)

        WorkspaceEditCommandRouter.perform(selector: NSSelectorFromString("undo:"), firstResponder: fixture.view)
        _ = fixture.controller.flushEditing()
        #expect(fixture.view.string == before)
        #expect(fixture.project.screenplayText == before)
        #expect(fixture.episode.bodyText == before)
        #expect(fixture.workspace.sceneRecordsData == beforeScenes)
        #expect(fixture.episode.activeRevisionID == beforeRevision)
        #expect(fixture.episode.adoptedScenesData == beforeAnchors)

        WorkspaceEditCommandRouter.perform(selector: NSSelectorFromString("redo:"), firstResponder: fixture.view)
        _ = fixture.controller.flushEditing()
        #expect(fixture.view.string == expected)
        #expect(fixture.workspace.sceneRecordsData == adoptedScenes)
        #expect(fixture.episode.activeRevisionID == adoptedRevision)
    }

    @Test(arguments: [CreativeWritingGoal.Kind.beginning, .continuation])
    func newWritingInsertsAtEOFAndNativeUndoRestoresTheExactPersistedOriginal(kind: CreativeWritingGoal.Kind) throws {
        let before = switch kind {
        case .beginning: ""
        case .continuation, .insertion: "INT. CAFE - NIGHT\n\n她牵着 👨‍👩‍👧‍👦 路过门口的 🐈，在门牌上写下 cafe\u{0301}"
        }
        let addition = switch kind {
        case .beginning: "INT. ROOM - NIGHT\n\n她按下录音，一句明天才会说的话先响了起来。"
        case .continuation, .insertion: "\n\nEXT. STREET - NIGHT\n\n她听见身后有人叫她的名字。"
        }
        let fixture = try CreativeCommitFixture(text: before)
        defer { fixture.cleanup() }
        let textLayoutManager = try #require(fixture.view.textLayoutManager)
        let beforeScenes = fixture.workspace.sceneRecordsData
        let beforeRevision = try #require(fixture.episode.activeRevisionID)
        let beforeAnchors = fixture.episode.adoptedScenesData
        let prepared = try fixture.preparedInsertion(kind: kind, addition: addition)
        let operation = try #require(prepared.changeSet.operations.first)
        #expect(prepared.branch.intent.writingGoal?.kind == kind)
        #expect(operation.kind == .insert)
        #expect(operation.range == CreativeTextRange(location: before.utf16.count, length: 0))
        let expected = before + addition
        #expect(try CreativeEditorCommit.apply(prepared, session: fixture.session, store: fixture.store)
            .utf16.elementsEqual(expected.utf16))
        #expect(fixture.view.string.utf16.elementsEqual(expected.utf16))
        #expect(fixture.project.screenplayText.utf16.elementsEqual(expected.utf16))
        #expect(fixture.episode.bodyText.utf16.elementsEqual(expected.utf16))
        #expect(fixture.view.string.utf16.prefix(before.utf16.count).elementsEqual(before.utf16))
        #expect(fixture.view.textLayoutManager === textLayoutManager)
        let adoptedRevision = try #require(fixture.episode.activeRevisionID)
        #expect(adoptedRevision != beforeRevision)
        try fixture.expectPersistedText(expected, activeRevisionID: adoptedRevision)
        #expect(fixture.coordinator.screenplayUndoManager.canUndo)

        WorkspaceEditCommandRouter.perform(selector: NSSelectorFromString("undo:"), firstResponder: fixture.view)
        _ = fixture.controller.flushEditing()
        // The fixture disables autosave. Flush the normal persistence path before
        // checking a fresh context, rather than inspecting this context's cache.
        try ProjectPersistenceStore.savePendingChanges(in: fixture.session.modelContext)
        #expect(fixture.view.string.utf16.elementsEqual(before.utf16))
        #expect(fixture.project.screenplayText.utf16.elementsEqual(before.utf16))
        #expect(fixture.episode.bodyText.utf16.elementsEqual(before.utf16))
        #expect(fixture.workspace.sceneRecordsData == beforeScenes)
        #expect(fixture.episode.adoptedScenesData == beforeAnchors)
        #expect(fixture.episode.activeRevisionID == beforeRevision)
        #expect(fixture.view.textLayoutManager === textLayoutManager)
        #expect(fixture.coordinator.screenplayUndoManager.canRedo)
        try fixture.expectPersistedText(before, activeRevisionID: beforeRevision)
    }

    @Test func checkpointFailureAfterEditorMutationRestoresTextAndPreservesPriorUndo() throws {
        let fixture = try CreativeCommitFixture()
        defer { fixture.cleanup() }
        let initial = fixture.project.screenplayText
        let priorRange = (initial as NSString).range(of: "她等待。")
        try fixture.controller.applyCreativeReplacementTransaction(baseline: initial, range: priorRange,
            replacement: "她低头等待。", actionName: "作者上一笔", commit: {})
        _ = fixture.controller.flushEditing()
        try ProjectPersistenceStore.savePendingChanges(in: fixture.session.modelContext)
        let before = fixture.project.screenplayText
        let beforeScenes = fixture.workspace.sceneRecordsData
        let beforeRevision = fixture.episode.activeRevisionID
        let undoName = fixture.coordinator.screenplayUndoManager.undoActionName
        let prepared = try fixture.preparedChange(selected: "她低头等待。")
        let expected = try #require(prepared.resultTexts[fixture.episode.id])
        var checkpointCount = 0

        #expect(throws: CreativeCommitFailure.self) {
            try CreativeEditorCommit.apply(prepared, session: fixture.session, store: fixture.store,
                writeVersion: { session, text, title, source, metadata in
                    checkpointCount += 1
                    if checkpointCount == 2 {
                        #expect(fixture.view.string == expected)
                        #expect(session.project.screenplayText == expected)
                        throw CreativeCommitFailure.diskWrite
                    }
                    return try ScreenplayVersionStore.checkpoint(project: session.project,
                        workspace: session.workspace, text: text, title: title,
                        source: source, metadataRevision: metadata)
                })
        }
        #expect(checkpointCount == 2)
        #expect(fixture.view.string == before)
        #expect(fixture.project.screenplayText == before)
        #expect(fixture.episode.bodyText == before)
        #expect(fixture.workspace.sceneRecordsData == beforeScenes)
        #expect(fixture.episode.activeRevisionID == beforeRevision)
        #expect(fixture.coordinator.screenplayUndoManager.undoActionName == undoName)
        #expect(!fixture.coordinator.screenplayUndoManager.canRedo)

        WorkspaceEditCommandRouter.perform(selector: NSSelectorFromString("undo:"), firstResponder: fixture.view)
        _ = fixture.controller.flushEditing()
        #expect(fixture.view.string == initial)
        WorkspaceEditCommandRouter.perform(selector: NSSelectorFromString("redo:"), firstResponder: fixture.view)
        _ = fixture.controller.flushEditing()
        #expect(fixture.view.string == before)
        #expect(fixture.view.string != expected)
    }

    @Test func keepingAnInPlaceStrokeCarriesTrialElementsIntoOneNativeUndo() throws {
        let fixture = try CreativeCommitFixture()
        defer { fixture.cleanup() }
        let before = fixture.project.screenplayText
        let assignmentsBefore = fixture.workspace.documentElementAssignments
        let caret = (before as NSString).range(of: "等待").location
        let range = CreativeTextRange(try CreativeWritingScopePolicy.insertionRange(after: caret, in: before))
        let addition = "林乔\n我不走。\n"
        let prepared = try fixture.preparedInsertion(kind: .insertion, addition: addition, range: range)
        let choices = [
            ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character),
            ProposalElementChoice(offset: "林乔\n".utf16.count, elementStyleID: ScreenplayElementStyleID.dialogue),
        ]
        let expected = (before as NSString).replacingCharacters(in: range.nsRange, with: addition)
        #expect(try CreativeEditorCommit.apply(prepared, session: fixture.session, store: fixture.store,
                                               elementChoices: choices) == expected)
        let paragraphs = FountainParser.paragraphs(in: expected)
        let cue = try #require(paragraphs.first { $0.trimmedText == "林乔" })
        let line = try #require(paragraphs.first { $0.trimmedText == "我不走。" })
        let assigned = Dictionary(fixture.workspace.documentElementAssignments.map { ($0.paragraphIndex, $0.elementStyleID) },
                                  uniquingKeysWith: { _, new in new })
        #expect(assigned[cue.index] == ScreenplayElementStyleID.character)
        #expect(assigned[line.index] == ScreenplayElementStyleID.dialogue)
        #expect(fixture.coordinator.screenplayUndoManager.undoActionName == "留下试稿")

        WorkspaceEditCommandRouter.perform(selector: NSSelectorFromString("undo:"), firstResponder: fixture.view)
        _ = fixture.controller.flushEditing()
        #expect(fixture.view.string == before)
        #expect(fixture.workspace.documentElementAssignments == assignmentsBefore)
        #expect(!fixture.coordinator.screenplayUndoManager.canUndo)
    }

    @Test func explicitRoundUndoRestoresTheOriginalSceneRecords() throws {
        let fixture = try CreativeCommitFixture()
        defer { fixture.cleanup() }
        let before = fixture.project.screenplayText
        let beforeScenes = fixture.workspace.sceneRecordsData
        let prepared = try fixture.preparedChange()
        try CreativeEditorCommit.apply(prepared, session: fixture.session, store: fixture.store)
        let applied = try CreativeRevisionPolicy.finishAdoption(prepared.branch,
            currentDocuments: CreativeProjectSnapshot.capture(fixture.project))
        let reversal = try CreativeRevisionPolicy.prepareUndo(applied,
            currentDocuments: CreativeProjectSnapshot.capture(fixture.project))
        try CreativeEditorCommit.apply(reversal, session: fixture.session, store: fixture.store)
        #expect(fixture.view.string == before)
        #expect(fixture.workspace.sceneRecordsData == beforeScenes)
        let finished = try CreativeRevisionPolicy.finishUndo(reversal.branch,
            currentDocuments: CreativeProjectSnapshot.capture(fixture.project))
        #expect(finished.status == .reverted)
    }
}

private enum CreativeCommitFailure: Error { case diskWrite }

@MainActor
private final class CreativeCommitFixture {
    let container: ModelContainer
    let project: StoryProject
    let episode: StoryEpisode
    let workspace: ScreenplayWorkspaceState
    let controller: FountainEditorController
    let session: ScreenplayStudioSession
    let coordinator: FountainTextEditor.Coordinator
    let view: ScreenplayPaperTextView
    let store: LockedBundleStore

    init(text: String = "INT. ROOM - DAY\n\n她等待。\n\nEXT. ROAD - NIGHT\n\n尾声。") throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.autosaveEnabled = false
        let project = StoryProject(title: "共创事务测试")
        let episode = StoryEpisode(ordinal: 17, title: "测试第17集", bodyText: text)
        episode.project = project
        project.episodes = [episode]
        project.activeEpisodeID = episode.id
        project.screenplayText = text
        let workspace = ScreenplayWorkspaceState(projectID: episode.id)
        container.mainContext.insert(project)
        container.mainContext.insert(workspace)
        let controller = FountainEditorController()
        let session = ScreenplayStudioSession(project: project, workspace: workspace,
            modelContext: container.mainContext, editor: controller)
        let cursor = CreativeFixtureCursor()
        let editor = FountainTextEditor(text: Binding(get: { project.screenplayText }, set: {
                project.screenplayText = $0; episode.bodyText = $0
            }),
            paragraphAssignments: Binding(get: { workspace.documentElementAssignments }, set: { workspace.documentElementAssignments = $0 }),
            cursorContext: Binding(get: { cursor.value }, set: { cursor.value = $0 }),
            elementStyles: ScreenplayElementStyleDefinition.defaultStyles, controller: controller,
            focusSceneIndex: 0, studioSession: session)
        let coordinator = editor.makeCoordinator()
        let view = ScreenplayPaperTextView.makeTextKit2(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
        coordinator.textView = view
        view.string = text
        view.delegate = coordinator
        view.allowsUndo = true
        coordinator.screenplayUndoManager.groupsByEvent = false
        coordinator.lastRepresentedText = text
        coordinator.paragraphCache.replaceAll(text)
        coordinator.applyStyles()
        _ = workspace.reconcileScenes(FountainParser.scenes(in: text))
        let baseline = try ScreenplayVersionStore.checkpoint(project: project, workspace: workspace,
            text: text, title: "测试前原稿", source: "test")
        episode.activeRevisionID = baseline.id
        try ProjectPersistenceStore.savePendingChanges(in: container.mainContext)
        self.container = container; self.project = project; self.episode = episode
        self.workspace = workspace; self.controller = controller; self.session = session
        self.coordinator = coordinator; self.view = view
        self.store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    func preparedChange(selected: String = "她等待。") throws -> CreativePreparedChange {
        let sources = CreativeProjectSnapshot.capture(project, liveText: controller.flushEditing())
        let range = CreativeTextRange((project.screenplayText as NSString).range(of: selected))
        let intent = CreativeIntent(projectID: project.id, instruction: "让她主动设局",
            scope: [CreativeWriteScope(documentID: episode.id, range: range)])
        var branch = CreativeRevisionBranch(projectID: project.id, documentID: episode.id,
            sourceDocuments: sources, intent: intent)
        branch = try CreativeRevisionPolicy.beginGeneration(branch, requestText: intent.instruction)
        let changeSet = try CreativeRevisionPolicy.replacementChangeSet(intent: intent, sources: sources,
            documentID: episode.id, range: range, replacement: "她按下录音。\n\nINT. KITCHEN - NIGHT\n\n她把手机藏进杯子后。")
        branch = try CreativeRevisionPolicy.appendCandidate(branch, changeSet: changeSet, reply: "把等待改为主动行动。",
            source: .ai, requestID: try #require(branch.requestID))
        return try CreativeRevisionPolicy.prepareAdoption(branch, currentDocuments: sources)
    }

    func preparedInsertion(kind: CreativeWritingGoal.Kind, addition: String,
                           range explicitRange: CreativeTextRange? = nil) throws -> CreativePreparedChange {
        let sources = CreativeProjectSnapshot.capture(project, liveText: controller.flushEditing())
        let range = try explicitRange ?? CreativeTextRange(CreativeWritingScopePolicy.range(for: kind, in: project.screenplayText))
        let intent = CreativeIntent(projectID: project.id, instruction: "写到她决定追上声音的主人",
            scope: [CreativeWriteScope(documentID: episode.id, range: range)], writingGoal: .init(kind: kind))
        var branch = CreativeRevisionBranch(projectID: project.id, documentID: episode.id,
            sourceDocuments: sources, intent: intent)
        branch = try CreativeRevisionPolicy.beginGeneration(branch, requestText: intent.instruction)
        let changeSet = try CreativeRevisionPolicy.replacementChangeSet(intent: intent, sources: sources,
            documentID: episode.id, range: range, replacement: addition)
        branch = try CreativeRevisionPolicy.appendCandidate(branch, changeSet: changeSet, reply: "候选新正文。",
            source: .ai, requestID: try #require(branch.requestID))
        return try CreativeRevisionPolicy.prepareAdoption(branch, currentDocuments: sources)
    }

    func expectPersistedText(_ expected: String, activeRevisionID: UUID) throws {
        let readContext = ModelContext(container)
        readContext.autosaveEnabled = false
        let savedProject = try #require(try readContext.fetch(FetchDescriptor<StoryProject>()).first { $0.id == project.id })
        let savedEpisode = try #require(try readContext.fetch(FetchDescriptor<StoryEpisode>()).first { $0.id == episode.id })
        #expect(savedProject.screenplayText.utf16.elementsEqual(expected.utf16))
        #expect(savedEpisode.bodyText.utf16.elementsEqual(expected.utf16))
        #expect(savedEpisode.activeRevisionID == activeRevisionID)
        let manifest = try #require(try ScreenplayVersionStore.loadManifests(projectID: workspace.projectID)
            .first { $0.id == activeRevisionID })
        let persistedVersion = try ScreenplayVersionStore.loadRevision(manifest, projectID: workspace.projectID)
        #expect(persistedVersion.fountainText.utf16.elementsEqual(expected.utf16))
    }

    func cleanup() {
        coordinator.cancelDeferredWork()
        try? FileManager.default.removeItem(at: store.root)
        if let directory = try? ScreenplayVersionStore.root(for: workspace.projectID) {
            try? FileManager.default.removeItem(at: directory)
        }
    }
}

@MainActor
private final class CreativeFixtureCursor {
    var value = FountainCursorContext.action
}
