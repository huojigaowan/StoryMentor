import Foundation
import Observation

/// 看一眼: the author asks, and the model looks at what the author wrote — the
/// whole 节拍板, one card, a line, an episode's outline or a stretch of 正文 —
/// from a place that is not the author's: a character, an audience, another
/// episode, the crew, a field of knowledge, a place the model finds for
/// itself after reading, or a few places of its own choosing. It puts down a
/// few pieces of new information of different kinds, each standing on the
/// author's own words: another seat, a category nobody drew, two places that
/// bear on each other, what would follow, a fact from the real world, what
/// the audience holds or sees coming, who knows what, what is missing, time,
/// an object, a word, who has the upper hand, what the words take for
/// granted, one question — and a kind the model names itself, which none of
/// these holds. It is generous with information and decides nothing about
/// the story: no next plot, no theme sentence, no character's choice, no
/// direction or rewrite, no score. It changes no card and no 正文; what the
/// author wants to keep becomes a 发现 card by their hand, and an answer to
/// its question a card of their own.
nonisolated enum BoardGlanceKind: String, Codable, CaseIterable, Sendable {
    case angle, category, link, consequence, reality, audience, question, guess, assumption
    case knowing, absence, time, object, wording, power
    /// Only on the 一句话: works whose line is close to it, a part a line
    /// like it usually has that it does not say, a concern the author's cards
    /// keep coming back to that it does not name, the strongest case against
    /// it taken as an argument, and what in it could happen again episode
    /// after episode.
    case collision, gap, echo, counter, stamina
    /// A kind the model named itself after reading: the item's `kindName`.
    case coined = "new"

    var title: String {
        switch self {
        case .angle: "角度"
        case .category: "类别"
        case .link: "连接"
        case .consequence: "后果"
        case .reality: "现实"
        case .audience: "观众"
        case .question: "问题"
        case .guess: "猜得到"
        case .assumption: "默认了"
        case .knowing: "信息差"
        case .absence: "空白"
        case .time: "时间"
        case .object: "物件"
        case .wording: "字眼"
        case .power: "权力"
        case .collision: "撞车"
        case .gap: "缺口"
        case .echo: "回声"
        case .counter: "对面那句"
        case .stamina: "能撑多久"
        case .coined: "新类别"
        }
    }

    /// Kinds about how two places bear on each other: their words come from
    /// two places or more — two cards, a card and the 正文, two places in it.
    var joinsCards: Bool { self == .category || self == .link || self == .consequence || self == .echo }

    /// Kinds that read the 一句话 itself, and only when it is what is looked at.
    var premiseOnly: Bool { [.collision, .gap, .echo, .counter, .stamina].contains(self) }

    /// How many of one kind a look holds: two seats are two angles, the
    /// audience may see two ways coming, and the model may name two kinds.
    var limit: Int { self == .angle || self == .guess || self == .coined ? 2 : 1 }
}

/// The steps of a screenplay's planning, in the order screenwriting theory
/// builds them: where the feeling comes from, the premise, the hero's want
/// and flaw, who stands against them and whom they are tied to, the central
/// dilemma, the world, the moments, the ending and each episode's hook. The
/// model finds the first step the author's words have not chosen yet — that
/// is work it can do — and its question asks only the part of that step a
/// person has to decide: something new, a feeling, which of two dear things.
/// It never asks for knowledge, structure or logic. Flow: one small thing,
/// answered from the author's own feeling in a sentence or an image, one
/// step on from their last answer.
nonisolated enum GlancePlanningStep: String, CaseIterable, Sendable {
    case heart, premise, desire, flaw, opponent, bond, dilemma, texture, moment, ending, hook

    var title: String {
        switch self {
        case .heart: "初心"
        case .premise: "新意"
        case .desire: "渴望与恐惧"
        case .flaw: "心结"
        case .opponent: "对面的人"
        case .bond: "牵挂"
        case .dilemma: "两难"
        case .texture: "质感"
        case .moment: "那一刻"
        case .ending: "余味"
        case .hook: "每集的心跳"
        }
    }

    /// What the step is in the theory, and the part of it only the author can decide.
    var brief: String {
        switch self {
        case .heart: "全剧的情感源头——作者为什么非讲这个不可：哪段记忆、哪种感觉、哪个画面让作者想讲它。"
        case .premise: "前提与钩子——这部戏里别处没见过的那个处境或画面，作者最想让观众第一次看见什么。"
        case .desire: "主角的外在目标——主角最想要的、最怕失去的，在作者心里是什么样的感觉。"
        case .flaw: "人物的弱点与需要（内在弧光）——主角对自己的误会、过不去的那件事，作者在他身上认出了什么。"
        case .opponent: "对手与阻力——挡住主角的人爱着什么、怕什么，哪一点让作者也会心软。"
        case .bond: "关系线——主角和谁之间有说不出口的东西，那是一种什么感觉。"
        case .dilemma: "核心两难与价值——主角最后要在哪两样都珍贵的东西之间选，作者心里偏向哪一边。"
        case .texture: "世界与基调——一闻、一摸、一听就知道是这部戏的那个细节，作者想让观众在里面感到什么。"
        case .moment: "关键转折与高潮场面——作者最想在屏幕上看到的那一刻：画面里有什么，那时观众心里怎样。"
        case .ending: "结局——最后一个画面过去以后，作者想让观众心里留着什么。"
        case .hook: "分集钩子（有集数时）——一集结尾时，作者想让观众带着哪种感觉等下一集。"
        }
    }

    init?(named name: String) {
        let words = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let step = Self.allCases.first(where: { $0.rawValue == words.lowercased() || $0.title == words }) else {
            return nil
        }
        self = step
    }

    /// 1 for the first step.
    var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }

    static var promptLines: String {
        allCases.map { $0.rawValue + "（" + $0.title + "）：" + $0.brief }.joined(separator: "\n")
    }
}

/// What 看一眼 looks at.
nonisolated enum GlanceScope: Hashable, Codable, Sendable {
    case board
    /// One card of the author's, 资料 among them.
    case card(UUID)
    /// A line the author drew between two cards.
    case link(UUID)
    /// One episode's outline, read in order.
    case outline(Int)
    /// The 正文 of the episode open on the paper.
    case manuscript(GlanceReach)

    var isManuscript: Bool {
        if case .manuscript = self { true } else { false }
    }

    /// One episode: its 正文, or its outline.
    var readsOneEpisode: Bool {
        switch self {
        case .manuscript, .outline: true
        case .board, .card, .link: false
        }
    }

    /// What the request calls it.
    var name: String {
        switch self {
        case .board: "board"
        case .card: "card"
        case .link: "link"
        case .outline: "outline"
        case .manuscript: "manuscript"
        }
    }
}

/// How much of the 正文 a look reads.
nonisolated enum GlanceReach: String, Codable, CaseIterable, Sendable {
    case selection, scene, episode

    var title: String {
        switch self {
        case .selection: "所选文字"
        case .scene: "这一场"
        case .episode: "本集"
        }
    }

    /// Past this many UTF-16 units, the beginning and the end are sent.
    var budget: Int {
        switch self {
        case .selection: 12_000
        case .scene: 16_000
        case .episode: 24_000
        }
    }
}

/// Which audience the audience seat is.
nonisolated enum GlanceAudience: String, CaseIterable, Sendable {
    case firstTime, following, knowsEnding, scrolling, otherCulture

    var title: String {
        switch self {
        case .firstTime: "第一次看的观众"
        case .following: "看过前几集的观众"
        case .knowsEnding: "知道结局的观众"
        case .scrolling: "随手刷到的观众"
        case .otherCulture: "另一种文化里的观众"
        }
    }
}

/// A fixed place to look from that is no one in the story: someone on the
/// crew, or a field of knowledge.
nonisolated enum GlanceVantage: String, CaseIterable, Sendable {
    case director, actor, camera, editor, sound, design, producer
    case market, theory, psychology, history, expert, myth, genre, rules
    /// 八卦：本集在周天上的那一折与八卦推给它的梗概，对照正文。只对着一集看。
    case bagua

    nonisolated enum Group: CaseIterable, Sendable {
        case crew, knowledge

        var title: String {
            switch self {
            case .crew: "剧组"
            case .knowledge: "知识"
            }
        }
    }

    var group: Group {
        switch self {
        case .director, .actor, .camera, .editor, .sound, .design, .producer: .crew
        case .market, .theory, .psychology, .history, .expert, .myth, .genre, .rules, .bagua: .knowledge
        }
    }

    var title: String {
        switch self {
        case .director: "导演"
        case .actor: "演员"
        case .camera: "镜头"
        case .editor: "剪辑"
        case .sound: "声音"
        case .design: "美术与道具"
        case .producer: "制片"
        case .market: "市场"
        case .theory: "编剧理论"
        case .psychology: "心理学"
        case .history: "历史上的相似处境"
        case .expert: "那一行的内行"
        case .myth: "神话与民间原型"
        case .genre: "换一种类型"
        case .rules: "平台规则与法规"
        case .bagua: "大纲"
        }
    }

    /// The menu's words, where the title alone says too little.
    var menuTitle: String {
        switch self {
        case .market: "市场：同类作品与平台惯例"
        case .producer: "制片：钱与拍摄条件"
        case .expert: "戏里那一行的内行"
        case .bagua: "大纲：故事页给本集的梗概"
        default: title
        }
    }

    /// What it looks at, for the prompt.
    var brief: String {
        switch self {
        case .director: "导演——这一处要调度什么：人物在空间里的位置和走动、节奏的快慢、哪一刻要停住，哪里给了导演可拍的东西。"
        case .actor: "演员——演这一段的人要演出什么：每句话的意图、动作、停顿和潜台词，哪里给了演员可演的东西、哪里没有。只看正文。"
        case .camera: "镜头——摄影机拍得到什么、拍不到什么；画面、景别和视点可能让这一处显出什么。只看正文。"
        case .editor: "剪辑——剪辑点落在哪里，前后两个画面接在一起会生出什么意思，哪里可能被剪短。只看正文。"
        case .sound: "声音——这一段听得到什么：对白之外的环境声、静默、音乐可能进来的地方，声音和画面是否一致。只看正文。"
        case .design: "美术与道具——场景、陈设、服装、道具里有什么，它们能告诉观众什么，作者的字里写到了哪些、没写到哪些。"
        case .producer: "制片——拍这一处要什么：场景、夜戏、雨戏、群演、特效、动物、儿童，哪些花钱或难拍；只说条件这一事实，不说该删。"
        case .market: "市场——同类作品和平台惯例：这类题材、人设、情节常见的处理，观众已经熟悉的套路。只写你有把握、确实存在的作品和惯例，说清是哪一部或哪一类；只当现实参照，不预测会不会火，不打分，不说应该迎合或避开。"
        case .theory: "编剧理论——一种理论或说法（说清是谁的、叫什么）可以怎样读这一处；只当一种可能不适合的参照，不当规则，不按理论判对错。"
        case .psychology: "心理学——一种有名有姓的心理学知识（说清叫什么）可以怎样读这里的人：动机、防御、记忆、群体中的行为；只当参照，不给人物下诊断。"
        case .history: "历史上的相似处境——真实历史里一件相似的事（说清时间、地方），它的样子和结局；只当现实参照，不说这部戏该照着走。"
        case .expert: "戏里那一行的内行——这一处涉及的行业或手艺（警察、医生、律师、厨师……）里的人会注意到什么：行规、术语、流程、外行常写错的地方；只写有把握的。"
        case .myth: "神话与民间原型——这一处和哪个神话、民间故事、传说或原型相似（说清是哪一个），相似在哪、不同在哪。"
        case .genre: "换一种类型——如果把这一处放进另一种类型（喜剧、恐怖、爱情、黑色电影……）里读，同样的字会露出什么；只是换个读法，不建议改类型。"
        case .rules: "平台规则与法规——这一处的内容在播出平台、审查或法律上可能碰到的规定（说清是哪一类规定）；只写有把握的，作者会自己核对，不说该删。"
        case .bagua: "大纲——输入的 bagua 是作者在故事设计里给这一集定下的参照：它在全剧的第几步（旧项目是周天第几折、何卦）、主角与他的事（mainBrain），和这一集梗概的情境（situation）、交锋（conflict）、结尾（ending，endingMode 说是留扣还是收场）；它不是作者写的字。每一条对照梗概里的一处和作者的字：这一处在作者的字里哪一句写到了、写成了什么样，或在这里还没找到；quotes 只抄 subject 或 cards 里作者的字，不抄 bagua 里的字。两边不一样只是一条信息：不说作者该照梗概改，也不说梗概该照作者改，不打分。"
        }
    }

    /// The actor, the camera, the editor and the sound look at 正文 only.
    var manuscriptOnly: Bool { self == .actor || self == .camera || self == .editor || self == .sound }

    /// A reference to the real world nobody checked.
    var isUnchecked: Bool { self == .market || self == .history || self == .expert || self == .rules }

    static var promptLines: String {
        allCases.map { $0.rawValue + "：" + $0.brief }.joined(separator: "\n")
    }
}

/// Where 看一眼 looks from. A look without one lets the model pick a few
/// different places. Only its name is saved with a look.
nonisolated enum GlanceSeat: Hashable, Sendable {
    case character(String)
    case audience(GlanceAudience)
    /// Another episode: its 正文 and outline go along.
    case episode(Int)
    /// Someone on the crew or a field of knowledge.
    case vantage(GlanceVantage)
    /// A place the author names.
    case custom(String)
    /// A place the model finds for itself after reading: one none of the
    /// above, and none it found before. It names the place in its reply.
    case coined

    /// Works of the same kind and the platforms' habits: a reference from the
    /// real world nobody checked. Needs the 作品框架's genre.
    static let market = GlanceSeat.vantage(.market)
    static let theory = GlanceSeat.vantage(.theory)
    /// What an actor would have to play: 正文 only.
    static let actor = GlanceSeat.vantage(.actor)
    /// What a camera can and cannot show: 正文 only.
    static let camera = GlanceSeat.vantage(.camera)

    var name: String {
        switch self {
        case .character(let name): name.trimmingCharacters(in: .whitespacesAndNewlines)
        case .audience(let audience): audience.title
        case .episode(let number): "第\(number)集"
        case .vantage(let vantage): vantage.title
        case .custom(let words): words.trimmingCharacters(in: .whitespacesAndNewlines)
        case .coined: "它找的位置"
        }
    }

    /// What the request calls it.
    var kind: String {
        switch self {
        case .character: "character"
        case .audience: "audience"
        case .episode: "episode"
        case .vantage(let vantage): vantage.rawValue
        case .custom: "custom"
        case .coined: "coined"
        }
    }

    /// The actor, the camera, the editor and the sound look at 正文 only.
    func allowed(in scope: GlanceScope) -> Bool {
        if case .vantage(let vantage) = self, vantage.manuscriptOnly { return scope.isManuscript }
        if self == .vantage(.bagua) { return scope.readsOneEpisode }
        return true
    }

    var isUnchecked: Bool {
        if case .vantage(let vantage) = self { vantage.isUnchecked } else { false }
    }
}

nonisolated struct BoardGlanceItem: Identifiable, Codable, Equatable, Sendable {
    /// Words copied from the author: from a card, or from an episode's 正文.
    nonisolated struct Quote: Codable, Equatable, Sendable {
        let words: String
        /// The card they are on; nil for 正文.
        let cardID: UUID?
        /// The card's title, or where in the 正文 they were: 第3集 · 第2场.
        let cardTitle: String
        /// For 正文: the episode, and where the words were in its text when
        /// looked at, in UTF-16. 找到它 looks there first.
        var episode: Int?
        var location: Int?
        var length: Int?

        var isManuscript: Bool { episode != nil }
    }

    nonisolated enum Status: String, Codable, Sendable {
        /// 收起: seen, not wanted now.
        case dismissed
        /// 放上节拍板: a 发现 card holds it.
        case kept
        /// 不适合这个故事: later looks keep off it.
        case setAside
    }

    let id: UUID
    let kind: BoardGlanceKind
    /// The name the model gave a kind of its own; nil for the others.
    var kindName: String? = nil
    /// The author's words it stands on; the first is in the place it belongs to.
    let quotes: [Quote]
    let text: String
    /// Whose eyes, or which place, it looks from.
    var seat: String?
    /// nil while the author has done nothing with it.
    var status: Status?
    /// The 发现 card it became.
    var cardID: UUID?
    /// A fact from the real world or a reference to the market: the model's
    /// word, which nobody checked.
    var unchecked: Bool?
    /// The author's answer to a question, and the card of theirs it became.
    var answer: String?
    var answerCardID: UUID?
    /// For a question: the planning step it asks the author's part of,
    /// by `GlancePlanningStep.rawValue`.
    var step: String? = nil

    var planningStep: GlancePlanningStep? { step.flatMap(GlancePlanningStep.init(rawValue:)) }
    /// The card it stands on; nil when it stands on the 正文.
    var anchorID: UUID? { quotes.first?.cardID }
    var isUnchecked: Bool { unchecked == true }
    /// The kind as shown: the model's own name for a kind it found.
    var kindTitle: String { kind == .coined ? (kindName ?? kind.title) : kind.title }
    var heading: String { kindTitle + (seat.map { "（\($0)）" } ?? "") }
    /// What a 发现 card holding it says.
    var cardText: String { heading + "：" + text }
}

nonisolated struct BoardGlance: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let createdAt: Date
    /// Each card's fingerprint when it was sent, by its id: the next look
    /// tells the model which cards the author has touched since.
    let fingerprints: [String: String]
    var items: [BoardGlanceItem]
    /// What was looked at; nil on looks saved before there was a choice,
    /// which were all of the whole board.
    var scope: GlanceScope?
    /// What it was called when looked at: 整块节拍板, 「林舟回到旧站」, 第3集 · 第2场.
    var subject: String?
    /// Where it was looked from, by name; nil when the model picked a few.
    var seat: String?
    /// The model found the place itself, after reading.
    var seatIsCoined: Bool?
    /// Why the model looked from the place it found, in a sentence.
    var seatWhy: String?
    /// The kind of the model's own naming the author asked for more of.
    var kindFocus: String?
    /// The episode whose 正文 was looked at.
    var episode: Int?
    /// That episode's whole text's hash when looked at: while the text is the
    /// same, a quote is where it was.
    var manuscriptHash: String?

    var isOfBoard: Bool { scope == nil || scope == .board }
    var isFromCoinedSeat: Bool { seatIsCoined == true }
    var subjectTitle: String { subject ?? "整块节拍板" }

    /// The title of the card an item becomes on the board. Like a deck's
    /// cards, its words are not the author's.
    static let cardTitle = "发现"
}

/// 换个分法: the author's cards sorted another way than 主题、人物、情节 and
/// the lines between them, shown on the board as a view. Nothing moves.
nonisolated struct BoardRegroupWay: Identifiable, Codable, Equatable, Sendable {
    nonisolated struct Group: Codable, Equatable, Sendable {
        let label: String
        /// Possibly none: that no card fits can be what the way shows.
        let cardIDs: [UUID]
    }

    let id: UUID
    let name: String
    let groups: [Group]
    /// What the way lets the author see, in a sentence; nil when the model
    /// gave none that keeps the rules.
    var note: String?
    /// The author named the axis.
    var isAuthors: Bool
    let createdAt: Date

    func group(of cardID: UUID) -> Int? { groups.firstIndex { $0.cardIDs.contains(cardID) } }
}

/// The board as 看一眼 and 换个分法 read it, as the author has it now.
nonisolated struct BoardGlanceBoard: Equatable, Sendable {
    typealias Card = BoardPushbackSubject.Card

    /// The 作品框架 as requests read it; nil while it is not written.
    var frame: String?
    /// The author's own cards with words on them, 资料 among them, in
    /// reading order. Only these are quoted.
    var cards: [Card] = []
    /// Cards drawn from a deck and 发现 kept from earlier looks: on the
    /// board, but not the author's words.
    var practice: [Card] = []
    /// "A → B" for each line drawn between cards.
    var connections: [String] = []
    /// The cast's names: the cues in every episode's 正文 and older 人物 资料.
    var people: [String] = []
    /// The 一句话 as the author has it now, and how they worded it before.
    var premise: Premise?

    nonisolated struct Premise: Equatable, Sendable {
        let id: UUID
        let text: String
        /// Earlier wordings, oldest first.
        var earlier: [String] = []
    }

    var isBlank: Bool { cards.allSatisfy(\.isBlank) }
    /// The 作品框架 names the genre, so the market can be looked from.
    var hasGenre: Bool { frame?.contains(WorkFrame.genreLabel) == true }

    static func fingerprint(_ card: Card) -> String { LockedBundleStore.hash(card.title + "\u{1F}" + card.text) }

    var fingerprints: [String: String] {
        Dictionary(cards.map { ($0.id.uuidString, Self.fingerprint($0)) }, uniquingKeysWith: { first, _ in first })
    }

    /// Cards written or changed since that look; none when there was no look before.
    func changed(since look: BoardGlance?) -> Set<UUID> {
        guard let look else { return [] }
        return Set(cards.filter { look.fingerprints[$0.id.uuidString] != Self.fingerprint($0) }.map(\.id))
    }
}

/// A stretch of 正文 as sent: whole when it fits, otherwise its beginning
/// and its end, cut at a line where one is near.
nonisolated struct GlanceExcerpt: Equatable, Sendable {
    nonisolated struct Piece: Equatable, Sendable {
        let text: String
        /// Where it starts in the episode's text, in UTF-16.
        let start: Int
    }

    let head: Piece
    let tail: Piece?
    /// What is left out between them, in UTF-16.
    let omitted: Int

    var pieces: [Piece] { [head] + (tail.map { [$0] } ?? []) }

    static func make(of text: String, location: Int, length: Int, budget: Int) -> GlanceExcerpt {
        let whole = text as NSString
        let start = min(max(0, location), whole.length)
        let end = min(whole.length, start + max(0, length))
        let half = budget / 2
        guard end - start > budget, half > 0 else {
            return GlanceExcerpt(head: .init(text: whole.substring(with: NSRange(location: start, length: end - start)),
                                             start: start), tail: nil, omitted: 0)
        }
        var headEnd = whole.rangeOfComposedCharacterSequence(at: start + half).location
        let back = max(start, headEnd - 400)
        let lineBefore = whole.range(of: "\n", options: .backwards, range: NSRange(location: back, length: headEnd - back))
        if lineBefore.location != NSNotFound, lineBefore.location + 1 > start { headEnd = lineBefore.location + 1 }
        var tailStart = whole.rangeOfComposedCharacterSequence(at: end - half).location
        let lineAfter = whole.range(of: "\n", options: [], range: NSRange(location: tailStart, length: min(400, end - tailStart)))
        if lineAfter.location != NSNotFound, lineAfter.location + 1 < end { tailStart = lineAfter.location + 1 }
        tailStart = max(tailStart, headEnd)
        return GlanceExcerpt(
            head: .init(text: whole.substring(with: NSRange(location: start, length: headEnd - start)), start: start),
            tail: .init(text: whole.substring(with: NSRange(location: tailStart, length: end - tailStart)), start: tailStart),
            omitted: tailStart - headEnd)
    }
}

/// 正文 as 看一眼 reads it: one episode's text as it is now, and the part looked at.
nonisolated struct GlanceManuscript: Equatable, Sendable {
    let episode: Int
    let reach: GlanceReach
    /// The episode's whole text.
    let text: String
    /// The part looked at, in UTF-16 within `text`.
    let location: Int
    let length: Int
    /// 第3集 · 第2场.
    let place: String

    var excerpt: GlanceExcerpt { .make(of: text, location: location, length: length, budget: reach.budget) }
    var isBlank: Bool {
        excerpt.pieces.allSatisfy { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// Another episode, for looking from it: its 正文 and its outline.
nonisolated struct GlanceOtherEpisode: Equatable, Sendable {
    let episode: Int
    let text: String
    /// Its outline as lines; nil when it has none.
    let outline: String?

    static let textUTF16 = 16_000
    static let outlineUTF16 = 12_000

    var excerpt: GlanceExcerpt { .make(of: text, location: 0, length: text.utf16.count, budget: Self.textUTF16) }
    var isBlank: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (outline?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
}

/// 从「八卦」看一集：这一集在周天上的折与卦，八卦推给它的梗概，和主脑。
/// 是作者让八卦推的参照，不是作者的字：引文核对不从这里找。
nonisolated struct GlanceBagua: Encodable, Equatable, Sendable {
    let episode: Int
    /// 「第3折」或「第1–4折」
    let fold: String
    /// 「离卦（丽也）」
    let trigram: String
    let mainBrain: String?
    let title: String
    let situation: String
    let conflict: String
    let ending: String
    /// 「留扣」或「大收煞」
    let endingMode: String

    var isBlank: Bool {
        [title, situation, conflict, ending].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

nonisolated struct BoardGlanceRequest: Sendable {
    let board: BoardGlanceBoard
    var scope: GlanceScope = .board
    /// The card, line or outline looked at.
    var subject: BoardPushbackSubject?
    /// The 正文 looked at.
    var manuscript: GlanceManuscript?
    /// nil: the model picks a few different places.
    var seat: GlanceSeat?
    /// The episode looked from.
    var otherEpisode: GlanceOtherEpisode?
    /// From 八卦: the episode's place on the 周天 and the outline 八卦 gave it.
    var bagua: GlanceBagua?
    /// Cards written or changed since the last look at the whole board.
    var changed: Set<UUID> = []
    /// Earlier looks, oldest first.
    var earlier: [BoardGlance] = []
    /// Angles the author set aside, in their words.
    var declined: [String] = []
    /// A kind of the model's own naming to look for again: every item is of it.
    var kindFocus: String?
    /// Places the model found before, and the kinds it named: new ones are
    /// looked for, not these again.
    var coinedSeats: [String] = []
    var coinedKinds: [String] = []
    /// The questions the author answered, oldest first, from every look kept:
    /// how far the planning has come, so the next question goes one step on.
    var answered: [BoardGlanceItem] = []

    var task: StoryAITask { scope.isManuscript ? .manuscriptGlance : .boardGlance }

    /// The look is at the 一句话 itself.
    var looksAtPremise: Bool {
        guard case .card(let id) = scope, let premise = board.premise else { return false }
        return id == premise.id
    }

    /// The kind asked for again, when there is one.
    var focus: String? {
        guard let words = kindFocus?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else { return nil }
        return words
    }

    /// What the look is called: 整块节拍板, 「林舟回到旧站」, 第3集 · 第2场.
    var subjectTitle: String {
        switch scope {
        case .board: return "整块节拍板"
        case .manuscript: return manuscript?.place ?? "正文"
        case .card, .link, .outline:
            guard let subject else { return "节拍板" }
            if case .card(let card) = subject.shape { return "「\(BoardPushbackSubject.name(card))」" }
            return subject.title
        }
    }
}

nonisolated struct BoardRegroupRequest: Sendable {
    let board: BoardGlanceBoard
    /// The author's own axis, such as 谁在说谎; nil lets the model find two or three.
    var axis: String?
    /// Ways given before, oldest first.
    var earlier: [BoardRegroupWay] = []
}

@MainActor
enum BoardGlanceService {
    static let cardsUTF16 = 36_000
    /// One card; past this it goes by its title only, and a card looked at
    /// on its own is too long to send.
    static let maximumCardUTF16 = BoardPushbackService.maximumCardUTF16
    static let practiceUTF16 = 4_000
    /// The rest of the board around a card, a line or the 正文.
    static let aroundUTF16 = 16_000
    /// The rest of the board around an outline: titles only.
    static let titlesUTF16 = 4_000
    static let outlineUTF16 = BoardPushbackService.outlineUTF16
    static let earlierLooks = 3
    /// Earlier wordings of the 一句话 sent along with it.
    static let premiseVersionsSent = 4
    static let answeredSent = 12
    static let declinedSent = 12
    static let coinedSent = 16
    static let earlierWays = 6
    static let minimumItems = 2
    static let maximumItems = 8
    static let maximumQuotes = 4
    /// Twice what the prompt asks for: a reply past these did not keep to the task.
    static let maximumQuote = 60
    static let maximumText = 120
    static let maximumSeat = 24
    /// A kind's name of the model's own: twice what the prompt asks for.
    static let maximumKindName = 12
    static let maximumWhy = 120
    static let maximumWayName = 24
    static let maximumLabel = 16
    static let maximumNote = 120
    static let maximumWays = 3
    static let maximumGroups = 4
    /// Deciding the story for the author: what to change, add or have happen.
    static let decisions = ["建议", "不妨", "不如让", "可以改", "改成", "应该改", "应当改", "应该让", "最好让",
                            "可以让", "可以加上", "可以写成"]
    /// A question about what the model can work out itself — facts,
    /// structure, logic — rather than what only the author can decide.
    static let machineWork = ["史实", "历史上", "现实中", "真实情况", "查证", "是否属实", "专业上",
                              "第几集", "哪一集", "几集", "第几幕", "哪一幕", "几幕", "节拍", "结构", "中点", "激励事件",
                              "转折点", "伏笔", "铺垫", "篇幅", "时长", "场次",
                              "合理", "逻辑", "漏洞", "自相矛盾", "说得通", "成立吗", "前后一致", "时间线", "因果",
                              "怎么知道", "如何得知", "从哪知道", "符合"]
    /// Saying what the story is about: that sentence is the author's.
    static let themeClaims = ["主题是", "主题就是", "主题其实", "真正的主题", "核心主题", "故事的主题", "这部戏的主题",
                              "本剧的主题", "你的主题", "主题应该"]
    /// Said of the 一句话 when it is looked at: a verdict on the sentence or
    /// another wording for it. The sentence is the author's; neither is said.
    static let premiseVerdicts = ["有新意", "新颖", "精彩", "出彩", "有趣", "无趣", "平淡", "抓人", "吸引人", "高级",
                                  "立得住", "立不住", "换成", "改为", "改写", "不如写", "另一种说法", "换个说法",
                                  "可以这样写", "试着写"]
    /// Sorts the app already has: a new way of dividing is none of them.
    static let ownSorts = ["主题", "人物", "情节", "资料", "大纲", "节拍"]

    private static let incomplete = "模型这一眼没看完整，什么都没有改动，可以再看一眼。"
    private static let unusable = "模型这一眼没给出能用的新信息，什么都没有改动，可以再看一眼。"
    private static let incompleteWays = "模型给的分法不完整，什么都没有改动，可以再换一次。"
    private static let unusableWays = "模型没有给出能用的分法，什么都没有改动，可以再换一次。"

    // MARK: 看一眼

    static func prepare(_ request: BoardGlanceRequest) throws -> (input: String, omitted: [String]) {
        try check(request.seat, in: request)
        var omitted: [String] = []
        var subject: SentSubject?
        let cards: [SentCard]
        let subjectIDs = Set(request.subject?.cards.map(\.id) ?? [])
        let others = request.board.cards.filter { !subjectIDs.contains($0.id) }
        switch request.scope {
        case .board:
            guard !request.board.isBlank else {
                throw WorkbenchError.message("先在节拍板上写下你自己的几张卡，再看一眼。")
            }
            subject = nil
            let sent = sentCards(request.board.cards, changed: request.changed, budget: cardsUTF16)
            cards = sent.cards
            omitted = sent.omitted
        case .card, .link, .outline:
            guard let given = request.subject, !given.isBlank else {
                throw WorkbenchError.message("先在这里写下你自己的一句，再看一眼。")
            }
            subject = try sentSubject(given, omitting: &omitted)
            if request.looksAtPremise { subject?.premise = true }
            if case .outline = given.shape {
                cards = titles(of: others)
            } else {
                let sent = sentCards(others, changed: [], budget: aroundUTF16)
                cards = sent.cards
                omitted += sent.omitted
            }
        case .manuscript:
            guard let manuscript = request.manuscript, !manuscript.isBlank else {
                throw WorkbenchError.message("这里还没有正文，先写几句再看一眼。")
            }
            subject = sentManuscript(manuscript)
            let sent = sentCards(others, changed: [], budget: aroundUTF16)
            cards = sent.cards
            omitted += sent.omitted
        }
        let earlier = request.earlier.suffix(earlierLooks).flatMap { look in
            look.items.map { GlanceInput.Earlier(about: look.subject, kind: $0.kind.rawValue, name: $0.kindName, seat: $0.seat,
                                                 text: $0.text, status: $0.status?.rawValue, answer: $0.answer, step: $0.step) }
        }
        let answered = request.answered.suffix(answeredSent).compactMap { item in
            item.answer.map { GlanceInput.Answered(step: item.step, question: item.text, answer: $0) }
        }
        let input = GlanceInput(look: request.scope.name, seat: request.seat.map { .init(kind: $0.kind, name: $0.name) },
                                kindFocus: request.focus,
                                frame: request.board.frame,
                                premise: request.board.premise.map { premise in
                                    SentPremise(text: premise.text,
                                                earlier: premise.earlier.isEmpty ? nil : Array(premise.earlier.suffix(premiseVersionsSent)))
                                },
                                subject: subject, cards: cards,
                                connections: request.board.connections, people: request.board.people,
                                practice: practice(of: request.board), otherEpisode: request.otherEpisode.map(sentOther),
                                bagua: request.seat == .vantage(.bagua) ? request.bagua : nil,
                                omitted: omitted, earlier: earlier, answered: answered, declined: Array(request.declined.suffix(declinedSent)),
                                coinedSeats: Array(request.coinedSeats.suffix(coinedSent)),
                                coinedKinds: Array(request.coinedKinds.suffix(coinedSent)))
        return (try encode(input), omitted)
    }

    static func look(_ request: BoardGlanceRequest, store: LockedBundleStore, client: any StoryAICompleting,
                     requestID: UUID) async throws -> BoardGlance {
        let prepared = try prepare(request)
        try Task.checkCancellation()
        // A reply that slips on the rules is asked for once more before the
        // author hears about it, as 推回 did.
        var slip: Error?
        for attempt in 0..<2 {
            let completion = try await client.perform(task: request.task, input: prepared.input, store: store,
                                                      revising: nil, context: nil,
                                                      requestID: attempt == 0 ? requestID : UUID())
            try Task.checkCancellation()
            do {
                let reply = try decodeLook(completion.content, request: request)
                if request.focus == nil {
                    guard reply.items.contains(where: { $0.kind == .question }) else {
                        throw WorkbenchError.message("模型这一眼缺少留给你定的那个问题，可以再看一眼。")
                    }
                }
                return BoardGlance(id: UUID(), createdAt: .now, fingerprints: request.board.fingerprints, items: reply.items,
                                   scope: request.scope, subject: request.subjectTitle,
                                   seat: reply.seat?.name ?? request.seat?.name,
                                   seatIsCoined: reply.seat == nil ? nil : true, seatWhy: reply.seat?.why,
                                   kindFocus: request.focus,
                                   episode: request.manuscript?.episode,
                                   manuscriptHash: request.manuscript.map { LockedBundleStore.hash($0.text) })
            } catch let error as WorkbenchError {
                slip = error
            }
        }
        throw slip ?? WorkbenchError.message(incomplete)
    }

    /// A look at the whole board, as the board read it before there was a choice.
    static func decode(_ content: String, board: BoardGlanceBoard, changed: Set<UUID> = []) throws -> [BoardGlanceItem] {
        try decode(content, request: BoardGlanceRequest(board: board, changed: changed))
    }

    /// What keeps the rules is kept: short, of a kind the look has room for,
    /// every quote really in the author's words (the first in the place
    /// looked at, two places or more for the kinds that join them), no
    /// verdict, no theme sentence and no decision made for the author, a
    /// question only where the question goes. An item that breaks one is left
    /// out; a look needs two that do not.
    static func decode(_ content: String, request: BoardGlanceRequest) throws -> [BoardGlanceItem] {
        try decodeLook(content, request: request).items
    }

    /// A place the model found for itself, and why it looked from there.
    nonisolated struct FoundSeat: Equatable, Sendable {
        let name: String
        let why: String?
    }

    /// The items, and when the model was asked to find a place of its own,
    /// that place: named, short, none of the menu's and none found before.
    /// A kind of the model's own naming is a short name that is none of the
    /// kinds there are, nor 主题、人物、情节; with a kind asked for again,
    /// every item is of it.
    static func decodeLook(_ content: String, request: BoardGlanceRequest) throws -> (items: [BoardGlanceItem], seat: FoundSeat?) {
        let response: Response
        do {
            let normalized = try GeminiWebBridge.normalizedJSON(content)
            response = try JSONDecoder().decode(Response.self, from: Data(normalized.utf8))
        } catch {
            throw WorkbenchError.message(incomplete)
        }
        var found: FoundSeat?
        if request.seat == .coined {
            let name = response.seat?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let known = Set(request.coinedSeats + knownSeats)
            guard !name.isEmpty, name.count <= maximumSeat, !name.hasSuffix("？"), !BoardPushbackService.judges(name),
                  !known.contains(name) else {
                throw WorkbenchError.message("模型没说清它找的是哪个位置，或找的是用过的位置。什么都没有改动，可以再看一眼。")
            }
            let why = response.seat?.why?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let keepsWhy = !why.isEmpty && why.count <= maximumWhy && !BoardPushbackService.judges(why) && !decides(why)
                && !claimsTheme(why)
            found = FoundSeat(name: name, why: keepsWhy ? why : nil)
        }
        let focus = request.focus
        let sources = sources(of: request)
        var items: [BoardGlanceItem] = []
        var slip: String?
        for (index, given) in response.items.enumerated() where items.count < maximumItems {
            let named = given.kind.trimmingCharacters(in: .whitespacesAndNewlines)
            var kind = BoardGlanceKind.allCases.first { $0.rawValue == named.lowercased() || $0.title == named }
            var kindName: String?
            if kind == .coined || kind == nil {
                // A kind of its own, under `name`, or named in `kind` itself.
                let own = kind == .coined ? (given.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : named
                if let focus {
                    kindName = focus
                } else if coinable(own), !request.coinedKinds.contains(own) {
                    kindName = own
                } else {
                    if kind == .coined { slip = "模型自创的类别没有名字，或用了已有的类别。这次没有显示，可以再看一眼。" }
                    continue
                }
                kind = .coined
            }
            guard let kind, focus == nil || kind == .coined else { continue }
            // What reads the 一句话 itself is said only when it is what is looked at.
            if kind.premiseOnly, !request.looksAtPremise { continue }
            if focus == nil, items.count == maximumItems - 1, kind != .question, !items.contains(where: { $0.kind == .question }) {
                if response.items.dropFirst(index + 1).contains(where: {
                    let k = $0.kind.trimmingCharacters(in: .whitespacesAndNewlines)
                    return k.lowercased() == BoardGlanceKind.question.rawValue || k == BoardGlanceKind.question.title
                }) {
                    continue
                }
            }
            var text = given.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= maximumText else {
                slip = "模型这一眼写长了或缺了一项，这次没有显示，可以再看一眼。"
                continue
            }
            guard !BoardPushbackService.judges(text), !decides(text), !claimsTheme(text),
                  !request.looksAtPremise || !premiseVerdicts.contains(where: text.contains) else {
                slip = "模型在评判或替你决定故事，而不是给新信息。这次没有显示，可以再看一眼。"
                continue
            }
            var step: GlancePlanningStep?
            if kind == .question {
                guard let question = BoardPushbackService.askable(text) else {
                    slip = "模型的问题不是一个问句，或在问题里给了答案。这次没有显示，可以再看一眼。"
                    continue
                }
                // Flow: one small thing at a time.
                guard question.filter({ $0 == "？" || $0 == "?" }).count == 1 else {
                    slip = "模型一次问了不止一件事。这次没有显示，可以再看一眼。"
                    continue
                }
                guard !asksMachineWork(question) else {
                    slip = "模型问的是知识、结构或逻辑——这些它自己能做，不该交给你。这次没有显示，可以再看一眼。"
                    continue
                }
                text = question
                step = given.step.flatMap(GlancePlanningStep.init(named:))
            } else if text.hasSuffix("？") || text.hasSuffix("?") {
                // One question a look, and only where the question goes.
                continue
            }
            // What the words take for granted is said as such.
            if kind == .assumption, !text.contains("默认") { continue }
            var seat = given.seat?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if let found {
                seat = found.name
            } else if let fixed = request.seat {
                seat = fixed.name
            } else if kind == .angle {
                guard !seat.isEmpty, seat.count <= maximumSeat else { continue }
            } else if seat.count > maximumSeat {
                seat = ""
            }
            var quotes: [BoardGlanceItem.Quote] = []
            var places: [String] = []
            var stray = false
            var onSubject = true
            var elsewhere = Set<String>()
            for words in given.quotes.map({ BoardPushbackService.unquoted($0) }).filter({ !$0.isEmpty }).prefix(maximumQuotes) {
                guard words.count <= maximumQuote, let found = find(words, in: sources) else {
                    stray = true
                    break
                }
                if quotes.isEmpty { onSubject = found.source.isSubject }
                if !found.source.isSubject { elsewhere.insert(found.source.card.map { $0.id.uuidString } ?? found.source.title) }
                quotes.append(.init(words: words, cardID: found.source.card?.id, cardTitle: found.source.title,
                                    episode: found.source.episode, location: found.location, length: found.length))
                places.append(found.source.card.map { $0.id.uuidString } ?? "\(found.source.episode ?? 0):\(found.location ?? 0)")
            }
            guard !stray, !quotes.isEmpty else {
                slip = request.scope.isManuscript
                    ? "模型引用的话不在你写的正文和卡片里，这次没有显示，可以再看一眼。"
                    : "模型引用的话不在节拍板上你写的卡片里，这次没有显示，可以再看一眼。"
                continue
            }
            if kind == .echo {
                // What the cards keep saying and the sentence does not: two of the author's other cards.
                guard elsewhere.count >= 2 else { continue }
            } else {
                guard onSubject else {
                    slip = "模型说的不是你要看的这一处，这次没有显示，可以再看一眼。"
                    continue
                }
                if kind.joinsCards {
                    guard Set(places).count >= 2 else { continue }
                }
            }
            let same = items.filter { $0.kind == kind }
            let room = focus == nil ? kind.limit : maximumItems
            let seatTaken = kind == .angle && request.seat == nil && same.contains { $0.seat == seat }
            let nameTaken = focus == nil && kind == .coined && same.contains { $0.kindName == kindName }
            guard same.count < room, !seatTaken, !nameTaken, !items.contains(where: { $0.text == text }) else { continue }
            items.append(BoardGlanceItem(id: UUID(), kind: kind, kindName: kindName, quotes: quotes, text: text,
                                         seat: seat.isEmpty ? nil : seat,
                                         unchecked: kind == .reality || kind == .collision || request.seat?.isUnchecked == true ? true : nil,
                                         step: step?.rawValue))
        }
        guard items.count >= minimumItems else {
            throw WorkbenchError.message(slip ?? unusable)
        }
        return (items, found)
    }

    /// A name the model may give a kind of its own: short, a name and not a
    /// sentence, none of the kinds there are, nor the sorts the app had.
    static func coinable(_ name: String) -> Bool {
        let known = Set(BoardGlanceKind.allCases.flatMap { [$0.rawValue, $0.title] })
        return name.count >= 2 && name.count <= maximumKindName && !known.contains(name) && !isOwnSort(name)
            && !name.contains(where: { "？?。，,！!：:".contains($0) }) && name.contains(where: { !$0.isASCII })
            && !BoardPushbackService.judges(name)
    }

    /// The places the menu offers by name: a place the model finds is none of them.
    static var knownSeats: [String] {
        GlanceAudience.allCases.map(\.title) + GlanceVantage.allCases.map(\.title) + ["随它挑", "它找的位置"]
    }

    static func decides(_ text: String) -> Bool { decisions.contains(where: text.contains) }
    static func asksMachineWork(_ question: String) -> Bool { machineWork.contains(where: question.contains) }
    static func claimsTheme(_ text: String) -> Bool { themeClaims.contains(where: text.contains) }

    // MARK: Finding the author's words

    /// Where the quoted words are in `text`, spacing aside: every place,
    /// at most `limit` of them.
    nonisolated static func exactSpans(of quote: String, in text: String, limit: Int = .max) -> [Range<String.Index>] {
        let needle = Array(quote.filter { !$0.isWhitespace })
        guard !needle.isEmpty, limit > 0 else { return [] }
        let kept = text.indices.filter { !text[$0].isWhitespace }
        let letters = kept.map { text[$0] }
        var found: [Range<String.Index>] = []
        var index = 0
        while index + needle.count <= letters.count, found.count < limit {
            if letters[index] == needle[0], letters[index..<(index + needle.count)].elementsEqual(needle) {
                found.append(kept[index]..<text.index(after: kept[index + needle.count - 1]))
                index += needle.count
            } else {
                index += 1
            }
        }
        return found
    }

    /// Where the quoted words are in `text` when a model swapped a comma,
    /// dropped a full stop or skipped a middle with "…": letters and digits
    /// only, the pieces in order. nil when they are not there.
    nonisolated static func looseSpan(of quote: String, in text: String) -> Range<String.Index>? {
        func bare(_ character: Character) -> Bool { character.isLetter || character.isNumber }
        let pieces = quote.replacingOccurrences(of: "...", with: "…").components(separatedBy: "…")
            .map { Array($0.filter(bare)) }.filter { !$0.isEmpty }
        guard pieces.reduce(0, { $0 + $1.count }) >= 2 else { return nil }
        let kept = text.indices.filter { bare(text[$0]) }
        let letters = kept.map { text[$0] }
        var from = 0
        var first: Int?
        var last = 0
        for piece in pieces {
            var at: Int?
            var index = from
            while index + piece.count <= letters.count {
                if letters[index] == piece[0], letters[index..<(index + piece.count)].elementsEqual(piece) {
                    at = index
                    break
                }
                index += 1
            }
            guard let at else { return nil }
            if first == nil { first = at }
            last = at + piece.count - 1
            from = at + piece.count
        }
        guard let first else { return nil }
        return kept[first]..<text.index(after: kept[last])
    }

    /// The quoted words in the 正文 as it is now: in the same place while
    /// the text is unchanged, otherwise the place nearest the old one where
    /// the words still are. nil when they are gone.
    nonisolated static func place(of quote: BoardGlanceItem.Quote, in text: String, unchanged: Bool) -> NSRange? {
        let length = text.utf16.count
        if unchanged, let location = quote.location, let size = quote.length, location >= 0, size > 0,
           location + size <= length {
            return NSRange(location: location, length: size)
        }
        let spans = exactSpans(of: quote.words, in: text)
        let ranges = spans.isEmpty
            ? (looseSpan(of: quote.words, in: text).map { [NSRange($0, in: text)] } ?? [])
            : spans.map { NSRange($0, in: text) }
        let near = quote.location ?? 0
        return ranges.min { abs($0.location - near) < abs($1.location - near) }
    }

    /// Where a quote may come from, the place looked at first: on the whole
    /// board the cards just touched, around a card or the 正文 that one.
    private static func sources(of request: BoardGlanceRequest) -> [Source] {
        func card(_ card: BoardGlanceBoard.Card, subject: Bool) -> Source {
            .init(card: card, episode: nil, title: card.title, fields: [card.title, card.text], start: 0, isSubject: subject)
        }
        func text(_ piece: GlanceExcerpt.Piece, episode: Int, place: String, subject: Bool) -> Source {
            .init(card: nil, episode: episode, title: place, fields: [piece.text], start: piece.start, isSubject: subject)
        }
        var list: [Source] = []
        switch request.scope {
        case .board:
            let changed = request.changed
            list = (request.board.cards.filter { changed.contains($0.id) } + request.board.cards.filter { !changed.contains($0.id) })
                .map { card($0, subject: true) }
        case .card, .link, .outline:
            let mine = request.subject?.cards ?? []
            let ids = Set(mine.map(\.id))
            list = mine.map { card($0, subject: true) }
                + request.board.cards.filter { !ids.contains($0.id) }.map { card($0, subject: false) }
        case .manuscript:
            if let manuscript = request.manuscript {
                list = manuscript.excerpt.pieces.map {
                    text($0, episode: manuscript.episode, place: manuscript.place, subject: true)
                }
            }
            list += request.board.cards.map { card($0, subject: false) }
        }
        if let other = request.otherEpisode {
            list += other.excerpt.pieces.map { text($0, episode: other.episode, place: "第\(other.episode)集", subject: false) }
        }
        return list
    }

    /// The first place that has the words, spacing aside; failing that, the
    /// first that has them loosely.
    private static func find(_ words: String, in sources: [Source]) -> Found? {
        for loose in [false, true] {
            for source in sources {
                for field in source.fields {
                    guard let span = loose ? looseSpan(of: words, in: field) : exactSpans(of: words, in: field, limit: 1).first
                    else { continue }
                    guard source.card == nil else { return Found(source: source, location: nil, length: nil) }
                    let range = NSRange(span, in: field)
                    return Found(source: source, location: source.start + range.location, length: range.length)
                }
            }
        }
        return nil
    }

    private nonisolated struct Source {
        let card: BoardGlanceBoard.Card?
        let episode: Int?
        /// The card's title, or where in the 正文.
        let title: String
        /// What the words are looked for in.
        let fields: [String]
        /// For 正文: where the field starts in the episode's text, in UTF-16.
        let start: Int
        /// In the place looked at: the first quote must be.
        let isSubject: Bool
    }

    private nonisolated struct Found {
        let source: Source
        let location: Int?
        let length: Int?
    }

    // MARK: 换个分法

    static func prepareRegroup(_ request: BoardRegroupRequest) throws -> (input: String, ids: [String: UUID]) {
        // The 一句话 is what cards may be divided by, not one of them.
        let cards = request.board.cards.filter { $0.id != request.board.premise?.id }
        guard cards.filter({ !$0.isBlank }).count >= 2 else {
            throw WorkbenchError.message("节拍板上至少要有两张写了字的卡，才能换个分法。")
        }
        let sent = sentCards(cards, changed: [], budget: cardsUTF16)
        let earlier = request.earlier.suffix(earlierWays).map { way in
            way.name + "：" + way.groups.map(\.label).joined(separator: " / ")
        }
        let axis = request.axis?.trimmingCharacters(in: .whitespacesAndNewlines)
        let input = RegroupInput(frame: request.board.frame, premise: request.board.premise?.text,
                                 cards: sent.cards, connections: request.board.connections,
                                 people: request.board.people, omitted: sent.omitted,
                                 axis: axis?.isEmpty == false ? axis : nil, earlier: earlier)
        return (try encode(input), sent.ids)
    }

    static func regroup(_ request: BoardRegroupRequest, store: LockedBundleStore, client: any StoryAICompleting,
                        requestID: UUID) async throws -> [BoardRegroupWay] {
        let prepared = try prepareRegroup(request)
        try Task.checkCancellation()
        let axis = request.axis?.trimmingCharacters(in: .whitespacesAndNewlines)
        var slip: Error?
        for attempt in 0..<2 {
            let completion = try await client.perform(task: .boardRegroup, input: prepared.input, store: store,
                                                      revising: nil, context: nil,
                                                      requestID: attempt == 0 ? requestID : UUID())
            try Task.checkCancellation()
            do {
                return try decodeRegroup(completion.content, ids: prepared.ids, axis: axis?.isEmpty == false ? axis : nil)
            } catch let error as WorkbenchError {
                slip = error
            }
        }
        throw slip ?? WorkbenchError.message(incompleteWays)
    }

    /// Two to four groups a way, each card at most once in it, labels that
    /// are not the app's own sorts, no verdict or advice in the note. A way
    /// that breaks a rule is left out; with the author's axis there is one,
    /// under the author's name for it.
    static func decodeRegroup(_ content: String, ids: [String: UUID], axis: String?) throws -> [BoardRegroupWay] {
        let response: RegroupResponse
        do {
            let normalized = try GeminiWebBridge.normalizedJSON(content)
            response = try JSONDecoder().decode(RegroupResponse.self, from: Data(normalized.utf8))
        } catch {
            throw WorkbenchError.message(incompleteWays)
        }
        var ways: [BoardRegroupWay] = []
        var slip: String?
        for given in response.ways where ways.count < (axis == nil ? maximumWays : 1) {
            let name = axis ?? given.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= maximumWayName, axis != nil || !isOwnSort(name),
                  !ways.contains(where: { $0.name == name }) else {
                slip = "模型的分法用了已有的分类，或名字写长了。这次没有显示，可以再换一次。"
                continue
            }
            var seen = Set<UUID>()
            var groups: [BoardRegroupWay.Group] = []
            var broken = false
            for group in given.groups.prefix(maximumGroups) {
                let label = group.label.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty, label.count <= maximumLabel, !isOwnSort(label), !BoardPushbackService.judges(label),
                      !groups.contains(where: { $0.label == label }) else {
                    broken = true
                    break
                }
                let cards = group.cards.compactMap { ids[$0] }.filter { seen.insert($0).inserted }
                groups.append(.init(label: label, cardIDs: cards))
            }
            guard !broken, groups.count >= 2, groups.contains(where: { !$0.cardIDs.isEmpty }) else {
                slip = slip ?? "模型的分法缺了组，或用了已有的分类。这次没有显示，可以再换一次。"
                continue
            }
            let note = given.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let keepsNote = !note.isEmpty && note.count <= maximumNote && !BoardPushbackService.judges(note) && !decides(note)
            ways.append(BoardRegroupWay(id: UUID(), name: name, groups: groups, note: keepsNote ? note : nil,
                                        isAuthors: axis != nil, createdAt: .now))
        }
        guard !ways.isEmpty else { throw WorkbenchError.message(slip ?? unusableWays) }
        return ways
    }

    /// 主题, 按人物分 and the like: what the board already sorts by.
    static func isOwnSort(_ name: String) -> Bool {
        let bare = name.replacingOccurrences(of: "按", with: "").replacingOccurrences(of: "分类", with: "")
            .replacingOccurrences(of: "来分", with: "").replacingOccurrences(of: "分", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ownSorts.contains(bare)
    }

    // MARK: What is sent

    /// A seat the request cannot be looked from sends nothing: the actor
    /// and the camera away from the 正文, the market before the genre is
    /// written, another episode with nothing in it.
    private static func check(_ seat: GlanceSeat?, in request: BoardGlanceRequest) throws {
        if let focus = request.focus, focus.count > maximumKindName {
            throw WorkbenchError.message("类别的名字太长，十个字以内。")
        }
        guard let seat else { return }
        if seat == .vantage(.bagua) {
            guard request.scope.readsOneEpisode else {
                throw WorkbenchError.message("八卦只对着一集看：在正文页看本集，或看一集的大纲。")
            }
            guard let bagua = request.bagua, !bagua.isBlank else {
                throw WorkbenchError.message("这一集在八卦里还没有梗概：先在八卦页推完分集纪，再从八卦看。")
            }
            return
        }
        guard seat.allowed(in: request.scope) else {
            throw WorkbenchError.message("演员、镜头、剪辑和声音只看正文：在正文页选一段再看。")
        }
        switch seat {
        case .vantage(.market):
            guard request.board.hasGenre else { throw WorkbenchError.message(WorkFrame.marketNeedsGenre) }
        case .character, .custom:
            guard !seat.name.isEmpty, seat.name.count <= maximumSeat else {
                throw WorkbenchError.message("先写下从哪里看，十几个字以内。")
            }
        case .episode(let number):
            guard let other = request.otherEpisode, other.episode == number, !other.isBlank else {
                throw WorkbenchError.message("第\(number)集还没有正文和大纲，从那里看不到东西。")
            }
        case .audience, .vantage, .coined:
            break
        }
    }

    /// The cards as sent, numbered "1", "2"… for a reply to point back
    /// with, and the titles of those sent without their text. Changed cards
    /// get their words first; the rest of the budget goes in reading order.
    private static func sentCards(_ cards: [BoardGlanceBoard.Card], changed: Set<UUID>, budget total: Int)
        -> (cards: [SentCard], ids: [String: UUID], omitted: [String]) {
        var budget = total
        var fits = Set<UUID>()
        for card in cards.filter({ changed.contains($0.id) }) + cards.filter({ !changed.contains($0.id) }) {
            budget -= card.title.utf16.count + (card.outline?.utf16.count ?? 0)
            let size = card.text.utf16.count
            guard size <= budget, card.title.utf16.count + size <= maximumCardUTF16 else { continue }
            budget -= size
            fits.insert(card.id)
        }
        var ids: [String: UUID] = [:]
        var omitted: [String] = []
        let sent = cards.enumerated().map { index, card -> SentCard in
            let id = String(index + 1)
            ids[id] = card.id
            let whole = fits.contains(card.id) || card.text.isEmpty
            if !whole { omitted.append(BoardPushbackSubject.name(card)) }
            return .init(id: id, title: card.title, text: whole ? card.text : nil,
                         outline: card.outline, changed: changed.contains(card.id) ? true : nil)
        }
        return (sent, ids, omitted)
    }

    /// The other cards around an outline, by title only, as many as fit.
    private static func titles(of cards: [BoardGlanceBoard.Card]) -> [SentCard] {
        var budget = titlesUTF16
        var sent: [SentCard] = []
        for card in cards {
            let name = BoardPushbackSubject.name(card)
            guard name.utf16.count <= budget else { break }
            budget -= name.utf16.count
            sent.append(.init(id: String(sent.count + 1), title: name, text: nil, outline: card.outline, changed: nil))
        }
        return sent
    }

    private static func sentSubject(_ subject: BoardPushbackSubject, omitting omitted: inout [String]) throws -> SentSubject {
        func whole(_ card: BoardPushbackSubject.Card) throws -> SentSubject.Card {
            guard card.title.utf16.count + card.text.utf16.count <= maximumCardUTF16 else {
                throw WorkbenchError.message("「\(BoardPushbackSubject.name(card))」超过 \(maximumCardUTF16.formatted()) 字符，看一眼只看一处，请先拆开。")
            }
            return .init(title: card.title, text: card.text, outline: card.outline)
        }
        switch subject.shape {
        case .card(let card):
            return SentSubject(kind: "card", title: BoardPushbackSubject.name(card), cards: [try whole(card)])
        case .link(let from, let to, let both):
            return SentSubject(kind: "link", title: subject.title, cards: [try whole(from), try whole(to)], bidirectional: both)
        case .outline(let episode, let lanes):
            var budget = outlineUTF16
            let cards = lanes.flatMap { lane in
                lane.cards.map { card -> SentSubject.Card in
                    budget -= card.title.utf16.count
                    let fits = card.text.utf16.count <= budget
                    if fits { budget -= card.text.utf16.count } else { omitted.append(BoardPushbackSubject.name(card)) }
                    return .init(title: card.title, text: fits ? card.text : nil, lane: lane.title, level: lane.level,
                                 pages: card.pages)
                }
            }
            return SentSubject(kind: "outline", title: subject.title, cards: cards, episode: episode)
        }
    }

    private static func sentManuscript(_ manuscript: GlanceManuscript) -> SentSubject {
        let part = manuscript.excerpt
        return SentSubject(kind: "manuscript", title: manuscript.place, episode: manuscript.episode,
                           reach: manuscript.reach.rawValue, text: part.head.text,
                           omittedUTF16: part.tail == nil ? nil : part.omitted, textAfterOmission: part.tail?.text)
    }

    private static func sentOther(_ other: GlanceOtherEpisode) -> SentOther {
        let part = other.excerpt
        var outline = other.outline
        if let lines = outline as NSString?, lines.length > GlanceOtherEpisode.outlineUTF16 {
            let cut = lines.rangeOfComposedCharacterSequence(at: GlanceOtherEpisode.outlineUTF16).location
            outline = lines.substring(to: cut) + "\n……"
        }
        return SentOther(episode: other.episode, text: part.head.text, omittedUTF16: part.tail == nil ? nil : part.omitted,
                         textAfterOmission: part.tail?.text, outline: outline)
    }

    private static func practice(of board: BoardGlanceBoard) -> [Note] {
        var budget = practiceUTF16
        return board.practice.compactMap { card in
            let size = card.title.utf16.count + card.text.utf16.count
            guard size <= budget else { return nil }
            budget -= size
            return .init(title: card.title, text: card.text)
        }
    }

    private static func encode(_ input: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(input), as: UTF8.self)
    }

    /// A card as sent: `id` is this request's number for it, `changed` marks
    /// one written or changed since the last look, no `text` one sent by its title.
    private nonisolated struct SentCard: Encodable {
        let id: String
        let title: String
        let text: String?
        let outline: String?
        let changed: Bool?
    }

    /// What is looked at, when it is not the whole board: a card, a line,
    /// an outline in order, or 正文 (its beginning and end when it is long).
    private nonisolated struct SentSubject: Encodable {
        struct Card: Encodable {
            let title: String
            let text: String?
            var outline: String? = nil
            var lane: String? = nil
            var level: Int? = nil
            var pages: String? = nil
        }
        let kind: String
        let title: String
        var cards: [Card]? = nil
        var bidirectional: Bool? = nil
        var episode: Int? = nil
        var reach: String? = nil
        var text: String? = nil
        var omittedUTF16: Int? = nil
        var textAfterOmission: String? = nil
        /// The card looked at is the 一句话.
        var premise: Bool? = nil
    }

    private nonisolated struct SentPremise: Encodable {
        let text: String
        let earlier: [String]?
    }

    private nonisolated struct SentOther: Encodable {
        let episode: Int
        let text: String
        let omittedUTF16: Int?
        let textAfterOmission: String?
        let outline: String?
    }

    private nonisolated struct Note: Encodable {
        let title: String
        let text: String?
    }

    private nonisolated struct GlanceInput: Encodable {
        struct Seat: Encodable {
            let kind: String
            let name: String
        }
        /// What an earlier look said, what it was about, and what the author did with it.
        struct Earlier: Encodable {
            let about: String?
            let kind: String
            /// A kind of the model's own: its name.
            let name: String?
            let seat: String?
            let text: String
            let status: String?
            let answer: String?
            /// A question's planning step.
            let step: String?
        }
        /// A question the author answered: the planning so far.
        struct Answered: Encodable {
            let step: String?
            let question: String
            let answer: String
        }
        let look: String
        let seat: Seat?
        let kindFocus: String?
        let frame: String?
        /// The 一句话, second only to the frame.
        let premise: SentPremise?
        let subject: SentSubject?
        let cards: [SentCard]
        let connections: [String]
        let people: [String]
        let practice: [Note]
        let otherEpisode: SentOther?
        let bagua: GlanceBagua?
        let omitted: [String]
        let earlier: [Earlier]
        let answered: [Answered]
        let declined: [String]
        let coinedSeats: [String]
        let coinedKinds: [String]
    }

    private nonisolated struct RegroupInput: Encodable {
        let frame: String?
        let premise: String?
        let cards: [SentCard]
        let connections: [String]
        let people: [String]
        let omitted: [String]
        let axis: String?
        /// Ways given before: "name：label / label".
        let earlier: [String]
    }

    /// Read loosely: one item that is not an object, or a quote given as a
    /// single string, does not lose the rest.
    private nonisolated struct Response: Decodable {
        struct Item: Decodable {
            let kind: String
            /// A kind of the model's own: its name.
            let name: String?
            let quotes: [String]
            let text: String
            let seat: String?
            /// A question's planning step.
            let step: String?

            private enum Keys: String, CodingKey { case kind, name, quotes, quote, text, seat, step }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: Keys.self)
                kind = (try? container.decode(String.self, forKey: .kind)) ?? ""
                name = try? container.decodeIfPresent(String.self, forKey: .name)
                text = (try? container.decode(String.self, forKey: .text)) ?? ""
                seat = try? container.decodeIfPresent(String.self, forKey: .seat)
                step = try? container.decodeIfPresent(String.self, forKey: .step)
                if let list = try? container.decode([String].self, forKey: .quotes) {
                    quotes = list
                } else if let one = try? container.decode(String.self, forKey: .quotes) {
                    quotes = [one]
                } else if let one = try? container.decode(String.self, forKey: .quote) {
                    quotes = [one]
                } else {
                    quotes = []
                }
            }
        }

        private struct Loose: Decodable {
            let item: Item?
            init(from decoder: any Decoder) throws { item = try? Item(from: decoder) }
        }

        /// The place the model found, as {name, why} or a bare name.
        struct Place: Decodable {
            let name: String
            let why: String?

            private enum Keys: String, CodingKey { case name, why }

            init(from decoder: any Decoder) throws {
                if let words = try? decoder.singleValueContainer().decode(String.self) {
                    name = words
                    why = nil
                    return
                }
                let container = try decoder.container(keyedBy: Keys.self)
                name = (try? container.decode(String.self, forKey: .name)) ?? ""
                why = try? container.decodeIfPresent(String.self, forKey: .why)
            }
        }

        let items: [Item]
        let seat: Place?

        private enum Keys: String, CodingKey { case items, seat }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            items = try container.decode([Loose].self, forKey: .items).compactMap(\.item)
            seat = try? container.decodeIfPresent(Place.self, forKey: .seat)
        }
    }

    private nonisolated struct RegroupResponse: Decodable {
        /// A card's id as sent ("3"), or as a number.
        struct LooseID: Decodable {
            let value: String?
            init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let text = try? container.decode(String.self) {
                    value = text.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "#")))
                } else if let number = try? container.decode(Int.self) {
                    value = String(number)
                } else {
                    value = nil
                }
            }
        }

        struct Group: Decodable {
            let label: String
            let cards: [String]
            private enum Keys: String, CodingKey { case label, cards }
            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: Keys.self)
                label = (try? container.decode(String.self, forKey: .label)) ?? ""
                cards = ((try? container.decode([LooseID].self, forKey: .cards)) ?? []).compactMap(\.value)
            }
        }

        struct Way: Decodable {
            let name: String
            let groups: [Group]
            let note: String?
            private enum Keys: String, CodingKey { case name, groups, note }
            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: Keys.self)
                name = (try? container.decode(String.self, forKey: .name)) ?? ""
                groups = (try? container.decode([Group].self, forKey: .groups)) ?? []
                note = try? container.decodeIfPresent(String.self, forKey: .note)
            }
        }

        private struct Loose: Decodable {
            let way: Way?
            init(from decoder: any Decoder) throws { way = try? Way(from: decoder) }
        }

        let ways: [Way]

        private enum Keys: String, CodingKey { case ways }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            ways = try container.decode([Loose].self, forKey: .ways).compactMap(\.way)
        }
    }
}

/// The project's 看一眼 and 换个分法, saved with it. One request is sent at
/// a time. A look or a way only adds to this record; cards, 资料, lines and
/// 正文 change only by the author's hand.
@MainActor
@Observable
final class BoardGlanceSession: StrokeRequestOwner {
    nonisolated static let path = "board-glance/glances.json"
    nonisolated static let looksKept = 12
    nonisolated static let waysKept = 6

    nonisolated enum Sending: Equatable, Sendable { case glance, regroup }

    /// One record a project while the app runs: the page built again for
    /// another episode finds a look still under way, and the panel open.
    private static var open: [UUID: BoardGlanceSession] = [:]

    static func shared(for projectID: UUID) -> BoardGlanceSession {
        if let session = open[projectID] { return session }
        let session = BoardGlanceSession(store: try? LockedBundleStore.project(projectID))
        open[projectID] = session
        return session
    }

    /// Looks, oldest first.
    private(set) var glances: [BoardGlance] = []
    /// Ways of dividing the cards, oldest first.
    private(set) var ways: [BoardRegroupWay] = []
    /// The look the panel shows; nil for the newest. Not saved.
    var shownLookID: UUID?
    /// The way the board shows while 换个分法 is open beside it. Not saved.
    var shownWayID: UUID?
    /// The card whose items the 看一眼 panel shows first. Not saved.
    var focusCardID: UUID?
    /// What the look under way is about and where from: 「车站」 · 林舟.
    private(set) var sendingTitle: String?
    /// The panel stays open on the page built for another episode. Not saved.
    var keepsPanelOpen = false
    /// What the author is writing a place to look from for, in the panel. Not saved.
    var customSeatScope: GlanceScope?
    private(set) var sending: Sending?
    private(set) var error: String?
    private(set) var regroupError: String?
    /// Set when the saved record cannot be read or written. An unreadable
    /// file is never written over.
    private(set) var storageProblem: String?
    var isSending: Bool { sending != nil }

    var latest: BoardGlance? { glances.last }
    /// The newest look at the whole board: what changed since goes with the next one.
    var latestOfBoard: BoardGlance? { glances.last(where: \.isOfBoard) }
    var shown: BoardGlance? { shownLookID.flatMap { id in glances.first { $0.id == id } } ?? glances.last }
    var shownWay: BoardRegroupWay? { shownWayID.flatMap { id in ways.first { $0.id == id } } }

    /// What the author set aside from earlier looks, as later looks hear it.
    var declined: [String] {
        glances.flatMap(\.items).filter { $0.status == .setAside }.map(\.cardText)
    }

    /// Places the model found for itself, oldest first, each once.
    var coinedSeats: [String] { Self.once(glances.filter(\.isFromCoinedSeat).compactMap(\.seat)) }

    /// Kinds the model named itself, oldest first, each once.
    var coinedKinds: [String] {
        Self.once(glances.flatMap(\.items).filter { $0.kind == .coined }.compactMap(\.kindName))
    }

    /// Places the model looked from that the menu does not offer: those it
    /// found for itself and the seats of its angles, newest first, to look
    /// from again.
    var foundSeats: [String] {
        let names = glances.flatMap { look -> [String] in
            if look.isFromCoinedSeat { return look.seat.map { [$0] } ?? [] }
            guard look.seat == nil else { return [] }
            return look.items.filter { $0.kind == .angle }.compactMap(\.seat)
        }
        let known = Set(BoardGlanceService.knownSeats)
        return Array(Self.once(names.reversed()).filter { !known.contains($0) }.prefix(Self.foundShown))
    }

    nonisolated static let foundShown = 10

    private static func once(_ names: some Sequence<String>) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    @ObservationIgnored private let store: LockedBundleStore?
    @ObservationIgnored private var readOnly = false
    @ObservationIgnored private var requestTask: Task<Void, Never>?
    @ObservationIgnored private var requestID: UUID?

    /// Without a store the record lasts as long as the session.
    init(store: LockedBundleStore? = nil) {
        self.store = store
        guard let store, let url = try? store.url(Self.path), FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let saved = try JSONDecoder().decode(Saved.self, from: Data(contentsOf: url))
            guard saved.schemaVersion == 1 else { throw WorkbenchError.message("版本不对") }
            glances = saved.glances
            ways = saved.ways
        } catch {
            readOnly = true
            storageProblem = "以前看一眼的记录读不出来，原文件没有动；这次的结果不会保存。"
        }
    }

    /// One look. `read` gathers what is looked at from the project as it is
    /// now; a failure there sends nothing. What changed since the last look
    /// at the whole board, the earlier looks and what the author set aside
    /// go along.
    func look(settings: AISettingsStore?, client injected: (any StoryAICompleting)? = nil,
              read: () throws -> (store: LockedBundleStore, request: BoardGlanceRequest)) {
        guard !isSending else { return }
        var request: BoardGlanceRequest
        let store: LockedBundleStore
        do {
            let parts = try read()
            store = parts.store
            request = parts.request
            if request.scope == .board { request.changed = request.board.changed(since: latestOfBoard) }
            request.earlier = glances
            request.answered = glances.flatMap(\.items).filter { $0.kind == .question && $0.answer != nil }
            request.declined += declined
            request.coinedSeats = coinedSeats
            request.coinedKinds = coinedKinds
            _ = try BoardGlanceService.prepare(request)
        } catch {
            self.error = error.localizedDescription
            return
        }
        error = nil
        sendingTitle = request.subjectTitle + (request.seat.map { " · 从" + $0.name } ?? "")
            + (request.focus.map { " · 按「\($0)」" } ?? "")
        let focus: UUID? = if case .card(let id) = request.scope { id } else { nil }
        start(.glance, settings: settings, client: injected) { [weak self] client, token in
            let look = try await BoardGlanceService.look(request, store: store, client: client, requestID: token)
            guard let self, self.requestID == token else { return }
            self.glances.append(look)
            if self.glances.count > Self.looksKept { self.glances.removeFirst(self.glances.count - Self.looksKept) }
            self.shownLookID = nil
            self.focusCardID = focus
            self.save()
        } failed: { [weak self] message in
            self?.error = message
        }
    }

    /// Ways of dividing the board's cards, or one along the author's axis.
    /// The first new way shows on the board at once.
    func regroup(axis: String?, settings: AISettingsStore?, client injected: (any StoryAICompleting)? = nil,
                 read: () throws -> (store: LockedBundleStore, board: BoardGlanceBoard)) {
        guard !isSending else { return }
        let request: BoardRegroupRequest
        let store: LockedBundleStore
        do {
            let parts = try read()
            store = parts.store
            request = BoardRegroupRequest(board: parts.board, axis: axis, earlier: ways)
            _ = try BoardGlanceService.prepareRegroup(request)
        } catch {
            regroupError = error.localizedDescription
            return
        }
        regroupError = nil
        start(.regroup, settings: settings, client: injected) { [weak self] client, token in
            let found = try await BoardGlanceService.regroup(request, store: store, client: client, requestID: token)
            guard let self, self.requestID == token else { return }
            self.ways.append(contentsOf: found)
            if self.ways.count > Self.waysKept { self.ways.removeFirst(self.ways.count - Self.waysKept) }
            self.shownWayID = found.first?.id
            self.save()
        } failed: { [weak self] message in
            self?.regroupError = message
        }
    }

    /// 放上节拍板 (with the card it became), 收起 or 不适合这个故事; nil
    /// opens it again.
    func mark(_ itemID: UUID, _ status: BoardGlanceItem.Status?, cardID: UUID? = nil) {
        guard let (look, index) = position(of: itemID) else { return }
        glances[look].items[index].status = status
        glances[look].items[index].cardID = status == .kept ? cardID : nil
        save()
    }

    /// The author answered a question with a card of their own.
    func noteAnswer(_ answer: String, cardID: UUID, item itemID: UUID) {
        guard let (look, index) = position(of: itemID) else { return }
        glances[look].items[index].answer = answer
        glances[look].items[index].answerCardID = cardID
        save()
    }

    func clearError() { error = nil }

    func stop() {
        let wasSending = requestID != nil
        requestID = nil
        requestTask?.cancel()
        requestTask = nil
        sending = nil
        sendingTitle = nil
        if wasSending { StoryDigestCoordinator.shared.strokeFinished() }
    }

    private func position(of itemID: UUID) -> (Int, Int)? {
        for look in glances.indices {
            if let index = glances[look].items.firstIndex(where: { $0.id == itemID }) { return (look, index) }
        }
        return nil
    }

    private func start(_ kind: Sending, settings: AISettingsStore?, client injected: (any StoryAICompleting)?,
                       run: @escaping @MainActor @Sendable (any StoryAICompleting, UUID) async throws -> Void,
                       failed: @escaping @MainActor @Sendable (String) -> Void) {
        let token = UUID()
        requestID = token
        sending = kind
        StoryDigestCoordinator.shared.strokeStarted(self)
        requestTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.requestID == token {
                    self.requestID = nil
                    self.requestTask = nil
                    self.sending = nil
                    self.sendingTitle = nil
                    StoryDigestCoordinator.shared.strokeFinished()
                }
            }
            do {
                let client: any StoryAICompleting
                if let injected { client = injected } else { client = try await Self.client(settings: settings) }
                try Task.checkCancellation()
                guard self.requestID == token else { return }
                try await run(client, token)
            } catch is CancellationError {
            } catch {
                guard self.requestID == token else { return }
                failed(error.localizedDescription)
            }
        }
    }

    private func save() {
        guard let store, !readOnly else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            let saved = Saved(glances: glances, ways: ways)
            try store.write(String(decoding: try encoder.encode(saved), as: UTF8.self), to: Self.path)
            storageProblem = nil
        } catch {
            storageProblem = "看一眼的记录没能保存：\(error.localizedDescription)"
        }
    }

    private static func client(settings: AISettingsStore?) async throws -> any StoryAICompleting {
        #if DEBUG
        if CreativePreviewClient.isEnabled { return CreativePreviewClient() }
        #endif
        guard let settings else { throw WorkbenchError.message("还没有可用的 AI 连接。") }
        return DeepSeekClient(configuration: try await settings.readyConfiguration(for: .draft))
    }

    private nonisolated struct Saved: Codable {
        var schemaVersion = 1
        var glances: [BoardGlance]
        var ways: [BoardRegroupWay]
    }
}
