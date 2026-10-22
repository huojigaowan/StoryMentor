import Foundation

nonisolated struct WritingTextAnchor: Codable, Equatable, Sendable {
    let quote: String
    let before: String
    let after: String
    let originalRange: CreativeTextRange
    let sourceHash: String

    enum Location: Equatable, Sendable {
        case exact(CreativeTextRange)
        case relocated(CreativeTextRange)
        case needsReview
        case missing
        case ambiguous

        var range: CreativeTextRange? {
            switch self { case .exact(let range), .relocated(let range): range; default: nil }
        }
        var title: String {
            switch self {
            case .exact: "原文未变"
            case .relocated: "位置已变化，原句及邻文匹配"
            case .needsReview: "邻文已改，请重新定位"
            case .missing: "原句已改或已删除，请重新定位"
            case .ambiguous: "存在多处相同原句，请重新定位"
            }
        }
    }

    static func capture(text: String, range: CreativeTextRange, sourceHash: String? = nil) throws -> Self {
        let source = text as NSString
        guard range.length > 0, range.length <= 12_000, range.location >= 0,
              range.location <= source.length, range.length <= source.length - range.location,
              source.rangeOfComposedCharacterSequences(for: range.nsRange) == range.nsRange else {
            throw WorkbenchError.message("请选中一段较短的完整原句来添加批注。")
        }
        let start = max(0, range.location - 64)
        let end = min(source.length, range.location + range.length + 64)
        let before = source.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: range.location - start))
        let after = source.rangeOfComposedCharacterSequences(for: NSRange(location: NSMaxRange(range.nsRange), length: end - NSMaxRange(range.nsRange)))
        return Self(quote: source.substring(with: range.nsRange), before: source.substring(with: before),
                    after: source.substring(with: after), originalRange: range,
                    sourceHash: sourceHash ?? LockedBundleStore.hash(text))
    }

    func locate(in text: String, sourceHash currentHash: String? = nil) -> Location {
        let source = text as NSString
        if (currentHash ?? LockedBundleStore.hash(text)) == sourceHash,
           originalRange.location >= 0, originalRange.length >= 0, originalRange.location <= source.length,
           originalRange.length <= source.length - originalRange.location,
           source.substring(with: originalRange.nsRange).utf16.elementsEqual(quote.utf16) {
            return .exact(originalRange)
        }
        guard !quote.isEmpty else { return .missing }
        var matches: [NSRange] = []
        var cursor = 0
        while cursor <= source.length {
            let found = source.range(of: quote, options: .literal, range: NSRange(location: cursor, length: source.length - cursor))
            if found.location == NSNotFound { break }
            matches.append(found)
            if matches.count > 1_000 { return .ambiguous }
            cursor = NSMaxRange(found)
        }
        guard !matches.isEmpty else { return .missing }
        let contextual = matches.filter { range in
            let left = before as NSString, right = after as NSString
            guard range.location >= left.length, NSMaxRange(range) + right.length <= source.length else { return false }
            return source.substring(with: NSRange(location: range.location - left.length, length: left.length)).utf16.elementsEqual(before.utf16)
                && source.substring(with: NSRange(location: NSMaxRange(range), length: right.length)).utf16.elementsEqual(after.utf16)
        }
        if contextual.count == 1 { return .relocated(CreativeTextRange(contextual[0])) }
        return matches.count == 1 ? .needsReview : .ambiguous
    }
}

nonisolated struct WritingReviewNote: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case comment, proofreading }
    let id: UUID
    let reference: UnifiedDocumentReference
    var anchor: WritingTextAnchor
    var body: String
    let kind: Kind
    var suggestedReplacement: String?
    var isResolved: Bool
    let createdAt: Date
    var updatedAt: Date

    init(reference: UnifiedDocumentReference, anchor: WritingTextAnchor, body: String,
         kind: Kind = .comment, suggestedReplacement: String? = nil) {
        id = UUID(); self.reference = reference; self.anchor = anchor; self.body = body
        self.kind = kind; self.suggestedReplacement = suggestedReplacement
        isResolved = false; createdAt = .now; updatedAt = .now
    }
}

nonisolated struct WritingReviewNotesDocument: Codable, Equatable, Sendable {
    var schemaVersion = 1
    var revision = 0
    var notes: [WritingReviewNote] = []
}

nonisolated enum WritingReviewNotesService {
    static let maximumSuggestions = 200

    static func path(for reference: UnifiedDocumentReference) -> String {
        "review-notes/" + reference.kind.rawValue + "/" + reference.documentID.uuidString + ".json"
    }

    static func load(reference: UnifiedDocumentReference, store: LockedBundleStore) throws -> WritingReviewNotesDocument {
        let file = try store.url(path(for: reference))
        guard FileManager.default.fileExists(atPath: file.path) else { return .init() }
        let document = try JSONDecoder().decode(WritingReviewNotesDocument.self, from: Data(contentsOf: file))
        guard document.schemaVersion == 1, document.revision > 0,
              Set(document.notes.map(\.id)).count == document.notes.count,
              document.notes.allSatisfy({ $0.reference.documentID == reference.documentID && $0.reference.kind == reference.kind }) else {
            throw WorkbenchError.message("批注记录无法校验，原文件已保留。")
        }
        return document
    }

    @MainActor
    static func save(_ document: WritingReviewNotesDocument, reference: UnifiedDocumentReference,
                     store: LockedBundleStore) throws -> WritingReviewNotesDocument {
        let previous = try load(reference: reference, store: store)
        guard document.schemaVersion == 1, previous.revision == document.revision, document.revision < Int.max,
              Set(document.notes.map(\.id)).count == document.notes.count,
              document.notes.allSatisfy({ $0.reference.documentID == reference.documentID && $0.reference.kind == reference.kind
                  && !$0.anchor.quote.isEmpty && $0.anchor.originalRange.location >= 0 && $0.anchor.originalRange.length > 0
                  && !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.body.utf16.count <= 8_000 }) else {
            throw WorkbenchError.message("批注已在另一窗口变化，或内容不完整；请刷新后重试。")
        }
        var next = document
        next.revision += 1
        try store.write(String(decoding: JSONEncoder().encode(next), as: UTF8.self), to: path(for: reference))
        return next
    }

    /// Conservative local rules produce suggestions, never automatic edits.
    /// Fenced/inline code and Markdown objects are excluded from these rules.
    static func suggestions(in snapshot: UnifiedDocumentSnapshot) throws -> [WritingReviewNote] {
        let source = snapshot.text as NSString
        var results: [WritingReviewNote] = []
        let patterns: [(String, String, (String) -> String?)] = [
            (#"(的|地|得|了|着|和|与|及|或|但|而|在|是|把|被|将|从|到|对)\1"#, "可能有重复字，请结合原意核对。", { String($0.prefix(1)) }),
            (#"[，。；：！？]{2,}"#, "连续标点可能重复；强调语气时也可以保留。", { String($0.prefix(1)) }),
            (#"(?<=[\p{Han}])[,:;!?](?=[\p{Han}])"#, "中文之间使用了半角标点，可按作品规范改为全角。", {
                [",": "，", ":": "：", ";": "；", "!": "！", "?": "？"][$0]
            }),
            (#"[０-９Ａ-Ｚａ-ｚ]+"#, "全角英文字母或数字，可核对是否需要统一为半角。", {
                $0.applyingTransform(.fullwidthToHalfwidth, reverse: false)
            })
        ]
        let rules = try patterns.map { (try NSRegularExpression(pattern: $0.0), $0.1, $0.2) }
        let inlineCode = try NSRegularExpression(pattern: #"`+[^`\n]*`+"#)
        let pairs: [UInt16: UInt16] = [0x201C: 0x201D, 0x2018: 0x2019, 0xFF08: 0xFF09,
                                      0x3010: 0x3011, 0x300A: 0x300B, 0x300C: 0x300D, 0x300E: 0x300F]
        let closers = Set(pairs.values)
        var openings: [(UInt16, Int)] = []
        func append(_ range: NSRange, _ message: String, replacement: String? = nil) throws {
            guard results.count < maximumSuggestions else { return }
            let anchor = try WritingTextAnchor.capture(text: snapshot.text, range: CreativeTextRange(range), sourceHash: snapshot.sourceHash)
            results.append(WritingReviewNote(reference: snapshot.reference, anchor: anchor, body: message,
                                            kind: .proofreading, suggestedReplacement: replacement))
        }
        // Code lines and fences, as the editor reads them, are left alone.
        for block in MarkdownXL.blocks(in: source)
        where results.count < maximumSuggestions && block.kind != .code && block.kind != .codeFence {
            try Task.checkCancellation()
            let range = source.lineRange(for: NSRange(location: block.range.location, length: 0))
            let cursor = range.location
            let line = source.substring(with: range)
            let local = line as NSString
            let whole = NSRange(location: 0, length: local.length)
            let excluded = LibraryTextObject.objects(in: line).map(\.range)
                + inlineCode.matches(in: line, range: whole).map(\.range)
            func allowed(_ candidate: NSRange) -> Bool { !excluded.contains { NSIntersectionRange($0, candidate).length > 0 } }
            for (regex, message, replacement) in rules {
                for match in regex.matches(in: line, range: whole) where allowed(match.range) {
                    let exact = local.substring(with: match.range)
                    try append(NSRange(location: cursor + match.range.location, length: match.range.length), message, replacement: replacement(exact))
                }
            }
            for index in 0..<local.length where allowed(NSRange(location: index, length: 1)) {
                let character = local.character(at: index)
                if pairs[character] != nil { openings.append((character, cursor + index)) }
                else if closers.contains(character) {
                    if let last = openings.last, pairs[last.0] == character { openings.removeLast() }
                    else { try append(NSRange(location: cursor + index, length: 1), "这个右侧标点没有匹配的左侧标点，请核对引文与括号。") }
                }
            }
        }
        for (_, index) in openings {
            try append(NSRange(location: index, length: 1), "这个左侧标点没有找到匹配的右侧标点，请核对引文与括号。")
        }
        return results.sorted { $0.anchor.originalRange.location < $1.anchor.originalRange.location }
    }
}
