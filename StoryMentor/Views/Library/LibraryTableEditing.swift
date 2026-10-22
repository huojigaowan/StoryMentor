import AppKit

/// The table row at a place in the text, read with the rest of its table,
/// and how the editor sets that table.
struct LibraryTableRowContext {
    let cells: LibraryTableRowCells
    /// The table's lines, the delimiter row included.
    let rows: [MarkdownXL.Block]
    /// This row's place in `rows`.
    let index: Int
    let layout: LibraryTableLayout

    var isGrid: Bool { layout.isGrid }
    var isLastRow: Bool { index == rows.count - 1 }
}

/// Editing a table the editor sets as a grid, as a word processor edits
/// one: the caret only stands among a cell's words; Tab and ⇧Tab go from
/// cell to cell; Return adds a row, and on an empty last row ends the
/// table; Backspace and Delete never take the grid apart, and an edit
/// across cells clears their words. The Markdown stays a GFM table.
extension LibraryTextView {
    func tableRow(at location: Int) -> LibraryTableRowContext? {
        guard let renderer = objectRenderer, let storage = textStorage,
              location >= 0, location <= storage.length,
              let line = block(at: location), line.table != nil else { return nil }
        let text: NSString = storage.mutableString
        let read = self.blocks(in: NSRange(location: line.range.location, length: 0), wholeTables: true)
        guard let index = read.firstIndex(where: { $0.range.location == line.range.location }),
              let cells = LibraryTableRowCells.read(read[index], in: text) else { return nil }
        let rows = LibraryObjectRenderer.tableRows(around: index, in: read)
        return LibraryTableRowContext(cells: cells, rows: Array(rows), index: index - rows.startIndex,
                                      layout: renderer.tableLayout(rows, in: text))
    }

    /// The nearest row above (`step` -1) or below (1) with cells to edit.
    private func neighbourRow(_ row: LibraryTableRowContext, step: Int) -> LibraryTableRowCells? {
        guard let text = textStorage?.mutableString else { return nil }
        var index = row.index + step
        while row.rows.indices.contains(index) {
            if let cells = LibraryTableRowCells.read(row.rows[index], in: text), cells.role != .delimiter,
               !cells.cells.isEmpty { return cells }
            index += step
        }
        return nil
    }

    // MARK: The caret

    /// Where the caret goes instead of `location` in a grid table; nil when
    /// it may stay (see `objectSelection`).
    func tableCaret(_ location: Int, from old: NSRange) -> Int? {
        guard let row = tableRow(at: location), row.isGrid else { return nil }
        if row.cells.role == .delimiter {
            // The folded delimiter row: on to the row the caret was heading
            // for, under where it was.
            let target = row.index + (location >= old.location ? 1 : -1)
            guard row.rows.indices.contains(target), let text = textStorage?.mutableString,
                  let cells = LibraryTableRowCells.read(row.rows[target], in: text) else { return nil }
            return caret(in: cells, under: old.location)
        }
        if let clicked = clickedCell(in: row, at: location) { return clicked }
        guard let shown = row.cells.visibleCaret(for: location) else { return nil }
        guard old.length == 0, shown == old.location, location != old.location else {
            return shown == location ? nil : shown
        }
        // A key that would leave the caret where it shows: on to the next cell.
        return neighbourCaret(row, from: shown, forward: location > old.location)
    }

    /// A click in a grid cell's empty room: the cell under the pointer, at
    /// the end of its words, or at their start when left of them.
    private func clickedCell(in row: LibraryTableRowContext, at location: Int) -> Int? {
        guard let event = NSApp.currentEvent, event.window === window,
              [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type),
              row.cells.cellIndex(at: location) == nil, !row.cells.cells.isEmpty else { return nil }
        let x = convert(event.locationInWindow, from: nil).x - textContainerOrigin.x
        guard let column = row.layout.column(at: x) else { return nil }
        let cell = row.cells.cells[min(column, row.cells.cells.count - 1)]
        return location < cell.start ? cell.start : cell.end
    }

    /// The place in `cells` under the caret at `location`.
    private func caret(in cells: LibraryTableRowCells, under location: Int) -> Int {
        let fallback = cells.cells.first?.start ?? cells.line.location
        guard let row = caretRect(at: fallback), let caret = caretRect(at: location) else { return fallback }
        let index = characterIndexForInsertion(at: NSPoint(x: caret.midX, y: row.midY))
        return cells.visibleCaret(for: index) ?? fallback
    }

    private func caretRect(at location: Int) -> NSRect? {
        guard let window else { return nil }
        let screen = firstRect(forCharacterRange: NSRange(location: location, length: 0), actualRange: nil)
        guard screen != .zero else { return nil }
        return convert(window.convertFromScreen(screen), from: nil)
    }

    /// The next place in reading order from the cell holding `location`:
    /// the next cell, the next row, or out of the table.
    private func neighbourCaret(_ row: LibraryTableRowContext, from location: Int, forward: Bool) -> Int {
        guard let text = textStorage?.mutableString, let index = row.cells.cellIndex(at: location) else { return location }
        let cells = row.cells.cells
        if forward {
            if index + 1 < cells.count { return cells[index + 1].start }
            if let next = neighbourRow(row, step: 1) { return next.cells[0].start }
            let end = NSMaxRange(row.rows[row.rows.count - 1].range)
            let after = NSMaxRange(text.lineRange(for: NSRange(location: min(end, text.length), length: 0)))
            return after > end ? after : location
        }
        if index > 0 { return cells[index - 1].end }
        if let previous = neighbourRow(row, step: -1) { return previous.cells[previous.cells.count - 1].end }
        let start = row.rows[0].range.location
        guard start > 0 else { return location }
        return Self.contentEnd(of: text.lineRange(for: NSRange(location: start - 1, length: 0)), in: text)
    }

    /// Where a line's text ends, before its line break.
    static func contentEnd(of line: NSRange, in text: NSString) -> Int {
        var end = NSMaxRange(line)
        while end > line.location, [0x0A, 0x0D, 0x2028, 0x2029].contains(text.character(at: end - 1)) { end -= 1 }
        return end
    }

    // MARK: Keys

    /// Tab and ⇧Tab: the next or previous cell, its words selected. Tab in
    /// the last cell adds a row.
    func moveToTableCell(forward: Bool) -> Bool {
        let location = selectedRange().location
        guard isEditable, !hasMarkedText(), let row = tableRow(at: location),
              row.cells.role != .delimiter, !row.cells.cells.isEmpty else { return false }
        let cells = row.cells.cells
        let index = cells.firstIndex { location <= $0.end } ?? cells.count - 1
        if forward {
            if index + 1 < cells.count { selectTableCell(cells[index + 1]) }
            else if let next = neighbourRow(row, step: 1) { selectTableCell(next.cells[0]) }
            else { insertTableRow(after: row.cells.line, like: row) }
        } else if index > 0 {
            selectTableCell(cells[index - 1])
        } else if let previous = neighbourRow(row, step: -1) {
            selectTableCell(previous.cells[previous.cells.count - 1])
        }
        return true
    }

    private func selectTableCell(_ cell: LibraryTableRowCells.Cell) {
        setSelectedRange(cell.selection)
        scrollRangeToVisible(cell.selection)
    }

    /// Return in a table: a new row under this one (under the delimiter,
    /// from the header). On an empty last row the table ends: the row
    /// becomes an ordinary empty line.
    func insertTableNewline() -> Bool {
        guard isEditable, !hasMarkedText(), let row = tableRow(at: selectedRange().location),
              row.cells.role != .delimiter else { return false }
        if row.cells.role == .body, row.isLastRow, row.cells.isEmpty {
            replaceObjectCharacters(in: row.cells.line, with: "", action: "结束表格")
            setSelectedRange(NSRange(location: row.cells.line.location, length: 0))
            return true
        }
        var after = row.cells.line
        if row.cells.role == .header, row.rows.indices.contains(row.index + 1),
           row.rows[row.index + 1].table?.role == .delimiter {
            after = row.rows[row.index + 1].range
        }
        insertTableRow(after: after, like: row)
        return true
    }

    /// An empty row after `line`, as many cells as the header, the caret in
    /// its first cell.
    private func insertTableRow(after line: NSRange, like row: LibraryTableRowContext) {
        guard let text = textStorage?.mutableString else { return }
        let header = row.rows.first.flatMap { LibraryTableRowCells.read($0, in: text) }
        let count = max(1, header?.cells.count ?? row.cells.cells.count)
        // A table in a quote or a list keeps its marks on the new row.
        let block = row.rows[row.index]
        let marker = text.substring(with: NSRange(location: block.range.location,
                                                  length: max(0, block.contentRange.location - block.range.location)))
        let at = NSMaxRange(line)
        replaceObjectCharacters(in: NSRange(location: at, length: 0),
                                with: "\n" + marker + "|" + String(repeating: "  |", count: count), action: "添加表格行")
        let caret = NSRange(location: at + 1 + (marker as NSString).length + 2, length: 0)
        setSelectedRange(caret)
        scrollRangeToVisible(caret)
    }

    /// Backspace and Delete at a grid cell's edge move to the next cell
    /// instead of deleting the hidden pipe; Backspace in an empty row takes
    /// the row away. From the lines beside a grid they do not pull text
    /// into it.
    func deleteInTable(backward: Bool) -> Bool {
        guard isEditable, !hasMarkedText(), let text = textStorage?.mutableString else { return false }
        let selection = selectedRange()
        guard selection.length == 0 else { return false }
        let location = selection.location
        if let row = tableRow(at: location), row.isGrid, row.cells.role != .delimiter,
           let index = row.cells.cellIndex(at: location) {
            let cells = row.cells.cells
            guard backward else { return location == cells[index].end }
            guard location == cells[index].start else { return false }
            if index > 0 {
                setSelectedRange(NSRange(location: cells[index - 1].end, length: 0))
            } else if let previous = neighbourRow(row, step: -1) {
                let end = previous.cells[previous.cells.count - 1].end
                if row.cells.role == .body, row.cells.isEmpty, row.cells.line.location > 0 {
                    let line = row.cells.line
                    replaceObjectCharacters(in: NSRange(location: line.location - 1, length: line.length + 1),
                                            with: "", action: "删除表格行")
                }
                setSelectedRange(NSRange(location: end, length: 0))
            }
            return true
        }
        let line = text.lineRange(for: NSRange(location: location, length: 0))
        let end = Self.contentEnd(of: line, in: text)
        guard end > line.location else { return false }
        if backward, location == line.location, location > 0, let above = tableRow(at: location - 1), above.isGrid {
            let row = above.cells.role == .delimiter ? neighbourRow(above, step: -1) : above.cells
            if let last = row?.cells.last { setSelectedRange(NSRange(location: last.end, length: 0)) }
            return true
        }
        if !backward, location == end, NSMaxRange(line) < text.length,
           let below = tableRow(at: NSMaxRange(line)), below.isGrid, below.index == 0 {
            return true
        }
        return false
    }

    // MARK: Edits

    /// An edit of `range` in a grid table that would take the grid apart:
    /// across cells it clears their words instead, the first taking
    /// `replacement`; a line break, tab or pipe put into a cell is written
    /// `<br>`, a space or `\|`. True when it was done here.
    func editTable(_ range: NSRange, replacement: String) -> Bool {
        guard isEditable, !hasMarkedText(), !isReplacingObject, objectRenderer != nil,
              let text = textStorage?.mutableString, let first = tableRow(at: range.location), first.isGrid,
              first.cells.role != .delimiter else { return false }
        let end = NSMaxRange(range)
        guard let last = end == range.location ? first : tableRow(at: end),
              last.rows.first?.range.location == first.rows.first?.range.location else { return false }
        let needsEscape = replacement.contains { $0.isNewline || $0 == "|" || $0 == "\t" }
        if first.index == last.index,
           first.cells.cells.contains(where: { range.location >= $0.slot.location && end <= NSMaxRange($0.slot) }) {
            guard needsEscape else { return false }
            replaceObjectCharacters(in: range, with: Self.tableCellText(replacement), action: "粘贴")
            return true
        }
        var pieces: [NSRange] = []
        for block in first.rows[min(first.index, last.index)...max(first.index, last.index)]
        where block.table?.role != .delimiter {
            guard let cells = LibraryTableRowCells.read(block, in: text) else { continue }
            for cell in cells.cells {
                let piece = NSIntersectionRange(cell.content, range)
                if piece.length > 0 { pieces.append(piece) }
            }
        }
        if pieces.isEmpty {
            guard !replacement.isEmpty, let caret = first.cells.visibleCaret(for: range.location) else { return true }
            pieces = [NSRange(location: caret, length: 0)]
        }
        replaceTableCells(pieces, with: Self.tableCellText(replacement))
        return true
    }

    /// Replaces the words of several cells in one undo step.
    private func replaceTableCells(_ pieces: [NSRange], with replacement: String) {
        guard let storage = textStorage, let first = pieces.first else { return }
        let strings = [replacement] + Array(repeating: "", count: pieces.count - 1)
        breakUndoCoalescing()
        isReplacingObject = true
        defer { isReplacingObject = false; breakUndoCoalescing() }
        guard shouldChangeText(inRanges: pieces.map { NSValue(range: $0) }, replacementStrings: strings) else { return }
        storage.beginEditing()
        for (piece, string) in zip(pieces, strings).reversed() {
            storage.replaceCharacters(in: piece, with: string)
        }
        storage.endEditing()
        didChangeText()
        undoManager?.setActionName(replacement.isEmpty ? "清除单元格" : "编辑表格")
        setSelectedRange(NSRange(location: first.location + (replacement as NSString).length, length: 0))
    }

    /// Text for one cell: its line breaks as `<br>`, its tabs (the grid's
    /// own) as spaces, its pipes escaped.
    static func tableCellText(_ text: String) -> String {
        var result = ""
        var escaped = false
        for character in text.replacingOccurrences(of: "\r\n", with: "\n") {
            if character.isNewline {
                result += "<br>"
            } else if character == "\t" {
                result += " "
            } else {
                if character == "|", !escaped { result += "\\" }
                result.append(character)
            }
            escaped = character == "\\" && !escaped
        }
        return result
    }
}
