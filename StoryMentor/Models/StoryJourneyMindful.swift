import Foundation

// 这一页要让作者处在 Ellen Langer 说的 mindfulness 里：主动注意新东西——看见新的差别、
// 起新的类别、知道不止一种看法、知道同一件事换个场合就是另一个意思。
// 所以不让作者从记忆里取一个现成的答案，而是请他看眼前，再对自己刚写下的话多看一眼。
// 这里只有本地的字与算术，不调模型：注意是作者的事，替不了。

/// 「再看一眼」的六种看法。对着作者自己刚写的话，或刚出来的那版戏。
nonisolated enum StoryJourneyMove: String, Codable, Sendable, CaseIterable, Identifiable {
    /// 注意一处新的
    case notice
    /// 从另一个人的位置看
    case seat
    /// 换一个叫法：新的类别
    case name
    /// 换个场合：同一件事另一个意思
    case context
    /// 不一样的那一次：它并不总是这样
    case vary
    /// 还不知道的
    case unknown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .notice: return "新的一处"
        case .seat: return "换个位置"
        case .name: return "换个叫法"
        case .context: return "换个场合"
        case .vary: return "不一样的那次"
        case .unknown: return "还不知道的"
        }
    }

    /// 对着作者自己刚写的那件事问。
    var aboutYours: String {
        switch self {
        case .notice: return "再看一眼你写的这件事。有哪一处是你以前没留意、现在才看见的？一个动作、一样东西、一个声音都行。"
        case .seat: return "这件事里还有谁在场？从他那边看，这是一件什么事？"
        case .name: return "你会把这件事叫作什么？换一个完全不同的叫法，它又成了什么？"
        case .context: return "同样这个举动，换一个场合会变成另一个意思。在什么场合，它是一件好事（或一件傻事）？"
        case .vary: return "那个人（或你自己）总是这样吗？哪一次不是？"
        case .unknown: return "关于这件事，你到现在也不知道的是什么？"
        }
    }

    /// 对着刚出来的那版戏问。不问好不好，问作者看见了什么。
    func aboutDraft(station: String?) -> String {
        switch self {
        case .notice: return "再看一眼这版戏。哪一处是你没想到的？"
        case .seat: return "这一段里除了主角还有谁？从他那边看，这是一件什么事？"
        case .name:
            if let station { return "这一站叫「\(station)」。在你这部戏里，它还可以叫什么？" }
            return "你会给这一段起个什么名字？换一个完全不同的，它又成了什么？"
        case .context: return "这一段里他做的事，在谁眼里是对的，在谁眼里是错的？"
        case .vary: return "这一段里的人，哪一个可以不照他一贯的样子来？他会怎么做？"
        case .unknown: return "看完这一版，你还想知道、它却没说的是什么？"
        }
    }

    /// 下一种看法：最久没用过的那一种。固定一种问法问多了就成了例行公事。
    static func next(after used: [String], skipping: StoryJourneyMove? = nil) -> StoryJourneyMove {
        let candidates = allCases.filter { $0 != skipping }
        return candidates.min { first, second in
            let a = used.lastIndex(of: first.rawValue) ?? -1
            let b = used.lastIndex(of: second.rawValue) ?? -1
            return a < b
        } ?? .notice
    }
}

/// 起头的一问：看眼前。眼前每次都不一样，所以这一问不会问旧。
/// 每一站、每一关备着几问：同一句话问到第二部戏就成了例行公事，所以轮着来，先给没问过的。
nonisolated enum StoryJourneyPresent {
    static func seeds(forStation number: Int) -> [String] {
        switch number {
        case 1: return [
            "看看你此刻待的地方。哪一样东西你天天见，却说不出它是什么时候在那儿的？",
            "你今天做的头三件事里，哪一件是不用想、手自己就做了的？",
            "此刻你听得见的声音里，哪一个是一直都在、你刚才才听见的？"]
        case 2: return [
            "今天或这几天，有什么消息、声音或东西是自己找上门来的？它是怎么到你跟前的？",
            "你手机或桌上，现在有哪一条你还没回、没拆、没点开的？它是谁送来的？",
            "今天有谁叫过你的名字？他要你做什么？"]
        case 3: return [
            "你手边有没有一样一直搁着没动的东西？它搁在哪，上面落了什么？",
            "你今天把哪件事往后推了？推的时候你转头去做了什么？",
            "你屋里哪个抽屉或哪个角落，你知道该收拾却一直绕开？"]
        case 4: return [
            "你现在用着的东西里，哪一样是别人给的，或别人教你用的？",
            "你今天说过的话里，哪一句其实是从别人那儿学来的说法？",
            "你手边哪样工具，是有人示范过一次你才会用的？他当时怎么示范的？"]
        case 5: return [
            "离你最近的一道门、一级台阶或一条线在哪？它两边有什么不一样？",
            "你今天从哪儿走到了哪儿？中间有没有哪一步，过了就不想折回去？",
            "此刻你待的地方，从哪儿开始就算是「外面」了？"]
        case 6: return [
            "你最近一次到一个不熟的地方，最先注意到的是什么？",
            "你今天见到的人里，谁是头一回见，或头一回说上话？他先做了什么？",
            "你身边现在有哪样东西，你还不太会用、不太摸得准？"]
        case 7: return [
            "此刻你周围最安静的一处是哪里？那儿有什么？",
            "你今天有没有哪一刻，是停下来什么也没做的？那时你在看什么？",
            "眼下离你最近的两个人（或两样东西）挨得多近？它们之间隔着什么？"]
        case 8: return [
            "现在有什么是你正绕着走、不去碰的？不必说是什么事，只说它在哪儿、什么样。",
            "你身上或手里，现在有哪样东西是你攥着不肯放下的？",
            "此刻你最不想打开的是哪一样：一扇门、一个文件、一条消息？它看上去什么样？"]
        case 9: return [
            "你身边哪样东西是你自己挣来或亲手做成的？它现在放在哪？",
            "你今天弄明白了哪件小事？是在哪一下明白的？",
            "此刻你周围哪一处，是你动过手才成了现在这样的？"]
        case 10: return [
            "你今天回到的地方里，有什么和你离开时不一样了？",
            "你今天随身带回来的东西里，哪一样不是给自己的？",
            "有什么事你以为今天已经了了，结果它又冒出来？是在哪儿冒出来的？"]
        case 11: return [
            "你今天做的哪件小事，是从前的你不会这样做的？",
            "你今天对谁说话的口气，和一年前不一样了？哪一句？",
            "眼前哪样东西，你现在的用法和刚拿到它时不一样？"]
        case 12: return [
            "你最近给过别人什么——一样东西、一句话、一个办法？对方是怎么接的？",
            "你周围现在有哪样东西，是打算留给别人或下一个人用的？",
            "今天有谁从你这儿学走了什么，哪怕只是一个小动作？"]
        default: return [
            "看看你此刻待的地方。哪一样东西，和你要写的这一站沾得上边？它在哪儿、什么样？",
            "今天你见到、听到的事里，哪一件让你想到了这一站？",
            "你手边现在有什么，是这一站里的人也会拿在手里的？"]
        }
    }

    static func seeds(for stage: StoryJourneyStage) -> [String] {
        switch stage {
        case .who: return [
            "你今天见到的人里，谁让你多看了一眼？他当时在做什么？",
            "此刻离你最近的那个人（或你上一个见到的人），手上正拿着什么？",
            "你今天听见的哪一句话，一听就知道是谁说的？"]
        case .stake: return [
            "你今天有没有一句话到了嘴边没说？是在哪儿、对着谁？",
            "你眼前哪样东西是你想换掉却一直没换的？它哪里让你不称手？",
            "今天你伸手去拿、又缩回来的是什么？"]
        case .world: return [
            "你此刻待的这个地方，有哪条没人写下来、可人人都照着做的规矩？",
            "这个地方的哪个位置是有主的——谁都知道那是谁的？凭什么看得出来？",
            "从你这儿看出去，哪一处是你可以去、有人却不可以去的？"]
        case .people: return [
            "这几天谁帮了你一下，或挡了你一下？他是怎么做的？",
            "你今天和谁离得最近？他有一个什么样的小动作？",
            "你手机里最近的三个名字，哪一个是你想接又不想接的？"]
        case .steps, .ending, .episodes: return []
        }
    }

    /// 头一问。留着给只要一问的地方用。
    static func seed(forStation number: Int) -> String? { seeds(forStation: number).first }

    static func seed(for stage: StoryJourneyStage) -> String? { seeds(for: stage).first }

    /// 这一回合可用的几问「看眼前」。
    static func seeds(for target: StoryJourneyTarget, in record: StoryJourneyRecord) -> [String] {
        if case .step(let id) = target {
            return record.station(for: id).map { seeds(forStation: $0.number) } ?? []
        }
        return record.form == .hero ? seeds(for: target.stage) : []
    }

    /// 这一回合起头的那一问。
    static func seed(for target: StoryJourneyTarget, in record: StoryJourneyRecord) -> String? {
        seeds(for: target, in: record).first
    }
}

nonisolated enum StoryJourneyNoticing {
    /// 「再看一眼」写下的话，是不是只把上面那句又说了一遍。
    /// 多半的字都在原话里，就不算新看见的——提醒一句，不拦着。
    static func echoes(_ noticed: String, of original: String) -> Bool {
        func bare(_ text: String) -> [Character] { text.filter { $0.isLetter || $0.isNumber } }
        func pairs(_ characters: [Character]) -> [String] {
            guard characters.count >= 2 else { return [] }
            return (0..<(characters.count - 1)).map { String(characters[$0...($0 + 1)]) }
        }
        let fresh = pairs(bare(noticed))
        guard fresh.count >= 3 else { return false }
        let known = Set(pairs(bare(original)))
        return Double(fresh.filter(known.contains).count) / Double(fresh.count) >= 0.7
    }

    /// 连着这么多回合没再看一眼，收着的那一行也淡下去：逼着人做的注意不是注意。
    static let quietAfter = 3
}

/// 翻牌之前，请作者先坐到观众席上猜一句：只看过前面的人，会以为这里怎么走。
/// 这是「换个位置」用在观众身上。猜对猜错都不算分：翻出来和他想的不一样的那张，就是新消息。
/// 结果未定才是游戏（Langer：每一杆都进洞，就没人打高尔夫了）；这里赢的是看准了，不是写得新。
nonisolated enum StoryJourneyForesight {
    static func prompt(for target: StoryJourneyTarget, in record: StoryJourneyRecord) -> String {
        let lead = "翻牌之前，坐到观众席上猜一句："
        let unit = record.form == .hero ? "站" : "步"
        switch target {
        case .stake:
            return lead + (record.form == .hero ? "只认识他的人，会以为他心里缺的是什么？" : "只认识他的人，会以为什么会拦住他？")
        case .world:
            return lead + "还没到过这个地方的人，会以为这里最要命的规矩是什么？"
        case .person(let id):
            let name = record.people.first { $0.id == id }?.name ?? "这个人"
            return lead + "刚见到\(name)的人，会以为他要什么、会怎么对主角？"
        case .step:
            return lead + "只看过前面的人，会以为这一\(unit)怎么走？"
        case .ending:
            return lead + "看完前面各\(unit)的人，会以为怎么收场？"
        case .who, .episode:
            return lead + "只看过前面的人，会以为这里怎么走？"
        }
    }
}

/// 回头看：走过几站，挑一处先这样了的、后面又走了几步的，请作者换个场合再看它一眼。
/// Langer 的 could-be 实验里，只「暂时」有条件地学的那一组，找到第一个新用法就把它当成了定论，
/// 第二个需求来了就想不到别的。落定的那一下也一样：后来的事会让它成为另一件事，可得有人回头看。
/// 只问一句，写不写由作者；摆出来过就记下，不追着问。
nonisolated enum StoryJourneyLookBack {
    /// 每走过这么多步，回头看一次
    static let every = 3
    /// 回头看的那一处，后面至少已经又走了这么多步
    static let gap = 2

    /// 这一回合回头看第几步（从 0 数起）。还没到时候、没有可看的，就是 nil。
    /// 先给没摆出来过的、最靠前的：越早的那一下，后来的事越多。
    static func pick(in record: StoryJourneyRecord) -> Int? {
        let walked = record.steps.count
        let last = record.lookBacks.values.max() ?? 0
        guard walked >= every, walked - last >= every else { return nil }
        func shown(_ index: Int) -> Int { record.lookBacks[StoryJourneyTarget.step(record.steps[index].id).key] ?? -1 }
        let candidates = record.steps.indices.filter { index in
            walked - 1 - index >= gap && record.state(of: .step(record.steps[index].id)) == .settled
        }
        return candidates.min { shown($0) != shown($1) ? shown($0) < shown($1) : $0 < $1 }
    }

    /// 回头看的问法，轮着来：同一句问到第三回就成了例行公事。
    static let prompts = [
        "写下这一下的时候，你还不知道后面会怎样。现在知道了，它多了什么意思？",
        "知道了后面的事，这一下在谁眼里成了另一件事？",
        "后来的事里，谁会把这一下想起来？他想起的是哪一处？",
        "要是后来的事都是从这一下长出来的，长出来的是它的哪一点？"
    ]

    /// 这一次的问法：摆出来过几回，就轮到第几句。
    static func prompt(in record: StoryJourneyRecord) -> String {
        prompts[record.lookBacks.count % prompts.count]
    }
}
