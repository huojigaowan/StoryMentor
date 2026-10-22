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


    @Test(arguments: [false, true])
    func editingWithinAVisibleLineKeepsItsViewport(typewriter: Bool) async throws {
        let prefix = String(repeating: "走廊里传来脚步声。\n\n", count: 30)
        let text = prefix + "每天我都在这里等待消息" + String(repeating: "字", count: 6)
            + "\n\n" + String(repeating: "远处传来汽笛声。\n\n", count: 10)
        let harness = PaperHarness()
        defer { harness.window.close() }
        let fixture = LiveFormattingFixture(harness: harness, text: text, zoom: 1.25,
                                            shortDrama: true, typewriter: typewriter)
        let offset = prefix.utf16.count + 15
        harness.paper.setSelectedRange(NSRange(location: offset, length: 0))
        harness.paper.layoutSubtreeIfNeeded()
        ScreenplayTextLayoutGeometry.ensureDocumentLayout(in: harness.paper)
        harness.paper.layoutSubtreeIfNeeded()
        let line = try #require(ScreenplayTextLayoutGeometry.line(atUTF16: offset, in: harness.paper))
        harness.scroll(toY: line.rect.minY + harness.paper.textContainerOrigin.y - 220)
        let before = harness.originY
        #expect(before > 400)
        func visibleRowY() throws -> CGFloat {
            let row = try #require(ScreenplayTextLayoutGeometry.line(atUTF16: harness.paper.selectedRange().location, in: harness.paper))
            return row.rect.minY + harness.paper.textContainerOrigin.y - harness.originY
        }
        let rowBefore = try visibleRowY()

        // Editing the visible row must not snap it to the typewriter target on
        // the first delete, or when the source crosses the old 20-character estimate.
        for insertion in ["", "甲", "乙", "", "", "丙"] {
            if insertion.isEmpty { harness.paper.deleteBackward(nil) }
            else { harness.paper.insertText(insertion, replacementRange: harness.paper.selectedRange()) }
            harness.paper.layoutSubtreeIfNeeded()
            #expect(abs(harness.originY - before) < 2, "Immediate viewport moved with typewriter=\(typewriter)")
            try await Task.sleep(for: .milliseconds(200))
            harness.paper.layoutSubtreeIfNeeded()
            #expect(abs(harness.originY - before) < 2, "Deferred viewport moved with typewriter=\(typewriter)")
            #expect(abs(try visibleRowY() - rowBefore) < 2, "The text moved inside a stationary viewport")
        }
        let caret = harness.paper.selectedRange().location
        harness.paper.setSelectedRange(NSRange(location: caret - 3, length: 3))
        harness.paper.deleteBackward(nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(abs(harness.originY - before) < 2, "Deleting a same-row selection moved the viewport")

        // Exercise marked text as the Chinese input method does, then commit it.
        let expectedCommit = (harness.paper.string as NSString)
            .replacingCharacters(in: harness.paper.selectedRange(), with: "中")
        let fullParses = fixture.coordinator.paragraphCache.fullParseCount
        for candidate in ["z", "zho", "zhong"] {
            harness.paper.setMarkedText(candidate, selectedRange: NSRange(location: candidate.utf16.count, length: 0),
                                       replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(harness.paper.hasMarkedText())
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(abs(harness.originY - before) < 2, "Composition moved the viewport")
        harness.paper.insertText("中", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await Task.sleep(for: .milliseconds(200))
        #expect(!harness.paper.hasMarkedText())
        #expect(harness.paper.string == expectedCommit)
        #expect(fixture.coordinator.paragraphCache.fullParseCount == fullParses)
        #expect(abs(harness.originY - before) < 2, "Committing Chinese text moved the viewport")
        #expect(abs(try visibleRowY() - rowBefore) < 2, "Chinese commit moved the text on screen")
        fixture.coordinator.dismissPicker()
    }

    @Test func editingWithHiddenFountainPrefixesKeepsTextOnScreen() async throws {
        let prefix = String(repeating: "!走廊里传来脚步声，他停下来望向门口。\n\n", count: 70)
        let harness = PaperHarness()
        defer { harness.window.close() }
        let fixture = LiveFormattingFixture(harness: harness,
            text: prefix + "!每天都在这里等待消息。" + "\n\n" + String(repeating: "!远处传来汽笛声。\n\n", count: 15),
            zoom: 1.25, shortDrama: true, typewriter: true)
        let offset = prefix.utf16.count + 8
        harness.paper.setSelectedRange(NSRange(location: offset, length: 0))
        harness.paper.layoutSubtreeIfNeeded()
        ScreenplayTextLayoutGeometry.ensureDocumentLayout(in: harness.paper)
        harness.paper.layoutSubtreeIfNeeded()
        let initial = try #require(ScreenplayTextLayoutGeometry.line(atUTF16: offset, in: harness.paper))
        harness.scroll(toY: initial.rect.minY + harness.paper.textContainerOrigin.y - 220)
        func screenY() throws -> CGFloat {
            let row = try #require(ScreenplayTextLayoutGeometry.line(atUTF16: harness.paper.selectedRange().location, in: harness.paper))
            return row.rect.minY + harness.paper.textContainerOrigin.y - harness.originY
        }
        let before = try screenY()
        for value in ["甲", "乙", "丙"] {
            harness.paper.insertText(value, replacementRange: harness.paper.selectedRange())
            harness.paper.layoutSubtreeIfNeeded()
            #expect(abs(try screenY() - before) < 2, "Typing moved the rendered row")
            try await Task.sleep(for: .milliseconds(250))
            #expect(abs(try screenY() - before) < 2, "Deferred layout moved the rendered row")
        }
        fixture.coordinator.dismissPicker()
    }

    @Test func wrappingAndReturnStillFollowTheTypewriterRow() async throws {
        let prefix = String(repeating: "走廊里传来脚步声。\n\n", count: 30)
        let harness = PaperHarness()
        defer { harness.window.close() }
        let fixture = LiveFormattingFixture(harness: harness,
            text: prefix + "等待消息" + "\n\n" + String(repeating: "远处传来汽笛声。\n\n", count: 10),
            zoom: 1.25, shortDrama: true, typewriter: true)
        harness.paper.setSelectedRange(NSRange(location: prefix.utf16.count + 4, length: 0))
        harness.paper.layoutSubtreeIfNeeded()
        ScreenplayTextLayoutGeometry.ensureDocumentLayout(in: harness.paper)
        harness.paper.layoutSubtreeIfNeeded()
        let initial = try #require(ScreenplayTextLayoutGeometry.line(atUTF16: harness.paper.selectedRange().location, in: harness.paper))
        harness.scroll(toY: initial.rect.minY + harness.paper.textContainerOrigin.y - 220)
        var wrapped = false
        for _ in 0..<60 {
            harness.paper.insertText("字", replacementRange: harness.paper.selectedRange())
            let line = try #require(ScreenplayTextLayoutGeometry.line(atUTF16: harness.paper.selectedRange().location, in: harness.paper))
            if line.range.location != initial.range.location {
                wrapped = true
                break
            }
        }
        #expect(wrapped)
        try await Task.sleep(for: .milliseconds(200))
        func expectTarget(_ step: String) throws {
            let caret = try #require(ScreenplayTextLayoutGeometry.caretRect(atUTF16: harness.paper.selectedRange().location, in: harness.paper))
            let visibleY = caret.midY + harness.paper.textContainerOrigin.y - harness.originY
            #expect(abs(visibleY - harness.scrollView.contentView.bounds.height / 3) < 3, "\(step): \(visibleY)")
        }
        try expectTarget("wrap")
        harness.paper.deleteBackward(nil) // Merge back onto the preceding visual row.
        try await Task.sleep(for: .milliseconds(200))
        try expectTarget("delete")
        harness.paper.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(200))
        try expectTarget("return")
        fixture.coordinator.dismissPicker()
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

    init(harness: PaperHarness, text: String, zoom: Double, shortDrama: Bool, typewriter: Bool = false) {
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
            documentOptionsOverride: options, typewriterEnabled: typewriter)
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
