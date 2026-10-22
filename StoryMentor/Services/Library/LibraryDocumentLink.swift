import Foundation

/// A readable title link or an explicit, rename-safe identity link.
nonisolated struct LibraryDocumentLink: Equatable, Sendable {
    let title: String
    let anchor: String?
    let reference: UnifiedDocumentReference?

    init(_ raw: String) {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        reference = UnifiedDocumentReference(url: clean)
        if let reference {
            title = ""; anchor = reference.anchor
        } else if let hash = clean.firstIndex(of: "#") {
            title = String(clean[..<hash]).trimmingCharacters(in: .whitespaces)
            let fragment = String(clean[clean.index(after: hash)...])
            anchor = fragment.removingPercentEncoding ?? fragment
        } else {
            title = clean; anchor = nil
        }
    }

    static func markdown(for id: UUID, title: String, anchor: String? = nil) -> String {
        let ref = UnifiedDocumentReference(kind: .librarySheet, documentID: id, anchor: anchor)
        return LibraryTextObject(kind: .link, label: title.isEmpty ? "未命名文稿" : title,
                                 destination: ref.stableURL).markdown
    }

    /// Heading text and explicit `^block-id` anchors are resolved against current text,
    /// never against an obsolete stored character offset.
    static func location(of anchor: String, in markdown: String) -> Int? {
        let wanted = anchor.removingPercentEncoding ?? anchor
        if wanted.hasPrefix("^") {
            let marker = wanted
            let text = markdown as NSString
            for block in MarkdownXL.blocks(in: text) where block.kind.hasInlineMarks {
                let line = text.substring(with: block.contentRange).trimmingCharacters(in: .whitespacesAndNewlines)
                if line == marker || line.hasSuffix(" " + marker) || line.hasSuffix("\t" + marker) {
                    return block.contentRange.location
                }
            }
            return nil
        }
        let normalized = normalize(wanted)
        return MarkdownXL.outline(of: markdown).first {
            normalize($0.title) == normalized || slug($0.title) == normalized
        }?.location
    }

    private static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func slug(_ value: String) -> String {
        normalize(value).split(whereSeparator: \.isWhitespace).joined(separator: "-")
    }
}
