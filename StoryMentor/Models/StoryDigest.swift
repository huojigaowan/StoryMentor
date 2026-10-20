import Foundation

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
    var adoptedBeatID: UUID?
    var dismissed = false

    init(id: UUID = UUID(), group: StoryMaterialGroup, title: String, text: String, quote: String?,
         targetID: UUID? = nil) {
        self.id = id
        self.group = group
        self.title = title
        self.text = text
        self.quote = quote
        self.targetID = targetID
    }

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
        for index in next.items.indices {
            let item = next.items[index]
            guard let old = previous.items.first(where: { $0.group == item.group && $0.title == item.title }) else { continue }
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

    var label: String { episodeTitle.isEmpty ? "第\(episodeOrdinal)集" : episodeTitle }
}
