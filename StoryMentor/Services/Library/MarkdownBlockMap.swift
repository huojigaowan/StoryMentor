import Foundation

/// The blocks of every line of a text being edited, kept as the text
/// changes. An edit is read again from the last line above it that begins a
/// block of its own — a paragraph, a heading, a whole list, quote or table,
/// a sheet break — until the new reading meets the old one at a line that
/// begins a block in both: from there on nothing reads differently. Typing
/// in a paragraph reads a line or two; opening a code fence reads to where
/// it closes. Ranges are UTF-16, as TextKit uses them.
nonisolated struct MarkdownBlockMap: Sendable {
    private(set) var lines = MarkdownEngine.Lines()
    private(set) var blocks: [MarkdownEngine.LineBlock] = []
    /// The length of the text read.
    private(set) var length = 0
    private(set) var markup: LibraryMarkupRegistry.Compiled?

    init() {}

    init(_ text: NSString, markup: LibraryMarkupRegistry.Compiled = LibraryMarkupRegistry.active) {
        read(text, markup: markup)
    }

    var isRead: Bool { markup != nil }

    var count: Int { lines.count }

    /// Reads all of `text`, and the empty line after a final line break.
    mutating func read(_ text: NSString, markup: LibraryMarkupRegistry.Compiled) {
        let span = MarkdownEngine.Span(text, lines: NSRange(location: 0, length: text.length), endingLine: true)
        lines = span.lines
        blocks = MarkdownEngine.lineBlocks(span, markup: markup)
        length = text.length
        self.markup = markup
    }

    /// Drops what was read; the next reader reads the text again.
    mutating func forget() {
        lines = MarkdownEngine.Lines()
        blocks = []
        length = 0
        markup = nil
    }

    // MARK: Reading

    /// The line holding `location`: the last line for the text's end.
    func line(at location: Int) -> Int {
        var low = 0, high = lines.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lines.starts[middle] <= location { low = middle } else { high = middle - 1 }
        }
        return low
    }

    func block(_ index: Int) -> MarkdownXL.Block {
        MarkdownXL.Block(blocks[index], range: lines.range(index))
    }

    /// The line holding `location`.
    func block(at location: Int) -> MarkdownXL.Block? {
        lines.count > 0 ? block(line(at: location)) : nil
    }

    /// The blocks of the lines `range` touches; with `wholeTables`, the
    /// rest of the tables they are in as well.
    func blocks(in range: NSRange, wholeTables: Bool = false) -> [MarkdownXL.Block] {
        guard lines.count > 0 else { return [] }
        var first = line(at: max(0, range.location))
        var last = range.length > 0 ? line(at: NSMaxRange(range) - 1) : first
        guard last >= first else { return [] }
        if wholeTables {
            while first > 0, let role = blocks[first].table?.role, role != .header, blocks[first - 1].table != nil {
                first -= 1
            }
            while last + 1 < lines.count, let role = blocks[last + 1].table?.role, role != .header { last += 1 }
        }
        return (first...last).map(block)
    }

    /// Each table's lines, header to last row: read off the map, without
    /// making a block of every line.
    func tableRanges() -> [NSRange] {
        var result: [NSRange] = []
        var first: Int?
        for index in blocks.indices {
            let role = blocks[index].table?.role
            if let start = first, role == nil || role == .header {
                result.append(NSUnionRange(lines.range(start), lines.range(index - 1)))
                first = nil
            }
            if role != nil, first == nil { first = index }
        }
        if let start = first { result.append(NSUnionRange(lines.range(start), lines.range(blocks.count - 1))) }
        return result
    }

    /// Whether the line holding `location` is code, or a fence around it.
    func isCode(at location: Int) -> Bool {
        guard lines.count > 0 else { return false }
        let kind = blocks[line(at: location)].kind
        return kind == .code || kind == .codeFence
    }

    // MARK: Editing

    /// The lines an edit gave new blocks: the edited ones and those it made
    /// read differently.
    struct Change: Equatable, Sendable {
        /// Their text, as it is now.
        var range: NSRange
        /// Their indices, as they are now.
        var lines: Range<Int>
        /// How many lines the edit added; below zero when it took some away.
        var shift: Int
    }

    /// After the characters in `range` (as they are now) replaced
    /// `range.length - delta` characters of the text read before: reads
    /// what the edit may change.
    @discardableResult
    mutating func edited(_ range: NSRange, changeInLength delta: Int, in text: NSString) -> Change {
        let oldCount = lines.count
        func readWhole(_ markup: LibraryMarkupRegistry.Compiled) -> Change {
            read(text, markup: markup)
            return Change(range: NSRange(location: 0, length: text.length), lines: 0..<lines.count,
                          shift: lines.count - oldCount)
        }
        guard let markup else { return Change(range: NSRange(location: 0, length: text.length), lines: 0..<0, shift: 0) }
        guard text.length - delta == length, lines.count > 0, range.location >= 0,
              NSMaxRange(range) <= text.length else {
            return readWhole(markup)
        }
        // The lines the edit touched, before it: from the one holding the
        // character before it (a line break there may join or split) to the
        // one holding the character after it.
        let firstEdited = line(at: max(0, range.location - 1))
        let lastEdited = line(at: min(NSMaxRange(range) - delta, length))
        // Reading starts at a line that began a block of its own and that
        // the edit did not touch: what is above it is as it was.
        var start = max(0, firstEdited - 1)
        while start > 0, !blocks[start].startsTopLevel { start -= 1 }
        var past = 8
        while true {
            let last = min(lines.count - 1, lastEdited + past)
            let reachesEnd = last == lines.count - 1
            let windowStart = lines.starts[start]
            let windowEnd = reachesEnd ? text.length : lines.ends[last] + delta
            let span = MarkdownEngine.Span(text, lines: NSRange(location: windowStart, length: windowEnd - windowStart),
                                           endingLine: reachesEnd)
            let read = MarkdownEngine.lineBlocks(span, markup: markup)
            let before = firstEdited - start
            let after = last - lastEdited
            let editedCount = span.lines.count - before - after
            guard editedCount >= 0, span.lines.starts.first == windowStart else { return readWhole(markup) }
            // Where the new reading meets the old: a line after the edit
            // that begins a block in both, and is not the last one read.
            var meet: (new: Int, old: Int)?
            if !reachesEnd {
                for offset in 0..<after {
                    let new = before + editedCount + offset
                    let old = lastEdited + 1 + offset
                    guard new < span.lines.count - 1 else { break }
                    if read[new].startsTopLevel, blocks[old].startsTopLevel { meet = (new, old); break }
                }
                guard meet != nil else {
                    past *= 4
                    continue
                }
            }
            let newCount = meet?.new ?? span.lines.count
            let oldEnd = meet?.old ?? lines.count
            // The lines read differently, and the edited ones.
            var changedFirst = Int.max, changedLast = -1
            for index in 0..<newCount {
                let old = index < before ? start + index
                    : (index >= before + editedCount ? lastEdited + 1 + (index - before - editedCount) : nil)
                if let old, Self.reads(read[index], as: blocks[old]) { continue }
                changedFirst = min(changedFirst, index)
                changedLast = index
            }
            splice(start: start, oldEnd: oldEnd, newLines: span.lines, newBlocks: read, newCount: newCount, delta: delta)
            length = text.length
            let shift = lines.count - oldCount
            guard changedLast >= 0 else {
                return Change(range: NSRange(location: range.location, length: 0), lines: firstEdited..<firstEdited,
                              shift: shift)
            }
            let from = lines.starts[start + changedFirst]
            return Change(range: NSRange(location: from, length: lines.ends[start + changedLast] - from),
                          lines: (start + changedFirst)..<(start + changedLast + 1), shift: shift)
        }
    }

    /// The same block, whether or not it begins one at the top.
    private static func reads(_ a: MarkdownEngine.LineBlock, as b: MarkdownEngine.LineBlock) -> Bool {
        var a = a
        a.startsTopLevel = b.startsTopLevel
        return a == b
    }

    private mutating func splice(start: Int, oldEnd: Int, newLines: MarkdownEngine.Lines,
                                 newBlocks: [MarkdownEngine.LineBlock], newCount: Int, delta: Int) {
        MarkdownEngine.shift(&lines.starts, from: oldEnd, by: delta)
        MarkdownEngine.shift(&lines.contentEnds, from: oldEnd, by: delta)
        MarkdownEngine.shift(&lines.ends, from: oldEnd, by: delta)
        lines.starts.replaceSubrange(start..<oldEnd, with: newLines.starts[0..<newCount])
        lines.contentEnds.replaceSubrange(start..<oldEnd, with: newLines.contentEnds[0..<newCount])
        lines.ends.replaceSubrange(start..<oldEnd, with: newLines.ends[0..<newCount])
        blocks.replaceSubrange(start..<oldEnd, with: newBlocks[0..<newCount])
    }
}

/// A value for each line of a text read again and again as it changes — a
/// sheet being written, a selection — worked out again only for the lines
/// whose text or block changed. The text read last is kept, to find what
/// changed: what lies between the parts it shares with the new text at the
/// start and at the end.
nonisolated struct MarkdownLineMemo<Value> {
    private(set) var map = MarkdownBlockMap()
    /// One for each line of `map`.
    private(set) var values: [Value] = []
    private var text: NSString?

    init() {}

    /// Reads `text`, working out `value` for the lines that changed since the
    /// text read last.
    mutating func read(_ text: NSString, markup: LibraryMarkupRegistry.Compiled,
                       value: (MarkdownXL.Block, NSString) -> Value) {
        defer { self.text = text }
        guard let previous = self.text, map.isRead, map.markup?.set == markup.set else {
            map.read(text, markup: markup)
            values = (0..<map.count).map { value(map.block($0), text) }
            return
        }
        guard previous !== text else { return }
        let (prefix, suffix) = Self.sharedEnds(previous, text)
        guard prefix < previous.length || prefix < text.length else { return }
        let change = map.edited(NSRange(location: prefix, length: text.length - prefix - suffix),
                                changeInLength: text.length - previous.length, in: text)
        // The lines before the changed ones are where they were; those after
        // them moved by the lines added.
        let lower = change.lines.lowerBound, upper = change.lines.upperBound - change.shift
        guard lower <= upper, upper <= values.count, values.count + change.shift == map.count else {
            values = (0..<map.count).map { value(map.block($0), text) }
            return
        }
        values.replaceSubrange(lower..<upper, with: change.lines.map { value(map.block($0), text) })
    }

    /// How many UTF-16 units `a` and `b` share at the start, and then how
    /// many more at the end; neither part cuts a surrogate pair in two.
    static func sharedEnds(_ a: NSString, _ b: NSString) -> (prefix: Int, suffix: Int) {
        let limit = min(a.length, b.length)
        let chunk = 4_096
        var left = [unichar](repeating: 0, count: chunk), right = left
        // The units the two chunks share, from their start or from their end.
        func shared(count: Int, fromEnd: Bool) -> Int {
            left.withUnsafeBufferPointer { left in
                right.withUnsafeBufferPointer { right in
                    if memcmp(left.baseAddress!, right.baseAddress!, count * 2) == 0 { return count }
                    var same = 0
                    if fromEnd {
                        while same < count, left[count - 1 - same] == right[count - 1 - same] { same += 1 }
                    } else {
                        while same < count, left[same] == right[same] { same += 1 }
                    }
                    return same
                }
            }
        }
        var prefix = 0
        while prefix < limit {
            let count = min(chunk, limit - prefix)
            let range = NSRange(location: prefix, length: count)
            a.getCharacters(&left, range: range)
            b.getCharacters(&right, range: range)
            let same = shared(count: count, fromEnd: false)
            prefix += same
            if same < count { break }
        }
        if prefix > 0, prefix < limit, UTF16.isLeadSurrogate(a.character(at: prefix - 1)) { prefix -= 1 }
        var suffix = 0
        let room = limit - prefix
        while suffix < room {
            let count = min(chunk, room - suffix)
            a.getCharacters(&left, range: NSRange(location: a.length - suffix - count, length: count))
            b.getCharacters(&right, range: NSRange(location: b.length - suffix - count, length: count))
            let same = shared(count: count, fromEnd: true)
            suffix += same
            if same < count { break }
        }
        if suffix > 0, UTF16.isTrailSurrogate(b.character(at: b.length - suffix)) { suffix -= 1 }
        return (prefix, suffix)
    }
}
