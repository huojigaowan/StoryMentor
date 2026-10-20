import AppKit
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
struct ScreenplayTextKit2Tests {
    @Test func rangeBridgePreservesChineseEmojiCombiningMarksAndEOF() throws {
        let text = "内. 诊室 - 夜\n\n@林舟\n👩🏽‍⚕️说：Cafe\u{301}，别走。\n"
        let fixture = TextKit2EditorFixture(text: text)
        defer { fixture.coordinator.cancelDeferredWork() }
        let view = fixture.view
        let ranges = [
            NSRange(location: 0, length: text.utf16.count),
            (text as NSString).range(of: "👩🏽‍⚕️"),
            (text as NSString).range(of: "Cafe\u{301}"),
            NSRange(location: text.utf16.count, length: 0)
        ]
        for range in ranges {
            let modern = try #require(ScreenplayTextLayoutGeometry.textRange(range, in: view))
            #expect(ScreenplayTextLayoutGeometry.characterRange(modern, in: view) == range)
        }
        #expect(ScreenplayTextLayoutGeometry.textRange(NSRange(location: NSNotFound, length: 0), in: view) == nil)
        #expect(ScreenplayTextLayoutGeometry.textRange(NSRange(location: text.utf16.count, length: 1), in: view) == nil)
        #expect(ScreenplayTextLayoutGeometry.textRange(NSRange(location: 1, length: Int.max), in: view) == nil)
        let emoji = (text as NSString).range(of: "👩🏽‍⚕️")
        #expect(ScreenplayTextLayoutGeometry.textRange(NSRange(location: emoji.location + 1, length: 1), in: view) == nil)
        #expect(ScreenplayTextLayoutGeometry.textRange(NSRange(location: emoji.location, length: 2), in: view) == nil)
        let decomposed = (text as NSString).range(of: "e\u{301}")
        #expect(ScreenplayTextLayoutGeometry.textRange(NSRange(location: decomposed.location + 1, length: 0), in: view) == nil)
        #expect(!ScreenplayTextLayoutGeometry.segmentRects(for: emoji, in: view).isEmpty)
        #expect(ScreenplayTextLayoutGeometry.caretRect(atUTF16: text.utf16.count, in: view) != nil)
        #expect(view.string.utf16.elementsEqual(text.utf16))
        #expect(view.textLayoutManager != nil)
    }

    @Test func hiddenFountainMarkupIsOnlyAParagraphProjection() throws {
        let text = "@林舟\n!她收好病历👩🏽‍⚕️。\n>>字幕\n"
        let fixture = TextKit2EditorFixture(text: text)
        defer { fixture.coordinator.cancelDeferredWork() }
        let view = fixture.view
        let content = try #require(view.textLayoutManager?.textContentManager as? NSTextContentStorage)
        let projection = ScreenplayTextContentDelegate()
        let source = text as NSString
        let firstRange = source.paragraphRange(for: NSRange(location: 0, length: 1))
        let first = try #require(projection.textContentStorage(content, textParagraphWith: firstRange))
        #expect(first.attributedString.length == firstRange.length)
        #expect(first.attributedString.string == "\u{2060}林舟\n")
        let secondRange = source.paragraphRange(for: source.range(of: "!她"))
        let second = try #require(projection.textContentStorage(content, textParagraphWith: secondRange))
        #expect(second.attributedString.length == secondRange.length)
        #expect(second.attributedString.string == "\u{2060}她收好病历👩🏽‍⚕️。\n")
        #expect(view.textStorage?.string.utf16.elementsEqual(text.utf16) == true)
        #expect(content.attributedString?.string.utf16.elementsEqual(text.utf16) == true)
    }

    @Test(arguments: [1.0, 1.5])
    func paginationAndDrawingKeepTheTextKit2Network(zoom: Double) throws {
        // The source exceeds the old 12k pagination bypass. Every source unit
        // must belong to exactly one slice at either editor zoom.
        let text = String(repeating: "!走廊里传来脚步声。她停下来望向门口，决定亲自问清真相。\n\n", count: 420)
        let fixture = TextKit2EditorFixture(text: text, continuous: false, zoom: zoom)
        defer { fixture.coordinator.cancelDeferredWork() }
        let view = fixture.view
        let manager = try #require(view.textLayoutManager)
        let content = try #require(manager.textContentManager as? NSTextContentStorage)
        let container = try #require(view.textContainer as? ScreenplayPageTextContainer)
        #expect(container.textLayoutManager === manager)
        #expect(container.screenplayTextStorage === view.textStorage)
        #expect(view.writingToolsBehavior == .none)
        #expect(!view.isAutomaticTextCompletionEnabled)

        let slices = view.pageSlices
        #expect(slices.count > 1)
        var cursor = 0
        for slice in slices {
            #expect(slice.range.location == cursor)
            #expect(slice.range.length >= 0)
            #expect(Range(slice.range, in: text) != nil)
            cursor = NSMaxRange(slice.range)
        }
        #expect(cursor == text.utf16.count)
        let last = try #require(slices.last(where: { $0.range.length > 0 }))
        view.setSelectedRange(NSRange(location: last.range.location, length: 0))
        #expect(view.caretPage == last.id + 1)
        #expect(view.paperPageCount >= slices.count)

        // Exercise the migrated invisibles and page-furniture drawing paths.
        view.showsDocumentInvisibles = true
        let firstPage = NSRect(x: 0, y: 0, width: 612 * zoom, height: 792 * zoom)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: firstPage))
        view.cacheDisplay(in: firstPage, to: bitmap)
        #expect(view.textLayoutManager === manager)
        #expect(manager.textContentManager === content)
        #expect(view.string.utf16.elementsEqual(text.utf16))
    }

    @Test func pageAnchorsAndBreaksUseTheRetainedSourceStorage() throws {
        let fixture = TextKit2EditorFixture(text: "第一行。\n第二行。\n第三行。\n", continuous: false)
        defer { fixture.coordinator.cancelDeferredWork() }
        let view = fixture.view
        let container = try #require(view.textContainer as? ScreenplayPageTextContainer)
        let storage = try #require(view.textStorage)
        let second = (view.string as NSString).range(of: "第二行").location
        ScreenplayTextLayoutGeometry.performEditingTransaction(in: view) {
            storage.addAttribute(.screenplayStartsNewPage, value: true, range: NSRange(location: second, length: 1))
        }
        ScreenplayTextLayoutGeometry.invalidateLayout(in: view)
        let pageBreak = try #require(ScreenplayTextLayoutGeometry.line(atUTF16: second, in: view))
        #expect(pageBreak.rect.minY >= view.geometry.stride)
        ScreenplayTextLayoutGeometry.performEditingTransaction(in: view) {
            storage.removeAttribute(.screenplayStartsNewPage, range: NSRange(location: second, length: 1))
        }
        container.lockedAnchors = [second]
        ScreenplayTextLayoutGeometry.invalidateLayout(in: view)
        let anchored = try #require(ScreenplayTextLayoutGeometry.line(atUTF16: second, in: view))
        #expect(anchored.rect.minY >= view.geometry.stride)
        #expect(view.textLayoutManager != nil)
    }

    @Test func creativeReplacementIsOneUndoableActionWithoutASelectionLengthLimit() throws {
        let original = String(repeating: "这是整集原稿。", count: 2_000)
        let fixture = TextKit2EditorFixture(text: original)
        defer { fixture.coordinator.cancelDeferredWork() }
        let view = fixture.view
        let range = NSRange(location: 0, length: original.utf16.count)
        #expect(range.length > 12_000)
        view.setSelectedRange(range)
        let undo = fixture.coordinator.screenplayUndoManager
        undo.groupsByEvent = false
        try fixture.controller.applyCreativeReplacementTransaction(baseline: original, range: range,
            replacement: "!她终于决定留下。", actionName: "采用试稿") {
            #expect(view.string == "!她终于决定留下。")
            #expect(!undo.canUndo)
        }
        #expect(view.string == "!她终于决定留下。")
        #expect(fixture.state.text == view.string)
        #expect(undo.undoActionName == "采用试稿")
        undo.undo()
        #expect(view.string.utf16.elementsEqual(original.utf16))
        #expect(view.selectedRange() == range)
        undo.redo()
        #expect(view.string == "!她终于决定留下。")
        #expect(view.textLayoutManager != nil)
    }

    @Test func failedCreativeCommitRestoresTheBufferAndPreservesOlderUndoAndRedo() throws {
        let fixture = TextKit2EditorFixture(text: "原稿")
        defer { fixture.coordinator.cancelDeferredWork() }
        let view = fixture.view
        let undo = fixture.coordinator.screenplayUndoManager
        undo.groupsByEvent = false
        for (text, name) in [("用户第一笔", "第一笔"), ("用户第二笔", "第二笔")] {
            let before = view.string
            try fixture.controller.applyCreativeReplacementTransaction(baseline: before,
                range: NSRange(location: 0, length: before.utf16.count), replacement: text, actionName: name) {}
        }
        undo.undo()
        #expect(view.string == "用户第一笔")
        #expect(undo.canUndo && undo.canRedo)
        let undoName = undo.undoActionName
        let redoName = undo.redoActionName
        view.setSelectedRange(NSRange(location: 2, length: 0))
        let before = NSAttributedString(attributedString: try #require(view.textStorage))
        #expect(throws: WorkbenchError.self) {
            try fixture.controller.applyCreativeReplacementTransaction(baseline: before.string,
                range: NSRange(location: 0, length: before.length), replacement: "未写盘的候选", actionName: "失败稿") {
                #expect(view.string == "未写盘的候选")
                throw WorkbenchError.message("模拟持久化失败")
            }
        }
        #expect(view.textStorage?.isEqual(to: before) == true)
        #expect(view.selectedRange() == NSRange(location: 2, length: 0))
        #expect(fixture.state.text == "用户第一笔")
        #expect(undo.undoActionName == undoName)
        #expect(undo.redoActionName == redoName)
        undo.redo()
        #expect(view.string == "用户第二笔")
        undo.undo()
        #expect(view.string == "用户第一笔")
        undo.undo()
        #expect(view.string == "原稿")
        #expect(view.textLayoutManager != nil)
    }

    @Test func creativeReplacementRejectsChangedCodeUnitsAndInvalidBoundaries() throws {
        let fixture = TextKit2EditorFixture(text: "é😀")
        defer { fixture.coordinator.cancelDeferredWork() }
        let original = fixture.view.string
        let equivalentButDifferentUnits = "e\u{301}😀"
        #expect(original == equivalentButDifferentUnits)
        #expect(throws: (any Error).self) {
            try fixture.controller.applyCreativeReplacement(baseline: equivalentButDifferentUnits,
                range: NSRange(location: 0, length: equivalentButDifferentUnits.utf16.count), replacement: "旧候选", actionName: "采用试稿")
        }
        for range in [NSRange(location: 2, length: 1), NSRange(location: NSNotFound, length: 0), NSRange(location: 1, length: Int.max)] {
            #expect(throws: (any Error).self) {
                try fixture.controller.applyCreativeReplacement(baseline: original, range: range,
                    replacement: "错误范围", actionName: "采用试稿")
            }
        }
        #expect(fixture.view.string.utf16.elementsEqual(original.utf16))
    }

    @Test func markedTextRemainsOwnedByTheInputMethod() throws {
        let fixture = TextKit2EditorFixture(text: "他说：")
        defer { fixture.coordinator.cancelDeferredWork() }
        let view = fixture.view
        view.setSelectedRange(NSRange(location: view.string.utf16.count, length: 0))
        view.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.hasMarkedText())
        let composing = view.string
        #expect(throws: (any Error).self) {
            try fixture.controller.applyCreativeReplacement(baseline: composing,
                range: NSRange(location: 0, length: composing.utf16.count), replacement: "覆盖输入", actionName: "采用试稿")
        }
        #expect(view.string == composing)
        #expect(view.hasMarkedText())
        view.ghostSuffix = "不会被采用"
        view.insertText("你", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == "他说：你")
        #expect(!view.hasMarkedText())
        #expect(view.textLayoutManager != nil)
    }

    @Test func uppercaseElementStillTransformsOnlyCommittedInput() {
        let fixture = TextKit2EditorFixture(text: "")
        defer { fixture.coordinator.cancelDeferredWork() }
        fixture.view.typingAttributes[.screenplayUppercase] = true
        fixture.view.insertText("lin zhou", replacementRange: NSRange(location: 0, length: 0))
        #expect(fixture.view.string == "LIN ZHOU")
        #expect(fixture.view.textLayoutManager != nil)
    }
}

@MainActor
private final class TextKit2EditorFixture {
    final class State {
        var text: String
        var assignments: [ScreenplayParagraphElementAssignment] = []
        var cursor = FountainCursorContext.action
        init(_ text: String) { self.text = text }
    }

    let state: State
    let view = ScreenplayPaperTextView.makeTextKit2(frame: NSRect(x: 0, y: 0, width: 960, height: 792))
    let controller = FountainEditorController()
    let coordinator: FountainTextEditor.Coordinator

    init(text: String, continuous: Bool = true, zoom: Double = 1) {
        let state = State(text)
        self.state = state
        let editor = FountainTextEditor(
            text: Binding(get: { state.text }, set: { state.text = $0 }),
            paragraphAssignments: Binding(get: { state.assignments }, set: { state.assignments = $0 }),
            cursorContext: Binding(get: { state.cursor }, set: { state.cursor = $0 }),
            elementStyles: ScreenplayElementStyleDefinition.defaultStyles,
            controller: controller, focusSceneIndex: 0, zoomScale: zoom)
        coordinator = editor.makeCoordinator()
        view.usesContinuousScroll = continuous
        view.zoomScale = zoom
        view.isRichText = true
        view.isEditable = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.allowsUndo = true
        view.string = text
        coordinator.textView = view
        view.delegate = coordinator
        coordinator.lastRepresentedText = text
        coordinator.paragraphCache.replaceAll(text)
        _ = coordinator.configureStudio()
        coordinator.applyStyles(allowChunk: false)
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
    }
}
