import Foundation

/// A coarse ordering for how far a workshop decision can reach.
nonisolated enum WorkshopInfluenceLevel: Int, CaseIterable, Identifiable, Sendable {
    case global = 0
    case architecture = 1
    case story = 2
    case episode = 3
    case scene = 4
    case detail = 5

    var id: Self { self }

    var title: String {
        switch self {
        case .global: "全剧方向"
        case .architecture: "故事骨架"
        case .story: "情节组织"
        case .episode: "分集安排"
        case .scene: "场景与物件"
        case .detail: "表达细节"
        }
    }

    var explanation: String {
        switch self {
        case .global: "决定全剧方向、核心冲突与最终落点；影响范围是复核范围，不表示全部重写。"
        case .architecture: "决定人物、世界、冲突与叙事结构的骨架。"
        case .story: "决定因果、变化、时间与信息如何组成故事。"
        case .episode: "决定某一集如何承接故事并产生本集变化。"
        case .scene: "决定具体场景及其地点、物件和行动条件。"
        case .detail: "决定表达与正文层面的写作细节。"
        }
    }
}

nonisolated extension WorkshopArea {
    var influenceLevel: WorkshopInfluenceLevel {
        switch self {
        case .genre, .premise, .theme, .conflict, .rule, .ending: .global
        case .world, .characters, .relationships, .viewpoint: .architecture
        case .synopsis, .structure, .events, .storyline, .timeline, .information: .story
        case .outline, .sequence: .episode
        case .scenes, .location, .prop: .scene
        case .expression, .manuscript: .detail
        }
    }

    /// Stable ordering within an influence level. This is presentation metadata,
    /// not a claim that one kind of writing is artistically superior to another.
    var influenceOrder: Int {
        Self.influenceSequence.firstIndex(of: self) ?? Int.max
    }

    private static let influenceSequence: [WorkshopArea] = [
        .genre, .premise, .theme, .conflict, .rule, .ending,
        .world, .characters, .relationships, .viewpoint,
        .synopsis, .structure, .events, .storyline, .timeline, .information,
        .outline, .sequence,
        .scenes, .location, .prop,
        .expression, .manuscript
    ]
}

/// Pure ordering and reachability rules for the workshop board.
nonisolated enum WorkshopInfluencePolicy {
    private static func basisAdjacency(for activeCards: [WorkshopCard]) -> [UUID: [UUID]] {
        let activeIDs = Set(activeCards.map(\.id))
        var downstream: [UUID: [UUID]] = [:]
        for card in activeCards {
            for link in card.links where link.role == .basis && activeIDs.contains(link.sourceID) {
                downstream[link.sourceID, default: []].append(card.id)
            }
        }
        return downstream
    }

    private static func descendants(of id: UUID, in adjacency: [UUID: [UUID]]) -> Set<UUID> {
        var result = Set<UUID>()
        var frontier = adjacency[id] ?? []
        while let next = frontier.popLast() {
            guard result.insert(next).inserted else { continue }
            frontier.append(contentsOf: adjacency[next] ?? [])
        }
        return result
    }

    private static func effectiveLevel(for card: WorkshopCard,
                                      cardsByID: [UUID: WorkshopCard],
                                      adjacency: [UUID: [UUID]]) -> WorkshopInfluenceLevel {
        let base = card.area.influenceLevel
        guard base != .global, !card.archived else { return base }
        let downstreamCards = descendants(of: card.id, in: adjacency).compactMap { cardsByID[$0] }
        let highestStructural = downstreamCards
            .map { $0.area.influenceLevel }
            .filter { $0 != .global && $0.rawValue < base.rawValue }
            .min { $0.rawValue < $1.rawValue }
        var result = highestStructural ?? base
        let episodeCards = downstreamCards.filter { $0.area.usesEpisode }
        if Set(episodeCards.map(\.episodeOrdinal)).count >= 2,
           result.rawValue > WorkshopInfluenceLevel.story.rawValue {
            result = .story
        }
        return result
    }

    /// Returns the effective review level for a beat. This is not a lock or freeze decision.
    static func level(of beat: ScreenplayBeat, document: StoryWorkshop?) -> WorkshopInfluenceLevel {
        guard let document else { return beat.templateArea?.influenceLevel ?? .detail }
        let cardsByID = Dictionary(uniqueKeysWithValues: document.cards.map { ($0.id, $0) })
        guard let card = beat.workshopCardID.flatMap({ cardsByID[$0] }) else {
            return beat.templateArea?.influenceLevel ?? .detail
        }
        let active = document.cards.filter { !$0.archived }
        return effectiveLevel(for: card, cardsByID: cardsByID, adjacency: basisAdjacency(for: active))
    }

    /// Returns active cards downstream of `id` through explicit basis links.
    /// Related links are deliberately excluded. Global cards cover every other
    /// active card by default; this is a review range, not a mandatory rewrite.
    static func downstreamIDs(of id: UUID, in document: StoryWorkshop) -> Set<UUID> {
        let active = document.cards.filter { !$0.archived }
        guard let source = document.cards.first(where: { $0.id == id }), !source.archived else { return [] }

        if source.area.influenceLevel == .global {
            return Set(active.map(\.id).filter { $0 != id })
        }

        return descendants(of: id, in: basisAdjacency(for: active)).filter { $0 != id }
    }

    /// Sorts beats without changing their positions, geometry, or IDs.
    /// With no document, only the beat's template area is used; unattached beats
    /// therefore remain detail-level free cards.
    static func orderedBeats(_ beats: [ScreenplayBeat], document: StoryWorkshop?) -> [ScreenplayBeat] {
        let originalIndex = Dictionary(uniqueKeysWithValues: beats.enumerated().map { ($0.element.id, $0.offset) })
        let cardsByID = Dictionary(uniqueKeysWithValues: document?.cards.map { ($0.id, $0) } ?? [])
        let activeCards = document?.cards.filter { !$0.archived } ?? []
        let adjacency = basisAdjacency(for: activeCards)
        let effectiveLevelsByCardID = Dictionary(uniqueKeysWithValues: document?.cards.map { card in
            (card.id, effectiveLevel(for: card, cardsByID: cardsByID, adjacency: adjacency))
        } ?? [])

        func area(for beat: ScreenplayBeat) -> WorkshopArea? {
            if let workshopCardID = beat.workshopCardID, let card = cardsByID[workshopCardID] {
                return card.area
            }
            return beat.templateArea
        }

        var coverageByCardID: [UUID: Int] = [:]
        for card in activeCards {
            if card.area.influenceLevel == .global {
                coverageByCardID[card.id] = max(0, activeCards.count - 1)
                continue
            }
            coverageByCardID[card.id] = descendants(of: card.id, in: adjacency).subtracting([card.id]).count
        }

        struct SortKey {
            let level: Int
            let coverage: Int
            let areaOrder: Int
            let episode: Int
            let original: Int
        }
        let keys: [UUID: SortKey] = Dictionary(uniqueKeysWithValues: beats.map { beat in
            let resolvedArea = area(for: beat)
            let card = beat.workshopCardID.flatMap { cardsByID[$0] }
            return (beat.id, SortKey(
                level: card.flatMap { effectiveLevelsByCardID[$0.id]?.rawValue }
                    ?? (resolvedArea?.influenceLevel ?? .detail).rawValue,
                coverage: card.flatMap { coverageByCardID[$0.id] } ?? 0,
                areaOrder: resolvedArea?.influenceOrder ?? Int.max,
                episode: card?.episodeOrdinal ?? Int.max,
                original: originalIndex[beat.id] ?? 0
            ))
        })

        return beats.sorted { lhs, rhs in
            guard let left = keys[lhs.id], let right = keys[rhs.id] else { return false }
            if left.level != right.level { return left.level < right.level }
            if left.coverage != right.coverage { return left.coverage > right.coverage }
            if left.areaOrder != right.areaOrder { return left.areaOrder < right.areaOrder }
            if left.episode != right.episode { return left.episode < right.episode }
            return left.original < right.original
        }
    }

    static func orderedAreas(in level: WorkshopInfluenceLevel) -> [WorkshopArea] {
        WorkshopArea.allCases
            .filter { $0 != .manuscript && $0.influenceLevel == level }
            .sorted { $0.influenceOrder < $1.influenceOrder }
    }
}
