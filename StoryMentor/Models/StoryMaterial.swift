import Foundation

/// The five shelves of the 资料 page. Card types (`WorkshopArea`) and their
/// locks stay exactly as they are; a group only decides where an entry is
/// shown, how it is offered in 添加, and how it is labelled for the model.
nonisolated enum StoryMaterialGroup: String, Codable, CaseIterable, Identifiable, Sendable {
    case genre, direction, characters, world, plot, episodes

    var id: Self { self }

    var title: String {
        switch self {
        case .genre: "故事类型"
        case .direction: "故事方向"
        case .characters: "人物"
        case .world: "世界与设定"
        case .plot: "情节与大纲"
        case .episodes: "分集梗概"
        }
    }

    var explanation: String {
        switch self {
        case .genre: "作品的形式与类型：游戏剧本、短剧、电影、剧集……，题材、基调与篇幅。其他资料和试一笔都以它为准。"
        case .direction: "前提、主题、全剧梗概与结局：整部作品往哪里去。"
        case .characters: "人物、关系、冲突与动机，以及各自说话的方式。"
        case .world: "时代、世界规则、地点与关键物件。"
        case .plot: "结构、因果事件、故事线、时间事实、秘密与视角。"
        case .episodes: "每一集的梗概、分集方案与具体场景。"
        }
    }

    var icon: String {
        switch self {
        case .genre: "theatermasks"
        case .direction: "lightbulb"
        case .characters: "person.2"
        case .world: "globe.asia.australia"
        case .plot: "point.topleft.down.to.point.bottomright.curvepath"
        case .episodes: "list.number"
        }
    }

    /// Card types offered under this group in 添加, most common first.
    var areas: [WorkshopArea] {
        WorkshopArea.allCases.filter { $0 != .manuscript && $0.materialGroup == self }
            .sorted { Self.order.firstIndex(of: $0) ?? .max < Self.order.firstIndex(of: $1) ?? .max }
    }

    /// The type a blank entry in this group gets, so it can be confirmed and
    /// locked like any other. None of these is a 全局定案 type.
    var blankArea: WorkshopArea {
        switch self {
        case .genre: .genre
        case .direction: .synopsis
        case .characters: .characters
        case .world: .world
        case .plot: .events
        case .episodes: .outline
        }
    }

    private static let order: [WorkshopArea] = [
        .genre,
        .premise, .synopsis, .theme, .ending,
        .characters, .relationships, .conflict, .expression,
        .world, .rule, .location, .prop,
        .events, .storyline, .structure, .timeline, .information, .viewpoint,
        .outline, .scenes,
    ]
}

extension WorkshopArea {
    nonisolated var materialGroup: StoryMaterialGroup {
        switch self {
        case .genre: .genre
        case .premise, .synopsis, .theme, .ending: .direction
        case .characters, .relationships, .conflict, .expression: .characters
        case .world, .rule, .location, .prop: .world
        case .structure, .events, .storyline, .timeline, .information, .viewpoint: .plot
        case .outline, .scenes, .manuscript: .episodes
        }
    }
}

/// One 资料 entry as it was given to the model for one request: the entry's
/// current version. 资料 has no locks or drafts; what the author wrote is
/// the story's setting.
nonisolated struct CreativeStoryMaterial: Codable, Equatable, Identifiable, Sendable {
    nonisolated enum Status: String, Codable, Sendable {
        /// The entry as the author has it now. The model must not contradict it.
        case current
        /// Another episode's 分集 entry: context for that episode, not a rule for this one.
        case reference
        // Older request records were written with locks and drafts; they still read.
        case locked
        case needsReview
        case draft
    }

    let id: UUID
    let group: StoryMaterialGroup
    let kind: String
    let title: String
    let status: Status
    let text: String
    /// The episode a 分集 entry belongs to; nil for the whole story.
    let episode: Int?

    init(id: UUID, group: StoryMaterialGroup, kind: String, title: String, status: Status, text: String,
         episode: Int? = nil) {
        self.id = id
        self.group = group
        self.kind = kind
        self.title = title
        self.status = status
        self.text = text
        self.episode = episode
    }

    var isBinding: Bool { status == .current || status == .locked || status == .needsReview }
}

/// One episode's outline as one request carried it. Only cards the author
/// dragged onto the outline are here; the rest of the beat board is
/// brainstorming and is never sent.
nonisolated struct CreativeEpisodePlan: Codable, Equatable, Sendable {
    nonisolated struct Card: Codable, Equatable, Sendable {
        let id: UUID
        let title: String
        let text: String
        /// The pages it covers on the episode's outline, "4–5.125". Requests
        /// made before the outline had lengths have none.
        let pages: String?

        init(id: UUID, title: String, text: String, pages: String? = nil) {
            self.id = id
            self.title = title
            self.text = text
            self.pages = pages
        }

        init(_ beat: ScreenplayBeat, pages: String? = nil) {
            self.init(id: beat.id, title: beat.title.trimmingCharacters(in: .whitespacesAndNewlines),
                      text: beat.body.trimmingCharacters(in: .whitespacesAndNewlines), pages: pages)
        }
    }

    /// One outline lane's cards, by the page they start on. `level` is 1 for
    /// a lane at the left edge; a deeper lane breaks the one above it into parts.
    nonisolated struct Lane: Codable, Equatable, Sendable {
        let title: String
        let level: Int
        let cards: [Card]
    }

    /// Titles another episode holds, so they stay out of this one.
    nonisolated struct Reserved: Codable, Equatable, Sendable {
        let episode: Int
        let titles: [String]
    }

    /// One-based episode number.
    let episode: Int
    /// Top to bottom, as the outline shows them.
    let lanes: [Lane]
    let otherEpisodes: [Reserved]

    var isEmpty: Bool { lanes.allSatisfy(\.cards.isEmpty) }
    var cards: [Card] { lanes.flatMap(\.cards) }

    init(episode: Int, lanes: [Lane], otherEpisodes: [Reserved]) {
        self.episode = episode
        self.lanes = lanes
        self.otherEpisodes = otherEpisodes
    }

    private enum CodingKeys: String, CodingKey {
        case episode, lanes, otherEpisodes
        /// Requests from when the outline had fixed 节拍（幕）、序列、场景 rows.
        case beats, sequences, scenes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        episode = try container.decode(Int.self, forKey: .episode)
        otherEpisodes = try container.decode([Reserved].self, forKey: .otherEpisodes)
        if let saved = try container.decodeIfPresent([Lane].self, forKey: .lanes) {
            lanes = saved
        } else {
            let rows: [(CodingKeys, String)] = [(.beats, "大纲 1"), (.sequences, "大纲 2"), (.scenes, "大纲 3")]
            lanes = try rows.enumerated().compactMap { level, row in
                let cards = try container.decodeIfPresent([Card].self, forKey: row.0) ?? []
                return cards.isEmpty ? nil : Lane(title: row.1, level: level + 1, cards: cards)
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(episode, forKey: .episode)
        try container.encode(lanes, forKey: .lanes)
        try container.encode(otherEpisodes, forKey: .otherEpisodes)
    }
}
