import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct LibraryPaneCloseTests {
    @Test func closingRightPaneImmediatelyAfterTypingPreservesLatestText() async throws {
        try await closeImmediatelyAfterTyping(axis: .horizontal)
    }

    @Test func closingBottomPaneImmediatelyAfterTypingPreservesLatestText() async throws {
        try await closeImmediatelyAfterTyping(axis: .vertical)
    }

    @Test(arguments: [LibrarySplitAxis.horizontal, .vertical], [false, true])
    func closingSecondPaneInWorkspaceAfterChangingSelection(
        axis: LibrarySplitAxis, showsDifferentSheet: Bool
    ) async throws {
        let host = try PaneCloseHarness(fullWorkspace: true)
        defer { host.close() }
        await host.settle()
        let layout = host.model.layout
        let first = layout.activeTab
        let other = LibrarySheet(text: "# 另一篇文稿\n不同的正文")
        host.container.mainContext.insert(other)
        try host.container.mainContext.save()
        let survivingEditor = try #require(first.session.textView)
        for _ in 0..<5 {
            let second = layout.split(layout.activeGroup, axis: axis,
                                      content: showsDifferentSheet ? .sheets([other.id]) : nil)
            await host.settle()
            let editor = try #require(second.session.textView)
            #expect(host.window.makeFirstResponder(editor))
            editor.setSelectedRange(NSRange(location: 0, length: 5))
            await host.settle()
            #expect(host.pressCloseButton(at: 1))
            await host.settle()
            #expect(layout.groups.count == 1)
            #expect(layout.activeTab.id == first.id)
            #expect(first.session.textView === survivingEditor)
            #expect(first.session.textView?.string == host.sheet.text)
        }
    }

    @Test func closingSecondPaneDuringCompositionCommitsBeforeRemovingEditor() async throws {
        let host = try PaneCloseHarness(fullWorkspace: true)
        defer { host.close() }
        await host.settle()
        let layout = host.model.layout
        let first = layout.activeTab
        let second = layout.split(layout.activeGroup, axis: .horizontal)
        await host.settle()
        let editor = try #require(second.session.textView)
        #expect(host.window.makeFirstResponder(editor))
        editor.setMarkedText("关闭前的中文", selectedRange: NSRange(location: 6, length: 0),
                             replacementRange: NSRange(location: 0, length: 0))
        let expected = editor.string
        #expect(host.pressCloseButton(at: 1))
        // The input method's pending text must survive closing the pane.
        #expect(!editor.hasMarkedText())
        #expect(host.sheet.text == expected)
        await host.settle()
        #expect(first.session.textView?.string == expected)
    }

    @Test(arguments: [LibrarySplitAxis.horizontal, .vertical])
    func clearingSecondPaneThenClosingAndSwitchingDocuments(axis: LibrarySplitAxis) async throws {
        let host = try PaneCloseHarness(fullWorkspace: true)
        defer { host.close() }
        await host.settle()
        let layout = host.model.layout
        let first = layout.activeTab
        let survivor = try #require(first.session.textView)
        let other = LibrarySheet(text: "# 世界之语\n另一篇中文正文。")
        host.container.mainContext.insert(other)
        try host.container.mainContext.save()
        let second = layout.split(layout.activeGroup, axis: axis)
        await host.settle()
        let editor = try #require(second.session.textView)
        #expect(host.window.makeFirstResponder(editor))
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        #expect(editor.string.isEmpty)
        // Press the actual tab's × before the publish debounce fires.
        #expect(host.pressCloseButton(at: 1))
        await host.settle()
        #expect(layout.groups.count == 1)
        #expect(first.session.textView === survivor)
        #expect(survivor.string.isEmpty)
        #expect(host.sheet.text.isEmpty)
        // This matches the captured stack: an empty old editor and a newly
        // created editor containing another sheet, in the same session.
        host.model.sheetSelection = [other.id]
        await host.settle()
        let replacement = try #require(first.session.textView)
        #expect(replacement !== survivor)
        #expect(replacement.string == other.text)
        #expect(host.window.makeFirstResponder(replacement))
        replacement.insertText("继续写作", replacementRange: NSRange(location: NSNotFound, length: 0))
        first.session.publishNow()
        #expect(other.text.contains("继续写作"))
        host.model.sheetSelection = [host.sheet.id]
        await host.settle()
        #expect(first.session.textView?.string == "")
        #expect(host.sheet.text.isEmpty, "The dismantled editor must not restore deleted text.")
    }

    @Test(arguments: [LibrarySplitAxis.horizontal, .vertical])
    func newDocumentTypingThenSelectingAnotherSheetAndClosingSplit(axis: LibrarySplitAxis) async throws {
        let host = try PaneCloseHarness(fullWorkspace: true)
        defer { host.close() }
        await host.settle()
        let layout = host.model.layout
        let first = layout.activeTab
        let draft = LibrarySheet(text: "")
        host.container.mainContext.insert(draft)
        try host.container.mainContext.save()
        host.model.sheetSelection = [draft.id]
        await host.settle()
        let editor = try #require(first.session.textView)
        #expect(host.window.makeFirstResponder(editor))
        editor.insertText("从小说读者如何转化成编剧作者？",
                          replacementRange: NSRange(location: 0, length: 0))
        let expected = editor.string

        // Switch through the same selection binding as the outside sheet list,
        // before the editor's publication debounce has fired.
        host.model.sheetSelection = [host.sheet.id]
        await host.settle()
        #expect(draft.text == expected)
        #expect(first.session.textView?.string == host.sheet.text)
        host.model.sheetSelection = [draft.id]
        await host.settle()
        let survivor = try #require(first.session.textView)
        #expect(survivor.string == expected)

        let second = layout.split(layout.activeGroup, axis: axis)
        await host.settle()
        let closingEditor = try #require(second.session.textView)
        #expect(host.window.makeFirstResponder(closingEditor))
        closingEditor.insertText("继续写作", replacementRange: NSRange(location: 0, length: 0))
        let finalText = closingEditor.string
        #expect(host.pressCloseButton(at: 1))
        await host.settle()
        #expect(layout.groups.count == 1)
        #expect(first.session.textView === survivor)
        #expect(survivor.string == finalText)
        #expect(draft.text == finalText)
        #expect(host.window.makeFirstResponder(survivor))
        survivor.insertText("仍可编辑", replacementRange: NSRange(location: 0, length: 0))
        first.session.publishNow()
        #expect(draft.text == survivor.string)
    }

    private func closeImmediatelyAfterTyping(axis: LibrarySplitAxis) async throws {
        let host = try PaneCloseHarness()
        defer { host.close() }
        await host.settle()
        let layout = host.model.layout
        let first = layout.activeTab
        let second = layout.split(layout.activeGroup, axis: axis)
        await host.settle()
        let editor = try #require(second.session.textView)
        #expect(host.window.makeFirstResponder(editor))
        editor.insertText("关闭前刚输入", replacementRange: NSRange(location: 0, length: 0))
        let expected = editor.string
        // Close before the 300 ms publish debounce or the sibling's next update.
        #expect(host.pressCloseButton(at: 1))
        await host.settle()
        #expect(layout.activeTab.id == first.id)
        #expect(host.sheet.text == expected)
        #expect(first.session.textView?.string == expected)
        try await Task.sleep(for: .milliseconds(400))
        #expect(host.sheet.text == expected, "A dismantled editor must not write stale text back.")
    }

    @Test func collapsingNestedSplitKeepsBothSurvivingEditorsAndGeometry() async throws {
        let host = try PaneCloseHarness()
        defer { host.close() }
        await host.settle()
        let layout = host.model.layout
        let first = layout.activeTab
        let second = layout.split(layout.activeGroup, axis: .horizontal)
        let third = layout.split(layout.activeGroup, axis: .vertical)
        await host.settle()
        let firstEditor = try #require(first.session.textView)
        let secondEditor = try #require(second.session.textView)
        layout.close(third)
        await host.settle()
        #expect(layout.tabs.map(\.id) == [first.id, second.id])
        #expect(first.session.textView === firstEditor)
        #expect(second.session.textView === secondEditor)
        let geometry = LibraryPaneGeometry(root: layout.root, size: CGSize(width: 1001, height: 700))
        #expect(geometry.panes.map(\.frame) == [
            CGRect(x: 0, y: 0, width: 500, height: 700),
            CGRect(x: 501, y: 0, width: 500, height: 700)
        ])
        #expect(geometry.dividers.count == 1)
        #expect(geometry.dividers.first?.room == 1000)
    }

    @Test(arguments: [LibrarySplitAxis.horizontal, .vertical])
    func closingSecondPaneKeepsSurvivingEditorAndItsUndoHistory(axis: LibrarySplitAxis) async throws {
        let host = try PaneCloseHarness()
        defer { host.close() }
        await host.settle()
        let layout = host.model.layout
        let first = layout.activeTab
        let second = layout.split(layout.activeGroup, axis: axis)
        await host.settle()
        let survivingEditor = try #require(first.session.textView)
        let closingEditor = try #require(second.session.textView)
        #expect(host.window.makeFirstResponder(survivingEditor))
        let undo = try #require(survivingEditor.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        survivingEditor.insertText("保留窗格的修改", replacementRange: NSRange(location: 0, length: 0))
        undo.endUndoGrouping()
        first.session.publishNow()
        await host.settle()
        let expected = survivingEditor.string
        #expect(closingEditor.string == expected)
        #expect(host.window.makeFirstResponder(closingEditor))
        #expect(host.pressCloseButton(at: 1))
        await host.settle()
        #expect(layout.groups.count == 1)
        #expect(layout.activeTab.id == first.id)
        #expect(first.session.textView === survivingEditor,
                "Collapsing a split must not dismantle and recreate the surviving editor.")
        #expect(first.session.textView?.string == expected)
        #expect(host.sheet.text == expected)
        #expect(first.session.textView?.undoManager === undo)
        #expect(undo.canUndo)
        undo.undo()
        #expect(survivingEditor.string == PaneCloseHarness.initialText)
    }
}

@MainActor
private final class PaneCloseHarness {
    static let initialText = "***关闭分屏回归***\n正文内容。\n**#**"
    let model = LibraryWorkspaceModel()
    let sheet = LibrarySheet(text: initialText)
    let container: ModelContainer
    let window: NSWindow
    private let previousAccessibilityState: Any?
    private static let enhancedAccessibility = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")

    init(fullWorkspace: Bool = false) throws {
        container = try LibraryStore.makeContainer(inMemory: true)
        container.mainContext.insert(sheet)
        // Start with a single tab without changing persisted workspace preferences.
        for tab in model.layout.tabs { model.layout.close(tab) }
        model.layout.open(.sheets([sheet.id]))
        previousAccessibilityState = NSApp.accessibilityAttributeValue(Self.enhancedAccessibility)
        NSApp.accessibilitySetValue(true, forAttribute: Self.enhancedAccessibility)
        if fullWorkspace {
            window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 1700, height: 900),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        } else {
            let panel = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 1000, height: 700),
                                styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.becomesKeyOnlyIfNeeded = false
            window = panel
        }
        window.isReleasedWhenClosed = false
        if fullWorkspace {
            model.sidebarSelection = .allNotes
            model.sheetSelection = [sheet.id]
            window.contentView = NSHostingView(rootView: LibraryWorkspaceView(
                model: model, screenplayProjects: [], onOpenScreenplay: { _ in },
                onNewScreenplay: {}, onDeleteScreenplay: { _ in }, onShowScreenplay: {})
                .environment(AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
                    baseURL: URL(string: "https://example.invalid")!, model: "test", thinkingEnabled: false)))
                .modelContainer(container))
        } else {
            window.contentView = NSHostingView(rootView: PaneCloseRoot(model: model, sheet: sheet)
                .modelContainer(container))
        }
        window.makeKeyAndOrderFront(nil)
    }

    func settle() async {
        window.contentView?.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(200))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    func pressCloseButton(at index: Int) -> Bool {
        var queue: [Any] = [window.contentView as Any]
        var visited = Set<ObjectIdentifier>()
        var buttons: [NSObject] = []
        while !queue.isEmpty {
            guard let node = queue.removeFirst() as? NSObject,
                  visited.insert(ObjectIdentifier(node)).inserted else { continue }
            let element: AnyObject = node
            if element.accessibilityRole?() == .button,
               element.accessibilityIdentifier?() == "xmark" {
                buttons.append(node)
            }
            if let children = element.accessibilityChildren?() { queue.append(contentsOf: children) }
            if let view = node as? NSView { queue.append(contentsOf: view.subviews) }
        }
        guard buttons.indices.contains(index) else { return false }
        let button: AnyObject = buttons[index]
        return button.accessibilityPerformPress?() ?? false
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
        window.close()
        NSApp.accessibilitySetValue(previousAccessibilityState ?? false, forAttribute: Self.enhancedAccessibility)
    }
}

private struct PaneCloseRoot: View {
    let model: LibraryWorkspaceModel
    let sheet: LibrarySheet

    var body: some View {
        LibraryEditorArea(context: LibraryPaneContext(
            model: model, sheetsByID: [sheet.id: sheet],
            style: LibraryTextStyle(theme: .d26, isDark: false, fontName: "", fontSize: 15,
                                    lineHeight: 1.5, paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 70),
            options: LibraryEditorOptions(), showsCounter: true, showsMarkupBar: true,
            attachments: .none, linkTitles: { _ in [] }, onOpenLink: { _ in },
            onOpenSheet: { _, _ in }, onCommand: { _ in }))
    }
}
