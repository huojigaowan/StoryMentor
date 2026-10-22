import Foundation

nonisolated struct LibrarySearchDocument: Sendable {
    let id: UUID
    let title: String
    let text: String
    let updatedAt: Date
}

nonisolated struct LibrarySearchHit: Equatable, Sendable, Identifiable {
    let id: UUID
    let rank: Int
    let excerpt: String
    let location: Int
    let updatedAt: Date
}

/// Incremental, in-memory full-text index. Heavy normalization and matching stay off
/// the UI executor. Character/bigram postings work for Chinese as well as spaced prose.
/// Nothing is sent to a service and the index is always rebuildable from author text.
actor LibrarySearchIndex {
    private struct Entry {
        let document: LibrarySearchDocument
        let foldedTitle: String
        let grams: Set<String>
    }
    private var entries: [UUID: Entry] = [:]
    private var postings: [String: Set<UUID>] = [:]
    private(set) var indexedDocumentCount = 0
    private(set) var indexedRevisionCount = 0

    /// Synchronization and lookup form one actor transaction. Two windows may use
    /// different corpora; neither request can observe the other's partial index.
    func search(_ query: String, documents: [LibrarySearchDocument], limit: Int = 60) throws -> [LibrarySearchHit] {
        try synchronize(documents)
        return try search(query, limit: limit)
    }

    func synchronize(_ documents: [LibrarySearchDocument]) throws {
        try Task.checkCancellation()
        let live = Set(documents.map(\.id))
        for id in Set(entries.keys).subtracting(live) { remove(id) }
        for document in documents {
            try Task.checkCancellation()
            if let entry = entries[document.id], entry.document.updatedAt == document.updatedAt,
               entry.document.title == document.title, entry.document.text.isSameText(as: document.text) { continue }
            let title = Self.fold(document.title)
            let grams = Self.grams(Self.fold(document.text) + "\n" + title)
            remove(document.id)
            entries[document.id] = Entry(document: document, foldedTitle: title, grams: grams)
            for gram in grams { postings[gram, default: []].insert(document.id) }
            indexedRevisionCount += 1
        }
        indexedDocumentCount = entries.count
    }

    func search(_ query: String, limit: Int = 60) throws -> [LibrarySearchHit] {
        try Task.checkCancellation()
        let needle = Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else {
            return entries.values.sorted { $0.document.updatedAt > $1.document.updatedAt }.prefix(max(0, limit)).map {
                LibrarySearchHit(id: $0.document.id, rank: 3, excerpt: Self.excerpt($0.document.text, at: 0),
                                 location: 0, updatedAt: $0.document.updatedAt)
            }
        }
        let grams = Self.queryGrams(needle)
        let buckets = grams.map { postings[$0] ?? [] }.sorted { $0.count < $1.count }
        var candidates = buckets.first ?? Set(entries.keys)
        for bucket in buckets.dropFirst() { candidates.formIntersection(bucket) }
        var hits: [LibrarySearchHit] = []
        for id in candidates {
            try Task.checkCancellation()
            guard let entry = entries[id] else { continue }
            let titleMatch = entry.foldedTitle.contains(needle)
            let source = entry.document.text as NSString
            let range = source.range(of: query.trimmingCharacters(in: .whitespacesAndNewlines),
                                     options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])
            guard titleMatch || range.location != NSNotFound else { continue }
            let location = range.location == NSNotFound ? 0 : range.location
            hits.append(LibrarySearchHit(id: id, rank: titleMatch ? (entry.foldedTitle.hasPrefix(needle) ? 0 : 1) : 3,
                                         excerpt: Self.excerpt(entry.document.text, at: location),
                                         location: location, updatedAt: entry.document.updatedAt))
        }
        return Array(hits.sorted {
            $0.rank != $1.rank ? $0.rank < $1.rank : ($0.updatedAt != $1.updatedAt ? $0.updatedAt > $1.updatedAt : $0.id.uuidString < $1.id.uuidString)
        }.prefix(max(0, limit)))
    }

    private func remove(_ id: UUID) {
        guard let old = entries.removeValue(forKey: id) else { return }
        for gram in old.grams {
            postings[gram]?.remove(id)
            if postings[gram]?.isEmpty == true { postings.removeValue(forKey: gram) }
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func grams(_ text: String) -> Set<String> {
        var result = Set<String>()
        var previous: Unicode.Scalar?
        for scalar in text.unicodeScalars {
            let current = String(scalar)
            result.insert(current)
            if let previous { result.insert(String(previous) + current) }
            previous = scalar
        }
        return result
    }

    private static func queryGrams(_ text: String) -> Set<String> {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count > 1 else { return Set(scalars.map(String.init)) }
        return Set(zip(scalars, scalars.dropFirst()).map { String($0) + String($1) })
    }

    private static func excerpt(_ text: String, at location: Int) -> String {
        let source = text as NSString
        guard source.length > 0 else { return "" }
        let start = max(0, min(location, source.length) - 45)
        let range = source.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: min(150, source.length - start)))
        return (range.location > 0 ? "…" : "") + source.substring(with: range).replacingOccurrences(of: "\n", with: " ")
            + (NSMaxRange(range) < source.length ? "…" : "")
    }
}
