import AppKit
import Testing
@testable import StoryMentor

/// Tables in the 文库 editor are set as grids whose words stay text: the
/// caret stands only among a cell's words, keys go from cell to cell, and
/// the Markdown stays a GFM table. These use the editor's real view,
/// coordinator, source storage and undo manager, without a window.
@MainActor
@Suite(.serialized)
struct LibraryTableEditingTests {
    fileprivate static let style = LibraryTextStyle(theme: .d26, isDark: false, fontName: "", fontSize: 15,
                                                lineHeight: 1.5, paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 70)
    private static let table = "前\n| 人物 | 地点 |\n| :--- | ---: |\n| 林舟 | 旧站 |\n后"

    // MARK: Reading a row

    @Test func rowsSplitAtUnescapedPipesAndTheCaretShowsBesideTheWords() throws {
        let text = "| 人物 | 地点 |\n| --- | --- |\n| 林\\|舟 |  |\n" as NSString
        let blocks = MarkdownXL.blocks(in: text)
        let header = try #require(LibraryTableRowCells.read(blocks[0], in: text))
        #expect(header.role == .header)
        #expect(header.cells.map { text.substring(with: $0.content) } == ["人物", "地点"])
        #expect(header.leadingPipe == 0)
        #expect(header.innerPipes == [5])
        #expect(header.trailingPipe == 10)
        // Hidden pipes and spaces show the caret beside the words.
        #expect(header.visibleCaret(for: 0) == 2)
        #expect(header.visibleCaret(for: 1) == 2)
        #expect(header.visibleCaret(for: 3) == 3)
        #expect(header.visibleCaret(for: 5) == 4)
        #expect(header.visibleCaret(for: 6) == 7)
        #expect(header.visibleCaret(for: 10) == 9)
        #expect(header.visibleCaret(for: 11) == 9)
        #expect(header.visibleCaret(for: 12) == nil)

        let body = try #require(LibraryTableRowCells.read(blocks[2], in: text))
        #expect(body.cells.count == 2)
        #expect(text.substring(with: body.cells[0].content) == "林\\|舟")
        // An empty cell takes typing between its spaces.
        let empty = body.cells[1]
        #expect(empty.content.length == 0)
        #expect(empty.start == empty.slot.location + 1)
        #expect(body.isEmpty == false)
    }

    @Test func rowsWithoutOuterPipesStillHaveCells() throws {
        let text = "甲 | 乙\n--- | ---\n丙 | 丁" as NSString
        let blocks = MarkdownXL.blocks(in: text)
        let body = try #require(LibraryTableRowCells.read(blocks[2], in: text))
        #expect(body.leadingPipe == nil)
        #expect(body.trailingPipe == nil)
        #expect(body.cells.map { text.substring(with: $0.content) } == ["丙", "丁"])
    }

    @Test func cellTextWritesLineBreaksTabsAndPipesAsMarkdown() {
        #expect(LibraryTextView.tableCellText("甲|乙\n丙\t丁") == "甲\\|乙<br>丙 丁")
        #expect(LibraryTextView.tableCellText("已\\|转义") == "已\\|转义")
        #expect(LibraryTextView.tableCellText("行\r\n尾") == "行<br>尾")
    }

    // MARK: The grid

    @Test func gridRowsKeepTheirWordsAndTurnPipesIntoTabs() throws {
        let source = "| 人物 | 地点 |\n| :--- | ---: |\n| 林舟 | 旧站 |\n" as NSString
        let storage = NSTextStorage(string: source as String)
        LibraryTextStyler(style: Self.style).restyle(storage, around: nil)
        let renderer = LibraryObjectRenderer(style: Self.style)
        func line(_ index: Int) -> NSRange {
            var range = NSRange(location: 0, length: 0)
            for _ in 0...index { range = source.lineRange(for: NSRange(location: NSMaxRange(range), length: 0)) }
            return range
        }
        let header = try #require(renderer.projectedParagraph(in: storage, range: line(0)))
        #expect(header.length == line(0).length)
        #expect(header.string == "\t 人物 \t 地点 |\n")
        let grid = try #require(header.attribute(.libraryTableGrid, at: 0, effectiveRange: nil) as? LibraryTableRowGrid)
        #expect(grid.isHeader)
        #expect(!grid.isLast)
        #expect(grid.edges.count == 3)
        let paragraph = try #require(header.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(paragraph.tabStops.map(\.alignment) == [.natural, .right])
        // The trailing pipe is hidden; the words keep their font.
        let hidden = try #require(header.attribute(.font, at: line(0).length - 2, effectiveRange: nil) as? NSFont)
        #expect(hidden.pointSize < 1)
        let word = try #require(header.attribute(.font, at: 2, effectiveRange: nil) as? NSFont)
        #expect(word.pointSize == 15)

        let delimiter = try #require(renderer.projectedParagraph(in: storage, range: line(1)))
        let folded = try #require(delimiter.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(folded.maximumLineHeight < 1)

        let body = try #require(renderer.projectedParagraph(in: storage, range: line(2)))
        #expect((body.string as NSString).substring(with: NSRange(location: 2, length: 2)) == "林舟")
        let last = try #require(body.attribute(.libraryTableGrid, at: 0, effectiveRange: nil) as? LibraryTableRowGrid)
        #expect(last.isLast)
        #expect(storage.string == source as String)
    }

    /// A long last cell wraps under its own column, so its row grows
    /// instead of cutting the words off.
    @Test func aLongLastCellWrapsUnderItsColumn() throws {
        let long = String(repeating: "以前额叶皮层为中心，注意力高度集中。", count: 12)
        let source = "| 维度 | 要点 |\n| --- | --- |\n| **专注** | \(long) |\n" as NSString
        let storage = NSTextStorage(string: source as String)
        LibraryTextStyler(style: Self.style).restyle(storage, around: nil)
        let renderer = LibraryObjectRenderer(style: Self.style)
        let blocks = MarkdownXL.blocks(in: source)
        let layout = renderer.tableLayout(LibraryObjectRenderer.tableRows(around: 2, in: blocks), in: source)
        #expect(layout.isGrid)
        #expect(abs((layout.widths.reduce(0, +)) - Self.style.columnWidth) < 1)
        let row = source.lineRange(for: source.range(of: "专注"))
        let shown = try #require(renderer.projectedParagraph(in: storage, range: row))
        let paragraph = try #require(shown.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(abs(paragraph.headIndent - (layout.edges[1] + layout.padding)) < 0.5)
    }

    /// A table too wide for the column even with its last column wrapping
    /// is shown as written, pipes and all.
    @Test func aTableTooWideForTheColumnStaysAsWritten() {
        let cell = String(repeating: "很长的单元格内容", count: 3)
        let row = "| " + Array(repeating: cell, count: 6).joined(separator: " | ") + " |"
        let source = row + "\n|" + String(repeating: " --- |", count: 6) + "\n" + row as NSString
        let storage = NSTextStorage(string: source as String)
        LibraryTextStyler(style: Self.style).restyle(storage, around: nil)
        let renderer = LibraryObjectRenderer(style: Self.style)
        let blocks = MarkdownXL.blocks(in: source)
        #expect(!renderer.tableLayout(LibraryObjectRenderer.tableRows(around: 0, in: blocks), in: source).isGrid)
        #expect(renderer.projectedParagraph(in: storage, range: source.lineRange(for: NSRange(location: 0, length: 0))) == nil)
    }

    /// A grid row and a divider draw their lines with their own text, so an
    /// edit above them moves the lines too instead of leaving them behind.
    @Test func gridLinesAndADividersRuleAreDrawnWithTheirLines() throws {
        let source = "前\n| 人物 | 地点 |\n| --- | --- |\n| 林舟 | 旧站 |\n\n---\n\n后"
        let host = TableEditorHarness(source)
        defer { host.close() }
        let manager = try #require(host.view.textLayoutManager)
        let content = try #require(manager.textContentManager)
        func fragment(at offset: Int) throws -> NSTextLayoutFragment {
            manager.ensureLayout(for: manager.documentRange)
            let location = try #require(content.location(content.documentRange.location, offsetBy: offset))
            return try #require(manager.textLayoutFragment(for: location))
        }
        let text = source as NSString
        let header = try #require(try fragment(at: text.range(of: "人物").location) as? LibraryTableRowLayoutFragment)
        let body = try #require(try fragment(at: text.range(of: "林舟").location) as? LibraryTableRowLayoutFragment)
        #expect(header.isHeader && !header.isLast)
        #expect(body.isLast && !body.isHeader)
        #expect(header.renderingSurfaceBounds.contains(header.box))
        let dividerOffset = text.range(of: "\n---\n").location + 1
        let divider = try #require(try fragment(at: dividerOffset) as? LibraryDividerLayoutFragment)
        // Across the column, between the gutters, though TextKit sets the
        // fragment only as wide as its marks.
        let column = try #require(manager.textContainer).size.width
        let start = divider.layoutFragmentFrame.minX
        #expect(abs(start + divider.rule.minX - Self.style.gutter) < 0.5)
        #expect(abs(start + divider.rule.maxX - (column - Self.style.gutter)) < 0.5)
        #expect(divider.renderingSurfaceBounds.contains(divider.rule))

        // The header sits on a band under its lines; the last row closes the grid.
        let headerPixels = try drawn(header)
        let inCell = header.box.minX + 3
        #expect(headerPixels.alpha(inCell, header.box.minY + 0.5) > headerPixels.alpha(inCell, header.box.midY))
        #expect(headerPixels.alpha(inCell, header.box.midY) > 0)
        #expect(headerPixels.alpha(header.box.minX + 0.5, header.box.midY) > headerPixels.alpha(inCell, header.box.midY))
        let bodyPixels = try drawn(body)
        #expect(bodyPixels.alpha(inCell, body.box.maxY - 0.5) > 0)
        #expect(bodyPixels.alpha(inCell, body.box.midY) == 0)
        let rulePixels = try drawn(divider)
        #expect(rulePixels.alpha(divider.rule.midX, divider.rule.midY) > 0)
        #expect(rulePixels.alpha(divider.rule.midX, divider.rule.midY - 4) == 0)

        // A line written above moves the rule down with its line.
        let before = divider.layoutFragmentFrame.minY
        host.perform { host.view.insertText("新的一行\n", replacementRange: NSRange(location: 0, length: 0)) }
        let moved = try #require(try fragment(at: dividerOffset + "新的一行\n".utf16.count) as? LibraryDividerLayoutFragment)
        #expect(moved.layoutFragmentFrame.minY > before + 10)
    }

    private func drawn(_ fragment: NSTextLayoutFragment) throws -> DrawnFragment {
        let bounds = fragment.renderingSurfaceBounds.integral
        let width = Int(bounds.width), height = Int(bounds.height)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        fragment.draw(at: CGPoint(x: -bounds.minX, y: -bounds.minY), in: context)
        let data = try #require(context.data).bindMemory(to: UInt8.self, capacity: width * height * 4)
        return DrawnFragment(bounds: bounds, width: width, alphas: (0..<(width * height)).map { data[$0 * 4 + 3] })
    }

    // MARK: Editing

    @Test func theCaretStandsOnlyAmongACellsWords() throws {
        let host = TableEditorHarness(Self.table)
        defer { host.close() }
        let text = Self.table as NSString
        let header = text.lineRange(for: text.range(of: "人物"))
        // On the leading pipe: at the first cell's words.
        host.view.setSelectedRange(NSRange(location: header.location, length: 0))
        #expect(host.view.selectedRange().location == text.range(of: "人物").location)
        // On the pipe between the cells: after the first cell's words.
        let inner = text.range(of: "|", range: NSRange(location: header.location + 1, length: header.length - 1)).location
        host.view.setSelectedRange(NSRange(location: inner, length: 0))
        #expect(host.view.selectedRange().location == NSMaxRange(text.range(of: "人物")))
        // In the folded delimiter row: on to the row below.
        let delimiter = text.range(of: ":---")
        host.view.setSelectedRange(NSRange(location: delimiter.location, length: 0))
        #expect(host.view.selectedRange().location == text.range(of: "林舟").location)
        // Inside a cell's words the caret stays where it was put.
        let inWords = text.range(of: "旧站").location + 1
        host.view.setSelectedRange(NSRange(location: inWords, length: 0))
        #expect(host.view.selectedRange().location == inWords)
        #expect(host.view.string == Self.table)
    }

    @Test func tabGoesFromCellToCellAndAddsARowAtTheEnd() throws {
        let host = TableEditorHarness(Self.table)
        defer { host.close() }
        let text = Self.table as NSString
        host.view.setSelectedRange(NSRange(location: text.range(of: "人物").location, length: 0))
        host.view.insertTab(nil)
        #expect(host.view.selectedRange() == text.range(of: "地点"))
        host.view.insertTab(nil)
        #expect(host.view.selectedRange() == text.range(of: "林舟"))
        host.view.insertBacktab(nil)
        #expect(host.view.selectedRange() == text.range(of: "地点"))
        host.view.setSelectedRange(NSRange(location: NSMaxRange(text.range(of: "旧站")), length: 0))
        host.perform { host.view.insertTab(nil) }
        let added = Self.table.replacingOccurrences(of: "| 林舟 | 旧站 |", with: "| 林舟 | 旧站 |\n|  |  |")
        #expect(host.view.string == added)
        let newRow = (added as NSString).range(of: "|  |  |")
        #expect(host.view.selectedRange() == NSRange(location: newRow.location + 2, length: 0))
        #expect(host.undo.undoActionName == "添加表格行")
        host.undo.undo()
        #expect(host.view.string == Self.table)
    }

    @Test func returnAddsARowAndOnAnEmptyLastRowEndsTheTable() throws {
        let host = TableEditorHarness(Self.table)
        defer { host.close() }
        let text = Self.table as NSString
        // From the header the new row goes under the delimiter row.
        host.view.setSelectedRange(NSRange(location: text.range(of: "人物").location, length: 0))
        host.perform { host.view.insertNewline(nil) }
        #expect(host.view.string == Self.table.replacingOccurrences(of: "| :--- | ---: |", with: "| :--- | ---: |\n|  |  |"))
        host.undo.undo()
        #expect(host.view.string == Self.table)

        host.view.setSelectedRange(NSRange(location: NSMaxRange(text.range(of: "旧站")), length: 0))
        host.perform { host.view.insertNewline(nil) }
        let added = Self.table.replacingOccurrences(of: "| 林舟 | 旧站 |", with: "| 林舟 | 旧站 |\n|  |  |")
        #expect(host.view.string == added)
        host.perform { host.view.insertNewline(nil) }
        let ended = Self.table.replacingOccurrences(of: "| 林舟 | 旧站 |", with: "| 林舟 | 旧站 |\n")
        #expect(host.view.string == ended)
        #expect(host.undo.undoActionName == "结束表格")
        host.undo.undo()
        #expect(host.view.string == added)
    }

    @Test func deletingAtACellsEdgeMovesInsteadOfTakingTheGridApart() throws {
        let host = TableEditorHarness(Self.table)
        defer { host.close() }
        let text = Self.table as NSString
        host.view.setSelectedRange(NSRange(location: text.range(of: "地点").location, length: 0))
        host.perform { host.view.deleteBackward(nil) }
        #expect(host.view.string == Self.table)
        #expect(host.view.selectedRange().location == NSMaxRange(text.range(of: "人物")))
        host.perform { host.view.deleteForward(nil) }
        #expect(host.view.string == Self.table)
        // Inside the words, the keys delete as anywhere else.
        host.view.setSelectedRange(NSRange(location: NSMaxRange(text.range(of: "人物")), length: 0))
        host.perform { host.view.deleteBackward(nil) }
        #expect(host.view.string == Self.table.replacingOccurrences(of: "人物", with: "人"))
        // From the line below, Backspace goes into the last cell, not pulling “后” into the row.
        host.undo.undo()
        host.view.setSelectedRange(NSRange(location: text.range(of: "后").location, length: 0))
        host.perform { host.view.deleteBackward(nil) }
        #expect(host.view.string == Self.table)
        #expect(host.view.selectedRange().location == NSMaxRange(text.range(of: "旧站")))
    }

    @Test func typingAndPastingIntoACellKeepTheRowWhole() throws {
        let host = TableEditorHarness(Self.table)
        defer { host.close() }
        let text = Self.table as NSString
        let caret = NSMaxRange(text.range(of: "林舟"))
        host.view.setSelectedRange(NSRange(location: caret, length: 0))
        host.perform { host.view.insertText("与|甲\n乙", replacementRange: host.view.selectedRange()) }
        let expected = Self.table.replacingOccurrences(of: "林舟", with: "林舟与\\|甲<br>乙")
        #expect(host.view.string == expected)
        let rows = MarkdownXL.blocks(in: host.view.string).filter { $0.table != nil }
        #expect(rows.count == 3)
        host.undo.undo()
        #expect(host.view.string == Self.table)
        host.view.setSelectedRange(NSRange(location: caret, length: 0))
        host.perform { host.view.insertText("中文", replacementRange: host.view.selectedRange()) }
        #expect(host.view.string == Self.table.replacingOccurrences(of: "林舟", with: "林舟中文"))
    }

    @Test func anEditAcrossCellsClearsTheirWordsInOneUndoStep() throws {
        let host = TableEditorHarness(Self.table)
        defer { host.close() }
        let text = Self.table as NSString
        let from = text.range(of: "物").location
        let to = text.range(of: "站").location
        host.view.setSelectedRange(NSRange(location: from, length: to - from))
        host.perform { host.view.deleteBackward(nil) }
        #expect(host.view.string == "前\n| 人 |  |\n| :--- | ---: |\n|  | 站 |\n后")
        #expect(host.undo.undoActionName == "清除单元格")
        host.undo.undo()
        #expect(host.view.string == Self.table)
        host.undo.redo()
        #expect(host.view.string == "前\n| 人 |  |\n| :--- | ---: |\n|  | 站 |\n后")
    }

    /// A link stays words the caret moves through; only its address is out
    /// of sight, and the caret steps over it.
    @Test func aLinksWordsTakeTheCaretAndItsAddressIsSteppedOver() throws {
        let source = "甲[中文😀链接](https://example.com/long-address)乙"
        let host = TableEditorHarness(source)
        defer { host.close() }
        let text = source as NSString
        let close = text.range(of: "](").location
        let end = text.range(of: "乙").location
        host.view.setSelectedRange(NSRange(location: text.range(of: "链").location, length: 0))
        #expect(host.view.selectedRange().location == text.range(of: "链").location)
        host.view.setSelectedRange(NSRange(location: close, length: 0))
        host.view.moveRight(nil)
        #expect(host.view.selectedRange() == NSRange(location: end, length: 0))
        host.view.moveLeft(nil)
        #expect(host.view.selectedRange() == NSRange(location: close, length: 0))
        // Into the address the caret goes past it.
        host.view.setSelectedRange(NSRange(location: close + 5, length: 0))
        #expect(host.view.selectedRange() == NSRange(location: end, length: 0))
        // A partial selection of the words stays as it is.
        let words = NSRange(location: text.range(of: "中文").location, length: 2)
        host.view.setSelectedRange(words)
        #expect(host.view.selectedRange() == words)
        #expect(host.view.string == source)
    }
}

/// A layout fragment drawn as TextKit draws it: flipped, one pixel a point.
private struct DrawnFragment {
    let bounds: CGRect
    let width: Int
    let alphas: [UInt8]

    /// The alpha at a point in the fragment's own coordinates.
    func alpha(_ x: CGFloat, _ y: CGFloat) -> UInt8 {
        let column = Int((x - bounds.minX).rounded(.down)), row = Int((y - bounds.minY).rounded(.down))
        guard column >= 0, column < width, row >= 0, row * width + column < alphas.count else { return 0 }
        return alphas[row * width + column]
    }
}

@MainActor
private final class TableEditorHarness {
    let view: LibraryTextView
    let coordinator: LibraryTextEditor.Coordinator
    let undo: UndoManager

    init(_ text: String) {
        let session = LibraryEditorSession()
        let sheetID = UUID()
        session.sheetIDs = [sheetID]
        let editor = LibraryTextEditor(segments: [.init(sheetID: sheetID, text: text)],
                                       style: LibraryTableEditingTests.style, isEditable: true,
                                       session: session, sync: LibraryEditorSync(), attachments: .none,
                                       linkTitles: { _ in [] }, onPublish: { _, _, _ in }, onFocus: {}, onOpenLink: { _ in })
        coordinator = LibraryTextEditor.Coordinator(editor)
        view = LibraryTextView.make()
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.string = text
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
