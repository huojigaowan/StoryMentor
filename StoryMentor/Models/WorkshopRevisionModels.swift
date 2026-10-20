import Foundation

nonisolated struct WorkshopCardSnapshot: Codable, Equatable, Sendable {
    let cardID: UUID
    let area: WorkshopArea
    let title: String
    let episodeOrdinal: Int
    let draft: String
    let lockID: UUID?
    let archived: Bool
    let links: [WorkshopLink]

    init(_ card: WorkshopCard) {
        cardID = card.id
        area = card.area
        title = card.title
        episodeOrdinal = card.episodeOrdinal
        draft = card.draft
        lockID = card.activeLockID
        archived = card.archived
        links = card.links
    }

    var contentHash: String {
        let linksText = links
            .sorted { ($0.sourceID.uuidString, $0.role.rawValue) < ($1.sourceID.uuidString, $1.role.rawValue) }
            .map { "\($0.sourceID.uuidString)|\($0.role.rawValue)" }
            .joined(separator: ";")
        return LockedBundleStore.hash([
            cardID.uuidString, area.rawValue, title, String(episodeOrdinal), draft,
            lockID?.uuidString ?? "", String(archived), linksText
        ].joined(separator: "\u{1f}"))
    }
}

nonisolated struct WorkshopCardChange: Codable, Identifiable, Sendable {
    var id: UUID { after.cardID }
    var before: WorkshopCardSnapshot
    var after: WorkshopCardSnapshot
    var changedAt: Date
    /// Reviewed targets are current only while their exact accepted text stays unchanged.
    var resolvedTargetHashes: [UUID: String]? = nil
}

nonisolated struct WorkshopCardImpact: Identifiable, Sendable {
    let id: UUID
    let reasons: [String]
    let sourceIDs: [UUID]
    let inferred: Bool
}
