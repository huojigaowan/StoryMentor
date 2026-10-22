import Foundation

/// 资料库的三大件：主题、人物、情节，按这个顺序（先定主题，再选人物，最后
/// 发展情节）。旧版本的细分类仍能读：它们归在「待整理」，原文、版本和
/// 原类型都不改，作者可以把它们整理进三张表。
nonisolated enum StoryMaterialGroup: String, Codable, CaseIterable, Identifiable, Sendable {
    case theme, characters, plot
    /// Old types that the three tables replace, kept as they were.
    case legacy
    /// Older shelves: saved request snapshots and digest records still carry them.
    case premise, antagonism, world, episodes, genre, direction

    static let allCases: [Self] = [.theme, .characters, .plot, .legacy]
    /// What 正文整理 may file things under.
    static let digestGroups: [Self] = [.theme, .characters, .plot]

    var id: Self { self }

    /// Old records retain their raw values while appearing on a current shelf.
    var canonical: Self {
        switch self {
        case .theme, .characters, .plot: self
        default: .legacy
        }
    }

    /// The seven shelves before the three tables, which 正文整理 suggestions
    /// were matched by: 故事类型 and 故事方向 had become 项目概览.
    var former: Self {
        switch self {
        case .genre, .direction: .premise
        default: self
        }
    }

    /// Whether a suggestion filed under `self` may be about an entry on the
    /// (former) shelf `current`. Older broad shelves covered several later
    /// ones. This only establishes eligibility: callers must also require an
    /// unambiguous name and reject conflicting target IDs before matching.
    func canRegroup(to current: Self) -> Bool {
        let target = current.former
        switch self {
        case .direction: return [Self.premise, .theme, .plot].contains(target)
        case .characters, .antagonism: return [Self.characters, .antagonism].contains(target)
        case .plot: return [Self.premise, .plot].contains(target)
        default: return former == target
        }
    }

    var pillar: StoryPillar? {
        switch canonical {
        case .theme: .theme
        case .characters: .character
        case .plot: .plot
        default: nil
        }
    }

    var title: String { pillar?.title ?? "待整理" }

    var explanation: String {
        switch canonical {
        case .theme: "创作者对事件、人生、人性的判断：一句包含冲突和结果的话。先定主题。"
        case .characters: "一人一张表：三维度、动机、障碍、压力下的选择与弧光。围绕主题选人物。"
        case .plot: "人物克服障碍追求动机的过程：拐点、升级冲突、十分法、高潮与结局。最后发展情节。"
        default: "旧版本或导入原稿时读进来的资料（项目概览、冲突、故事世界、分集梗概等），原样保留，试一笔照样读。用三张表上的「按新表格整理」整理进来，整理完可以删掉。"
        }
    }

    var icon: String {
        switch canonical {
        case .theme: "text.bubble"
        case .characters: "person.2"
        case .plot: "point.topleft.down.to.point.bottomright.curvepath"
        default: "archivebox"
        }
    }

    /// The type a new entry on this shelf is stored as. Old shelves make none.
    var areas: [WorkshopArea] { pillar.map { [$0.area] } ?? [] }

    var blankArea: WorkshopArea { pillar?.area ?? .theme }
}

extension WorkshopArea {
    nonisolated var materialGroup: StoryMaterialGroup {
        switch self {
        case .theme: .theme
        case .characters: .characters
        case .structure: .plot
        default: .legacy
        }
    }

    /// The shelf this type was on before the three tables, for matching
    /// 正文整理 suggestions to entries as they always were.
    nonisolated var formerShelf: StoryMaterialGroup {
        switch self {
        case .genre, .premise, .synopsis: .premise
        case .theme: .theme
        case .characters, .relationships, .expression: .characters
        case .conflict: .antagonism
        case .world, .rule, .location, .prop: .world
        case .ending, .structure, .events, .storyline, .timeline, .information, .viewpoint: .plot
        case .outline, .sequence, .scenes, .manuscript: .episodes
        }
    }

    /// The table this type opens as; old types have none.
    nonisolated var pillar: StoryPillar? { StoryPillar(area: self) }

    /// Preserve the specific type for its questions, guidance and AI request.
    nonisolated var materialArea: Self { self }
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
    /// Optional for request snapshots saved before references existed.
    var references: [MaterialReference]?

    init(id: UUID, group: StoryMaterialGroup, kind: String, title: String, status: Status, text: String,
         episode: Int? = nil, references: [MaterialReference] = []) {
        self.id = id
        self.group = group
        self.kind = kind
        self.title = title
        self.status = status
        self.text = text
        self.episode = episode
        self.references = references.isEmpty ? nil : references
    }

    var isBinding: Bool { status == .current || status == .locked || status == .needsReview }

    /// The 作品框架: sent first and never left out for room. It is filed
    /// under the old 故事类型 shelf, which older records also use.
    var isWorkFrame: Bool { group == .genre && kind == WorkFrame.title }

    /// The shelf a request names: the 作品框架 is its own.
    var groupTitle: String { isWorkFrame ? WorkFrame.title : group.title }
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
