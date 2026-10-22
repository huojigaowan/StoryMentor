import Foundation
import StoryMentorCMark

/// The parser under `MarkdownXL`: cmark-gfm, Markdown as GitHub reads it
/// (CommonMark, with GFM's tables, strikethrough and bare addresses), in the
/// 文库's reading of it. Every line is its own paragraph, as in Ulysses; an
/// underline never makes the line above a heading; indented lines, HTML and
/// `[名]: 地址` lines stay text; emphasis works beside Chinese punctuation;
/// a bare address ends where Chinese starts. The patched sources are in
/// `Services/Markdown`. Markdown XL's own marks are read on top of this
/// (`MarkdownXL`). Positions come back as UTF-16 offsets, as TextKit uses.
nonisolated enum MarkdownEngine {
    // MARK: Lines

    /// Whole lines of a text, split where `NSString.getLineStart` splits:
    /// at \n, \r, \r\n, U+0085, U+2028 and U+2029.
    struct Lines: Equatable, Sendable {
        /// Per line: where it starts, where its contents end (before the line
        /// break) and where it ends (after it), in the text.
        var starts: [Int] = []
        var contentEnds: [Int] = []
        var ends: [Int] = []

        var count: Int { starts.count }

        func range(_ index: Int) -> NSRange {
            NSRange(location: starts[index], length: contentEnds[index] - starts[index])
        }
    }

    /// The UTF-16 units of whole lines of a text, read out once.
    struct Span {
        /// Where `units[0]` is in the text.
        let location: Int
        let units: [unichar]
        let lines: Lines

        /// The lines touching `range` (`range.length` 0 reads the line at its
        /// location). `endingLine` adds the empty line after a final line
        /// break, when the lines reach the text's end.
        init(_ text: NSString, lines range: NSRange, endingLine: Bool = false) {
            let length = text.length
            let start = min(max(0, range.location), length)
            let end = min(max(start, NSMaxRange(range)), length)
            let whole = start == 0 && end == length
                ? NSRange(location: 0, length: length)
                : text.lineRange(for: NSRange(location: start, length: end - start))
            var units = [unichar](repeating: 0, count: whole.length)
            if whole.length > 0 {
                units.withUnsafeMutableBufferPointer { text.getCharacters($0.baseAddress!, range: whole) }
            }
            location = whole.location
            var lines = units.withUnsafeBufferPointer { Self.split($0, at: whole.location) }
            if endingLine, NSMaxRange(whole) == length,
               units.last.map({ $0 == 0x0A || $0 == 0x0D || $0 == 0x85 || $0 == 0x2028 || $0 == 0x2029 }) ?? true {
                lines.starts.append(length)
                lines.contentEnds.append(length)
                lines.ends.append(length)
            }
            self.units = units
            self.lines = lines
        }

        private static func split(_ units: UnsafeBufferPointer<unichar>, at location: Int) -> Lines {
            var lines = Lines()
            let count = units.count
            var start = 0
            var index = 0
            while index < count {
                let unit = units[index]
                let breaks = unit < 0x0E ? (unit == 0x0A || unit == 0x0D)
                    : (unit == 0x85 || unit == 0x2028 || unit == 0x2029)
                guard breaks else { index += 1; continue }
                let contentEnd = index
                index += unit == 0x0D && index + 1 < count && units[index + 1] == 0x0A ? 2 : 1
                lines.starts.append(location + start)
                lines.contentEnds.append(location + contentEnd)
                lines.ends.append(location + index)
                start = index
            }
            if start < count {
                lines.starts.append(location + start)
                lines.contentEnds.append(location + count)
                lines.ends.append(location + count)
            }
            return lines
        }
    }

    /// Adds `delta` to the values from `index` on: the offsets of the lines
    /// after an edit. In C, so typing stays quick in a Debug build too.
    static func shift(_ values: inout [Int], from index: Int, by delta: Int) {
        guard delta != 0, index >= 0, index < values.count else { return }
        let count = values.count - index
        values.withUnsafeMutableBufferPointer { buffer in sm_shift(buffer.baseAddress! + index, count, delta) }
    }

    // MARK: UTF-8

    /// UTF-16 written as UTF-8 for cmark. A NUL or a lone surrogate becomes
    /// U+FFFD here, as cmark would make it, so every unit keeps its bytes.
    /// Returns whether all of it was ASCII (a byte column is then a UTF-16 one).
    @discardableResult
    static func appendUTF8(_ units: UnsafeBufferPointer<unichar>, _ range: Range<Int>,
                           to bytes: inout [UInt8]) -> Bool {
        var ascii = true
        var index = range.lowerBound
        let end = range.upperBound
        while index < end {
            let unit = units[index]
            if unit < 0x80, unit != 0 {
                bytes.append(UInt8(truncatingIfNeeded: unit))
                index += 1
                continue
            }
            ascii = false
            if unit == 0 {
                bytes.append(contentsOf: [0xEF, 0xBF, 0xBD])
                index += 1
            } else if unit < 0x800 {
                bytes.append(UInt8(truncatingIfNeeded: 0xC0 | (unit >> 6)))
                bytes.append(UInt8(truncatingIfNeeded: 0x80 | (unit & 0x3F)))
                index += 1
            } else if unit >= 0xD800, unit <= 0xDBFF, index + 1 < end,
                      units[index + 1] >= 0xDC00, units[index + 1] <= 0xDFFF {
                let scalar = 0x10000 + ((UInt32(unit) - 0xD800) << 10) + (UInt32(units[index + 1]) - 0xDC00)
                bytes.append(UInt8(truncatingIfNeeded: 0xF0 | (scalar >> 18)))
                bytes.append(UInt8(truncatingIfNeeded: 0x80 | ((scalar >> 12) & 0x3F)))
                bytes.append(UInt8(truncatingIfNeeded: 0x80 | ((scalar >> 6) & 0x3F)))
                bytes.append(UInt8(truncatingIfNeeded: 0x80 | (scalar & 0x3F)))
                index += 2
            } else if unit >= 0xD800, unit <= 0xDFFF {
                bytes.append(contentsOf: [0xEF, 0xBF, 0xBD])
                index += 1
            } else {
                bytes.append(UInt8(truncatingIfNeeded: 0xE0 | (unit >> 12)))
                bytes.append(UInt8(truncatingIfNeeded: 0x80 | ((unit >> 6) & 0x3F)))
                bytes.append(UInt8(truncatingIfNeeded: 0x80 | (unit & 0x3F)))
                index += 1
            }
        }
        return ascii
    }

    /// The UTF-16 offset, from `start`, of the byte `count` bytes after it.
    private static func utf16Count(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int, count: Int) -> Int {
        var units = 0
        var index = start
        let end = min(bytes.count, start + max(0, count))
        while index < end {
            let byte = bytes[index]
            if byte & 0xC0 != 0x80 { units += byte >= 0xF0 ? 2 : 1 }
            index += 1
        }
        return units
    }

    /// One parse; the tree is handed to `read` and freed after.
    private static func parse<Result>(_ bytes: UnsafeBufferPointer<UInt8>, mode: SMParseMode,
                                      _ read: (UnsafeBufferPointer<SMNode>, UnsafePointer<CChar>?) -> Result) -> Result? {
        let tree = bytes.baseAddress.map { base in
            base.withMemoryRebound(to: CChar.self, capacity: bytes.count) { sm_parse($0, bytes.count, mode) }
        } ?? sm_parse("", 0, mode)
        guard let tree else { return nil }
        defer { sm_tree_free(tree) }
        let nodes = UnsafeBufferPointer(start: tree.pointee.nodes, count: Int(tree.pointee.count))
        return read(nodes, tree.pointee.strings.map { UnsafePointer($0) })
    }

    private static func string(_ strings: UnsafePointer<CChar>?, at offset: Int32) -> String? {
        guard offset >= 0, let strings else { return nil }
        return String(cString: strings + Int(offset))
    }

    // MARK: Blocks

    /// What a line is, relative to its start.
    struct LineBlock: Equatable, Sendable {
        var kind: MarkdownXL.BlockKind
        /// The marks before the line's text (UTF-16 length).
        var marker: Int
        /// The marks after it: a heading's closing #s, with the spaces before them.
        var closing: Int = 0
        /// The quotes the line is in.
        var quoteDepth: Int = 0
        /// The line begins a block of its own at the top of its sheet, so the
        /// text from here on reads the same whatever comes before it.
        var startsTopLevel = false
        var table: TableLine?
    }

    /// A table row's place and cells, relative to its line's start.
    struct TableLine: Equatable, Sendable {
        var role: MarkdownXL.TableRole
        /// The cells as written, without the pipes and the spaces around them.
        var cells: [NSRange]
        /// Cells past the table's columns, which GFM leaves out of the table.
        var extra: [NSRange] = []
        /// The table's columns, from its delimiter row.
        var alignments: [LibraryTextObject.TableAlignment]
    }

    /// The Markdown XL lines cmark reads as empty: a comment block line, a
    /// `` `` `` code line, and the line between two sheets.
    private enum OwnLine {
        case none, comment, code, sheetBreak
    }

    private static func ownLine(_ units: UnsafeBufferPointer<unichar>, _ start: Int, _ end: Int,
                                markup: LibraryMarkupRegistry.Compiled) -> OwnLine {
        guard start < end else { return .none }
        if end - start == 1, units[start] == 0x2063 { return .sheetBreak }
        if units[start] == 0x60, end - start >= 2, units[start + 1] == 0x60,
           end - start == 2 || units[start + 2] != 0x60 {
            return .code
        }
        for prefix in markup.commentPrefixUnits where end - start >= prefix.count {
            var matches = true
            for (offset, unit) in prefix.enumerated() where units[start + offset] != unit {
                matches = false
                break
            }
            if matches { return .comment }
        }
        return .none
    }

    /// The blocks of `span`'s lines.
    static func lineBlocks(_ span: Span, markup: LibraryMarkupRegistry.Compiled) -> [LineBlock] {
        let lines = span.lines
        guard lines.count > 0 else { return [] }
        return span.units.withUnsafeBufferPointer { units in
            var own = [OwnLine](repeating: .none, count: lines.count)
            var bytes: [UInt8] = []
            bytes.reserveCapacity(units.count * 2 + lines.count)
            var byteStarts = [Int](repeating: 0, count: lines.count + 1)
            var ascii = [Bool](repeating: true, count: lines.count)
            for line in 0..<lines.count {
                let start = lines.starts[line] - span.location, end = lines.contentEnds[line] - span.location
                own[line] = ownLine(units, start, end, markup: markup)
                byteStarts[line] = bytes.count
                if own[line] == .none { ascii[line] = appendUTF8(units, start..<end, to: &bytes) }
                bytes.append(0x0A)
            }
            byteStarts[lines.count] = bytes.count
            var result = [LineBlock](repeating: LineBlock(kind: .blank, marker: 0), count: lines.count)
            bytes.withUnsafeBufferPointer { bytes in
                var first = 0
                while first < lines.count {
                    if own[first] == .sheetBreak {
                        result[first].startsTopLevel = true
                        first += 1
                        continue
                    }
                    var last = first
                    while last + 1 < lines.count, own[last + 1] != .sheetBreak { last += 1 }
                    let region = RegionReader(units: units, location: span.location, lines: lines,
                                              bytes: bytes, byteStarts: byteStarts, ascii: ascii, own: own,
                                              first: first, count: last - first + 1)
                    region.read(into: &result)
                    first = last + 1
                }
            }
            return result
        }
    }

    /// One sheet's lines read in one parse.
    private struct RegionReader {
        let units: UnsafeBufferPointer<unichar>
        let location: Int
        let lines: Lines
        let bytes: UnsafeBufferPointer<UInt8>
        let byteStarts: [Int]
        let ascii: [Bool]
        let own: [OwnLine]
        let first: Int
        let count: Int

        /// Units of line `line` (an index into `lines`), from its start.
        private func start(_ line: Int) -> Int { lines.starts[line] - location }
        private func length(_ line: Int) -> Int { lines.contentEnds[line] - lines.starts[line] }
        private func unit(_ line: Int, _ offset: Int) -> unichar { units[start(line) + offset] }

        /// The UTF-16 offset in its line of a node's 1-based byte column.
        private func offset(_ line: Int, column: Int32) -> Int {
            let byteOffset = max(0, Int(column) - 1)
            if ascii[line] { return min(byteOffset, length(line)) }
            return min(MarkdownEngine.utf16Count(bytes, from: byteStarts[line], count: byteOffset), length(line))
        }

        private func isSpace(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x09 }

        func read(into result: inout [LineBlock]) {
            let region = UnsafeBufferPointer(rebasing: bytes[byteStarts[first]..<byteStarts[first + count]])
            let read: Void? = MarkdownEngine.parse(region, mode: SMParseBlocks) { nodes, strings in
                walk(nodes, strings, into: &result)
            }
            if read == nil {
                // Out of memory: the lines read as text.
                for line in first..<(first + count) where length(line) > 0 {
                    result[line] = LineBlock(kind: .paragraph, marker: 0, startsTopLevel: true)
                }
            }
        }

        private func walk(_ nodes: UnsafeBufferPointer<SMNode>, _ strings: UnsafePointer<CChar>?,
                          into result: inout [LineBlock]) {
            let total = nodes.count
            var quotes = [Int32](repeating: 0, count: total)
            var items = [Int32](repeating: 0, count: total)
            var firstChild = [Int32](repeating: -1, count: total)
            for index in 0..<total {
                let parent = Int(nodes[index].parent)
                guard parent >= 0 else { continue }
                quotes[index] = quotes[parent] + (nodes[parent].kind == Int32(SMNodeBlockQuote.rawValue) ? 1 : 0)
                items[index] = items[parent] + (nodes[parent].kind == Int32(SMNodeItem.rawValue) ? 1 : 0)
                if firstChild[parent] < 0 { firstChild[parent] = Int32(index) }
            }
            var assigned = [Bool](repeating: false, count: count)
            var topLevel = [Bool](repeating: false, count: count)
            /// The innermost quote or list item covering each line.
            var container = [Int32](repeating: -1, count: count)
            func line(_ number: Int32) -> Int? {
                let local = Int(number) - 1
                return local >= 0 && local < count ? local : nil
            }
            func set(_ local: Int, _ block: LineBlock) {
                result[first + local] = block
                assigned[local] = true
            }
            for index in 0..<total {
                let node = nodes[index]
                let kind = node.kind
                if kind == Int32(SMNodeBlockQuote.rawValue) || kind == Int32(SMNodeItem.rawValue) {
                    if let from = line(node.startLine), let to = line(max(node.startLine, node.endLine)) {
                        for local in from...to { container[local] = Int32(index) }
                    }
                }
                guard let local = line(node.startLine) else { continue }
                let text = first + local
                let depth = Int(quotes[index])
                switch kind {
                case Int32(SMNodeParagraph.rawValue):
                    set(local, paragraph(index, nodes, line: text, firstChild: firstChild, items: items, quotes: depth))
                case Int32(SMNodeHeading.rawValue):
                    set(local, heading(index, nodes, line: text, firstChild: firstChild, items: items, quotes: depth))
                case Int32(SMNodeThematicBreak.rawValue):
                    set(local, LineBlock(kind: .divider, marker: length(text), quoteDepth: depth))
                case Int32(SMNodeCodeBlock.rawValue):
                    // A fence its list item or quote closed ends with it: cmark
                    // gives it the line that closed them as its last.
                    var end = max(node.startLine, node.endLine)
                    var holder = Int(node.parent)
                    while holder > 0 {
                        end = min(end, max(nodes[holder].startLine, nodes[holder].endLine))
                        holder = Int(nodes[holder].parent)
                    }
                    let last = line(end) ?? local
                    for current in local...last {
                        let number = first + current
                        if current == local {
                            set(current, LineBlock(kind: .codeFence, marker: length(number), quoteDepth: depth))
                        } else if current == last, closesFence(number, node) {
                            set(current, LineBlock(kind: .codeFence, marker: length(number), quoteDepth: depth))
                        } else {
                            set(current, LineBlock(kind: .code, marker: prefix(number, of: index, nodes),
                                                   quoteDepth: depth))
                        }
                    }
                case Int32(SMNodeTable.rawValue):
                    table(index, nodes, strings, local: local, depth: depth, set: set)
                case Int32(SMNodeItem.rawValue):
                    let child = firstChild[index]
                    if child < 0 || nodes[Int(child)].startLine > node.startLine {
                        // An item with nothing written after its mark.
                        set(local, LineBlock(kind: listKind(index, nodes, level: Int(items[index]), done: nil),
                                             marker: length(text), quoteDepth: depth))
                    }
                default:
                    break
                }
                if node.parent == 0 { topLevel[local] = true }
                // An item at the start of its line in a list at the top: reading
                // from it reads it, and what follows, as the whole text does.
                if kind == Int32(SMNodeItem.rawValue), node.startColumn == 1, node.parent > 0,
                   nodes[Int(node.parent)].parent == 0 {
                    topLevel[local] = true
                }
            }
            for local in 0..<count where !assigned[local] {
                let number = first + local
                // Markdown XL's own lines, which cmark read as empty. They
                // begin nothing cmark knows of: reading again starts above them.
                switch own[number] {
                case .comment:
                    result[number] = LineBlock(kind: .commentBlock, marker: length(number))
                    continue
                case .code:
                    var marker = 0
                    while marker < length(number), unit(number, marker) == 0x60 { marker += 1 }
                    while marker < length(number), isSpace(unit(number, marker)) { marker += 1 }
                    result[number] = LineBlock(kind: .code, marker: marker)
                    continue
                case .none, .sheetBreak:
                    break
                }
                let holder = Int(container[local])
                let depth = holder < 0 ? 0
                    : Int(quotes[holder]) + (nodes[holder].kind == Int32(SMNodeBlockQuote.rawValue) ? 1 : 0)
                if depth > 0 {
                    // A quote's line with nothing after its >.
                    result[number] = LineBlock(kind: .quote, marker: length(number), quoteDepth: depth)
                } else if (0..<length(number)).contains(where: { !isSpace(unit(number, $0)) }) {
                    // Read as no block at all (not expected): text.
                    result[number] = LineBlock(kind: .paragraph, marker: 0)
                }
            }
            for local in 0..<count where topLevel[local] { result[first + local].startsTopLevel = true }
        }

        private func listKind(_ item: Int, _ nodes: UnsafeBufferPointer<SMNode>, level: Int, done: Bool?) -> MarkdownXL.BlockKind {
            if let done { return .task(level: level, done: done) }
            let list = nodes[item].parent
            let ordered = list >= 0 && nodes[Int(list)].value1 == 2
            return ordered ? .orderedList(level: level) : .unorderedList(level: level)
        }

        /// Whether a paragraph or heading is written on its list item's own line.
        private func opensItem(_ index: Int, _ nodes: UnsafeBufferPointer<SMNode>, firstChild: [Int32]) -> Int? {
            let parent = Int(nodes[index].parent)
            guard parent >= 0, nodes[parent].kind == Int32(SMNodeItem.rawValue), firstChild[parent] == Int32(index),
                  nodes[parent].startLine == nodes[index].startLine else { return nil }
            return parent
        }

        private func paragraph(_ index: Int, _ nodes: UnsafeBufferPointer<SMNode>, line: Int, firstChild: [Int32],
                               items: [Int32], quotes: Int) -> LineBlock {
            let content = offset(line, column: nodes[index].startColumn)
            if let item = opensItem(index, nodes, firstChild: firstChild) {
                let level = Int(items[index]) - 1
                // GFM's task box: [ ], [x] or [X], then a space or the line's end.
                var marker = content
                var done: Bool?
                let length = self.length(line)
                if content + 3 <= length, unit(line, content) == 0x5B, unit(line, content + 2) == 0x5D,
                   content + 3 == length || isSpace(unit(line, content + 3)) {
                    let mark = unit(line, content + 1)
                    if mark == 0x20 || mark == 0x78 || mark == 0x58 {
                        done = mark != 0x20
                        marker = min(length, content + 4)
                    }
                }
                return LineBlock(kind: listKind(item, nodes, level: max(0, level), done: done), marker: marker,
                                 quoteDepth: quotes)
            }
            if quotes > 0 { return LineBlock(kind: .quote, marker: content, quoteDepth: quotes) }
            return LineBlock(kind: .paragraph, marker: 0, quoteDepth: quotes)
        }

        private func heading(_ index: Int, _ nodes: UnsafeBufferPointer<SMNode>, line: Int, firstChild: [Int32],
                             items: [Int32], quotes: Int) -> LineBlock {
            let start = offset(line, column: nodes[index].startColumn)
            if let item = opensItem(index, nodes, firstChild: firstChild) {
                return LineBlock(kind: listKind(item, nodes, level: max(0, Int(items[index]) - 1), done: nil),
                                 marker: start, quoteDepth: quotes)
            }
            if quotes > 0 { return LineBlock(kind: .quote, marker: start, quoteDepth: quotes) }
            let length = self.length(line)
            var marker = start
            while marker < length, unit(line, marker) == 0x23 { marker += 1 }
            while marker < length, isSpace(unit(line, marker)) { marker += 1 }
            // The closing #s: after a space (or nothing else), spaces only after them.
            var end = length
            while end > marker, isSpace(unit(line, end - 1)) { end -= 1 }
            var hashes = end
            while hashes > marker, unit(line, hashes - 1) == 0x23 { hashes -= 1 }
            var closing = 0
            if hashes < end, hashes == marker || isSpace(unit(line, hashes - 1)) {
                var from = hashes
                while from > marker, isSpace(unit(line, from - 1)) { from -= 1 }
                closing = length - from
            }
            let level = Int(min(6, max(1, nodes[index].value1)))
            return LineBlock(kind: .heading(level), marker: marker, closing: closing, quoteDepth: quotes)
        }

        /// The line holds only a fence that closes `block`'s.
        private func closesFence(_ line: Int, _ block: SMNode) -> Bool {
            let fence = unichar(truncatingIfNeeded: block.value2)
            guard block.value1 == 1, fence == 0x60 || fence == 0x7E else { return false }
            let length = self.length(line)
            var cursor = 0
            // Past the marks of the quotes and list items around it.
            while cursor < length, isSpace(unit(line, cursor)) || unit(line, cursor) == 0x3E { cursor += 1 }
            var run = 0
            while cursor < length, unit(line, cursor) == fence { run += 1; cursor += 1 }
            guard run >= Int(block.value3) else { return false }
            while cursor < length, isSpace(unit(line, cursor)) { cursor += 1 }
            return cursor == length
        }

        /// How much of a continuation line the quotes and list items around
        /// `node` take: each quote's > and a space, each item's indent.
        private func prefix(_ line: Int, of node: Int, _ nodes: UnsafeBufferPointer<SMNode>) -> Int {
            var chain: [Int] = []
            var current = Int(nodes[node].parent)
            while current > 0 {
                let kind = nodes[current].kind
                if kind == Int32(SMNodeBlockQuote.rawValue) || kind == Int32(SMNodeItem.rawValue) { chain.append(current) }
                current = Int(nodes[current].parent)
            }
            let length = self.length(line)
            var cursor = 0
            for container in chain.reversed() {
                if nodes[container].kind == Int32(SMNodeBlockQuote.rawValue) {
                    var spaces = 0
                    while cursor < length, spaces < 3, unit(line, cursor) == 0x20 { cursor += 1; spaces += 1 }
                    guard cursor < length, unit(line, cursor) == 0x3E else { return cursor }
                    cursor += 1
                    if cursor < length, isSpace(unit(line, cursor)) { cursor += 1 }
                } else {
                    let content = itemContentColumn(container, nodes)
                    while cursor < length, cursor < content, isSpace(unit(line, cursor)) { cursor += 1 }
                }
            }
            return cursor
        }

        /// The UTF-16 column a list item's text starts at, on its first line.
        private func itemContentColumn(_ item: Int, _ nodes: UnsafeBufferPointer<SMNode>) -> Int {
            let itemNode = nodes[item]
            let itemLine = first + max(0, Int(itemNode.startLine) - 1)
            // Nodes come in document order: an item's first child right after it.
            let child = item + 1
            if child < nodes.count, Int(nodes[child].parent) == item, nodes[child].startLine == itemNode.startLine {
                return offset(itemLine, column: nodes[child].startColumn)
            }
            // Nothing after the mark on its line: the mark and one space.
            var cursor = offset(itemLine, column: itemNode.startColumn)
            let length = self.length(itemLine)
            while cursor < length, !isSpace(unit(itemLine, cursor)) { cursor += 1 }
            return cursor + 1
        }

        private func table(_ index: Int, _ nodes: UnsafeBufferPointer<SMNode>, _ strings: UnsafePointer<CChar>?,
                           local: Int, depth: Int, set: (Int, LineBlock) -> Void) {
            let node = nodes[index]
            let columns = Int(max(0, node.value1))
            let letters = MarkdownEngine.string(strings, at: node.text).map(Array.init) ?? []
            let alignments: [LibraryTextObject.TableAlignment] = (0..<columns).map { column in
                guard column < letters.count else { return .unspecified }
                switch letters[column] {
                case "l": return .left
                case "c": return .center
                case "r": return .right
                default: return .unspecified
                }
            }
            var headerMarker = 0
            // Rows follow their table, cells their row (document order).
            var row = index + 1
            while row < nodes.count, Int(nodes[row].parent) == index {
                let rowNode = nodes[row]
                var cell = row + 1
                var cells: [NSRange] = []
                var written = 0
                let rowLocal = Int(rowNode.startLine) - 1
                let line = first + min(max(0, rowLocal), count - 1)
                while cell < nodes.count, Int(nodes[cell].parent) == row {
                    let node = nodes[cell]
                    cells.append(cellRange(line, node))
                    if node.startColumn > 0 { written = offset(line, column: node.endColumn + 1) }
                    cell += 1
                }
                if rowLocal >= 0, rowLocal < count {
                    let marker = offset(line, column: rowNode.startColumn)
                    let isHeader = rowNode.value1 == 1
                    if isHeader { headerMarker = marker }
                    let extra = cells.count == columns && written > 0 ? extraCells(line, after: written) : []
                    set(rowLocal, LineBlock(kind: .tableRow, marker: marker, quoteDepth: depth,
                                            table: TableLine(role: isHeader ? .header : .body, cells: cells,
                                                             extra: extra, alignments: alignments)))
                }
                row = cell
            }
            // The delimiter row has no node: it is the line under the header.
            let delimiter = local + 1
            if delimiter < count {
                let line = first + delimiter
                set(delimiter, LineBlock(kind: .tableRow, marker: headerMarker, quoteDepth: depth,
                                         table: TableLine(role: .delimiter,
                                                          cells: delimiterCells(line, from: headerMarker),
                                                          alignments: alignments)))
            }
        }

        /// A cell's text, without the spaces around it; a cell the row left
        /// out is empty, at the row's end.
        private func cellRange(_ line: Int, _ cell: SMNode) -> NSRange {
            let length = self.length(line)
            guard cell.startColumn > 0, cell.endColumn >= cell.startColumn else {
                return NSRange(location: length, length: 0)
            }
            var start = offset(line, column: cell.startColumn)
            var end = offset(line, column: cell.endColumn + 1)
            // An empty cell is given the pipe after it.
            if end > start, unit(line, end - 1) == 0x7C, !isEscaped(line, end - 1, from: start) { end -= 1 }
            while start < end, isSpace(unit(line, start)) { start += 1 }
            while end > start, isSpace(unit(line, end - 1)) { end -= 1 }
            return NSRange(location: start, length: end - start)
        }

        /// The cells after `written` (where the table's last column ends):
        /// GFM drops them, but they are the author's text.
        private func extraCells(_ line: Int, after written: Int) -> [NSRange] {
            var end = length(line)
            while end > written, isSpace(unit(line, end - 1)) { end -= 1 }
            if end > written, unit(line, end - 1) == 0x7C, !isEscaped(line, end - 1, from: written) { end -= 1 }
            var cursor = written
            while cursor < end, isSpace(unit(line, cursor)) { cursor += 1 }
            guard cursor < end, unit(line, cursor) == 0x7C else { return [] }
            cursor += 1
            var cells: [NSRange] = []
            var cellStart = cursor
            while true {
                if cursor >= end || unit(line, cursor) == 0x7C {
                    var from = cellStart, to = min(cursor, end)
                    while from < to, isSpace(unit(line, from)) { from += 1 }
                    while to > from, isSpace(unit(line, to - 1)) { to -= 1 }
                    cells.append(NSRange(location: from, length: to - from))
                    guard cursor < end else { break }
                    cursor += 1
                    cellStart = cursor
                } else {
                    cursor += unit(line, cursor) == 0x5C ? 2 : 1
                }
            }
            return cells
        }

        /// Whether the unit at `index` follows an odd run of backslashes.
        private func isEscaped(_ line: Int, _ index: Int, from start: Int) -> Bool {
            var backslashes = 0
            var cursor = index - 1
            while cursor >= start, unit(line, cursor) == 0x5C { backslashes += 1; cursor -= 1 }
            return backslashes % 2 == 1
        }

        /// The delimiter row's cells, split as GFM splits a row: an outer
        /// pipe at either end belongs to no cell.
        private func delimiterCells(_ line: Int, from marker: Int) -> [NSRange] {
            var start = marker, end = length(line)
            while start < end, isSpace(unit(line, start)) { start += 1 }
            while end > start, isSpace(unit(line, end - 1)) { end -= 1 }
            if start < end, unit(line, start) == 0x7C { start += 1 }
            if end > start, unit(line, end - 1) == 0x7C { end -= 1 }
            var cells: [NSRange] = []
            var cursor = start
            while true {
                var cellStart = cursor
                while cursor < end, unit(line, cursor) != 0x7C { cursor += 1 }
                var cellEnd = cursor
                while cellStart < cellEnd, isSpace(unit(line, cellStart)) { cellStart += 1 }
                while cellEnd > cellStart, isSpace(unit(line, cellEnd - 1)) { cellEnd -= 1 }
                cells.append(NSRange(location: cellStart, length: cellEnd - cellStart))
                guard cursor < end else { break }
                cursor += 1
            }
            return cells
        }
    }

    // MARK: Inlines

    /// An inline node of one line's text.
    struct InlineNode: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case text, code, html, emphasis, strong, strikethrough, link, image, other
        }

        var kind: Kind
        /// Index of the enclosing node, -1 at the line's top.
        var parent: Int
        /// Marks included, in the text.
        var range: NSRange
        /// A link's or image's: where the ] closing its label is.
        var labelEnd: Int = NSNotFound
        /// A link's or image's address, as cmark decodes it.
        var destination: String?
        var title: String?
        /// A link written as its address: <https://…> or a bare one.
        var isAutolink = false
    }

    /// Characters that can begin inline syntax cmark reads.
    private static func mayHoldSyntax(_ units: UnsafeBufferPointer<unichar>, _ range: Range<Int>) -> Bool {
        var index = range.lowerBound
        while index < range.upperBound {
            switch units[index] {
            case 0x5C, 0x60, 0x2A, 0x5F, 0x5B, 0x5D, 0x21, 0x3C, 0x26, 0x7E, 0x40: return true // \ ` * _ [ ] ! < & ~ @
            case 0x3A: // :// of an address
                if index + 2 < range.upperBound, units[index + 1] == 0x2F, units[index + 2] == 0x2F { return true }
            case 0x77: // www.
                if index + 3 < range.upperBound, units[index + 1] == 0x77, units[index + 2] == 0x77,
                   units[index + 3] == 0x2E { return true }
            default: break
            }
            index += 1
        }
        return false
    }

    /// The inline nodes of `range` (one line's text) in `text`. Empty when
    /// the text holds nothing cmark would read as syntax.
    static func inlineNodes(in text: NSString, range: NSRange) -> [InlineNode] {
        guard range.length > 0, range.location >= 0, NSMaxRange(range) <= text.length else { return [] }
        var units = [unichar](repeating: 0, count: range.length)
        units.withUnsafeMutableBufferPointer { text.getCharacters($0.baseAddress!, range: range) }
        return units.withUnsafeBufferPointer { inlineNodes($0, at: range.location) }
    }

    static func inlineNodes(_ units: UnsafeBufferPointer<unichar>, at location: Int) -> [InlineNode] {
        guard mayHoldSyntax(units, 0..<units.count) else { return [] }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(units.count * 3)
        appendUTF8(units, 0..<units.count, to: &bytes)
        let byteCount = bytes.count
        // Byte offset → UTF-16 offset of the character it belongs to.
        var map = [Int32](repeating: 0, count: byteCount + 1)
        var unitOffset: Int32 = 0
        for index in 0..<byteCount {
            let byte = bytes[index]
            if byte & 0xC0 != 0x80 {
                map[index] = unitOffset
                unitOffset += byte >= 0xF0 ? 2 : 1
            } else {
                map[index] = max(0, unitOffset - 1)
            }
        }
        map[byteCount] = unitOffset
        func position(_ column: Int32) -> Int {
            // A 1-based column; past the end is the end.
            location + Int(map[min(max(0, Int(column) - 1), byteCount)])
        }
        func end(_ column: Int32) -> Int { location + Int(map[min(max(0, Int(column)), byteCount)]) }
        let nodes: [InlineNode]? = bytes.withUnsafeBufferPointer { buffer in
            parse(buffer, mode: SMParseInlines) { tree, strings in
                // tree[0] is the document, tree[1] its paragraph.
                var result: [InlineNode] = []
                result.reserveCapacity(max(0, tree.count - 2))
                var indices = [Int](repeating: -1, count: tree.count)
                for index in 0..<tree.count {
                    let node = tree[index]
                    let parent = Int(node.parent)
                    guard parent >= 1 else { continue }
                    let kind: InlineNode.Kind
                    switch node.kind {
                    case Int32(SMNodeText.rawValue): kind = .text
                    case Int32(SMNodeCode.rawValue): kind = .code
                    case Int32(SMNodeHTMLInline.rawValue): kind = .html
                    case Int32(SMNodeEmph.rawValue): kind = .emphasis
                    case Int32(SMNodeStrong.rawValue): kind = .strong
                    case Int32(SMNodeStrikethrough.rawValue): kind = .strikethrough
                    case Int32(SMNodeLink.rawValue): kind = .link
                    case Int32(SMNodeImage.rawValue): kind = .image
                    default: kind = .other
                    }
                    let start = node.startColumn > 0 ? position(node.startColumn) : location
                    let stop = node.endColumn >= node.startColumn && node.startColumn > 0 ? end(node.endColumn) : start
                    var inline = InlineNode(kind: kind, parent: parent == 1 ? -1 : indices[parent],
                                            range: NSRange(location: start, length: max(0, stop - start)))
                    if kind == .code {
                        // The code's columns are its text's: the backtick runs are around them.
                        var open = start - location, close = stop - location
                        var run = 0
                        while close + run < units.count, units[close + run] == 0x60 { run += 1 }
                        open = max(0, open - run)
                        close = min(units.count, close + run)
                        inline.range = NSRange(location: location + open, length: close - open)
                    }
                    if kind == .link || kind == .image {
                        inline.destination = string(strings, at: node.text)
                        inline.title = string(strings, at: node.value2)
                        let first = units[max(0, start - location)]
                        if kind == .link, first != 0x5B {
                            inline.isAutolink = true
                        } else {
                            inline.labelEnd = position(node.value1)
                        }
                    }
                    indices[index] = result.count
                    result.append(inline)
                }
                return result
            }
        }
        return nodes ?? []
    }
}
