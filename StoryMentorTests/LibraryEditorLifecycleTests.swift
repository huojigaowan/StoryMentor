import AppKit
import Observation
import Synchronization
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct LibraryEditorLifecycleTests {
    @Test func creationDefersTextInputClientUntilAfterSwiftUITransaction() async throws {
        let session = LibraryEditorSession()
        let editor = makeEditor(session: session)
        let coordinator = editor.makeCoordinator()
        let scroll = editor.makeEditorView(coordinator: coordinator)
        defer { coordinator.close() }

        // The captured stack reentered AttributeGraph from setEditable during
        // makeNSView, before the deferred delegate/session attachment even ran.
        // Requiring an empty host detects that path without depending on the
        // machine's selected input source or an IME XPC reply's timing.
        #expect(scroll.documentView == nil,
                "Creating/configuring an NSTextView inside makeNSView can pump the IME run loop.")
        #expect(session.textView == nil)
        await settle()
        let view = try #require(scroll.documentView as? LibraryTextView)
        #expect(session.textView === view)
        #expect(view.isEditable)
        #expect(view.delegate === coordinator)
        #expect(view.string == "# 中文文稿\n待清空的内容。")
    }

    @Test func creationDoesNotPublishSessionStateInsideSwiftUIUpdate() async throws {
        let session = LibraryEditorSession()
        let editor = makeEditor(session: session)
        let coordinator = editor.makeCoordinator()
        let changed = Mutex(false)
        withObservationTracking {
            _ = session.statistics
            _ = session.context
        } onChange: {
            changed.withLock { $0 = true }
        }
        let scroll = editor.makeEditorView(coordinator: coordinator)
        defer { coordinator.close() }
        #expect(!changed.withLock { $0 }, "makeNSView must not invalidate its enclosing SwiftUI graph.")
        #expect(scroll.documentView == nil)
        await settle()
        let view = try #require(scroll.documentView as? LibraryTextView)
        #expect(view.string == "# 中文文稿\n待清空的内容。")
        #expect(session.textView === view)
        #expect(session.statistics.characters > 0)
    }

    @Test func clearingFromAnotherPaneDoesNotMutateTextInsideSwiftUIUpdate() async throws {
        let session = LibraryEditorSession()
        let sync = LibraryEditorSync()
        var editor = makeEditor(session: session, sync: sync)
        let coordinator = editor.makeCoordinator()
        let scroll = editor.makeEditorView(coordinator: coordinator)
        defer { coordinator.close() }
        await settle()
        let view = try #require(scroll.documentView as? LibraryTextView)
        let sheetID = try #require(editor.segments.first?.sheetID)
        sync.publish("", sheet: sheetID, origin: UUID())
        editor.externalChanges = [sheetID: try #require(sync.latest(for: sheetID))]
        editor.updateEditorView(coordinator: coordinator)
        #expect(view.string == "# 中文文稿\n待清空的内容。",
                "TextKit selection/IME work must wait until updateNSView has returned.")
        await settle()
        #expect(view.string.isEmpty)
        #expect(session.statistics.characters == 0)
    }

    @Test func deferredCreationUsesLatestEditabilityAndSiblingText() async throws {
        let session = LibraryEditorSession()
        let sync = LibraryEditorSync()
        let initial = makeEditor(session: session, sync: sync)
        let coordinator = initial.makeCoordinator()
        let scroll = initial.makeEditorView(coordinator: coordinator)
        defer { coordinator.close() }
        let sheetID = try #require(initial.segments.first?.sheetID)
        sync.publish("另一个窗格刚提交的文字", sheet: sheetID, origin: UUID())
        let latest = LibraryTextEditor(
            segments: initial.segments, style: initial.style, isEditable: false,
            session: session, sync: sync, linkTitles: { _ in [] },
            onPublish: { _, _, _ in }, onFocus: {}, onOpenLink: { _ in })
        latest.updateEditorView(coordinator: coordinator)
        #expect(scroll.documentView == nil)
        await settle()
        let view = try #require(session.textView)
        #expect(!view.isEditable)
        #expect(view.string == "另一个窗格刚提交的文字")
    }

    @Test func dismantlingBeforeDeferredAttachmentCannotReattachOrPublish() async {
        var publications = 0
        let session = LibraryEditorSession()
        var editor = makeEditor(session: session)
        // The production callback is immutable; construct a second editor with a recording callback.
        editor = LibraryTextEditor(segments: editor.segments, style: editor.style, isEditable: true,
                                   session: session, sync: editor.sync, linkTitles: { _ in [] },
                                   onPublish: { _, _, _ in publications += 1 }, onFocus: {}, onOpenLink: { _ in })
        let coordinator = editor.makeCoordinator()
        let scroll = editor.makeEditorView(coordinator: coordinator)
        LibraryTextEditor.dismantleNSView(scroll, coordinator: coordinator)
        await settle()
        #expect(session.textView == nil)
        #expect(scroll.documentView == nil, "A removed host must never create a text input client.")
        #expect(publications == 0)
    }

    @Test func queuedUpdatesCoalesceAndClosingCannotRestoreStaleText() async throws {
        let session = LibraryEditorSession()
        let sync = LibraryEditorSync()
        var publications: [String] = []
        let base = makeEditor(session: session, sync: sync)
        var editor = LibraryTextEditor(
            segments: base.segments, style: base.style, isEditable: true,
            session: session, sync: sync, linkTitles: { _ in [] },
            onPublish: { _, text, _ in publications.append(text) }, onFocus: {}, onOpenLink: { _ in })
        let coordinator = editor.makeCoordinator()
        let scroll = editor.makeEditorView(coordinator: coordinator)
        await settle()
        let view = try #require(scroll.documentView as? LibraryTextView)
        let sheetID = try #require(editor.segments.first?.sheetID)
        for text in ["第一次修改", "最后一次修改"] {
            sync.publish(text, sheet: sheetID, origin: UUID())
            editor.externalChanges = [sheetID: try #require(sync.latest(for: sheetID))]
            editor.updateEditorView(coordinator: coordinator)
        }
        await settle()
        #expect(view.string == "最后一次修改")
        sync.publish("", sheet: sheetID, origin: UUID())
        editor.externalChanges = [sheetID: try #require(sync.latest(for: sheetID))]
        editor.updateEditorView(coordinator: coordinator)
        coordinator.close() // Close before the deferred update can run.
        await settle()
        #expect(publications == [""])
        #expect(session.textView == nil)
    }

    @Test func replacingEditorInSameSessionIgnoresOldDeferredWork() async throws {
        let session = LibraryEditorSession()
        let old = makeEditor(session: session)
        let oldCoordinator = old.makeCoordinator()
        let oldScroll = old.makeEditorView(coordinator: oldCoordinator)
        await settle()
        old.updateEditorView(coordinator: oldCoordinator)
        let replacement = makeEditor(session: session)
        let coordinator = replacement.makeCoordinator()
        let scroll = replacement.makeEditorView(coordinator: coordinator)
        defer { coordinator.close() }
        LibraryTextEditor.dismantleNSView(oldScroll, coordinator: oldCoordinator)
        await settle()
        #expect(session.textView === scroll.documentView)
        #expect(session.statistics.characters > 0)
    }

    /// As in Ulysses the marks stay where they are: the caret coming to a
    /// line does not set it again, so a click lands where it was aimed.
    @Test func caretMovesThroughMarksWithoutSettingLinesAgainOrAddingUndoEdits() async throws {
        let session = LibraryEditorSession()
        let editor = makeEditor(session: session)
        let coordinator = editor.makeCoordinator()
        let scroll = editor.makeEditorView(coordinator: coordinator)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = scroll
        defer { coordinator.close(); window.contentView = nil }
        await settle()
        let view = try #require(session.textView)
        let renderer = try #require(view.objectRenderer)
        let storage = try #require(view.textStorage)
        let original = view.string
        let first = (original as NSString).lineRange(for: NSRange(location: 0, length: 0))
        window.makeFirstResponder(view)
        for location in [0, 1, 3, NSMaxRange(first) + 1] {
            view.setSelectedRange(NSRange(location: location, length: 0))
            #expect(view.selectedRange() == NSRange(location: location, length: 0))
            #expect(renderer.projectedParagraph(in: storage, range: first) == nil)
        }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(view.string == original)
        #expect(view.undoManager?.canUndo == false)
    }

    private func makeEditor(session: LibraryEditorSession, sync: LibraryEditorSync = LibraryEditorSync()) -> LibraryTextEditor {
        LibraryTextEditor(
            segments: [.init(sheetID: UUID(), text: "# 中文文稿\n待清空的内容。")],
            style: LibraryTextStyle(theme: .d26, isDark: false, fontName: "", fontSize: 15,
                                    lineHeight: 1.5, paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 70),
            isEditable: true, session: session, sync: sync, linkTitles: { _ in [] },
            onPublish: { _, _, _ in }, onFocus: {}, onOpenLink: { _ in })
    }

    private func settle() async {
        try? await Task.sleep(for: .milliseconds(100))
    }
}
