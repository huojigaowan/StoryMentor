import AppKit
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct FountainEditorLifecycleTests {
    @Test func creatingTrialEditorDoesNotPublishDuringMakeNSView() async throws {
        let state = CursorState()
        let editor = makeEditor(state: state)
        let coordinator = editor.makeCoordinator()
        let scroll = editor.makeEditorView(coordinator: coordinator)
        defer { FountainTextEditor.dismantleNSView(scroll, coordinator: coordinator) }

        // makeNSView runs inside SwiftUI's graph update. Neither the binding
        // nor the observable toolbar controller may be written in that pass.
        #expect(state.writes.isEmpty)
        #expect(editor.controller.currentElementID == ScreenplayElementStyleID.action)
        #expect(editor.controller.selectedRange == NSRange(location: 0, length: 0))
        #expect(editor.controller.inputHint == "就绪")
        await drainPublications()
        #expect(!state.writes.isEmpty)
        #expect(state.cursor.elementID == ScreenplayElementStyleID.dialogue)
        #expect(editor.controller.currentElementID == state.cursor.elementID)
    }

    @Test func queuedCreationCannotOverwriteANewerCaretMove() async throws {
        let state = CursorState()
        let editor = makeEditor(state: state)
        let coordinator = editor.makeCoordinator()
        let scroll = editor.makeEditorView(coordinator: coordinator)
        defer { FountainTextEditor.dismantleNSView(scroll, coordinator: coordinator) }
        let paper = try #require(scroll.documentView as? NSTextView)
        let selection = NSRange(location: 0, length: 0)
        paper.setSelectedRange(selection)
        coordinator.updateCurrentElement()
        #expect(state.cursor.selectedRange == selection)
        let writesBeforeDrain = state.writes.count
        await drainPublications()
        #expect(state.cursor.selectedRange == selection)
        #expect(state.writes.count == writesBeforeDrain)
    }

    @Test func removedTrialCannotPublishIntoItsReplacement() async throws {
        let state = CursorState()
        let controller = FountainEditorController()
        let oldEditor = makeEditor(state: state, controller: controller)
        let oldCoordinator = oldEditor.makeCoordinator()
        let oldScroll = oldEditor.makeEditorView(coordinator: oldCoordinator)
        // Queue a callback just as an update immediately before replacing the
        // projection's bufferID does. Keep the old coordinator alive deliberately.
        oldCoordinator.isInsideRepresentableUpdate = true
        let oldPaper = try #require(oldScroll.documentView as? NSTextView)
        oldPaper.setSelectedRange(NSRange(location: (oldPaper.string as NSString).length, length: 0))
        oldCoordinator.updateCurrentElement()
        oldCoordinator.isInsideRepresentableUpdate = false

        let replacement = makeEditor(state: state, controller: controller, text: "EXT. ROAD - NIGHT\n新的试稿。")
        let newCoordinator = replacement.makeCoordinator()
        let newScroll = replacement.makeEditorView(coordinator: newCoordinator)
        defer { FountainTextEditor.dismantleNSView(newScroll, coordinator: newCoordinator) }
        FountainTextEditor.dismantleNSView(oldScroll, coordinator: oldCoordinator)
        state.writes.removeAll()
        await drainPublications()
        #expect(!state.writes.contains { $0.selectedRange.location == (oldPaper.string as NSString).length })
        #expect(state.cursor.selectedRange.location == "EXT. ROAD - NIGHT\n新的试稿。".utf16.count)
        // Tearing down the old editor must leave the new controller attached.
        #expect(controller.flushEditing() == "EXT. ROAD - NIGHT\n新的试稿。")
    }

    private func makeEditor(
        state: CursorState,
        controller: FountainEditorController = FountainEditorController(),
        text: String = "INT. ROOM - DAY\n\n恶魔\n你一个人读不完。"
    ) -> FountainTextEditor {
        FountainTextEditor(
            text: .constant(text),
            paragraphAssignments: .constant([]),
            cursorContext: Binding(get: { state.cursor }, set: {
                state.cursor = $0
                state.writes.append($0)
            }),
            elementStyles: ScreenplayElementStyleDefinition.defaultStyles,
            controller: controller,
            focusSceneIndex: -1,
            proposalFrame: ProposalEditingFrame(prefixUTF16: 0, suffixUTF16: 0, original: text)
        )
    }

    private func drainPublications() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private final class CursorState {
        var cursor = FountainCursorContext.action
        var writes: [FountainCursorContext] = []
    }
}
