import Foundation

/// One column of a 主题、人物 or 情节 table as 正文整理 would have it after
/// reading the text: the column's whole content, what changed, and why.
nonisolated struct StoryDigestField: Codable, Equatable, Sendable {
    let label: String
    let value: String
    /// 「原来……，现在……」 or what in the text it comes from.
    let reason: String
    /// A sentence that appears word for word in the text, or nil.
    let quote: String?
}

/// One thing 正文整理 found in an episode, filed under a 资料 group. It is the
/// model's reading of the text, kept apart from the author's own 资料 until
/// the author works it into an entry.
nonisolated struct StoryDigestItem: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let group: StoryMaterialGroup
    let title: String
    let text: String
    /// A sentence that appears word for word in the episode, or nil.
    let quote: String?
    /// The 资料 entry this is news about, as the model named it from the
    /// entries it was sent. Nil for something the 资料 does not have yet.
    var targetID: UUID?
    /// The table's columns this changes, in the table's order. Nil for an
    /// item written as free text, as 整理 did before the tables.
    var fields: [StoryDigestField]?
    var adoptedBeatID: UUID?
    var dismissed = false

    init(id: UUID = UUID(), group: StoryMaterialGroup, title: String, text: String, quote: String?,
         targetID: UUID? = nil, fields: [StoryDigestField] = []) {
        self.id = id
        self.group = group
        self.title = title
        self.text = text
        self.quote = quote
        self.targetID = targetID
        self.fields = fields.isEmpty ? nil : fields
    }

    var columns: [StoryDigestField] { fields ?? [] }

    var isOpen: Bool { adoptedBeatID == nil && !dismissed }
}

/// A place where the episode contradicts a 资料 entry. Only kept when the
/// quote is really in the episode and the entry really was sent.
nonisolated struct StoryDigestConflict: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let materialID: UUID
    let materialTitle: String
    let quote: String
    let explanation: String
    var dismissed = false

    init(id: UUID = UUID(), materialID: UUID, materialTitle: String, quote: String, explanation: String) {
        self.id = id
        self.materialID = materialID
        self.materialTitle = materialTitle
        self.quote = quote
        self.explanation = explanation
    }
}

/// 正文整理 for one episode, tied to the exact text it read. When the episode
/// changes, it is shown as out of date until it is redone; it never edits the
/// episode or the author's 资料 by itself.
nonisolated struct StoryDigest: Codable, Equatable, Identifiable, Sendable {
    var schemaVersion = 1
    /// The episode's ID.
    let id: UUID
    let episodeTitle: String
    let episodeOrdinal: Int
    let sourceHash: String
    let createdAt: Date
    let provider: String?
    let model: String?
    var items: [StoryDigestItem]
    var conflicts: [StoryDigestConflict]
    /// Conflicts the model claimed that could not be checked against the text.
    var droppedConflicts = 0

    init(id: UUID, episodeTitle: String, episodeOrdinal: Int, sourceHash: String, createdAt: Date = .now,
         provider: String?, model: String?, items: [StoryDigestItem], conflicts: [StoryDigestConflict],
         droppedConflicts: Int = 0) {
        self.id = id
        self.episodeTitle = episodeTitle
        self.episodeOrdinal = episodeOrdinal
        self.sourceHash = sourceHash
        self.createdAt = createdAt
        self.provider = provider
        self.model = model
        self.items = items
        self.conflicts = conflicts
        self.droppedConflicts = droppedConflicts
    }

    func isCurrent(for text: String) -> Bool { sourceHash == LockedBundleStore.hash(text) }

    /// A fresh 整理 of the same episode keeps what the author already decided:
    /// an item they adopted or ignored (same group and title) and a conflict
    /// they ignored (same entry and quote) do not come back.
    func carryingChoices(from previous: StoryDigest) -> StoryDigest {
        var next = self
        func target(of item: StoryDigestItem) -> UUID? { item.targetID ?? item.adoptedBeatID }
        let candidates = next.items.map { item -> [Int] in
            let matching = previous.items.indices.filter { index in
                let old = previous.items[index]
                guard old.title == item.title, old.group.canRegroup(to: item.group) else { return false }
                if let oldTarget = target(of: old), let newTarget = target(of: item), oldTarget != newTarget {
                    return false
                }
                return true
            }
            // A known stable entry wins over an older name-only suggestion.
            if let newTarget = target(of: item) {
                let exact = matching.filter { target(of: previous.items[$0]) == newTarget }
                if !exact.isEmpty { return exact }
            }
            return matching
        }
        for index in next.items.indices {
            // Require a one-to-one match in both directions. A former broad
            // shelf must not transfer one decision to several same-name items.
            guard candidates[index].count == 1, let oldIndex = candidates[index].first,
                  candidates.filter({ $0.contains(oldIndex) }).count == 1 else { continue }
            let old = previous.items[oldIndex]
            next.items[index].adoptedBeatID = old.adoptedBeatID
            next.items[index].dismissed = old.dismissed
        }
        for index in next.conflicts.indices {
            let conflict = next.conflicts[index]
            guard let old = previous.conflicts.first(where: {
                $0.materialID == conflict.materialID && $0.quote == conflict.quote
            }) else { continue }
            next.conflicts[index].dismissed = old.dismissed
        }
        return next
    }

    /// 整理全剧: the whole story at once, saved under the project's ID.
    var isWholeStory: Bool { episodeOrdinal == 0 }

    var label: String {
        if isWholeStory { return "全剧" }
        return episodeTitle.isEmpty ? "第\(episodeOrdinal)集" : episodeTitle
    }
}

extension StoryForm {
    /// The table with 正文整理's columns put in, as text. Nil when two
    /// suggestions change the same column: those have to be read together.
    static func filling(_ text: String, with suggestions: [[StoryDigestField]], as pillar: StoryPillar) -> String? {
        var form = parse(text, as: pillar)
        var seen = Set<String>()
        for fields in suggestions {
            for field in fields {
                guard seen.insert(field.label).inserted else { return nil }
                form[field.label] = field.value
            }
        }
        return form.render(as: pillar)
    }
}
