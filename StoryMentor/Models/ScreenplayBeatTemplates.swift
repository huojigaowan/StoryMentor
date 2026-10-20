import Foundation

nonisolated extension WorkshopArea {
    var beatColor: ScreenplayBeatColor {
        switch self {
        case .genre, .premise, .synopsis, .theme: .yellow
        case .characters, .viewpoint: .blue
        case .relationships, .expression: .pink
        case .conflict, .ending: .orange
        case .world, .rule, .location, .prop: .teal
        case .structure, .events, .storyline: .purple
        case .timeline, .information: .green
        case .outline, .scenes: .gray
        case .manuscript: .gray
        }
    }
}

nonisolated extension ScreenplayStoryPlan {
    /// Existing workshop records stay authoritative. The board stores their
    /// layout and a snapshot, retaining the original IDs, locks and discussions.
    /// Episode manuscripts stay in the Final Draft editor; they are not board cards.
    func mergingWorkshop(_ document: StoryWorkshop) -> ScreenplayStoryPlan {
        var next = self
        let active = document.cards.filter { !$0.archived && $0.area != .manuscript }
        let archivedIDs = Set(document.cards.filter { $0.archived || $0.area == .manuscript }.map(\.id))
        let knownIDs = Set(document.cards.map(\.id))
        let removed = next.beats.filter { $0.workshopCardID.map { archivedIDs.contains($0) } ?? false }.map(\.id)
        for id in removed { next.removeBeat(id) }
        for i in next.beats.indices {
            if let id = next.beats[i].workshopCardID, !knownIDs.contains(id) { next.beats[i].workshopCardID = nil }
        }
        for card in active {
            if let i = next.beats.firstIndex(where: { $0.workshopCardID == card.id }) {
                next.beats[i].title = card.title
                next.beats[i].body = card.lock?.text ?? card.draft
                next.beats[i].templateAreaRaw = card.area.rawValue
            } else {
                let index = next.beats.count
                next.beats.append(ScreenplayBeat(id: card.id, title: card.title, body: card.lock?.text ?? card.draft,
                    color: card.area.beatColor, x: Double(48 + (index % 4) * 264), y: Double(48 + (index / 4) * 204),
                    templateAreaRaw: card.area.rawValue, workshopCardID: card.id))
            }
        }
        return next
    }
}
