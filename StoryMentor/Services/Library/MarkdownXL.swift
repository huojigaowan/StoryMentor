import Foundation

/// The Markdown a 文库 sheet is written in: Markdown as GitHub reads it,
/// through cmark-gfm (`MarkdownEngine`), with Ulysses' Markdown XL marks
/// (`::突出显示::`, `||修正||`, `++注释++`, `%%` 注释块, `` `` `` 代码行) and
/// Obsidian's `[[链接]]`, `==高亮==` and `#标签` on top. Every line is its
/// own paragraph. The inline tags and the comment line follow the chosen
/// 标记 (`LibraryMarkupRegistry`). The text stays plain; this reads its
/// structure for the editor, the lists, counts and export, all from the same
/// parse. Ranges are UTF-16 (`NSRange`), as TextKit uses them.
nonisolated enum MarkdownXL {
    // MARK: Blocks

    enum BlockKind: Equatable, Sendable {
        case paragraph
        case heading(Int)
        case unorderedList(level: Int)
        case orderedList(level: Int)
        case task(level: Int, done: Bool)
        case quote
        case commentBlock
        case codeFence
        case code
        case divider
        case tableRow
        case blank

        /// Kinds whose text carries inline marks.
        var hasInlineMarks: Bool {
            switch self {
            case .paragraph, .heading, .unorderedList, .orderedList, .task, .quote, .tableRow: true
            default: false
            }
        }

        var isList: Bool {
            switch self {
            case .unorderedList, .orderedList, .task: true
            default: false
            }
        }

        var listLevel: Int {
            switch self {
            case .unorderedList(let level), .orderedList(let level), .task(let level, _): level
            default: 0
            }
        }
    }

    /// A table line's place in its table.
    enum TableRole: Equatable, Sendable {
        case header, delimiter, body
    }

    struct TableRow: Equatable, Sendable {
        var role: TableRole
        /// The cells as written, without the pipes and the spaces around
        /// them. A cell the row leaves out is empty, at the line's end.
        var cells: [NSRange]
        /// Cells past the table's columns: GFM leaves them out of the table.
        var extra: [NSRange] = []
        /// The table's columns, as its delimiter row aligns them.
        var alignments: [LibraryTextObject.TableAlignment]
    }

    struct Block: Equatable, Sendable {
        var kind: BlockKind
        /// The line, without its line break.
        var range: NSRange
        /// The marks at the start of the line (“## ”, “- ”, “> ”, “- [ ] ”,
        /// “%% ”); empty when none.
        var markerRange: NSRange
        /// The text after the marks, before `closingRange`.
        var contentRange: NSRange
        /// A heading's closing #s, with the spaces before them; empty when none.
        var closingRange: NSRange
        /// How many quotes the line is in.
        var quoteDepth = 0
        /// The line begins a block of its own at the top of its sheet: what
        /// follows reads the same whatever comes above.
        var startsTopLevel = false
        /// A table row's cells.
        var table: TableRow?

        init(kind: BlockKind, range: NSRange, markerRange: NSRange, contentRange: NSRange,
             closingRange: NSRange? = nil, quoteDepth: Int = 0, startsTopLevel: Bool = false, table: TableRow? = nil) {
            self.kind = kind
            self.range = range
            self.markerRange = markerRange
            self.contentRange = contentRange
            self.closingRange = closingRange ?? NSRange(location: NSMaxRange(contentRange), length: 0)
            self.quoteDepth = quoteDepth
            self.startsTopLevel = startsTopLevel
            self.table = table
        }

        /// A line as the engine read it.
        init(_ line: MarkdownEngine.LineBlock, range: NSRange) {
            let marker = min(line.marker, range.length)
            let closing = min(line.closing, range.length - marker)
            let content = NSRange(location: range.location + marker, length: range.length - marker - closing)
            self.init(kind: line.kind, range: range, markerRange: NSRange(location: range.location, length: marker),
                      contentRange: content,
                      closingRange: NSRange(location: NSMaxRange(content), length: closing),
                      quoteDepth: line.quoteDepth, startsTopLevel: line.startsTopLevel,
                      table: line.table.map { table in
                          let shift = { (cell: NSRange) in NSRange(location: range.location + cell.location, length: cell.length) }
                          return TableRow(role: table.role, cells: table.cells.map(shift), extra: table.extra.map(shift),
                                          alignments: table.alignments)
                      })
        }
    }

    /// Every line of `text` as a block, and an empty last line after a final
    /// line break, as the editor shows it.
    static func blocks(in text: NSString,
                       markup: LibraryMarkupRegistry.Compiled = LibraryMarkupRegistry.active) -> [Block] {
        blocks(of: MarkdownEngine.Span(text, lines: NSRange(location: 0, length: text.length), endingLine: true),
               markup: markup)
    }

    static func blocks(in text: String) -> [Block] { blocks(in: text as NSString) }

    private static func blocks(of span: MarkdownEngine.Span, markup: LibraryMarkupRegistry.Compiled) -> [Block] {
        let lines = span.lines
        let read = MarkdownEngine.lineBlocks(span, markup: markup)
        var blocks: [Block] = []
        blocks.reserveCapacity(read.count)
        for index in 0..<lines.count { blocks.append(Block(read[index], range: lines.range(index))) }
        return blocks
    }

    /// The blocks of the lines touching `range`, read together with the lines
    /// above them that their structure depends on: the code fence, list,
    /// quote or table they belong to. `wholeTables` adds the rest of the
    /// tables the lines are in.
    static func blocks(in text: NSString, around range: NSRange, wholeTables: Bool = false,
                       markup: LibraryMarkupRegistry.Compiled = LibraryMarkupRegistry.active) -> [Block] {
        let length = text.length
        let start = min(max(0, range.location), length)
        let end = min(max(start, NSMaxRange(range)), length)
        let target = text.lineRange(for: NSRange(location: start, length: end - start))
        let from = contextStart(of: target.location, in: text)
        // The line after the last one says whether that one heads a table.
        var past = 1
        while true {
            var through = NSMaxRange(target)
            for _ in 0..<past where through < length {
                through = NSMaxRange(text.lineRange(for: NSRange(location: through, length: 0)))
            }
            let span = MarkdownEngine.Span(text, lines: NSRange(location: from, length: through - from), endingLine: true)
            let read = blocks(of: span, markup: markup)
            guard var first = read.firstIndex(where: { $0.range.location >= target.location }) else { return [] }
            var last = first
            while last + 1 < read.count, read[last + 1].range.location < NSMaxRange(target) { last += 1 }
            if wholeTables {
                while first > 0, let role = read[first].table?.role, role != .header, read[first - 1].table != nil {
                    first -= 1
                }
                while last + 1 < read.count, let role = read[last + 1].table?.role, role != .header { last += 1 }
                // The table may go on past what was read.
                if last == read.count - 1, read[last].table != nil, through < length {
                    past *= 4
                    continue
                }
            }
            return Array(read[first...last])
        }
    }

    /// The line `location` is on, read in its context.
    static func block(at location: Int, in text: NSString,
                      markup: LibraryMarkupRegistry.Compiled = LibraryMarkupRegistry.active) -> Block {
        let line = text.lineRange(for: NSRange(location: min(max(0, location), text.length), length: 0))
        if let block = blocks(in: text, around: NSRange(location: line.location, length: 0), markup: markup).first {
            return block
        }
        let empty = NSRange(location: line.location, length: 0)
        return Block(kind: .blank, range: empty, markerRange: empty, contentRange: empty)
    }

    /// The line a reading of the line at `location` starts from: the line
    /// itself, unless it may belong to something begun above — a code fence
    /// open there, or an indented, quoted or table line under a list, quote
    /// or table. Looks back a bounded way; a sheet break ends the search.
    static func contextStart(of location: Int, in text: NSString) -> Int {
        var start = text.lineRange(for: NSRange(location: min(max(0, location), text.length), length: 0)).location
        let fences = FenceLines(before: start, in: text)
        for _ in 0..<4 {
            var looked = 0
            while start > 0, looked < 400 {
                let line = text.lineRange(for: NSRange(location: start, length: 0))
                guard continuesAbove(line, in: text) else { break }
                let previous = text.lineRange(for: NSRange(location: start - 1, length: 0))
                if isSheetBreak(previous, in: text) { break }
                start = previous.location
                looked += 1
            }
            // A fence open above: read from its opening line, and what that is in.
            guard let fence = fences.open(before: start), fence < start else { break }
            start = fence
        }
        return start
    }

    /// Whether the line may be part of a block that began above it.
    private static func continuesAbove(_ line: NSRange, in text: NSString) -> Bool {
        guard line.length > 0 else { return false }
        let first = text.character(at: line.location)
        // Indented, quoted or blank: inside a list item or a quote, maybe.
        if first == 0x20 || first == 0x09 || first == 0x3E || isLineBreak(first) { return true }
        // A table row, or a line under one.
        if text.range(of: "|", options: .literal, range: line).location != NSNotFound { return true }
        guard line.location > 0 else { return false }
        let previous = text.lineRange(for: NSRange(location: line.location - 1, length: 0))
        return text.range(of: "|", options: .literal, range: previous).location != NSNotFound
    }

    private static func isSheetBreak(_ line: NSRange, in text: NSString) -> Bool {
        var end = NSMaxRange(line)
        while end > line.location, isLineBreak(text.character(at: end - 1)) { end -= 1 }
        return end - line.location == 1 && text.character(at: line.location) == 0x2063
    }

    /// The fence lines (``` or ~~~ after any quote marks and indent) since the
    /// last sheet break before a location, found by searching, not line by line.
    private struct FenceLines {
        struct Fence {
            let start: Int
            let fence: unichar
            let length: Int
            let closes: Bool
            let opens: Bool
        }

        private(set) var fences: [Fence] = []

        init(before location: Int, in text: NSString) {
            guard location > 0 else { return }
            var from = 0
            let lastBreak = text.range(of: MarkdownXL.sheetBreak, options: [.literal, .backwards],
                                       range: NSRange(location: 0, length: min(location, text.length)))
            if lastBreak.location != NSNotFound {
                from = NSMaxRange(text.lineRange(for: NSRange(location: lastBreak.location, length: 0)))
            }
            func next(_ mark: String, from: Int) -> Int? {
                let found = text.range(of: mark, options: .literal, range: NSRange(location: from, length: location - from))
                return found.location == NSNotFound ? nil : found.location
            }
            // Each mark is searched for again only once the reading has passed it.
            var backticks = next("```", from: from)
            var tildes = next("~~~", from: from)
            while from < location {
                if let found = backticks, found < from { backticks = next("```", from: from) }
                if let found = tildes, found < from { tildes = next("~~~", from: from) }
                guard let found = [backticks, tildes].compactMap({ $0 }).min() else { break }
                let line = text.lineRange(for: NSRange(location: found, length: 0))
                if let fence = Self.fence(line, in: text) { fences.append(fence) }
                from = NSMaxRange(line)
            }
        }

        /// The start of the line whose fence is still open at `location`.
        func open(before location: Int) -> Int? {
            var open: Fence?
            for fence in fences where fence.start < location {
                if let current = open {
                    if fence.fence == current.fence, fence.length >= current.length, fence.closes { open = nil }
                } else if fence.opens {
                    open = fence
                }
            }
            return open?.start
        }

        /// A line holding a fence after its quote marks and indent.
        private static func fence(_ line: NSRange, in text: NSString) -> Fence? {
            var cursor = line.location
            var end = NSMaxRange(line)
            while end > cursor, MarkdownXL.isLineBreak(text.character(at: end - 1)) { end -= 1 }
            while cursor < end, [0x20, 0x09, 0x3E].contains(text.character(at: cursor)) { cursor += 1 }
            guard cursor < end else { return nil }
            let fence = text.character(at: cursor)
            guard fence == 0x60 || fence == 0x7E else { return nil }
            var run = 0
            while cursor < end, text.character(at: cursor) == fence { run += 1; cursor += 1 }
            guard run >= 3 else { return nil }
            var backtick = false
            var blank = true
            while cursor < end {
                let unit = text.character(at: cursor)
                if unit == 0x60 { backtick = true }
                if unit != 0x20 && unit != 0x09 { blank = false }
                cursor += 1
            }
            // A backtick fence's info string holds no backtick.
            return Fence(start: line.location, fence: fence, length: run, closes: blank,
                         opens: fence == 0x7E || !backtick)
        }
    }

    /// The start of the line whose code fence is still open at `location`
    /// (a line start), nil when none is.
    static func openFence(before location: Int, in text: NSString) -> Int? {
        FenceLines(before: location, in: text).open(before: location)
    }

    static func isLineBreak(_ unit: unichar) -> Bool {
        unit == 0x0A || unit == 0x0D || unit == 0x85 || unit == 0x2028 || unit == 0x2029
    }

    /// The line between two sheets edited together (接合 or chosen
    /// together). Never part of a sheet's own text.
    static let sheetBreak = "\u{2063}"

    /// The level of an ATX heading written as `line` (# to ######, then a
    /// space, a tab or nothing), nil when it is no heading.
    static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard let next = rest.first else { return hashes }
        return next == " " || next == "\t" ? hashes : nil
    }

    // MARK: Inline marks

    enum InlineKind: Equatable, Sendable {
        case strong, emphasis, highlight, delete, comment, code, link, wikiLink, image, footnote, tag
    }

    struct InlineSpan: Equatable, Sendable {
        var kind: InlineKind
        /// Marks and text together.
        var range: NSRange
        /// What a reader sees: the text between the marks, a link's label.
        var contentRange: NSRange
        /// The marks themselves, and a link's address.
        var markupRanges: [NSRange]
        /// A link's address, a 双链's sheet title, a tag's name.
        var target: String?
        /// A wiki link's heading/block anchor. `target` keeps its original title-only contract.
        var fragment: String? = nil
    }

    /// The marks of `block`'s text, nested ones included; a table row's are
    /// read cell by cell, as GFM reads a row.
    static func inlineSpans(of block: Block, in text: NSString,
                            markup: LibraryMarkupRegistry.Compiled = LibraryMarkupRegistry.active) -> [InlineSpan] {
        guard block.kind.hasInlineMarks else { return [] }
        if let table = block.table {
            guard table.role != .delimiter else { return [] }
            return table.cells.flatMap { inlineSpans(in: text, range: $0, markup: markup) }
        }
        return inlineSpans(in: text, range: block.contentRange, markup: markup)
    }

    /// The marks inside `range` (one line's text), nested ones included,
    /// outer ones first.
    static func inlineSpans(in text: NSString, range: NSRange,
                            markup: LibraryMarkupRegistry.Compiled = LibraryMarkupRegistry.active) -> [InlineSpan] {
        guard range.length > 0, range.location >= 0, NSMaxRange(range) <= text.length else { return [] }
        var units = [unichar](repeating: 0, count: range.length)
        units.withUnsafeMutableBufferPointer { text.getCharacters($0.baseAddress!, range: range) }
        var nodes: [MarkdownEngine.InlineNode]
        if let masked = markup.masking(units) {
            nodes = masked.withUnsafeBufferPointer { MarkdownEngine.inlineNodes($0, at: range.location) }
            // An address keeps the tags written in it.
            if nodes.contains(where: { $0.destination != nil }) {
                let plain = units.withUnsafeBufferPointer { MarkdownEngine.inlineNodes($0, at: range.location) }
                for index in nodes.indices where nodes[index].destination != nil {
                    if let same = plain.first(where: { $0.kind == nodes[index].kind && $0.range == nodes[index].range }) {
                        nodes[index].destination = same.destination
                    }
                }
            }
        } else {
            nodes = units.withUnsafeBufferPointer { MarkdownEngine.inlineNodes($0, at: range.location) }
        }
        // Most lines hold no mark at all.
        if nodes.isEmpty, !units.contains(where: { $0 == 0x5B || $0 == 0x23 || markup.ownFirstUnits.contains($0) }) {
            return []
        }
        var reader = InlineReader(text: text, units: units, base: range.location, nodes: nodes, markup: markup)
        reader.read(range)
        return reader.result()
    }

    static func inlineSpans(in text: String) -> [InlineSpan] {
        let string = text as NSString
        return inlineSpans(in: string, range: NSRange(location: 0, length: string.length))
    }

    /// Turns cmark's inline nodes into spans, then reads Markdown XL's own
    /// marks in what cmark left as text: [[双链]], [^脚注], #标签 and the
    /// markup's tags cmark does not read (`::`, `==`, `||`, `++`, a custom one).
    private struct InlineReader {
        let text: NSString
        /// The units of the range read, from `base` in the text.
        let units: [unichar]
        let base: Int
        let nodes: [MarkdownEngine.InlineNode]
        let markup: LibraryMarkupRegistry.Compiled
        private var spans: [InlineSpan] = []
        /// Spans whose insides are read as one piece: comments, images, code.
        private var sealed: [NSRange] = []

        init(text: NSString, units: [unichar], base: Int, nodes: [MarkdownEngine.InlineNode],
             markup: LibraryMarkupRegistry.Compiled) {
            self.text = text
            self.units = units
            self.base = base
            self.nodes = nodes
            self.markup = markup
        }

        /// The unit at `index` in the text, which lies in the range read.
        private func unit(_ index: Int) -> unichar { units[index - base] }

        mutating func read(_ range: NSRange) {
            var children: [Int: [Int]] = [:]
            for (index, node) in nodes.enumerated() { children[node.parent, default: []].append(index) }
            for (index, node) in nodes.enumerated() { add(node, index: index) }
            readScope(range, children: children[-1] ?? [], all: children)
        }

        func result() -> [InlineSpan] {
            spans.filter { span in
                !sealed.contains { NSLocationInRange(span.range.location, $0) && $0 != span.range
                    && NSMaxRange(span.range) <= NSMaxRange($0) }
            }.sorted { $0.range.location == $1.range.location ? $0.range.length > $1.range.length
                : $0.range.location < $1.range.location }
        }

        /// A cmark node as a span, when the markup has a mark for it.
        private mutating func add(_ node: MarkdownEngine.InlineNode, index: Int) {
            let range = node.range
            switch node.kind {
            case .emphasis, .strong, .strikethrough:
                let width = node.kind == .emphasis ? 1 : 2
                guard range.length >= 2 * width else { return }
                let tag = text.substring(with: NSRange(location: range.location, length: width))
                guard let kind = markup.kind(ofTag: tag) else { return }
                spans.append(paired(kind, range: range, width: width, closingWidth: width))
                if kind == .comment || kind == .code { sealed.append(range) }
            case .code:
                var run = 0
                while run < range.length, unit(range.location + run) == 0x60 { run += 1 }
                guard run > 0, range.length >= 2 * run, markup.kind(ofTag: "`") == .code else { return }
                spans.append(paired(.code, range: range, width: run, closingWidth: run))
                sealed.append(range)
            case .link, .image:
                if node.isAutolink {
                    let angled = unit(range.location) == 0x3C && range.length >= 2
                    let content = angled ? NSRange(location: range.location + 1, length: range.length - 2) : range
                    let marks = angled ? [NSRange(location: range.location, length: 1),
                                          NSRange(location: NSMaxRange(range) - 1, length: 1)] : []
                    spans.append(InlineSpan(kind: .link, range: range, contentRange: content, markupRanges: marks,
                                            target: node.destination ?? text.substring(with: content)))
                    return
                }
                let open = node.kind == .image ? 2 : 1
                let labelEnd = node.labelEnd == NSNotFound ? NSMaxRange(range) - 1 : node.labelEnd
                guard labelEnd >= range.location + open, labelEnd < NSMaxRange(range) else { return }
                spans.append(InlineSpan(kind: node.kind == .image ? .image : .link, range: range,
                                        contentRange: NSRange(location: range.location + open,
                                                              length: labelEnd - range.location - open),
                                        markupRanges: [NSRange(location: range.location, length: open),
                                                       NSRange(location: labelEnd, length: NSMaxRange(range) - labelEnd)],
                                        target: node.destination ?? ""))
                if node.kind == .image { sealed.append(range) }
            case .text, .html, .other:
                return
            }
        }

        private func paired(_ kind: InlineKind, range: NSRange, width: Int, closingWidth: Int) -> InlineSpan {
            InlineSpan(kind: kind, range: range,
                       contentRange: NSRange(location: range.location + width, length: range.length - width - closingWidth),
                       markupRanges: [NSRange(location: range.location, length: width),
                                      NSRange(location: NSMaxRange(range) - closingWidth, length: closingWidth)],
                       target: nil)
        }

        /// Reads one node's text (`range`), with `children` its child nodes:
        /// the marks are looked for in the text between them, then in the
        /// children that hold text of their own.
        private mutating func readScope(_ range: NSRange, children: [Int], all: [Int: [Int]]) {
            let opaque = children.compactMap { index -> NSRange? in
                nodes[index].kind == .text ? nil : nodes[index].range
            }
            scan(from: range.location, to: NSMaxRange(range), opaque: opaque)
            for index in children {
                let node = nodes[index]
                let inner: NSRange
                switch node.kind {
                case .emphasis:
                    guard node.range.length >= 2 else { continue }
                    inner = NSRange(location: node.range.location + 1, length: node.range.length - 2)
                case .strong, .strikethrough:
                    guard node.range.length >= 4 else { continue }
                    inner = NSRange(location: node.range.location + 2, length: node.range.length - 4)
                case .link where !node.isAutolink && node.labelEnd != NSNotFound:
                    inner = NSRange(location: node.range.location + 1, length: max(0, node.labelEnd - node.range.location - 1))
                default:
                    continue
                }
                readScope(inner, children: all[index] ?? [], all: all)
            }
        }

        // MARK: Markdown XL's own marks

        private func isSpace(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x09 || unit == 0x3000 }

        private func isASCIIWord(_ unit: unichar) -> Bool {
            (unit >= 0x30 && unit <= 0x39) || (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A)
        }

        /// CommonMark escapes ASCII punctuation.
        private func isEscapable(_ unit: unichar) -> Bool {
            (unit >= 0x21 && unit <= 0x2F) || (unit >= 0x3A && unit <= 0x40) || (unit >= 0x5B && unit <= 0x60)
                || (unit >= 0x7B && unit <= 0x7E)
        }

        /// The opaque range (a child node) starting at or holding `index`.
        private func opaqueEnd(at index: Int, _ opaque: [NSRange]) -> Int? {
            for range in opaque where NSLocationInRange(index, range) { return NSMaxRange(range) }
            return nil
        }

        /// The next position to look at after `index`: past an escape or a child node.
        private func next(_ index: Int, end: Int, _ opaque: [NSRange]) -> Int {
            if let skip = opaqueEnd(at: index, opaque) { return skip }
            if unit(index) == 0x5C, index + 1 < end, isEscapable(unit(index + 1)) {
                return index + 2
            }
            return index + 1
        }

        private func has(_ token: [unichar], at index: Int, end: Int) -> Bool {
            guard index + token.count <= end else { return false }
            for (offset, expected) in token.enumerated() where unit(index + offset) != expected { return false }
            return true
        }

        /// The first `units` at or after `from`, outside escapes and child nodes.
        private func find(_ token: [unichar], from: Int, end: Int, _ opaque: [NSRange]) -> Int? {
            var index = from
            while index + token.count <= end {
                if opaqueEnd(at: index, opaque) == nil, has(token, at: index, end: end),
                   !(index > from && isEscaped(index)) {
                    return index
                }
                index = next(index, end: end, opaque)
            }
            return nil
        }

        private func isEscaped(_ index: Int) -> Bool {
            var backslashes = 0
            var cursor = index - 1
            while cursor >= base, unit(cursor) == 0x5C { backslashes += 1; cursor -= 1 }
            return backslashes % 2 == 1
        }

        private mutating func scan(from start: Int, to end: Int, opaque: [NSRange]) {
            var index = start
            while index < end {
                if opaqueEnd(at: index, opaque) == nil, let consumed = match(at: index, end: end, opaque: opaque) {
                    index = consumed
                } else {
                    index = next(index, end: end, opaque)
                }
            }
        }

        private mutating func match(at index: Int, end: Int, opaque: [NSRange]) -> Int? {
            let first = unit(index)
            if first == 0x5C { return nil }
            // [[双链]] / [[标题|显示文字]]
            if first == 0x5B, has([0x5B, 0x5B], at: index, end: end) {
                guard let close = find([0x5D, 0x5D], from: index + 2, end: end, opaque), close > index + 2 else { return nil }
                let inner = NSRange(location: index + 2, length: close - index - 2)
                let pipe = find([0x7C], from: inner.location, end: NSMaxRange(inner), opaque)
                var content = inner
                var marks = [NSRange(location: index, length: 2), NSRange(location: close, length: 2)]
                let target: String
                if let pipe {
                    target = text.substring(with: NSRange(location: inner.location, length: pipe - inner.location))
                    content = NSRange(location: pipe + 1, length: NSMaxRange(inner) - pipe - 1)
                    marks.append(NSRange(location: inner.location, length: pipe - inner.location + 1))
                } else {
                    target = text.substring(with: inner)
                }
                let decoded = LibraryTextObject.decodeInlineText(target)
                spans.append(InlineSpan(kind: .wikiLink, range: NSRange(location: index, length: close + 2 - index),
                                        contentRange: content, markupRanges: marks,
                                        target: MarkdownXL.wikiTargetTitle(decoded),
                                        fragment: LibraryDocumentLink(decoded).anchor))
                return close + 2
            }
            // [^脚注]
            if first == 0x5B, index + 1 < end, unit(index + 1) == 0x5E {
                guard let close = balancedClose(open: index, end: end, opaque) else { return nil }
                let whole = NSRange(location: index, length: close + 1 - index)
                spans.append(InlineSpan(kind: .footnote, range: whole, contentRange: whole, markupRanges: [whole],
                                        target: LibraryTextObject.decodeInlineText(
                                            text.substring(with: NSRange(location: index + 2, length: close - index - 2)))))
                sealed.append(whole)
                return close + 1
            }
            // #标签: after a space or a line's start; digits alone are a number (“#3”).
            if first == 0x23 {
                if index > base {
                    let before = unit(index - 1)
                    guard isSpace(before) || MarkdownXL.isLineBreak(before) else { return nil }
                }
                var cursor = index + 1
                while cursor < end, opaqueEnd(at: cursor, opaque) == nil, isTagCharacter(unit(cursor)) {
                    cursor += 1
                }
                guard cursor > index + 1 else { return nil }
                let name = NSRange(location: index + 1, length: cursor - index - 1)
                guard text.substring(with: name).contains(where: { !$0.isNumber }) else { return nil }
                let whole = NSRange(location: index, length: cursor - index)
                spans.append(InlineSpan(kind: .tag, range: whole, contentRange: whole,
                                        markupRanges: [NSRange(location: index, length: 1)],
                                        target: text.substring(with: name)))
                return cursor
            }
            // The markup's tags cmark does not read: ::突出显示:: ||修正|| ++注释++ …
            guard markup.ownFirstUnits.contains(first) else { return nil }
            for token in markup.ownTokens where has(token.units, at: index, end: end) {
                switch token.kind {
                case .code: return matchCode(token.units, at: index, end: end, opaque)
                case .emphasis where token.units.count == 1:
                    return matchEmphasis(token.units[0], at: index, end: end, opaque)
                default:
                    return matchPaired(token, at: index, end: end, opaque)
                }
            }
            return nil
        }

        /// A footnote's ] after nested brackets.
        private func balancedClose(open: Int, end: Int, _ opaque: [NSRange]) -> Int? {
            var depth = 1
            var cursor = open + 1
            while cursor < end {
                if opaqueEnd(at: cursor, opaque) == nil {
                    let current = unit(cursor)
                    if current == 0x5B { depth += 1 }
                    if current == 0x5D {
                        depth -= 1
                        if depth == 0 { return cursor }
                    }
                }
                cursor = next(cursor, end: end, opaque)
            }
            return nil
        }

        /// A tag of the markup's code: what is between is read as written.
        private mutating func matchCode(_ token: [unichar], at index: Int, end: Int, _ opaque: [NSRange]) -> Int? {
            let length = token.count
            guard let close = find(token, from: index + length, end: end, opaque), close > index + length else { return nil }
            let whole = NSRange(location: index, length: close + length - index)
            spans.append(paired(.code, range: whole, width: length, closingWidth: length))
            sealed.append(whole)
            return close + length
        }

        /// A pair of tags around text that neither starts nor ends with a space.
        private mutating func matchPaired(_ token: LibraryMarkupRegistry.Compiled.Token, at index: Int, end: Int,
                                          _ opaque: [NSRange]) -> Int? {
            let length = token.units.count
            let contentStart = index + length
            guard contentStart < end, !isSpace(unit(contentStart)) else { return nil }
            var search = contentStart + 1
            while let close = find(token.units, from: search, end: end, opaque) {
                if !isSpace(unit(close - 1)) {
                    let whole = NSRange(location: index, length: close + length - index)
                    spans.append(paired(token.kind, range: whole, width: length, closingWidth: length))
                    if token.kind == .comment {
                        sealed.append(whole)
                    } else {
                        scan(from: contentStart, to: close, opaque: opaque)
                    }
                    return close + length
                }
                search = close + 1
            }
            return nil
        }

        /// A one-character emphasis tag of a custom markup: not doubled.
        private mutating func matchEmphasis(_ tag: unichar, at index: Int, end: Int, _ opaque: [NSRange]) -> Int? {
            if tag == 0x5F, index > base, isASCIIWord(unit(index - 1)) { return nil }
            let contentStart = index + 1
            guard contentStart < end, !isSpace(unit(contentStart)),
                  unit(contentStart) != tag else { return nil }
            var search = contentStart + 1
            while let close = find([tag], from: search, end: end, opaque) {
                let doubled = close + 1 < end && unit(close + 1) == tag
                if !doubled, !isSpace(unit(close - 1)) {
                    let whole = NSRange(location: index, length: close + 1 - index)
                    spans.append(paired(.emphasis, range: whole, width: 1, closingWidth: 1))
                    scan(from: contentStart, to: close, opaque: opaque)
                    return close + 1
                }
                search = doubled ? close + 2 : close + 1
            }
            return nil
        }

        private func isTagCharacter(_ unit: unichar) -> Bool {
            guard let scalar = Unicode.Scalar(unit) else { return true } // surrogate halves: part of a letter
            if CharacterSet.alphanumerics.contains(scalar) { return true }
            return unit == 0x5F || unit == 0x2D || unit == 0x2F // _ - /
        }
    }

    /// `[[标题#小节]]` and `[[标题|文字]]` point at the sheet called 标题.
    static func wikiTargetTitle(_ raw: String) -> String {
        var target = raw
        if let hash = target.firstIndex(of: "#") { target = String(target[..<hash]) }
        return target.trimmingCharacters(in: .whitespaces)
    }

    /// Footnote bodies are parsed once when rendering, retaining escapes until
    /// then. `InlineSpan.target` is the decoded property shown by object editors.
    static func footnoteSource(_ span: InlineSpan, in text: NSString) -> String {
        guard span.kind == .footnote, span.range.length >= 3 else { return "" }
        return text.substring(with: NSRange(location: span.range.location + 2, length: span.range.length - 3))
    }

    // MARK: Reading a sheet

    /// The text of a block as a reader sees it: no marks, no comments, links
    /// as their labels, a table row's cells side by side. `keepingEscapes`
    /// leaves an escape's backslash in, as Ulysses' counter counts it.
    static func plainContent(of block: Block, in text: NSString, keepingEscapes: Bool = false) -> String {
        switch block.kind {
        case .blank, .commentBlock, .codeFence, .divider: return ""
        case .code: return text.substring(with: block.contentRange)
        case .tableRow:
            if let table = block.table {
                guard table.role != .delimiter else { return "" }
                // Cells past the table's columns too: the editor shows them.
                return (table.cells + table.extra).filter { $0.length > 0 }
                    .map { plain(text, range: $0, keepingEscapes: keepingEscapes) }.joined(separator: " ")
            }
            return plain(text, range: block.contentRange, keepingEscapes: keepingEscapes)
        default:
            return plain(text, range: block.contentRange, keepingEscapes: keepingEscapes)
        }
    }

    /// Inline text with every mark removed.
    static func plainInline(_ string: String, keepingEscapes: Bool = false) -> String {
        let text = string as NSString
        return plain(text, range: NSRange(location: 0, length: text.length), keepingEscapes: keepingEscapes)
    }

    private static func plain(_ text: NSString, range: NSRange, keepingEscapes: Bool) -> String {
        guard range.length > 0 else { return "" }
        var source = [unichar](repeating: 0, count: range.length)
        source.withUnsafeMutableBufferPointer { text.getCharacters($0.baseAddress!, range: range) }
        let spans = inlineSpans(in: text, range: range)
        // Text without marks, escapes or <br> reads as written.
        if spans.isEmpty, !source.contains(where: { $0 == 0x5C || $0 == 0x3C }) {
            return String(utf16CodeUnits: source, count: source.count)
        }
        let base = range.location
        // Per unit: 1 removed, 2 inside code (read as written).
        var marks = [UInt8](repeating: 0, count: range.length)
        func mark(_ part: NSRange, _ value: UInt8) {
            let from = max(0, part.location - base), to = min(range.length, NSMaxRange(part) - base)
            if from < to { for index in from..<to { marks[index] |= value } }
        }
        for span in spans {
            if span.kind == .code { mark(span.contentRange, 2) }
            switch span.kind {
            case .comment, .image, .footnote:
                mark(span.range, 1)
            case .tag:
                continue // “#场景” reads as written.
            default:
                for markup in span.markupRanges { mark(markup, 1) }
            }
        }
        var units: [unichar] = []
        units.reserveCapacity(range.length)
        var offset = 0
        let end = range.length
        while offset < end {
            if marks[offset] & 1 != 0 { offset += 1; continue }
            let unit = source[offset]
            let literal = marks[offset] & 2 != 0
            if !literal, unit == 0x5C, offset + 1 < end, marks[offset + 1] & 1 == 0,
               LibraryTextObject.isEscapable(source[offset + 1]) {
                if keepingEscapes { units.append(unit) }
                units.append(source[offset + 1]); offset += 2; continue
            }
            if !literal, unit == 0x3C,
               let length = LibraryTextObject.lineBreakLength(in: text, at: base + offset, end: base + end),
               !marks[offset..<(offset + length)].contains(where: { $0 & 1 != 0 }) {
                units.append(0x0A); offset += length; continue
            }
            units.append(unit)
            offset += 1
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    /// The lines counted by `TextStatistics`: plain text, blank lines kept,
    /// comment blocks, fences and dividers left out. Escapes stay: Ulysses
    /// counts “\::” as three characters.
    static func countableLines(_ markdown: String) -> [String] {
        let text = markdown as NSString
        var lines: [String] = []
        for block in blocks(in: text) {
            switch block.kind {
            case .commentBlock, .codeFence, .divider: continue
            case .blank: lines.append("")
            default: lines.append(plainContent(of: block, in: text, keepingEscapes: true))
            }
        }
        // The empty line after a final line break is not a line of the text.
        if let last = lines.last, last.isEmpty, markdown.hasSuffix("\n") || markdown.isEmpty { lines.removeLast() }
        return lines
    }

    /// A sheet's title: its first written line, without marks.
    static func title(of markdown: String) -> String {
        readingFirstLines(of: markdown) { text, isWhole in
            let blocks = self.blocks(in: text)
            // The last line read may head a table the next line would start.
            for block in blocks.dropLast(isWhole ? 0 : 1) {
                switch block.kind {
                case .blank, .commentBlock, .codeFence, .divider: continue
                default:
                    if block.table?.role == .delimiter { continue }
                    let title = plainContent(of: block, in: text).trimmingCharacters(in: .whitespaces)
                    if !title.isEmpty { return title }
                }
            }
            return isWhole ? "" : nil
        } ?? ""
    }

    /// What the sheet list shows under the title: the following text, flattened.
    static func excerpt(of markdown: String, limit: Int = 240) -> String {
        readingFirstLines(of: markdown) { text, isWhole in
            var pieces: [String] = []
            var total = 0
            var skippedTitle = false
            for block in blocks(in: text).dropLast(isWhole ? 0 : 1) where total < limit {
                let line = plainContent(of: block, in: text).trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty else { continue }
                if !skippedTitle { skippedTitle = true; continue }
                pieces.append(line)
                total += line.count + 1
            }
            guard total >= limit || isWhole else { return nil }
            let joined = pieces.joined(separator: " ")
            return joined.count > limit ? String(joined.prefix(limit)) : joined
        } ?? ""
    }

    /// Hands `read` the first lines of `markdown`, as few as it needs: a few
    /// kilobytes of whole lines, then eight times as many, until it answers
    /// or has had the whole text (`isWhole`). A long sheet is never bridged
    /// whole for its first lines: NSString reaches into a new copy of a
    /// String of millions of characters only after one pass over all of it.
    private static func readingFirstLines<Result>(of markdown: String,
                                                  _ read: (_ text: NSString, _ isWhole: Bool) -> Result?) -> Result? {
        let utf8 = markdown.utf8
        var limit = 4_096
        while let cut = utf8.index(utf8.startIndex, offsetBy: limit, limitedBy: utf8.endIndex), cut < utf8.endIndex {
            // Cut after a line feed: each line read is then the line the whole text has.
            if let newline = utf8[..<cut].lastIndex(of: 0x0A),
               let result = read(String(markdown[..<utf8.index(after: newline)]) as NSString, false) {
                return result
            }
            limit *= 8
        }
        return read(markdown as NSString, true)
    }

    struct Heading: Equatable, Sendable, Identifiable {
        var id: Int { location }
        let level: Int
        let title: String
        let location: Int
    }

    /// The headings, for 大纲.
    static func outline(of markdown: String) -> [Heading] {
        let text = markdown as NSString
        return blocks(in: text).compactMap { block in
            guard case .heading(let level) = block.kind else { return nil }
            let title = plainContent(of: block, in: text).trimmingCharacters(in: .whitespaces)
            return Heading(level: level, title: title, location: block.range.location)
        }
    }

    /// Every `[[双链]]` target and `[文字](地址)` address, in order.
    static func links(in markdown: String) -> (sheets: [String], addresses: [String]) {
        let text = markdown as NSString
        var sheets: [String] = [], addresses: [String] = []
        for block in blocks(in: text) where block.kind.hasInlineMarks {
            for span in inlineSpans(of: block, in: text) {
                if span.kind == .wikiLink, let target = span.target, !target.isEmpty { sheets.append(target) }
                if span.kind == .link, let target = span.target, !target.isEmpty { addresses.append(target) }
            }
        }
        return (sheets, addresses)
    }

    /// Every `#标签` written in the text, without the “#”.
    static func tags(in markdown: String) -> [String] {
        guard markdown.contains("#") else { return [] }
        let text = markdown as NSString
        var seen = Set<String>()
        var tags: [String] = []
        for block in blocks(in: text) where block.kind.hasInlineMarks {
            for span in inlineSpans(of: block, in: text) where span.kind == .tag {
                if let name = span.target, seen.insert(name).inserted { tags.append(name) }
            }
        }
        return tags
    }
}
