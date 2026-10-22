import Foundation
import Synchronization

/// A 标记 (markup), as Ulysses lets the author pick one: the tags written
/// for each inline mark and for a comment line. Markdown XL is the
/// 剧本工作室 dialect; Markdown reads only common Markdown; the author's own
/// (新建标记…) changes the tags. The first tag of a mark is the one the
/// menus write; every listed tag is read. Headings, lists, quotes, links,
/// `[[双链]]` and `#标签` are the same in every markup.
nonisolated struct LibraryMarkupSet: Codable, Hashable, Identifiable, Sendable {
    nonisolated enum Mark: String, Codable, CaseIterable, Identifiable, CodingKeyRepresentable, Sendable {
        case strong, emphasis, highlight, delete, comment, code, commentBlock

        var id: String { rawValue }

        var title: String {
            switch self {
            case .strong: "粗体"
            case .emphasis: "重点"
            case .highlight: "突出显示"
            case .delete: "修正"
            case .comment: "注释"
            case .code: "代码"
            case .commentBlock: "注释块"
            }
        }

        var inlineKind: MarkdownXL.InlineKind? {
            switch self {
            case .strong: .strong
            case .emphasis: .emphasis
            case .highlight: .highlight
            case .delete: .delete
            case .comment: .comment
            case .code: .code
            case .commentBlock: nil
            }
        }

        var isLine: Bool { self == .commentBlock }
    }

    var id: String
    var title: String
    var isBuiltIn: Bool
    var tags: [Mark: [String]]

    func tags(_ mark: Mark) -> [String] { tags[mark] ?? [] }

    /// The tag the menus write, nil when this markup has none for `mark`.
    func primary(_ mark: Mark) -> String? { tags(mark).first }

    static let markdownXL = LibraryMarkupSet(
        id: "markdownXL", title: "Markdown XL", isBuiltIn: true,
        tags: [.strong: ["**", "__"], .emphasis: ["_", "*"], .highlight: ["::", "=="], .delete: ["||", "~~"],
               .comment: ["++"], .code: ["`"], .commentBlock: ["%%"]])

    /// Common Markdown: no highlight and no comments.
    static let markdown = LibraryMarkupSet(
        id: "markdown", title: "Markdown", isBuiltIn: true,
        tags: [.strong: ["**", "__"], .emphasis: ["*", "_"], .delete: ["~~"], .code: ["`"]])

    static let builtIn: [LibraryMarkupSet] = [markdownXL, markdown]

    static func builtIn(_ id: String) -> LibraryMarkupSet? { builtIn.first { $0.id == id } }

    func copy(titled title: String) -> LibraryMarkupSet {
        var copy = self
        copy.id = "custom-" + UUID().uuidString
        copy.title = title
        copy.isBuiltIn = false
        return copy
    }

    // MARK: Checking a tag

    enum TagProblem: Equatable {
        case empty, tooLong, reserved, taken(Mark)

        var message: String {
            switch self {
            case .empty: "标记不能为空。"
            case .tooLong: "标记最多 3 个字符。"
            case .reserved: "字母、数字、空格和 # [ ] ( ) ! < > \\ 不能用作标记，也不能单独用 | 或 -。"
            case .taken(let mark): "这个标记已用于「\(mark.title)」。"
            }
        }
    }

    /// Characters the rest of the syntax needs.
    private static let reserved = Set("#[]()!<>\\")

    /// Why `tag` cannot be one of `mark`'s tags, nil when it can.
    func problem(with tag: String, for mark: Mark) -> TagProblem? {
        guard !tag.isEmpty else { return .empty }
        guard tag.count <= 3 else { return .tooLong }
        if tag.contains(where: { $0.isLetter || $0.isNumber || $0.isWhitespace || Self.reserved.contains($0) })
            || tag == "|" || tag == "-" || tag == "+" || tag == ">" {
            return .reserved
        }
        for other in Mark.allCases where other != mark && tags(other).contains(tag) { return .taken(other) }
        return nil
    }

    // MARK: Converting text

    /// `text` with the tags of `source` written as this markup's. Marks this
    /// markup has no tag for keep the tags they had.
    func converting(_ text: String, from source: LibraryMarkupSet) -> String {
        guard source.tags != tags else { return text }
        let string = text as NSString
        let compiled = LibraryMarkupRegistry.Compiled(source)
        var edits: [(NSRange, String)] = []
        for block in MarkdownXL.blocks(in: string, markup: compiled) {
            if block.kind == .commentBlock, let prefix = compiled.commentPrefix(at: block.range.location, in: string),
               let tag = primary(.commentBlock) {
                edits.append((NSRange(location: block.range.location, length: (prefix as NSString).length), tag))
            } else if block.kind.hasInlineMarks {
                for span in MarkdownXL.inlineSpans(of: block, in: string, markup: compiled) {
                    guard let mark = Mark.allCases.first(where: { $0.inlineKind == span.kind }),
                          let tag = primary(mark), span.markupRanges.count == 2 else { continue }
                    for range in span.markupRanges where string.substring(with: range) != tag {
                        edits.append((range, tag))
                    }
                }
            }
        }
        guard !edits.isEmpty else { return text }
        let result = NSMutableString(string: string)
        for (range, tag) in edits.sorted(by: { $0.0.location > $1.0.location }) {
            result.replaceCharacters(in: range, with: tag)
        }
        return result as String
    }
}

/// The markup every reader of the text uses: the editor, counts, titles,
/// export. Set once at launch and whenever the author picks another.
nonisolated enum LibraryMarkupRegistry {
    /// A markup ready for the parser: its tags as UTF-16, longest first.
    struct Compiled: Sendable {
        struct Token: Sendable {
            let units: [unichar]
            let kind: MarkdownXL.InlineKind
        }

        let set: LibraryMarkupSet
        let inline: [Token]
        /// The tags cmark does not read (`::`, `==`, `||`, `++`, the author's
        /// own), which `MarkdownXL` reads in the text cmark leaves.
        let ownTokens: [Token]
        let ownFirstUnits: Set<unichar>
        /// The author's own tags holding a * _ ` or ~ (`*!`, `_^`): cmark
        /// would read that character as its own mark first, so they are
        /// hidden from it, and win as they did before cmark.
        let maskedTokens: [Token]
        let commentPrefixes: [String]
        let commentPrefixUnits: [[unichar]]
        private let kinds: [String: MarkdownXL.InlineKind]

        init(_ set: LibraryMarkupSet) {
            self.set = set
            var tokens: [Token] = []
            var kinds: [String: MarkdownXL.InlineKind] = [:]
            for mark in LibraryMarkupSet.Mark.allCases {
                guard let kind = mark.inlineKind else { continue }
                for tag in set.tags(mark) where !tag.isEmpty {
                    tokens.append(Token(units: Array(tag.utf16), kind: kind))
                    if kinds[tag] == nil { kinds[tag] = kind }
                }
            }
            inline = tokens.sorted { $0.units.count > $1.units.count }
            ownTokens = inline.filter { !Self.isReadByCMark($0.units) }
            ownFirstUnits = Set(ownTokens.compactMap(\.units.first))
            maskedTokens = ownTokens.filter { token in
                token.units.contains { $0 == 0x2A || $0 == 0x5F || $0 == 0x60 || $0 == 0x7E }
            }
            commentPrefixes = set.tags(.commentBlock).filter { !$0.isEmpty }.sorted { $0.count > $1.count }
            commentPrefixUnits = commentPrefixes.map { Array($0.utf16) }
            self.kinds = kinds
        }

        /// Runs of * or _ (emphasis), of ` (code), and ~~.
        private static func isReadByCMark(_ units: [unichar]) -> Bool {
            guard let first = units.first, units.allSatisfy({ $0 == first }) else { return false }
            return first == 0x2A || first == 0x5F || first == 0x60 || (first == 0x7E && units.count == 2)
        }

        /// `units` with each of `maskedTokens` written over by % (one unit
        /// for one, so places stay the same), escapes skipped; nil when
        /// there is none.
        func masking(_ units: [unichar]) -> [unichar]? {
            guard !maskedTokens.isEmpty else { return nil }
            var masked: [unichar]?
            var index = 0
            while index < units.count {
                if units[index] == 0x5C, index + 1 < units.count, units[index + 1] < 0x80 {
                    index += 2
                    continue
                }
                guard let token = maskedTokens.first(where: { token in
                    index + token.units.count <= units.count
                        && units[index..<index + token.units.count].elementsEqual(token.units)
                }) else {
                    index += 1
                    continue
                }
                if masked == nil { masked = units }
                for offset in 0..<token.units.count { masked![index + offset] = 0x25 }
                index += token.units.count
            }
            return masked
        }

        /// The mark `tag` writes in this markup, nil when it writes none.
        func kind(ofTag tag: String) -> MarkdownXL.InlineKind? { kinds[tag] }

        /// The comment tag a line starts with.
        func commentPrefix(at location: Int, in text: NSString) -> String? {
            commentPrefixes.first { prefix in
                let length = (prefix as NSString).length
                return location + length <= text.length
                    && text.substring(with: NSRange(location: location, length: length)) == prefix
            }
        }
    }

    private static let state = Mutex(Compiled(.markdownXL))

    static var active: Compiled { state.withLock { $0 } }

    static func activate(_ set: LibraryMarkupSet) {
        let compiled = Compiled(set)
        state.withLock { $0 = compiled }
    }
}
