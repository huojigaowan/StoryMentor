import Foundation

/// These are optional object types, never required steps in a writing workflow.
nonisolated enum WorkshopArea: String, Codable, CaseIterable, Identifiable, Sendable {
    case genre, premise, synopsis, theme, characters, relationships, conflict
    case world, rule, location, prop
    case structure, events, storyline, ending, timeline, information, viewpoint
    case outline, sequence, scenes, manuscript, expression
    var id: Self { self }
    var title: String {
        switch self {
        case .genre: "作品规格"
        case .premise: "故事前提"
        case .synopsis: "全剧梗概"
        case .theme: "主题"
        case .characters: "人物"
        case .relationships: "人物关系"
        case .conflict: "冲突设计"
        case .world: "世界与社会组织"
        case .rule: "世界规则"
        case .location: "地点"
        case .prop: "关键物件"
        case .events: "因果事件"
        case .structure: "情节"
        case .storyline: "主线与支线"
        case .ending: "高潮与结局"
        case .timeline: "时间事实"
        case .information: "信息与伏笔"
        case .viewpoint: "叙事视角"
        case .outline: "分集梗概"
        case .sequence: "序列"
        case .scenes: "分场"
        case .manuscript: "单集正文"
        case .expression: "对白与表达"
        }
    }
    var itemName: String { title }
    var family: String {
        switch self {
        case .genre, .premise, .synopsis, .theme: "创作方向"
        case .characters, .relationships, .conflict: "人物与动力"
        case .world, .rule, .location, .prop: "世界与物件"
        case .structure, .events, .storyline, .ending: "情节与变化"
        case .timeline, .information, .viewpoint: "时间与信息"
        case .outline, .sequence, .scenes, .manuscript, .expression: "组织与写作"
        }
    }
    static let families = ["创作方向", "人物与动力", "世界与物件", "情节与变化", "时间与信息", "组织与写作"]
    var icon: String {
        switch self {
        case .genre: "theatermasks"
        case .premise: "lightbulb"
        case .synopsis: "doc.plaintext"
        case .theme: "text.bubble"
        case .characters: "person"
        case .relationships: "person.2"
        case .conflict: "bolt.horizontal"
        case .world, .rule: "globe.asia.australia"
        case .location: "mappin"
        case .prop: "key"
        case .events: "arrow.triangle.branch"
        case .structure: "list.bullet.rectangle"
        case .storyline: "point.topleft.down.to.point.bottomright.curvepath"
        case .ending: "flag"
        case .timeline: "clock"
        case .information: "eye"
        case .viewpoint: "person.crop.square"
        case .outline: "list.number"
        case .sequence: "rectangle.stack"
        case .scenes: "rectangle.split.3x1"
        case .manuscript: "doc.text"
        case .expression: "quote.bubble"
        }
    }
    var question: String {
        if let pillar { return pillar.question }
        return switch self {
        case .genre: "这是一部什么样的作品：游戏剧本、竖屏短剧、电影、剧集，还是别的形式？什么题材（科幻、言情、战争……），什么基调，多长，写给谁看？"
        case .premise: "如果某个核心假想成立，会把谁推入什么处境？用一两句话说清全剧的起因、核心动作与可能归宿。"
        case .synopsis: "整部剧从什么处境开始，人物经历哪些关键选择，最终走向什么结局？"
        case .theme: "人物的选择最终让什么价值发生变化，为什么？全剧要用行动与后果论证什么控制观念？尚未决定的立场可以保留为待决定。"
        case .characters: "这一位人物想获得什么，性格缺憾与内在需要是什么？什么欲望贯穿其行动，在压力下如何选择并发生变化？"
        case .relationships: "彼此想得到什么，谁依赖谁，又有什么不能说？"
        case .conflict: "谁或什么阻止主角实现欲望？对手、环境、内心阻力与人物间互相牵制的目标，怎样迫使主角在压力下作出有代价的选择？"
        case .world: "故事发生在什么时代与空间，社会规则和特殊边界是什么？当前戏剧情境怎样限定人物能做的事，并制造独特的危机与束缚？"
        case .rule: "什么事可能发生，什么事不可能发生，如何影响行动？"
        case .location: "这个地方的空间与条件，怎样帮助或限制人物？"
        case .prop: "物件从哪里来，经过谁的手，为什么会改变故事？"
        case .events: "什么触发行动，谁作出选择，后果如何迫使下一步发生？"
        case .structure: "起因如何通过人物选择与后果引出下一件事，并最终走向结局？如何组织建立、对抗、解决及关键转折？结构用于检查因果与变化，不强套固定页码。"
        case .storyline: "谁持续追求什么，事件之间怎样相连，人物或关系如何变化？"
        case .ending: "最终无法回避的选择是什么，它留下什么后果？"
        case .timeline: "事情实际何时发生，哪些先后关系必须成立？"
        case .information: "真相是什么，谁何时知道，观众何时得知？"
        case .viewpoint: "观众跟谁看故事，能知道什么，暂时不能知道什么？"
        case .outline: "本集如何承接全剧因果链与上下集，人物作出什么选择，局面发生什么变化，结尾留下什么？"
        case .sequence: "这一组场景围绕什么阶段目标，从怎样的局面开始，经过什么阻力，在何处转折或结束？"
        case .scenes: "这场戏从什么局面开始，人物如何行动，结束时改变什么？"
        case .manuscript: "按已锁故事与大纲直接写本集，再通过讨论修改。"
        case .expression: "想让对方做什么，什么不能直说，怎样用语言、动作或声音表达？"
        }
    }
    var usesEpisode: Bool { self == .outline || self == .sequence || self == .scenes || self == .manuscript }
    /// The types the old whole-script analysis (导入稿拆解) asks for and
    /// requires. 故事类型 came later: a saved analysis without one still
    /// restores, and one that has it is accepted.
    static let legacyAnalysisAreas: [WorkshopArea] = allCases.filter { $0 != .manuscript && $0 != .genre && $0 != .sequence }
    var template: String {
        switch self {
        case .genre: "作品形式：\n题材与类型：\n基调与风格：\n篇幅与节奏：\n观众与平台：\n类型惯例与反套路："
        case .premise: "核心假想（如果……会怎样）：\n一两句话的全剧前提（起因、核心动作与归宿）：\n主角、处境与主要阻力：\n持续推动故事的风险与代价：\n作品形式、题材与基调（已定时填写）：\n待决定："
        case .synopsis: "开端与核心人物：\n核心冲突：\n主要因果与转折：\n人物变化：\n高潮与结局："
        case .theme: "控制观念（价值变化及其原因）：\n待探索的道德问题与不同立场：\n体现立场的行动、选择与代价：\n高潮与结局如何完成论证：\n待决定："
        case .characters: "姓名、别名与身份事实：\n外貌、习惯与说话方式：\n重要经历与当前生活（职业、个人、私密）：\n外在戏剧需求与动机：\n性格缺憾、核心误信与美德：\n内在需要与贯穿全剧的欲望脊柱：\n不能失去的东西与行为边界：\n起点信念与第一次挑战：\n旧方法的代价与决定性选择（关联事件）：\n最终状态（成长、坚守、堕落或未变）：\n关联人物与关系：\n待决定："
        case .relationships: "关系双方：\n各自的期待：\n依赖与权力：\n共同历史与隐情：\n关系起点与可能变化："
        case .conflict: "主角欲望与对立目标：\n对手及其动机与行动能力：\n环境、制度与内心阻力：\n关联人物与关系（引用已有资料）：\n冲突升级与不可兼得的选择：\n选择的代价与性格显露："
        case .world: "时代与地域背景：\n主要空间与行动条件：\n社会阶层、权力与资源：\n规则、特殊边界与例外代价：\n社会组织及其资源与权力：\n环境如何制造危机并限制选择："
        case .rule: "规则事实：\n适用范围与例外：\n如何限制或推动行动："
        case .location: "地点条件：\n出入口与空间关系：\n可利用的事物：\n行动限制："
        case .prop: "物件与功能：\n形成时间与来源：\n持有人与转手：\n状态变化：\n承载的信息与象征意义：\n出现、变奏与回收（关联场景）："
        case .events: "发生时间：\n触发原因：\n人物行动与选择：\n直接后果：\n如何引出后续："
        case .structure: "全剧起点与归宿：\n因果事件链（触发、选择、后果）：\n建立、对抗与解决的整体安排：\n激励事件与第一幕转折：\n中点与第二幕转折：\n高潮、决定性选择与结局：\n支线交汇、信息披露与人物变化：\n因果断点与待决定（结构可调整，不强套页码）："
        case .storyline: "追求与起点：\n因果节点：\n人物或关系变化：\n与其他线的交汇：\n可能终点："
        case .ending: "最终困境：\n决定性选择与行动：\n核心问题的结果：\n余波："
        case .timeline: "实际发生的事实：\n时间或相对顺序：\n相关事件：\n必要的时间约束："
        case .information: "真实情况：\n信息来源与证据：\n各角色何时获知或误解：\n观众何时得知：\n铺垫与回收："
        case .viewpoint: "跟随的视角：\n允许呈现的信息：\n暂不呈现的信息：\n切换条件与可靠性："
        case .outline: "本集推进的问题：\n开场钩子：\n采用的事件与故事线：\n人物选择与因果：\n本集变化：\n伏笔、信息投放与回收：\n结尾悬念与下集承接："
        case .sequence: "阶段目标与核心行动：\n开始局面与结束变化：\n所含场景与顺序（引用已有分场）：\n升级、转折与阶段结果：\n与前后序列的因果：\n待决定："
        case .scenes: "场次与地点、时间：\n在场人物与进入状态：\n当前意图与阻力：\n行动、反应与策略变化：\n信息与转折：\n冲突前后的价值变化：\n离开状态与后续因果："
        case .manuscript: ""
        case .expression: "相关人物与情境：\n想达成的行动：\n不能直说的原因：\n对白、动作或声音方案："
        }
    }
}

nonisolated enum WorkshopLinkRole: String, Codable, CaseIterable, Sendable {
    case related, basis
    var title: String { self == .basis ? "以锁定版为依据" : "一起讨论" }
}

nonisolated struct WorkshopLink: Codable, Equatable, Identifiable, Sendable {
    let sourceID: UUID
    var role: WorkshopLinkRole
    var id: UUID { sourceID }
}

nonisolated struct WorkshopMessage: Codable, Identifiable, Sendable {
    let id: UUID
    let role: String
    let text: String
    let createdAt: Date
    init(role: String, text: String) {
        id = UUID(); self.role = role; self.text = text; createdAt = .now
    }
}

nonisolated struct WorkshopLockVersion: Codable, Identifiable, Sendable {
    let id: UUID
    let number: Int
    let title: String
    let text: String
    let episodeOrdinal: Int
    let dependencyHash: String
    let contentHash: String
    let createdAt: Date
}

nonisolated struct WorkshopCard: Codable, Identifiable, Sendable {
    var id: UUID
    let area: WorkshopArea
    var title: String
    var episodeOrdinal = 1
    var draft = ""
    var messages: [WorkshopMessage] = []
    var proposal: String?
    var proposalFingerprint: String?
    var activeLockID: UUID?
    var versions: [WorkshopLockVersion] = []
    var adoptedTextHash: String?
    var sourceTextHash: String?
    var archived = false
    var updatedAt: Date = .now
    var links: [WorkshopLink] = []
    /// Only migrated v1 locks retain their old global-context dependency.
    var usesLegacyContext = false
    /// Migration records a new baseline without rewriting the author's historical lock versions.
    var migratedDependencyHash: String?

    var lock: WorkshopLockVersion? { versions.first { $0.id == activeLockID } }
    init(area: WorkshopArea, title: String, episodeOrdinal: Int = 1) {
        id = UUID(); self.area = area; self.title = title; self.episodeOrdinal = episodeOrdinal
    }
    enum CodingKeys: String, CodingKey {
        case id, area, title, episodeOrdinal, draft, messages, proposal, proposalFingerprint, activeLockID, versions
        case adoptedTextHash, sourceTextHash, archived, updatedAt, links, usesLegacyContext, migratedDependencyHash
    }
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        area = try c.decode(WorkshopArea.self, forKey: .area)
        title = try c.decode(String.self, forKey: .title)
        episodeOrdinal = try c.decode(Int.self, forKey: .episodeOrdinal)
        draft = try c.decode(String.self, forKey: .draft)
        messages = try c.decode([WorkshopMessage].self, forKey: .messages)
        versions = try c.decode([WorkshopLockVersion].self, forKey: .versions)
        archived = try c.decode(Bool.self, forKey: .archived)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        proposal = try c.decodeIfPresent(String.self, forKey: .proposal)
        proposalFingerprint = try c.decodeIfPresent(String.self, forKey: .proposalFingerprint)
        activeLockID = try c.decodeIfPresent(UUID.self, forKey: .activeLockID)
        adoptedTextHash = try c.decodeIfPresent(String.self, forKey: .adoptedTextHash)
        sourceTextHash = try c.decodeIfPresent(String.self, forKey: .sourceTextHash)
        links = try c.decodeIfPresent([WorkshopLink].self, forKey: .links) ?? []
        usesLegacyContext = try c.decodeIfPresent(Bool.self, forKey: .usesLegacyContext) ?? false
        migratedDependencyHash = try c.decodeIfPresent(String.self, forKey: .migratedDependencyHash)
    }
}

/// Identifies the imported draft cards which the author must review before rewriting.
nonisolated struct WorkshopRefinement: Codable, Sendable {
    var cardIDs: [UUID]
    var sourceHash: String
    var fileName: String
    var createdAt: Date
    /// Nil is the legacy value and means the imported analysis had completed.
    var isComplete: Bool? = nil
    var analysisID: UUID? = nil
    var baselineHashes: [UUID: String]? = nil
}

nonisolated struct StoryWorkshop: Codable, Sendable {
    var schemaVersion = 2
    let projectID: UUID
    var revision = 0
    var cards: [WorkshopCard] = []
    var spec: SeriesPlanSpec
    var legacyFingerprint = ""
    var refinement: WorkshopRefinement?
    var revisionChanges: [WorkshopCardChange]? = nil
    var lastAppliedCardRevisionID: UUID? = nil
    var directionDecisions: [WorkshopDirectionDecision]? = nil
    func cards(in area: WorkshopArea) -> [WorkshopCard] { cards.filter { $0.area == area && !$0.archived } }
}

nonisolated enum WorkshopLockState: Equatable, Sendable {
    case draft, locked, needsReview
    var title: String {
        switch self { case .draft: "讨论中"; case .locked: "已锁定"; case .needsReview: "已锁定 · 待复核" }
    }
}

nonisolated enum WorkshopPolicy {
    static func dependencyHash(for card: WorkshopCard, in document: StoryWorkshop) -> String {
        var cache: [UUID: String] = [:]
        func hash(_ item: WorkshopCard, visited: Set<UUID>) -> String {
            if let value = cache[item.id] { return value }
            guard !visited.contains(item.id) else { return "cycle" }
            let visited = visited.union([item.id])
            let values = item.links.filter { $0.role == .basis }.map { link -> String in
                guard let source = document.cards.first(where: { $0.id == link.sourceID }), !source.archived else { return "\(link.sourceID)|missing" }
                return "\(source.id)|\(source.activeLockID?.uuidString ?? "unlocked")|" + hash(source, visited: visited)
            }.sorted()
            let spec = item.area == .manuscript ? "\(document.spec.targetDurationSeconds)|\(document.spec.targetBodyCharacters)" : ""
            let value = LockedBundleStore.hash((item.usesLegacyContext ? document.legacyFingerprint : "") + spec + values.joined(separator: "\n"))
            cache[item.id] = value
            return value
        }
        return hash(card, visited: [])
    }
    static func state(of card: WorkshopCard, in document: StoryWorkshop) -> WorkshopLockState {
        guard let lock = card.lock else { return .draft }
        return (card.migratedDependencyHash ?? lock.dependencyHash) == dependencyHash(for: card, in: document) ? .locked : .needsReview
    }
    static func unresolvedBases(for card: WorkshopCard, in document: StoryWorkshop) -> [WorkshopCard] {
        card.links.filter { $0.role == .basis }.compactMap { link in
            document.cards.first { $0.id == link.sourceID }
        }.filter { $0.archived || state(of: $0, in: document) != .locked }
    }
    static func requireReady(_ card: WorkshopCard, in document: StoryWorkshop) throws {
        let missing = unresolvedBases(for: card, in: document)
        guard missing.isEmpty else {
            throw WorkbenchError.message("你选择作为依据的元素尚未确认：" + missing.map(\.title).joined(separator: "、") + "。可以继续讨论，或手动调整关联。")
        }
    }
    static func lockedContext(_ document: StoryWorkshop) -> String {
        document.cards.compactMap { card -> String? in
            guard !card.archived, let lock = card.lock else { return nil }
            let review = state(of: card, in: document) == .needsReview ? "\n注意：引用依据已变化，等待作者复核。原文仍受锁保护，不得自行修订或据此扩写有争议的事实。" : ""
            return "## \(card.area.title) · \(lock.title) · v\(lock.number) · ID:\(card.id)\(card.area.usesEpisode ? " · 第\(lock.episodeOrdinal)集" : "")\(review)\n\(lock.text)"
        }.joined(separator: "\n\n")
    }
    static func fingerprint(_ card: WorkshopCard, in document: StoryWorkshop) -> String {
        let links = card.links.map { link in
            let source = document.cards.first { $0.id == link.sourceID }
            return "\(link.sourceID)|\(link.role)|\(source?.draft ?? "")|\(source?.archived ?? true)"
        }.sorted().joined(separator: "\n")
        return LockedBundleStore.hash(card.title + "|\(card.episodeOrdinal)|" + card.draft + "|" + (card.activeLockID?.uuidString ?? "") + links + dependencyHash(for: card, in: document) + lockedContext(document))
    }
    static func validateLinks(_ document: StoryWorkshop) throws {
        let ids = Set(document.cards.map(\.id))
        for card in document.cards {
            guard Set(card.links.map(\.sourceID)).count == card.links.count,
                  card.links.allSatisfy({ $0.sourceID != card.id && ids.contains($0.sourceID) }) else {
                throw WorkbenchError.message("关联元素缺失、重复或引用了自身。")
            }
        }
        var finished: Set<UUID> = []
        func visit(_ id: UUID, path: Set<UUID>) throws {
            if finished.contains(id) { return }
            guard !path.contains(id) else { throw WorkbenchError.message("确认依据不能形成循环；可将其中一项改为『一起讨论』。") }
            guard let card = document.cards.first(where: { $0.id == id }) else { return }
            for link in card.links where link.role == .basis { try visit(link.sourceID, path: path.union([id])) }
            finished.insert(id)
        }
        for card in document.cards { try visit(card.id, path: []) }
    }
}
