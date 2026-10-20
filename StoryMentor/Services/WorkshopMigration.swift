import Foundation

nonisolated enum WorkshopMigration {
    /// Keep all source text, conversations and lock versions byte-for-byte equivalent.
    /// Only the old implicit dependencies become visible, editable references.
    static func upgrade(_ original: StoryWorkshop) -> StoryWorkshop {
        guard original.schemaVersion == 1 else { return original }
        var next = original
        next.schemaVersion = 2
        for index in next.cards.indices {
            let card = original.cards[index]
            guard let lock = card.lock else { continue }
            next.cards[index].links = oldSources(card, in: original).filter { $0.lock != nil }
                .map { WorkshopLink(sourceID: $0.id, role: .basis) }
            next.cards[index].usesLegacyContext = true
            // A proposal assembled against the former stage rules must be requested again.
            next.cards[index].proposalFingerprint = nil
            let valid = lock.dependencyHash == oldHash(card, in: original)
            next.cards[index].migratedDependencyHash = valid ? "pending" : "legacy-needs-review"
        }
        for index in next.cards.indices where next.cards[index].migratedDependencyHash == "pending" {
            next.cards[index].migratedDependencyHash = WorkshopPolicy.dependencyHash(for: next.cards[index], in: next)
        }
        return next
    }
    private static func oldSources(_ card: WorkshopCard, in document: StoryWorkshop) -> [WorkshopCard] {
        let areas: [WorkshopArea]
        switch card.area {
        case .conflict: areas = []
        case .characters, .world: areas = [.conflict]
        case .events: areas = [.conflict, .characters, .world]
        case .outline: areas = [.conflict, .characters, .world, .events]
        case .scenes: areas = [.conflict, .characters, .world, .events, .outline]
        case .manuscript: areas = [.conflict, .characters, .world, .events, .outline, .scenes]
        default: areas = []
        }
        return document.cards.filter {
            !$0.archived && areas.contains($0.area)
                && ($0.area != .outline || !card.area.usesEpisode || $0.episodeOrdinal == card.episodeOrdinal)
                && ($0.area != .scenes || $0.episodeOrdinal == card.episodeOrdinal)
        }
    }
    private static func oldHash(_ card: WorkshopCard, in document: StoryWorkshop) -> String {
        let values = oldSources(card, in: document).compactMap { item -> String? in
            guard let lock = item.lock else { return nil }
            return "\(item.id)|\(lock.id)|\(lock.title)|\(lock.episodeOrdinal)|\(lock.text)"
        }.sorted()
        let spec = card.area.usesEpisode ? "\(document.spec.episodeCount)|\(document.spec.targetDurationSeconds)|\(document.spec.targetBodyCharacters)|\(document.spec.ending)" : ""
        return LockedBundleStore.hash(document.legacyFingerprint + spec + values.joined(separator: "\n"))
    }
}
