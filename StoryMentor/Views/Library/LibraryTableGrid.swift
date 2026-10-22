import AppKit

extension NSAttributedString.Key {
    /// On a table row the editor sets as a grid: where the row draws its
    /// lines. Display only, like the projected paragraph that carries it.
    nonisolated static let libraryTableGrid = NSAttributedString.Key("StoryMentorLibraryTableGrid")
}

/// A table row's cells as the grid edits them, read from the row's own line:
/// split at its unescaped pipes, as GFM splits a row (a pipe in code splits
/// too; `\|` does not). The pipes and the spaces around a cell's words are
/// hidden in the grid, so the caret only stands among the words.
nonisolated struct LibraryTableRowCells: Equatable, Sendable {
    nonisolated struct Cell: Equatable, Sendable {
        /// Everything between the cell's pipes.
        var slot: NSRange
        /// The cell's words, without the spaces around them.
        var content: NSRange

        /// Where typing into the cell goes: its words, or inside an empty
        /// one after the space that follows the pipe (`| x |`).
        var start: Int {
            if content.length > 0 { return content.location }
            return slot.length > 0 ? slot.location + 1 : slot.location
        }

        var end: Int { content.length > 0 ? NSMaxRange(content) : start }

        /// What selecting the cell selects.
        var selection: NSRange {
            content.length > 0 ? content : NSRange(location: start, length: 0)
        }

        func holds(_ location: Int) -> Bool { location >= start && location <= end }
    }

    /// The row's line, without its line break.
    var line: NSRange
    var role: MarkdownXL.TableRole
    /// The pipe before the first cell, when the row is written with one.
    var leadingPipe: Int?
    /// The pipes between cells, in order.
    var innerPipes: [Int]
    var trailingPipe: Int?
    var cells: [Cell]

    var isEmpty: Bool { cells.allSatisfy { $0.content.length == 0 } }

    static func read(_ block: MarkdownXL.Block, in text: NSString) -> Self? {
        guard let row = block.table, block.range.length > 0,
              NSMaxRange(block.range) <= text.length else { return nil }
        let start = min(max(block.contentRange.location, block.range.location), NSMaxRange(block.range))
        let end = NSMaxRange(block.range)
        var pipes: [Int] = []
        var index = start
        while index < end {
            let unit = text.character(at: index)
            if unit == 0x5C { index += 2; continue }
            if unit == 0x7C { pipes.append(index) }
            index += 1
        }
        func isSpace(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x09 }
        var first = start
        while first < end, isSpace(text.character(at: first)) { first += 1 }
        var last = end
        while last > first, isSpace(text.character(at: last - 1)) { last -= 1 }
        var inner = pipes
        let leading = inner.first == first && first < last ? inner.removeFirst() : nil
        let trailing = inner.last == last - 1 && last > first ? inner.removeLast() : nil
        var slots: [NSRange] = []
        var slotStart = leading.map { $0 + 1 } ?? start
        for pipe in inner {
            slots.append(NSRange(location: slotStart, length: pipe - slotStart))
            slotStart = pipe + 1
        }
        let slotEnd = trailing ?? end
        slots.append(NSRange(location: slotStart, length: max(0, slotEnd - slotStart)))
        let cells = slots.map { slot -> Cell in
            var from = slot.location, to = NSMaxRange(slot)
            while from < to, isSpace(text.character(at: from)) { from += 1 }
            while to > from, isSpace(text.character(at: to - 1)) { to -= 1 }
            return Cell(slot: slot, content: NSRange(location: from, length: to - from))
        }
        return Self(line: block.range, role: row.role, leadingPipe: leading, innerPipes: inner,
                    trailingPipe: trailing, cells: cells)
    }

    /// The cell whose words or caret place hold `location`.
    func cellIndex(at location: Int) -> Int? {
        cells.firstIndex { $0.holds(location) }
    }

    /// Where the caret at `location` shows in the grid: hidden characters
    /// draw beside the words of the cell they follow, or, past a pipe, at
    /// the start of the next cell. Nil when `location` is not on this line.
    func visibleCaret(for location: Int) -> Int? {
        guard location >= line.location, location <= NSMaxRange(line), !cells.isEmpty else { return nil }
        if cellIndex(at: location) != nil { return location }
        // Before the first cell, the caret draws where the first cell begins.
        if location < cells[0].start { return cells[0].start }
        for index in cells.indices.dropLast() where location > cells[index].end && location < cells[index + 1].start {
            // The pipe between the cells is the tab the grid draws; up to it
            // the caret stays with the cell before.
            return location <= innerPipes[index] ? cells[index].end : cells[index + 1].start
        }
        return cells[cells.count - 1].end
    }
}

/// How the editor sets one table: as a grid of these column widths, from the
/// column's left edge; or, too wide for the column, as written. The grid's
/// last column may wrap; its other columns never need to.
final class LibraryTableLayout: NSObject {
    /// Column widths; empty when the table is set as written.
    let widths: [CGFloat]
    let left: CGFloat
    let padding: CGFloat

    init(widths: [CGFloat], left: CGFloat, padding: CGFloat) {
        self.widths = widths
        self.left = left
        self.padding = padding
    }

    var isGrid: Bool { !widths.isEmpty }

    /// Where each column starts, and where the last one ends.
    var edges: [CGFloat] {
        var x = left
        var result = [x]
        for width in widths {
            x += width
            result.append(x)
        }
        return result
    }

    /// The column `x` (from the text container's left edge) falls in.
    func column(at x: CGFloat) -> Int? {
        guard isGrid else { return nil }
        let edges = edges
        for index in widths.indices where x < edges[index + 1] { return index }
        return widths.count - 1
    }
}

/// What one grid row's layout fragment draws with it: its cells' lines, and
/// a band under a header. Read from TextKit's layout pass.
nonisolated final class LibraryTableRowGrid: NSObject, Sendable {
    let edges: [CGFloat]
    let isHeader: Bool
    let isLast: Bool

    init(edges: [CGFloat], isHeader: Bool, isLast: Bool) {
        self.edges = edges
        self.isHeader = isHeader
        self.isLast = isLast
    }
}
