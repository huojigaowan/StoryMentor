import Foundation

/// An editable object projected from the author's Markdown. Its range is always
/// in the original UTF-16 text; changing a draft does not change that text until
/// the editor replaces `range` with `markdown` in a native undo transaction.
nonisolated struct LibraryTextObject: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case link, wikiLink, image, footnote, table
    }

    enum TableAlignment: String, CaseIterable, Sendable {
        case unspecified, left, center, right

        var separator: String {
            switch self {
            case .unspecified: "---"
            case .left: ":---"
            case .center: ":---:"
            case .right: "---:"
            }
        }
    }

    var kind: Kind
    var range: NSRange
    /// The exact source read when opening the object, for stale-edit checks.
    var source: String
    /// Link text, image description, or the complete footnote text.
    var label: String
    /// URL, attachment address, or complete wiki target (including a heading).
    var destination: String
    /// Header first, followed by body rows. The separator is not a data row.
    var rows: [[String]]
    /// `rows` as written, escapes and marks kept, for drawing the cells;
    /// empty for a draft.
    var writtenRows: [[String]]
    var alignments: [TableAlignment]
    /// Original line ranges, including the separator, excluding line endings.
    /// These are source metadata; a newly created draft has no line ranges.
    var rowRanges: [NSRange]

    init(kind: Kind, range: NSRange = NSRange(location: NSNotFound, length: 0), source: String = "",
         label: String = "", destination: String = "", rows: [[String]] = [], writtenRows: [[String]] = [],
         alignments: [TableAlignment] = [], rowRanges: [NSRange] = []) {
        self.kind = kind
        self.range = range
        self.source = source
        self.label = label
        self.destination = destination
        self.rows = rows
        self.writtenRows = writtenRows
        self.alignments = alignments
        self.rowRanges = rowRanges
    }

    var displayText: String {
        switch kind {
        case .link, .wikiLink: label.isEmpty ? destination : MarkdownXL.plainInline(label)
        case .image: label.isEmpty ? "图片" : label
        case .footnote: "脚注"
        case .table: "表格 \(rows.count) × \(rows.map(\.count).max() ?? 0)"
        }
    }

    /// Canonical Markdown for a changed object. An untouched object should keep
    /// `source`, so merely opening and cancelling never normalizes the document.
    var markdown: String {
        switch kind {
        case .link, .image:
            let prefix = kind == .image ? "!" : ""
            return "\(prefix)[\(Self.escapeInlineText(label))](\(Self.escapeDestination(destination)))"
        case .wikiLink:
            let target = Self.escapeInlineText(destination, escaping: "[]|")
            if label.isEmpty || label == destination { return "[[\(target)]]" }
            return "[[\(target)|\(Self.escapeInlineText(label, escaping: "[]|"))]]"
        case .footnote:
            return "[^\(Self.escapeInlineText(label))]"
        case .table:
            let width = max(1, rows.map(\.count).max() ?? 2)
            let data = rows.isEmpty ? [Array(repeating: "", count: width)] : rows
            func line(_ cells: [String]) -> String {
                let padded = cells + Array(repeating: "", count: max(0, width - cells.count))
                return "| " + padded.map { Self.escapeInlineText($0, escaping: "|") }.joined(separator: " | ") + " |"
            }
            let separator = (0..<width).map { index in
                (index < alignments.count ? alignments[index] : .unspecified).separator
            }
            return ([line(data[0]), "| " + separator.joined(separator: " | ") + " |"]
                    + data.dropFirst().map(line)).joined(separator: "\n")
        }
    }

    /// Escapes syntax without altering Chinese characters or Unicode grapheme
    /// clusters. A line break uses `<br>`; a literal `<br>` uses `\<br>` and is
    /// decoded only once, so the two values remain distinguishable.
    static func escapeInlineText(_ value: String, escaping characters: String = "[]") -> String {
        let escaped = Set(characters + "\\<")
        var result = ""
        for character in normalizedNewlines(value) {
            if character == "\n" { result += "<br>" }
            else {
                if escaped.contains(character) { result += "\\" }
                result.append(character)
            }
        }
        return result
    }

    /// Reads the escape convention shared by labels, footnotes and table cells.
    /// Unknown escapes stay intact (for example a Windows path's `\f`).
    static func decodeInlineText(_ value: String) -> String {
        decode(value, lineBreaks: true)
    }

    static func escapeDestination(_ value: String) -> String {
        var result = ""
        for character in normalizedNewlines(value) {
            if "\\()[]<>".contains(character) { result += "\\" }
            result.append(character)
        }
        // An address is one Markdown line. Newlines entered in an address are
        // URL-encoded instead of turning the rest of the object into prose.
        result = result.replacingOccurrences(of: "\n", with: "%0A")
        // CommonMark reads an address with spaces only between < and >.
        return result.contains(where: { $0 == " " || $0 == "\t" }) ? "<" + result + ">" : result
    }

    static func decodeDestination(_ value: String) -> String {
        decode(value, lineBreaks: false)
    }

    /// Finds whole objects intersecting `range`. A local query reads only the
    /// lines of the range and the tables touching it, in their context
    /// (`MarkdownXL.blocks(in:around:)`), protecting long manuscripts;
    /// `reading` hands over those blocks instead, from the editor's map of
    /// the sheet. Every reader shares the parse: GFM tables, CommonMark
    /// links and images, Markdown XL's 双链 and 脚注.
    static func objects(in text: NSString, range query: NSRange? = nil,
                        markup: LibraryMarkupRegistry.Compiled = LibraryMarkupRegistry.active,
                        reading: ((NSRange) -> [MarkdownXL.Block])? = nil) -> [Self] {
        guard text.length > 0 else { return [] }
        let requested: NSRange
        if let query {
            guard query.location != NSNotFound, query.location >= 0, query.length >= 0,
                  query.location <= text.length else { return [] }
            requested = NSRange(location: query.location, length: min(query.length, text.length - query.location))
        } else { requested = NSRange(location: 0, length: text.length) }
        let blocks: [MarkdownXL.Block]
        if query == nil {
            blocks = MarkdownXL.blocks(in: text, markup: markup)
        } else if let reading {
            blocks = reading(requested)
        } else {
            guard mayHoldObject(requested, in: text) else { return [] }
            blocks = MarkdownXL.blocks(in: text, around: requested, wholeTables: true, markup: markup)
        }
        let result = objects(in: text, blocks: blocks, markup: markup)
        guard query != nil else { return result }
        return result.filter { object in
            requested.length == 0
                ? requested.location >= object.range.location && requested.location < NSMaxRange(object.range)
                : NSIntersectionRange(requested, object.range).length > 0
        }
    }

    static func objects(in text: String) -> [Self] { objects(in: text as NSString) }

    /// The objects of `blocks`, whole lines read in order; a table's rows
    /// all come with its header.
    static func objects(in text: NSString, blocks: [MarkdownXL.Block],
                        markup: LibraryMarkupRegistry.Compiled = LibraryMarkupRegistry.active) -> [Self] {
        var result: [Self] = []
        var index = 0
        while index < blocks.count {
            let block = blocks[index]
            if let row = block.table {
                var end = index + 1
                while end < blocks.count, let next = blocks[end].table, next.role != .header { end += 1 }
                if row.role == .header, let table = table(blocks[index..<end], in: text) { result.append(table) }
                index = end
                continue
            }
            // Every inline object opens with [ or ![.
            if block.kind.hasInlineMarks,
               text.range(of: "[", options: .literal, range: block.contentRange).location != NSNotFound {
                result += inlineObjects(of: block, in: text, markup: markup)
            }
            index += 1
        }
        return result
    }

    /// Every object holds one: inline objects open with [ or ![, table rows with |.
    static let marks = CharacterSet(charactersIn: "[|")

    /// Whether the lines of `range` may hold an object, or be a row of a
    /// table above them, which every table line or the line over it shows
    /// with a | or a [.
    private static func mayHoldObject(_ range: NSRange, in text: NSString) -> Bool {
        var lines = text.lineRange(for: range)
        if lines.location > 0 {
            lines = NSUnionRange(lines, text.lineRange(for: NSRange(location: lines.location - 1, length: 0)))
        }
        return text.rangeOfCharacter(from: marks, options: [], range: lines).location != NSNotFound
    }

    // MARK: Inline objects

    private static func inlineObjects(of block: MarkdownXL.Block, in text: NSString,
                                      markup: LibraryMarkupRegistry.Compiled) -> [Self] {
        var objects: [Self] = []
        var covered = block.contentRange.location
        for span in MarkdownXL.inlineSpans(of: block, in: text, markup: markup) {
            // An object inside another (an image in a link's label) is part of it.
            guard span.range.location >= covered else { continue }
            let content = text.substring(with: span.contentRange)
            let object: Self
            switch span.kind {
            case .link:
                // An address written as itself (<https://…>, a bare one) is no object.
                guard text.character(at: span.range.location) == 0x5B else { continue }
                object = make(.link, span, in: text, label: decodeInlineText(content), destination: span.target ?? "")
            case .image:
                object = make(.image, span, in: text, label: decodeInlineText(content), destination: span.target ?? "")
            case .wikiLink:
                // The target is what precedes the |, or the whole when none.
                let target = span.markupRanges.count > 2
                    ? NSRange(location: span.markupRanges[2].location, length: span.markupRanges[2].length - 1)
                    : span.contentRange
                let destination = decodeInlineText(text.substring(with: target))
                object = make(.wikiLink, span, in: text,
                              label: span.markupRanges.count > 2 ? decodeInlineText(content) : destination,
                              destination: destination)
            case .footnote:
                object = make(.footnote, span, in: text, label: span.target ?? "")
            default:
                continue
            }
            objects.append(object)
            covered = NSMaxRange(span.range)
        }
        return objects
    }

    private static func make(_ kind: Kind, _ span: MarkdownXL.InlineSpan, in text: NSString,
                             label: String, destination: String = "") -> Self {
        Self(kind: kind, range: span.range, source: text.substring(with: span.range), label: label,
             destination: destination)
    }

    // MARK: Tables

    /// A GFM table: its header, delimiter and body rows. Cells past the
    /// table's columns are kept as columns of their own, so editing the
    /// table never drops the author's text.
    private static func table(_ lines: ArraySlice<MarkdownXL.Block>, in text: NSString) -> Self? {
        guard let first = lines.first, let header = first.table, header.role == .header,
              let last = lines.last else { return nil }
        var written: [[String]] = []
        for line in lines {
            guard let row = line.table, row.role != .delimiter else { continue }
            written.append((row.cells + row.extra).map { text.substring(with: $0) })
        }
        let width = max(header.alignments.count, written.map(\.count).max() ?? 0)
        written = written.map { $0 + Array(repeating: "", count: width - $0.count) }
        let range = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
        return Self(kind: .table, range: range, source: text.substring(with: range),
                    rows: written.map { $0.map(decodeInlineText) }, writtenRows: written,
                    alignments: header.alignments + Array(repeating: .unspecified,
                                                          count: max(0, width - header.alignments.count)),
                    rowRanges: lines.map(\.range))
    }

    /// The cells of a `| a | b |` line read on its own, escapes kept until
    /// an inline reader takes them. For text that is not read as a sheet,
    /// such as a 拉片 document; a sheet's rows come from its parse.
    static func tableSourceCells(_ line: String) -> [String]? {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.hasPrefix("|"), line.hasSuffix("|"), line.count >= 2 else { return nil }
        var cells: [String] = []
        var cell = ""
        var escaped = false
        for character in line.dropFirst() {
            if escaped { cell.append(character); escaped = false }
            else if character == "\\" { cell.append(character); escaped = true }
            else if character == "|" {
                cells.append(cell.trimmingCharacters(in: .whitespaces))
                cell = ""
            } else { cell.append(character) }
        }
        guard cell.isEmpty, !escaped, !cells.isEmpty else { return nil }
        return cells
    }

    /// CommonMark escapes any ASCII punctuation.
    static func isEscapable(_ unit: unichar) -> Bool {
        (unit >= 0x21 && unit <= 0x2F) || (unit >= 0x3A && unit <= 0x40) || (unit >= 0x5B && unit <= 0x60)
            || (unit >= 0x7B && unit <= 0x7E)
    }

    /// Recognizes only the line-break notation emitted for object properties.
    static func lineBreakLength(in text: NSString, at cursor: Int, end: Int) -> Int? {
        ["<br>", "<br/>", "<br />"].first(where: { has($0, at: cursor, in: text, end: end) })?.utf16.count
    }

    // MARK: Escaping helpers

    private static func has(_ token: String, at index: Int, in text: NSString, end: Int) -> Bool {
        let units = token.utf16
        guard index + units.count <= end else { return false }
        return units.enumerated().allSatisfy { text.character(at: index + $0.offset) == $0.element }
    }

    private static func normalizedNewlines(_ value: String) -> String {
        value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n")
    }

    private static func decode(_ value: String, lineBreaks: Bool) -> String {
        let text = value as NSString
        var result: [unichar] = []
        var cursor = 0
        while cursor < text.length {
            let unit = text.character(at: cursor)
            if unit == 0x5C, cursor + 1 < text.length, isEscapable(text.character(at: cursor + 1)) {
                result.append(text.character(at: cursor + 1)); cursor += 2; continue
            }
            if lineBreaks, unit == 0x3C {
                if let length = lineBreakLength(in: text, at: cursor, end: text.length) {
                    result.append(0x0A); cursor += length; continue
                }
            }
            result.append(unit)
            cursor += 1
        }
        return String(utf16CodeUnits: result, count: result.count)
    }
}
