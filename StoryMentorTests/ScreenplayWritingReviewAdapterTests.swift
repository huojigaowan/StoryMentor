import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
struct ScreenplayWritingReviewAdapterTests {
    @Test func adoptsOnlyExactLiveTextAndNativeUndoRestoresTheOriginal() throws {
        let fixture = try ScreenplayReviewFixture()
        defer { fixture.coordinator.cancelDeferredWork() }
        let before = fixture.view.string
        let capture = try ScreenplayWritingReviewAdapter.capture(reference: fixture.reference, session: fixture.session)
        let range = CreativeTextRange((before as NSString).range(of: "的的"))
        try ScreenplayWritingReviewAdapter.apply(captured: capture, range: range, replacement: "的", session: fixture.session)
        #expect(fixture.project.screenplayText == "INT. ROOM - DAY\n\n她的猫🔥。")
        #expect(fixture.view.string == fixture.project.screenplayText)
        #expect(fixture.coordinator.screenplayUndoManager.undoActionName == "采用校对建议")
        fixture.coordinator.screenplayUndoManager.undo()
        _ = fixture.controller.flushEditing()
        #expect(fixture.project.screenplayText == before)
        #expect(fixture.view.string == before)
        fixture.coordinator.screenplayUndoManager.redo()
        _ = fixture.controller.flushEditing()
        #expect(fixture.project.screenplayText == "INT. ROOM - DAY\n\n她的猫🔥。")
    }

    @Test func changedSourceAndSwitchedEpisodeNeverReceiveASuggestion() throws {
        let fixture = try ScreenplayReviewFixture()
        defer { fixture.coordinator.cancelDeferredWork() }
        let capture = try ScreenplayWritingReviewAdapter.capture(reference: fixture.reference, session: fixture.session)
        let range = CreativeTextRange((capture.snapshot.text as NSString).range(of: "的的"))
        fixture.appendAuthorText("作者新写。")
        let edited = fixture.view.string
        #expect(throws: (any Error).self) {
            try ScreenplayWritingReviewAdapter.apply(captured: capture, range: range, replacement: "的", session: fixture.session)
        }
        #expect(fixture.view.string == edited)
        fixture.project.activeEpisodeID = UUID()
        #expect(throws: (any Error).self) {
            try ScreenplayWritingReviewAdapter.capture(reference: fixture.reference, session: fixture.session)
        }
    }

    @Test func failedPersistenceRestoresEditorAndKeepsAnEarlierUndoAction() throws {
        let fixture = try ScreenplayReviewFixture()
        defer { fixture.coordinator.cancelDeferredWork() }
        fixture.appendAuthorText("作者新写。")
        let before = fixture.view.string
        let undoTitle = fixture.coordinator.screenplayUndoManager.undoActionName
        let unrelated = StoryProject(title: "另一个项目")
        fixture.session.modelContext.insert(unrelated)
        let capture = try ScreenplayWritingReviewAdapter.capture(reference: fixture.reference, session: fixture.session)
        let range = CreativeTextRange((before as NSString).range(of: "的的"))
        #expect(throws: (any Error).self) {
            try ScreenplayWritingReviewAdapter.apply(captured: capture, range: range, replacement: "的", session: fixture.session,
                save: { unrelated.title = "另一个窗口的新名字"; throw CocoaError(.fileWriteUnknown) })
        }
        #expect(fixture.view.string == before)
        #expect(fixture.project.screenplayText == before)
        #expect(fixture.coordinator.screenplayUndoManager.undoActionName == undoTitle)
        #expect(unrelated.title == "另一个窗口的新名字")
        fixture.coordinator.screenplayUndoManager.undo()
        _ = fixture.controller.flushEditing()
        #expect(fixture.view.string == "INT. ROOM - DAY\n\n她的的猫🔥。")
    }
}

@MainActor
private final class ScreenplayReviewFixture {
    final class Cursor { var value = FountainCursorContext.action }
    let container: ModelContainer
    let project: StoryProject
    let reference: UnifiedDocumentReference
    let session: ScreenplayStudioSession
    let controller = FountainEditorController()
    let coordinator: FountainTextEditor.Coordinator
    let view = ScreenplayPaperTextView.makeTextKit2(frame: NSRect(x: 0, y: 0, width: 612, height: 792))

    init() throws {
        container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        container.mainContext.autosaveEnabled = false
        let project = StoryProject(title: "校对原生事务")
        self.project = project
        container.mainContext.insert(project)
        let episode = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: container.mainContext)
        project.screenplayText = "INT. ROOM - DAY\n\n她的的猫🔥。"; episode.bodyText = project.screenplayText
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: container.mainContext)
        reference = UnifiedDocumentReference(kind: .screenplayEpisode, documentID: episode.id, projectID: project.id)
        session = ScreenplayStudioSession(project: project, workspace: state, modelContext: container.mainContext, editor: controller)
        let cursor = Cursor()
        let editor = FountainTextEditor(text: Binding(get: { project.screenplayText }, set: {
            project.screenplayText = $0; episode.bodyText = $0
        }), paragraphAssignments: Binding(get: { state.documentElementAssignments }, set: { state.documentElementAssignments = $0 }),
            cursorContext: Binding(get: { cursor.value }, set: { cursor.value = $0 }), elementStyles: state.elementStyles,
            controller: controller, focusSceneIndex: 0, studioSession: session)
        coordinator = editor.makeCoordinator()
        coordinator.textView = view
        view.string = project.screenplayText; view.delegate = coordinator; view.allowsUndo = true
        coordinator.screenplayUndoManager.groupsByEvent = false
        coordinator.lastRepresentedText = project.screenplayText
        coordinator.paragraphCache.replaceAll(project.screenplayText)
        coordinator.applyStyles()
        try container.mainContext.save()
    }

    func appendAuthorText(_ text: String) {
        // This fixture disables event grouping to make undo assertions
        // deterministic. An ordinary author event therefore needs its group.
        coordinator.screenplayUndoManager.beginUndoGrouping()
        controller.replaceRange(NSRange(location: view.string.utf16.count, length: 0), with: text)
        coordinator.screenplayUndoManager.endUndoGrouping()
    }
}
