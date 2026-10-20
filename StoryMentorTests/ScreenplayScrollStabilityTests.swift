import AppKit
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
struct ScreenplayScrollStabilityTests {
    /// Final Draft: Space never takes a SmartType suggestion.
    @Test func spaceTypesASpaceWhileASuggestionShows() {
        let harness = PaperHarness()
        harness.paper.string = "沈"
        harness.paper.setSelectedRange(NSRange(location: 1, length: 0))
        harness.paper.ghostSuffix = "清晏"
        harness.paper.insertText(" ", replacementRange: harness.paper.selectedRange())
        #expect(harness.paper.string == "沈 ")
        harness.window.close()
    }

    @Test func ordinarySpaceStillInsertsIntoTheEditor() throws {
        let harness = PaperHarness()
        harness.paper.string = "动作"
        harness.paper.setSelectedRange(NSRange(location: 2, length: 0))
        harness.paper.ghostSuffix = ""
        // A borderless test window cannot participate in AppKit's live input
        // manager, so exercise the same ordinary insertion path that keyDown
        // delegates to when no completion is present.
        harness.paper.insertText(" ", replacementRange: harness.paper.selectedRange())
        #expect(harness.paper.string == "动作 ")
        harness.window.close()
    }

    @Test(arguments: [1.0, 1.5], [false, true])
    func acceptingACharacterWithLiveFormattingKeepsTheViewport(zoom: Double, shortDrama: Bool) async throws {
        let prefix = String(repeating: "!走廊里传来脚步声，他停下来望向门口。\n\n", count: 100)
        let suffix = String(repeating: "!远处传来汽笛声。\n\n", count: 30)
        let text = prefix + "\n\n" + suffix
        let harness = PaperHarness()
        let fixture = LiveFormattingFixture(harness: harness, text: text, zoom: zoom, shortDrama: shortDrama)
        let caret = prefix.utf16.count
        harness.paper.setSelectedRange(NSRange(location: caret, length: 0))
        // ⌘3, then type the start of a known name: SmartType offers it.
        fixture.coordinator.applyElement(ScreenplayElementStyleID.character)
        harness.paper.insertText("沈", replacementRange: harness.paper.selectedRange())
        #expect(fixture.coordinator.highlightedSmartTypeSuggestion == "沈清晏")
        #expect(harness.paper.ghostSuffix == "清晏")
        // The first layout pass resizes the TextKit 2 container to the paper
        // width, which discards any layout forced before it. Settle that pass
        // first, then force the document layout and scroll.
        harness.paper.layoutSubtreeIfNeeded()
        ScreenplayTextLayoutGeometry.ensureDocumentLayout(in: harness.paper)
        harness.paper.layoutSubtreeIfNeeded()
        harness.paper.scrollRangeToVisible(harness.paper.selectedRange())
        let before = harness.originY
        #expect(before > 800)

        // Tab takes the suggestion, as in Final Draft, and must not scroll.
        harness.paper.doCommand(by: #selector(NSResponder.insertTab(_:)))
        fixture.coordinator.applyStyles() // Binding publication can trigger a deferred full restyle.
        try await Task.sleep(for: .milliseconds(1100))
        harness.paper.layoutSubtreeIfNeeded()

        #expect(harness.paper.string == prefix + "沈清晏\n\n" + suffix)
        #expect(harness.paper.selectedRange() == NSRange(location: caret + 3, length: 0))
        #expect(harness.paper.ghostSuffix.isEmpty)
        #expect(abs(harness.originY - before) < 2)
        #expect(harness.paper.textLayoutManager != nil)
        fixture.coordinator.dismissPicker()
        harness.window.close()
    }


    @Test func resizingThePaperDoesNotJumpToTheStart() {
        let harness = PaperHarness()
        harness.paper.string = String(repeating: "动作。他停下脚步。\n", count: 240)
        harness.paper.layoutSubtreeIfNeeded()
        let fitted = max(harness.paper.frame.height, harness.paper.continuousContentHeight())
        harness.paper.setFrameSize(NSSize(width: 640, height: fitted + 3000))
        let target = min(1600, max(600, fitted - 500))
        harness.scroll(toY: target)
        let before = harness.originY
        #expect(before > 400)
        harness.paper.invalidateContentCache()
        harness.paper.needsLayout = true
        harness.paper.layoutSubtreeIfNeeded()
        #expect(harness.originY > 400)
        #expect(abs(harness.originY - before) < 2)
    }

    @Test func acceptingGhostTextKeepsTheCaretAndThePage() {
        let harness = PaperHarness()
        let line = "人物甲\n"
        let body = String(repeating: line, count: 180)
        harness.paper.string = body
        let caret = (body as NSString).length / 2
        harness.paper.setSelectedRange(NSRange(location: caret, length: 0))
        harness.paper.layoutSubtreeIfNeeded()
        let fitted = max(harness.paper.frame.height, harness.paper.continuousContentHeight())
        harness.paper.setFrameSize(NSSize(width: 640, height: max(fitted, 4000)))
        harness.scroll(toY: min(1600, max(600, fitted - 500)))
        let before = harness.originY
        #expect(before > 400)
        harness.paper.insertCompletion("乙", replacing: harness.paper.selectedRange())
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let inserted = harness.paper.string as NSString
        #expect(inserted.length > (body as NSString).length)
        #expect(harness.paper.selectedRange().location > caret)
        #expect(harness.paper.selectedRange().location < caret + 8)
        #expect(harness.originY > 400)
        let around = inserted.substring(with: NSRange(location: caret, length: min(4, inserted.length - caret)))
        #expect(around.contains("乙"))
    }

    @Test func restoreScrollOriginUndoesAJumpToTheStart() {
        let harness = PaperHarness()
        harness.paper.string = String(repeating: "动作。\n", count: 200)
        harness.paper.setFrameSize(NSSize(width: 640, height: 6000))
        harness.scroll(toY: 1500)
        let before = harness.originY
        #expect(before > 400)
        harness.scrollView.contentView.scroll(to: .zero)
        harness.scrollView.reflectScrolledClipView(harness.scrollView.contentView)
        #expect(harness.originY < 2)
        harness.paper.restoreScrollOrigin(NSPoint(x: 0, y: before))
        #expect(abs(harness.originY - before) < 2)
    }
}

@MainActor
private final class PaperHarness {
    let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 420))
    let paper: ScreenplayPaperTextView
    let window: NSWindow

    init() {
        paper = ScreenplayPaperTextView.makeTextKit2(frame: NSRect(x: 0, y: 0, width: 640, height: 800))
        paper.usesContinuousScroll = true
        paper.isVerticallyResizable = false
        paper.isHorizontallyResizable = false
        paper.textContainerInset = NSSize(width: 72, height: 72)
        scrollView.hasVerticalScroller = true
        scrollView.documentView = paper
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = scrollView
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderBack(nil)
    }

    var originY: CGFloat { scrollView.contentView.bounds.origin.y }

    func scroll(toY y: CGFloat) {
        paper.layoutSubtreeIfNeeded()
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}

@MainActor
private final class LiveFormattingFixture {
    var text: String
    var assignments: [ScreenplayParagraphElementAssignment] = []
    var cursor = FountainCursorContext.action
    let controller = FountainEditorController()
    var coordinator: FountainTextEditor.Coordinator!

    init(harness: PaperHarness, text: String, zoom: Double, shortDrama: Bool) {
        self.text = text
        var options = ScreenplayDocumentOptions()
        if shortDrama { options.projectFormat = .shortDrama }
        options.smartTypeEntries["characters"] = ["沈清晏"]
        let editor = FountainTextEditor(
            text: Binding(get: { self.text }, set: { self.text = $0 }),
            paragraphAssignments: Binding(get: { self.assignments }, set: { self.assignments = $0 }),
            cursorContext: Binding(get: { self.cursor }, set: { self.cursor = $0 }),
            elementStyles: ScreenplayElementStyleDefinition.defaultStyles,
            controller: controller, focusSceneIndex: 0, zoomScale: zoom,
            documentOptionsOverride: options)
        coordinator = editor.makeCoordinator()
        let paper = harness.paper
        paper.zoomScale = zoom
        paper.string = text
        paper.allowsUndo = true
        coordinator.textView = paper
        paper.delegate = coordinator
        coordinator.attach(to: paper)
        coordinator.lastRepresentedText = text
        coordinator.paragraphCache.replaceAll(text)
        _ = coordinator.configureStudio()
        coordinator.applyStyles(allowChunk: false)
        harness.window.makeFirstResponder(paper)
    }
}
