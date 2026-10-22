import Foundation

nonisolated struct ProjectWritingContextPacket: Codable, Equatable, Sendable {
    struct Excerpt: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let documentID: String
        let title: String
        let sourceHash: String
        let range: CreativeTextRange
        let text: String
        let pinned: Bool
        let complete: Bool
        let referenceURL: String
    }
    let projectID: UUID
    let excerpts: [Excerpt]
    let availableDocuments: Int
    let omittedDocuments: Int

    func changedSources(in documents: [UnifiedDocumentSnapshot]) -> [String] {
        let hashes = Dictionary(documents.map { ($0.id, $0.sourceHash) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        return excerpts.filter { hashes[$0.documentID] != $0.sourceHash && seen.insert($0.documentID).inserted }.map(\.title)
    }
}

/// Source chunks are reused across requests; no embeddings or outside books
/// are required. Every selected byte remains attributable to a source version.
actor ProjectWritingContextIndex {
    static let shared = ProjectWritingContextIndex()
    private struct Entry {
        let hash: String
        let chunks: [(range: CreativeTextRange, text: String)]
    }
    private var cache: [String: Entry] = [:]

    func prepare(projectID: UUID, documents: [UnifiedDocumentSnapshot], currentDocumentID: UUID,
                 query: String, pinnedIDs: Set<String>, budget: Int = 32_000) throws -> ProjectWritingContextPacket {
        try Task.checkCancellation()
        let sources = documents.filter { $0.projectID == projectID && $0.reference.documentID != currentDocumentID
            && $0.kind != .screenplayScene }
        let missing = pinnedIDs.subtracting(Set(sources.map(\.id)))
        guard missing.isEmpty else { throw WorkbenchError.message("固定参考已移动、删除或不属于当前项目，请重新选择参考。") }
        let terms = Self.terms(query)
        var remaining = budget
        var excerpts: [ProjectWritingContextPacket.Excerpt] = []
        let live = Set(documents.map(\.id))
        cache = cache.filter { live.contains($0.key) }
        for document in sources.filter({ pinnedIDs.contains($0.id) }).sorted(by: { $0.id < $1.id }) {
            guard document.text.utf16.count <= remaining else {
                throw WorkbenchError.message("固定参考“\(document.title)”超过本次参考容量。请把必读内容整理成较短的资料，或取消固定；不会截断必读资料后继续发送。")
            }
            let range = CreativeTextRange(location: 0, length: document.text.utf16.count)
            excerpts.append(Self.excerpt(document, range: range, text: document.text, pinned: true))
            remaining -= range.length
        }
        var ranked: [(score: Int, document: UnifiedDocumentSnapshot, range: CreativeTextRange, text: String)] = []
        for document in sources where !pinnedIDs.contains(document.id) {
            try Task.checkCancellation()
            if cache[document.id]?.hash != document.sourceHash {
                cache[document.id] = Entry(hash: document.sourceHash, chunks: Self.chunks(document.text))
            }
            for chunk in cache[document.id]?.chunks ?? [] {
                let lower = chunk.text.lowercased()
                let title = document.title.lowercased()
                let score = terms.reduce(0) { $0 + (lower.contains($1) ? 1 : 0) + (title.contains($1) ? 5 : 0) }
                    + (document.isMaterial ? 2 : 0)
                if score > 0 { ranked.append((score, document, chunk.range, chunk.text)) }
            }
        }
        ranked.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.document.ordinal != $1.document.ordinal { return $0.document.ordinal < $1.document.ordinal }
            if $0.document.id != $1.document.id { return $0.document.id < $1.document.id }
            return $0.range.location < $1.range.location
        }
        var counts: [String: Int] = [:]
        for item in ranked where excerpts.count < 18 {
            guard counts[item.document.id, default: 0] < 3, item.range.length <= remaining else { continue }
            excerpts.append(Self.excerpt(item.document, range: item.range, text: item.text, pinned: false))
            counts[item.document.id, default: 0] += 1
            remaining -= item.range.length
        }
        let supplied = Set(excerpts.map(\.documentID))
        return ProjectWritingContextPacket(projectID: projectID, excerpts: excerpts,
            availableDocuments: sources.count, omittedDocuments: sources.filter { !supplied.contains($0.id) }.count)
    }

    private static func excerpt(_ document: UnifiedDocumentSnapshot, range: CreativeTextRange,
                                text: String, pinned: Bool) -> ProjectWritingContextPacket.Excerpt {
        .init(id: document.id + ":\(range.location)", documentID: document.id, title: document.title,
              sourceHash: document.sourceHash, range: range, text: text, pinned: pinned,
              complete: range.location == 0 && range.length == document.text.utf16.count,
              referenceURL: document.reference.stableURL)
    }

    nonisolated static func terms(_ query: String) -> [String] {
        let words = query.lowercased().components(separatedBy: .alphanumerics.inverted).filter { !$0.isEmpty }
        var seen = Set<String>()
        var result: [String] = []
        for word in words {
            if word.count <= 32, seen.insert(word).inserted { result.append(word) }
            let chars = Array(word)
            if chars.count > 2 {
                for index in 0..<(chars.count - 1) {
                    let term = String(chars[index...index + 1])
                    if seen.insert(term).inserted { result.append(term) }
                    if result.count >= 100 { return result }
                }
            }
        }
        return result
    }

    /// Paragraph-oriented bounded chunks, with composed-character-safe cuts
    /// even for one enormous paragraph. Used by persistent full-book jobs too.
    nonisolated static func chunks(_ text: String, limit: Int = 2_400) -> [(range: CreativeTextRange, text: String)] {
        let source = text as NSString
        var start = 0
        var result: [(range: CreativeTextRange, text: String)] = []
        while start < source.length {
            var end = min(source.length, start + max(128, limit))
            if end < source.length {
                end = source.rangeOfComposedCharacterSequence(at: end).location
                let probe = source.substring(with: NSRange(location: start, length: end - start)) as NSString
                let line = probe.range(of: "\n", options: .backwards)
                if line.location != NSNotFound, line.location > (end - start) / 2 { end = start + line.location + 1 }
            }
            // A single composed character can exceed the preferred chunk size
            // (for example many combining marks). Keep it intact and preserve all
            // following text; the request builder can explicitly reject an oversize unit.
            if end <= start { end = NSMaxRange(source.rangeOfComposedCharacterSequence(at: start)) }
            guard end > start else { break }
            let range = NSRange(location: start, length: end - start)
            result.append((CreativeTextRange(range), source.substring(with: range)))
            start = end
        }
        return result
    }
}
