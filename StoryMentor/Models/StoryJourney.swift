import Foundation

// 「故事」页：一回合一屏。作者答一句真事或挑一条素材，AI 把它落成戏，
// 盲猜观众只凭已经看到的猜接下来会怎样；猜中的地方就是套路，换一个再来。
// 这里只有存档与纯算术：谁看得到什么由程序裁定，不靠提示词让模型装作没看见。

// MARK: - 故事的走法

/// 这部戏靠什么往前走。两种都只是走法，不是规矩：还什么都没落的时候作者可以换。
nonisolated enum StoryJourneyForm: String, Codable, Sendable, CaseIterable, Identifiable {
    /// 英雄之旅：从 Vogler 的十二站起头；站名、次序、每一站做什么，作者都可以改
    case hero
    /// 自由生长：一步接一步，步数不定，作者定何时收场
    case open

    var id: String { rawValue }

    var title: String { self == .hero ? "一站一站走" : "一步一步长" }

    /// 这种走法是谁的、适合什么，一句。说的是「可以」，不是「应该」。
    var note: String {
        switch self {
        case .hero: return "从 Vogler《作家之旅》的十二站起头：一个人离开、变了、回来。站名、次序、每一站做什么都可以改，可以跳过，也可以自己加。"
        case .open: return "没有预先的站：一步接一步，走几步、何时收场都由你定。寓言、群像、日常这类不靠一个人往前闯的故事，可以从这里走。"
        }
    }
}

/// 路上的一站。起头是 Vogler《作家之旅》的十二站——那是一个人给的一种分法，不是故事本身的性质；
/// 所以站名、这一站做什么，作者都可以改，也可以跳过、自己加（存在 `StoryJourneyRecord.path`）。
nonisolated struct StoryJourneyStation: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// Vogler 十二站里的第几站；作者自己加的站是 0。只用来取这一站的题，次序看它在路上排第几。
    var number: Int
    var title: String
    /// 一句白话：这一站在讲什么
    var plain: String
    /// 给模型的：这一站要做的事
    var job: String
    /// 作者改过站名或这一站做什么
    var edited: Bool? = nil

    /// 作者自己加的一站
    var isOwn: Bool { number == 0 }

    /// 作者新加的一站：叫什么、做什么都等他写。
    static func own() -> StoryJourneyStation {
        StoryJourneyStation(number: 0, title: "新的一站", plain: "这一站讲什么，由你写。", job: "")
    }

    static let all: [StoryJourneyStation] = [
        .init(number: 1, title: "平凡世界", plain: "出发之前，他的日子是什么样。",
              job: "让观众看见他出发之前的日子：他每天怎么过、身边是谁、他擅长什么。同时露出他缺的那一块——用一件小事演出来，不说破。不发生大事。"),
        .init(number: 2, title: "冒险的召唤", plain: "一件事找上门，日子过不下去了。",
              job: "一件事、一个人或一个消息找上门，把一条他没走过的路摆在他面前。召唤要具体：去哪、做什么、为什么是他。"),
        .init(number: 3, title: "拒绝召唤", plain: "他不想去，或不敢去。",
              job: "他推掉了，或拖着不动。演出他舍不得的、放不下的或害怕的是什么——这是在让观众知道他有什么可失去，不是折磨他。"),
        .init(number: 4, title: "遇见导师", plain: "有人给了他一样东西或一句话。",
              job: "一个走在他前面的人给了他一样东西、一个本事或一句话，他因此肯动身了。导师给的东西后面要用得上。导师不替他走这条路。"),
        .init(number: 5, title: "跨过门槛", plain: "他迈出去，回不了头了。",
              job: "他做了一个收不回的决定，离开平凡世界，踏进那个陌生的世界。演出跨过去的那一下：一道门、一条河、一张票、一句答应。他必须真的动身、人到了那个陌生的世界，不能只是寄出一封信或做个打算。"),
        .init(number: 6, title: "考验、伙伴、对手", plain: "新世界里的规矩，谁帮他，谁挡他。",
              job: "他在陌生的世界里碰上头几件事：学到这里的规矩，交到伙伴，认出对手。让他用上从前的本事，也让他第一次发现从前那一套不够用。可以有趣，可以有赢有输。"),
        .init(number: 7, title: "逼近最深处", plain: "要去最难的地方了，先停一停。",
              job: "他和伙伴走到最要紧的那个地方跟前，做准备。节奏慢下来：一次商量、一顿饭、一个安静的夜。让观众知道接下来要面对的是什么，也让他和伙伴的情分落定。"),
        .init(number: 8, title: "最大的考验", plain: "他面对最怕的那件事。",
              job: "他独自面对他最怕的那件事——也就是他缺的那一块。旧的那个他在这里过不去；他得放下一样从前死死抓着的东西，才过得去。这是全剧最低的一处，但写的是他怎么过去，不是他多惨。"),
        .init(number: 9, title: "得到奖赏", plain: "他拿到了东西，也明白了一件事。",
              job: "他过去了，拿到了此行要找的东西，更要紧的是他明白了一件此前不明白的事。给一刻松下来的时间：庆祝、和解或安静。"),
        .init(number: 10, title: "回去的路", plain: "带着东西往回走，事情还没完。",
              job: "他带着得到的东西往回走。还有一件没了结的事追了上来——对手不肯罢休，或那样东西带不走。他得做一个选择：只顾自己，还是为了别人。"),
        .init(number: 11, title: "重生", plain: "最后一次较量，他已经不是从前那个人。",
              job: "回到平凡世界的门口，最后一次较量。这一次他用的是这一路长出来的东西，不是从前的本事；观众看得出他变了。他补上了开头缺的那一块。"),
        .init(number: 12, title: "带着礼物回来", plain: "他回到原处，带回了一样能给别人的东西。",
              job: "他回到出发的地方，带回一样能给别人的东西——一样物件、一个本事或一种活法。让观众把这里和第一站对着看：同一个地方，他不一样了。各条线归位，不另开新的悬念。")
    ]

    static func station(_ number: Int) -> StoryJourneyStation? { all.first { $0.number == number } }
}

// MARK: - 关

/// 故事线上的一关。次序就是作者走的次序。
nonisolated enum StoryJourneyStage: String, CaseIterable, Codable, Sendable, Identifiable {
    case who
    case stake
    case world
    case people
    case steps
    case ending
    case episodes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .who: return "讲谁"
        case .stake: return "他要什么"
        case .world: return "他活在哪"
        case .people: return "身边的人"
        case .steps: return "一步一步"
        case .ending: return "收场"
        case .episodes: return "一集一集"
        }
    }

    /// 这一关要定下的事，一句白话。
    var goal: String {
        switch self {
        case .who: return "一个人，和他非做不可的一件事。"
        case .stake: return "他最想要的，和他最怕失去的。"
        case .world: return "这件事发生的地方：那里的规矩，和一件要紧的东西。"
        case .people: return "拦他的、撑他的、他要护的。"
        case .steps: return "从上一步留下的钩子接起，一步一步往下走。"
        case .ending: return "他拿到了没有，交出了什么。这一关只由你定。"
        case .episodes: return "把走过的各步分进每一集。"
        }
    }

    /// 这种走法里这一关叫什么。
    func title(in form: StoryJourneyForm) -> String {
        guard form == .hero else { return title }
        switch self {
        case .who: return "英雄是谁"
        case .stake: return "他缺什么"
        case .world: return "两个世界"
        case .people: return "同行的人"
        case .steps: return "一站一站"
        case .ending: return "收场"
        case .episodes: return "一集一集"
        }
    }

    /// 这种走法里这一关要定下的事。
    func goal(in form: StoryJourneyForm) -> String {
        guard form == .hero else { return goal }
        switch self {
        case .who: return "出发之前，他是谁，日子怎么过。"
        case .stake: return "他以为自己要的，他心里真正缺的，和他最后能带回来给别人的。"
        case .world: return "他过惯了的那个世界，和他要闯进去的那个世界。"
        case .people: return "导师、伙伴、对手：谁给他东西，谁陪他走，谁挡着他。"
        case .steps: return "一站一站往下走。起头是 Vogler 的十二站，站名和做什么都可以改。"
        case .ending: return goal
        case .episodes: return "把走过的各站分进每一集。"
        }
    }

    /// 这种走法里有哪几关。英雄之旅的第十二站就是收场，不另设收场一关。
    static func stages(in form: StoryJourneyForm) -> [StoryJourneyStage] {
        form == .hero ? [.who, .stake, .world, .people, .steps, .episodes] : allCases
    }

    /// 「讲谁」是起点，观众还什么都没看到，不试映。分集一批好几集，逐集盲猜太费调用，也不试映。
    var isScreened: Bool { self != .who && self != .episodes }
}

/// 一回合对着的那一样东西。
nonisolated enum StoryJourneyTarget: Hashable, Sendable {
    case who
    case stake
    case world
    case person(UUID)
    case step(UUID)
    case ending
    case episode(Int)

    var stage: StoryJourneyStage {
        switch self {
        case .who: return .who
        case .stake: return .stake
        case .world: return .world
        case .person: return .people
        case .step: return .steps
        case .ending: return .ending
        case .episode: return .episodes
        }
    }

    /// 存档里的键。
    var key: String {
        switch self {
        case .who: return "who"
        case .stake: return "stake"
        case .world: return "world"
        case .person(let id): return "person:\(id.uuidString)"
        case .step(let id): return "step:\(id.uuidString)"
        case .ending: return "ending"
        case .episode(let number): return "episode:\(number)"
        }
    }

    init?(key: String) {
        switch key {
        case "who": self = .who
        case "stake": self = .stake
        case "world": self = .world
        case "ending": self = .ending
        default:
            let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            switch parts[0] {
            case "person":
                guard let id = UUID(uuidString: parts[1]) else { return nil }
                self = .person(id)
            case "step":
                guard let id = UUID(uuidString: parts[1]) else { return nil }
                self = .step(id)
            case "episode":
                guard let number = Int(parts[1]) else { return nil }
                self = .episode(number)
            default:
                return nil
            }
        }
    }
}

// MARK: - 故事里的各项

/// 讲谁：一个人，一件非做不可的事。
nonisolated struct StoryJourneyWho: Codable, Sendable, Equatable {
    var name: String = ""
    /// 他是什么人，一句
    var identity: String = ""
    /// 非做不可的那件事
    var task: String = ""
    var from: String? = nil
    var authorEdited: Bool? = nil

    var isEmpty: Bool { name.isBlankLine && identity.isBlankLine && task.isBlankLine }
}

/// 他要什么：要的、怕失去的、拦住他的、得交出的。
nonisolated struct StoryJourneyStake: Codable, Sendable, Equatable {
    var want: String = ""
    var fear: String = ""
    /// 拦住他的是什么
    var block: String = ""
    /// 要拿到就得交出的
    var price: String = ""
    var from: String? = nil
    var authorEdited: Bool? = nil

    var isEmpty: Bool { want.isBlankLine && fear.isBlankLine && block.isBlankLine && price.isBlankLine }
}

nonisolated struct StoryJourneyPlace: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var detail: String
}

nonisolated struct StoryJourneyProp: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var detail: String
}

nonisolated struct StoryJourneyRule: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var rule: String
    /// 违者付什么
    var price: String
}

/// 他活在哪。时代只认作品框架里作者写的，这里不存。
nonisolated struct StoryJourneyWorld: Codable, Sendable, Equatable {
    var places: [StoryJourneyPlace] = []
    var props: [StoryJourneyProp] = []
    var rules: [StoryJourneyRule] = []
    var from: String? = nil
    var authorEdited: Bool? = nil

    var isEmpty: Bool { places.isEmpty && props.isEmpty && rules.isEmpty }
}

/// 这个人对主角是什么：只是位置，不分好坏。
nonisolated enum StoryJourneyBond: String, Codable, Sendable, CaseIterable, Identifiable {
    case blocks
    case backs
    case shielded
    case alongside
    case undercuts
    // 英雄之旅里的几种人
    case mentor
    case ally
    case shadow
    case guardian
    case shifter
    case trickster
    case herald

    var id: String { rawValue }

    /// 这种走法里用得上的几种位置。
    static func choices(in form: StoryJourneyForm) -> [StoryJourneyBond] {
        form == .hero ? [.mentor, .ally, .shadow, .guardian, .shifter, .trickster, .herald]
            : [.blocks, .backs, .shielded, .alongside, .undercuts]
    }

    /// 至少先立这三个位置的人。
    static func core(in form: StoryJourneyForm) -> [StoryJourneyBond] {
        form == .hero ? [.mentor, .ally, .shadow] : [.blocks, .backs, .shielded]
    }

    /// 给模型的：这个位置的人是做什么的。
    var job: String {
        switch self {
        case .blocks: return "真正压着他的人，不必是坏人"
        case .backs: return "给他底气的人，也可能在要紧处拖住他"
        case .shielded: return "他因护着而付出代价的人"
        case .alongside: return "可并肩也可争食的人"
        case .undercuts: return "常在近处、断他后援的人"
        case .mentor: return "走在他前面的人：给他一样东西、一个本事或一句话，但不替他走这条路；自己也有没走完的路"
        case .ally: return "陪他走的人：有他没有的本事，也有自己要的东西；会和他吵，也会在要紧处站在他身边"
        case .shadow: return "他的对手：不是纯粹的坏人，而是他如果走岔了会变成的样子，要的东西有自己的道理"
        case .guardian: return "守在门槛上的人：不放他过去，是要看他够不够格；过去以后可能变成伙伴"
        case .shifter: return "让人看不透的人：一会儿帮他一会儿不帮，他一直拿不准该不该信"
        case .trickster: return "捣乱也逗乐的人：戳破大话，在太紧的时候让人松一口气，偶尔一句话点到要害"
        case .herald: return "带来消息的人：把那件事送到他门口，让日子过不下去"
        }
    }

    var title: String {
        switch self {
        case .blocks: return "拦他的"
        case .backs: return "撑他的"
        case .shielded: return "他要护的"
        case .alongside: return "同路的"
        case .undercuts: return "断他后路的"
        case .mentor: return "导师"
        case .ally: return "伙伴"
        case .shadow: return "对手"
        case .guardian: return "守门的"
        case .shifter: return "看不透的"
        case .trickster: return "捣蛋的"
        case .herald: return "报信的"
        }
    }
}

nonisolated struct StoryJourneyPerson: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var identity: String
    var bond: StoryJourneyBond
    /// 他要什么
    var want: String = ""
    /// 要这个得付什么
    var price: String = ""
    /// 他怎么推开或拉住主角
    var pull: String = ""
    var from: String? = nil
    var authorEdited: Bool? = nil
}

/// 这一步之后，主角离他要的东西近了还是远了。只是描述，不是分数。
nonisolated enum StoryJourneyDrift: String, Codable, Sendable {
    case closer
    case farther

    init?(label: String) {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("近") {
            self = .closer
        } else if text.contains("远") {
            self = .farther
        } else {
            return nil
        }
    }
}

nonisolated struct StoryJourneyStep: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var title: String
    /// 谁做了什么，事情怎么变了
    var action: String
    /// 留给下一步的钩子：观众心里的一个问题
    var hook: String
    var drift: StoryJourneyDrift? = nil
    /// 作者自己定的：这一步之后，他离要的东西有多远。0 最近，4 最远。
    var distance: Int? = nil
    var from: String? = nil
    var authorEdited: Bool? = nil
}

/// 收场。拿到没有、交出了什么只由作者定；AI 只把它落成最后一步。
nonisolated struct StoryJourneyEnding: Codable, Sendable, Equatable {
    nonisolated enum Got: String, Codable, Sendable, CaseIterable, Identifiable {
        case got
        case lost
        case gotBut

        var id: String { rawValue }

        var title: String {
            switch self {
            case .got: return "拿到了"
            case .lost: return "没拿到"
            case .gotBut: return "拿到了，但是……"
            }
        }
    }

    var got: Got? = nil
    /// 他最后交出了什么，作者写
    var paid: String = ""
    var title: String = ""
    var action: String = ""
    var from: String? = nil
    var authorEdited: Bool? = nil

    var isDrafted: Bool { !action.isBlankLine }
}

nonisolated struct StoryJourneyEpisode: Codable, Sendable, Equatable, Identifiable {
    var id: UUID = UUID()
    var episode: Int
    var title: String
    var situation: String
    var conflict: String
    /// 这一集怎么收
    var close: String
    var from: String? = nil
    var authorEdited: Bool? = nil
}

// MARK: - 作者说的话

/// 作者在一回合里说的一句话。
nonisolated struct StoryJourneyNote: Codable, Sendable, Equatable, Identifiable {
    nonisolated enum Kind: String, Codable, Sendable {
        /// 亲眼见过、亲身经过的事
        case lived
        /// 挑中的真实材料；没有联网核对
        case material
        /// 作者要的走向
        case wish
        /// 作者再看一眼时新注意到的：一处细节、另一个人的看法、另一个叫法
        case noticed
        /// 作者亲手写的这一处：出戏之前他自己先说的那一句
        case own
        /// 写正文时长出来的、和原来想的不一样的地方
        case grown

        var title: String {
            switch self {
            case .lived: return "真事"
            case .material: return "素材"
            case .wish: return "想法"
            case .noticed: return "新看见的"
            case .own: return "作者写的"
            case .grown: return "正文里长出来的"
            }
        }
    }

    var id: UUID = UUID()
    var kind: Kind
    /// 问的是什么；素材与想法可以为空
    var question: String = ""
    var answer: String
    /// 素材的出处线索
    var source: String? = nil
    /// 这一问是作者自己问自己的，不是题库里的
    var ownQuestion: Bool? = nil
    /// 「新看见的」只把前面的话又说了一遍。只记下，不拦
    var echo: Bool? = nil
    /// 走过几站以后回头看这一处时写下的（`StoryJourneyLookBack`）。kind 仍是「新看见的」
    var lookBack: Bool? = nil
}

// MARK: - 试映

/// 盲猜观众的一个猜测，和它对上没有。
nonisolated struct StoryJourneyGuess: Codable, Sendable, Equatable, Identifiable {
    nonisolated enum Verdict: String, Codable, Sendable {
        case hit
        case near
        case miss

        var title: String {
            switch self {
            case .hit: return "猜中"
            case .near: return "沾边"
            case .miss: return "没猜中"
            }
        }

        init?(label: String) {
            let text = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            // 「没猜中」里也有「猜中」两个字，先认否定的。
            if text.contains("沾边") || text == "near" {
                self = .near
            } else if text.contains("没猜中") || text.contains("未猜中") || text.contains("没有猜中") || text == "miss" {
                self = .miss
            } else if text.contains("猜中") || text == "hit" {
                self = .hit
            } else {
                return nil
            }
        }
    }

    var id: UUID = UUID()
    var text: String
    /// 它凭已经看到的哪一句这么猜：原话，核对过才留
    var basis: String? = nil
    var verdict: Verdict
    /// 实际内容里对上的那一小段：原话，核对过才留
    var overlap: String? = nil
}

/// 一次试映的结果。
nonisolated struct StoryJourneyScreening: Codable, Sendable, Equatable {
    var guesses: [StoryJourneyGuess] = []
    /// 这一处在前面有没有来路。不查这一项的关为空。
    var grounded: Bool? = nil
    /// 前面的来路：原话，核对过才留
    var ground: String? = nil
    /// 这一步之后局面变了没有：有没有一件收不回去的事发生。不查这一项的关为空。
    var shifted: Bool? = nil
    /// 变的是什么，一句
    var shift: String? = nil
    /// 试映时那段内容的指纹：内容改了，这次试映就作废
    var tested: String
    /// 作者说「它其实没猜中」
    var overruled: Bool? = nil
    /// 牌还扣着：翻之前作者可以先坐到观众席上猜一句。旧存档没有这一栏，读出来就是翻开的
    var faceDown: Bool? = nil
    /// 翻牌之前作者猜的那一句：「我猜观众会以为……」。不给模型，不算分。
    /// 牌还扣着时这里是作者写了一半、走开时留下的，翻牌时才算数
    var foreseen: String? = nil
    /// 这一轮牌里的「近了还是远了」。也是一张牌：扣着时先存在这里，翻开了才落到那一步上
    var drift: StoryJourneyDrift? = nil
    var at: Date = Date()

    var wasGuessed: Bool { overruled != true && guesses.contains { $0.verdict == .hit } }
    var lacksGround: Bool { grounded == false }
    /// 对照的人说局面没变
    var stalled: Bool { shifted == false }
}

/// 一行在故事线上的样子。过不过由作者判：实测里模型分不出好坏，它只把材料摊开。
nonisolated enum StoryJourneyState: Sendable, Equatable {
    /// 还没出戏
    case empty
    /// 出了戏，还没摊牌，或摊牌之后又改过
    case drafted
    /// 牌摊开了，等作者判
    case shown
    /// 作者点了落定
    case settled
}

// MARK: - 存档

nonisolated struct StoryJourneyRecord: Codable, Sendable, Equatable {
    /// 这部戏的走法。旧存档没有这一栏：已经走出自由各步的算自由生长，其余算英雄之旅。
    var form: StoryJourneyForm = .hero
    var who: StoryJourneyWho? = nil
    var stake: StoryJourneyStake? = nil
    var world: StoryJourneyWorld? = nil
    var people: [StoryJourneyPerson] = []
    var steps: [StoryJourneyStep] = []
    var ending: StoryJourneyEnding? = nil
    var episodes: [StoryJourneyEpisode] = []
    /// 作者在各回合说的话，键为 `StoryJourneyTarget.key`
    var notes: [String: [StoryJourneyNote]] = [:]
    /// 各处最近一次试映，键同上
    var screenings: [String: StoryJourneyScreening] = [:]
    /// 各处观众猜过的走向，换一个时都不许用；键同上
    var guessed: [String: [String]] = [:]
    /// 各步的另一版：出戏时一次出两版，作者二选一；选定就清掉。键为那一步的键
    var rivals: [String: StoryJourneyStep] = [:]
    /// 作者点了落定的各处，值是落定时那段内容的指纹；键同上
    var accepted: [String: String] = [:]
    /// 写进各集大纲的账：只改自己写过、作者没动过的
    var adoption: BaguaAdoptionLedger? = nil
    /// 用过的几种「再看一眼」，依先后；下一回给最久没用的那一种
    var usedMoves: [String] = []
    /// 连着几回合作者没再看一眼。到了数就不再问，逼出来的注意不是注意
    var quietTurns: Int = 0
    /// 题库里问过的题，换一问时先给没问过的
    var askedQuestions: [String] = []
    /// 作者自己的这条路：站名、次序、每一站做什么。没改过就是 nil，用 Vogler 的十二站
    var path: [StoryJourneyStation]? = nil
    /// 各步里作者亲手写的那一版，等他在几版里挑；挑定就清掉。键为那一步的键
    var owns: [String: String] = [:]
    /// 各处要不要避开观众猜到的走向，由作者定；没定就是不避。键同上
    var avoiding: [String: Bool] = [:]
    /// 走过几个回合。只是记数，给作者自己看
    var turns: Int = 0
    /// 几版摆在一起时，作者留下自己写的那一版几回、留下 AI 落的几回
    var keptOwn: Int = 0
    var keptDrafted: Int = 0
    /// 翻牌之前先猜了一句的回数。只是记数
    var foresaw: Int = 0
    /// 回头看摆出来过的各步：键为那一步的键，值是摆出来时已经走了几步。写没写、看没看都记，免得一直追着问
    var lookBacks: [String: Int] = [:]
    var updatedAt: Date = Date()
}

nonisolated extension StoryJourneyRecord {
    enum CodingKeys: String, CodingKey {
        case form, who, stake, world, people, steps, ending, episodes
        case notes, screenings, guessed, rivals, accepted, adoption, usedMoves, quietTurns, askedQuestions, updatedAt
        case path, owns, avoiding, turns, keptOwn, keptDrafted
        case foresaw, lookBacks
    }

    /// 缺哪一项都读得出，往后加字段不坏旧存档。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        who = try c.decodeIfPresent(StoryJourneyWho.self, forKey: .who)
        stake = try c.decodeIfPresent(StoryJourneyStake.self, forKey: .stake)
        world = try c.decodeIfPresent(StoryJourneyWorld.self, forKey: .world)
        people = try c.decodeIfPresent([StoryJourneyPerson].self, forKey: .people) ?? []
        steps = try c.decodeIfPresent([StoryJourneyStep].self, forKey: .steps) ?? []
        ending = try c.decodeIfPresent(StoryJourneyEnding.self, forKey: .ending)
        episodes = try c.decodeIfPresent([StoryJourneyEpisode].self, forKey: .episodes) ?? []
        notes = try c.decodeIfPresent([String: [StoryJourneyNote]].self, forKey: .notes) ?? [:]
        screenings = try c.decodeIfPresent([String: StoryJourneyScreening].self, forKey: .screenings) ?? [:]
        guessed = try c.decodeIfPresent([String: [String]].self, forKey: .guessed) ?? [:]
        rivals = try c.decodeIfPresent([String: StoryJourneyStep].self, forKey: .rivals) ?? [:]
        accepted = try c.decodeIfPresent([String: String].self, forKey: .accepted) ?? [:]
        adoption = try c.decodeIfPresent(BaguaAdoptionLedger.self, forKey: .adoption)
        usedMoves = try c.decodeIfPresent([String].self, forKey: .usedMoves) ?? []
        quietTurns = try c.decodeIfPresent(Int.self, forKey: .quietTurns) ?? 0
        askedQuestions = try c.decodeIfPresent([String].self, forKey: .askedQuestions) ?? []
        path = try c.decodeIfPresent([StoryJourneyStation].self, forKey: .path)
        owns = try c.decodeIfPresent([String: String].self, forKey: .owns) ?? [:]
        avoiding = try c.decodeIfPresent([String: Bool].self, forKey: .avoiding) ?? [:]
        turns = try c.decodeIfPresent(Int.self, forKey: .turns) ?? 0
        keptOwn = try c.decodeIfPresent(Int.self, forKey: .keptOwn) ?? 0
        keptDrafted = try c.decodeIfPresent(Int.self, forKey: .keptDrafted) ?? 0
        foresaw = try c.decodeIfPresent(Int.self, forKey: .foresaw) ?? 0
        lookBacks = try c.decodeIfPresent([String: Int].self, forKey: .lookBacks) ?? [:]
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        form = try c.decodeIfPresent(StoryJourneyForm.self, forKey: .form)
            ?? ((steps.isEmpty && ending == nil) ? .hero : .open)
    }
}

// MARK: - 被试映的内容

nonisolated extension StoryJourneyRecord {
    /// 这一处实际写下、让观众去猜的内容。没有就是 nil。
    func actual(for target: StoryJourneyTarget) -> [String: String]? {
        switch target {
        case .who:
            guard let who, !who.isEmpty else { return nil }
            return ["名字": who.name, "身份": who.identity, "非做不可的事": who.task]
        case .stake:
            guard let stake, !stake.isEmpty else { return nil }
            return ["拦住他的": stake.block, "得交出的": stake.price]
        case .world:
            guard let world, !world.isEmpty else { return nil }
            var entry: [String: String] = [:]
            let rules = world.rules.map { "\($0.rule)（违者：\($0.price)）" }.joined(separator: "；")
            let props = world.props.map { "\($0.name)：\($0.detail)" }.joined(separator: "；")
            if !rules.isEmpty { entry["规矩"] = rules }
            if !props.isEmpty { entry["要紧的东西"] = props }
            return entry.isEmpty ? nil : entry
        case .person(let id):
            guard let person = people.first(where: { $0.id == id }) else { return nil }
            return ["他要的": person.want, "他怎么对主角": person.pull]
        case .step(let id):
            guard let step = steps.first(where: { $0.id == id }) else { return nil }
            return ["发生的事": step.action, "留下的钩子": step.hook]
        case .ending:
            guard let ending, ending.isDrafted else { return nil }
            var entry = ["最后一步": ending.action]
            if let got = ending.got { entry["他要的那样东西"] = got.title }
            if !ending.paid.isBlankLine { entry["他交出的"] = ending.paid }
            return entry
        case .episode(let number):
            guard let episode = episodes.first(where: { $0.episode == number }) else { return nil }
            return ["这一集的交锋": episode.conflict, "这一集怎么收": episode.close]
        }
    }

    /// 上面那段内容连成的一段字：核对引用、算指纹都用它。
    func actualText(for target: StoryJourneyTarget) -> String {
        guard let actual = actual(for: target) else { return "" }
        return actual.keys.sorted().map { "\($0)：\(actual[$0] ?? "")" }.joined(separator: "\n")
    }

    /// 那段内容的指纹。
    func fingerprint(for target: StoryJourneyTarget) -> String {
        StoryJourneyRecord.fingerprint(actualText(for: target))
    }

    /// FNV-1a：只为认出“改没改过”，不作他用。
    static func fingerprint(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    /// 问盲猜观众的那一句。
    func question(for target: StoryJourneyTarget) -> String {
        switch target {
        case .who:
            return ""
        case .stake:
            return form == .hero ? "这个人心里真正缺的是什么？谁会挡着他？他最后能带回什么给别人？"
                : "这个人会被什么拦住？要拿到他要的，他最后得交出什么？"
        case .world:
            return "这个地方最要命的一条规矩是什么，违了要付什么？这里最要紧的一件东西是什么？"
        case .person(let id):
            let name = people.first { $0.id == id }?.name ?? "这个人"
            return "\(name)想要什么？他会怎么对主角？"
        case .step:
            return "接下来这一步会发生什么？这一步结束时，观众心里放不下的是什么？"
                + (form == .hero ? "（这是英雄之旅的戏。）" : "")
        case .ending:
            return "这部戏怎么收场？他拿到他要的了吗，交出了什么？"
        case .episode(let number):
            return "第 \(number) 集里会发生什么？这一集怎么收？"
        }
    }

    /// 这一处查不查“前面有没有来路”。一步一步、收场、分集都查；前面几关没有前文可查。
    static func checksGround(_ target: StoryJourneyTarget) -> Bool {
        switch target {
        case .step, .ending, .episode: return true
        case .who, .stake, .world, .person: return false
        }
    }
}

// MARK: - 观众看得到的

nonisolated extension StoryJourneyRecord {
    /// 盲猜观众在这一处之前已经看到的。**这一处和它之后的字，一个都不在里面。**
    /// frame 是作品框架里作者写的类型与时代。
    func seen(for target: StoryJourneyTarget, frame: String) -> [String: Any] {
        var seen: [String: Any] = [:]
        let frameText = frame.trimmingCharacters(in: .whitespacesAndNewlines)
        if !frameText.isEmpty { seen["这是一部什么戏"] = frameText }
        if let who, !who.isEmpty {
            seen["主角"] = ["名字": who.name, "身份": who.identity, "非做不可的事": who.task]
        }
        if target == .stake { return seen }

        // 过了「他要什么」这一关，观众知道他要什么、怕什么；拦住他的也已经露面。
        // 「得交出的」是全剧的底，留到收场，谁也不提前看到。
        if let stake, !stake.isEmpty {
            var entry = ["他要的": stake.want, "他最怕失去的": stake.fear]
            if target != .world { entry["拦住他的"] = stake.block }
            seen["他要什么"] = entry
        }
        if target == .world { return seen }

        if let world, !world.isEmpty {
            seen["他活在哪"] = [
                "地方": world.places.map { "\($0.name)：\($0.detail)" },
                "规矩": world.rules.map { "\($0.rule)（违者：\($0.price)）" },
                "东西": world.props.map { "\($0.name)：\($0.detail)" }
            ]
        }

        if case .person(let id) = target {
            // 猜这个人之前：排在他前面的人已经亮过相，他自己只露了名字、身份和站在哪一边；
            // 排在他后面的，观众还没见到。
            let mine = people.firstIndex { $0.id == id } ?? people.count
            seen["身边的人"] = people.prefix(mine + 1).enumerated().map { index, person -> [String: String] in
                var entry = ["名字": person.name, "身份": person.identity, "对主角": person.bond.title]
                if index < mine { entry["他要的"] = person.want }
                return entry
            }
            return seen
        }

        if !people.isEmpty {
            seen["身边的人"] = people.map {
                ["名字": $0.name, "身份": $0.identity, "对主角": $0.bond.title, "他要的": $0.want]
            }
        }

        func stepEntry(_ step: StoryJourneyStep, _ number: Int) -> [String: Any] {
            ["第几步": number, "题": step.title, "发生的事": step.action, "留下的钩子": step.hook]
        }

        switch target {
        case .step(let id):
            let index = steps.firstIndex { $0.id == id } ?? steps.count
            seen["已经演过的各步"] = steps.prefix(index).enumerated().map { stepEntry($1, $0 + 1) }
        case .ending:
            seen["已经演过的各步"] = steps.enumerated().map { stepEntry($1, $0 + 1) }
        case .episode(let number):
            // 分集的观众看的是一集一集：只看前面各集，不看后面各步的梗概。
            seen["已经播过的各集"] = episodes.filter { $0.episode < number }.sorted { $0.episode < $1.episode }.map {
                ["第几集": $0.episode, "题": $0.title, "情境": $0.situation, "交锋": $0.conflict, "怎么收": $0.close]
                    as [String: Any]
            }
        case .who, .stake, .world, .person:
            break
        }
        return seen
    }

    /// 上面那份东西连成的一段字：核对「凭哪一句」「前面的来路」都用它。
    func seenText(for target: StoryJourneyTarget, frame: String) -> String {
        StoryJourneyRecord.flatten(seen(for: target, frame: frame))
    }

    static func flatten(_ value: Any) -> String {
        if let text = value as? String { return text }
        if let number = value as? Int { return String(number) }
        if let list = value as? [Any] { return list.map(flatten).joined(separator: "\n") }
        if let object = value as? [String: Any] {
            return object.keys.sorted().map { "\($0)：\(flatten(object[$0] as Any))" }.joined(separator: "\n")
        }
        return ""
    }
}

// MARK: - 故事线上的状态

nonisolated extension StoryJourneyRecord {
    func state(of target: StoryJourneyTarget) -> StoryJourneyState {
        guard actual(for: target) != nil else { return .empty }
        let now = fingerprint(for: target)
        if accepted[target.key] == now { return .settled }
        // 不试映的关出了戏就等作者判；试映的关要先摊牌
        if !target.stage.isScreened { return .shown }
        return screenings[target.key]?.tested == now ? .shown : .drafted
    }

    /// 作者说这一处落定。之后改了字，要重新落定。
    mutating func accept(_ target: StoryJourneyTarget) {
        guard actual(for: target) != nil else { return }
        accepted[target.key] = fingerprint(for: target)
    }

    /// 这一步上一次写出来，对照的人说局面没变：重出时带上，叫它别原地打转。
    func wasStalled(_ target: StoryJourneyTarget) -> Bool {
        guard let screening = screenings[target.key] else { return false }
        return screening.tested == fingerprint(for: target) && screening.shifted == false
    }

    /// 最近三步都是「近了」：他一路太顺了，下一步该让他丢点什么。
    /// 模型写的戏偏顺，重挫写不足；这一条由程序盯着，不靠模型自觉。
    /// 第 index 步（从 0 数起）是英雄之旅的哪一站。自由生长的戏没有站。
    func station(at index: Int) -> StoryJourneyStation? {
        let stations = stations
        return stations.indices.contains(index) ? stations[index] : nil
    }

    /// 这部戏的各站，依次。作者改过就是他的那条路，没改过是 Vogler 的十二站。自由生长的戏没有站。
    var stations: [StoryJourneyStation] {
        form == .hero ? (path ?? StoryJourneyStation.all) : []
    }

    /// 第 index 站（从 0 数起）是不是这条路的最后一站：全剧在这里收住。
    func isLastStation(_ index: Int) -> Bool {
        form == .hero && index == stations.count - 1
    }

    /// 这一步是哪一站。还没落进存档的新一步排在最后。
    func station(for id: UUID) -> StoryJourneyStation? {
        station(at: steps.firstIndex { $0.id == id } ?? steps.count)
    }

    /// 一站一站走的戏，各站走完就到头了。
    var isJourneyComplete: Bool { form == .hero && steps.count >= stations.count }

    var runsTooSmooth: Bool { runsTooSmooth(before: steps.count) }

    /// 第 index 步（从 0 数起）之前的三步是不是都「近了」。重出中间某一步时用。
    func runsTooSmooth(before index: Int) -> Bool {
        // 英雄之旅每一站的起落由站本身定，不另加「让他丢点什么」
        guard form == .open else { return false }
        let recent = steps.prefix(max(0, index)).suffix(3)
        return recent.count == 3 && recent.allSatisfy { drift(of: $0) == .closer }
    }

    /// 这一步之后近了还是远了，程序盯「一路太顺」时用。牌还扣着时它还没落到那一步上（作者还没看），程序照样算它。
    func drift(of step: StoryJourneyStep) -> StoryJourneyDrift? {
        if let drift = step.drift { return drift }
        let target = StoryJourneyTarget.step(step.id)
        guard let screening = screenings[target.key], screening.faceDown == true,
              screening.tested == fingerprint(for: target) else { return nil }
        return screening.drift
    }

    static let distanceLevels = 5

    /// 每一步之后他离要的东西有多远（0 最近）。作者定过的照作者的；没定的，从上一步照 AI 说的近了远了挪一格。
    /// 这条线只是让形状看得见：是平的还是有起伏，由作者自己看。
    var distances: [Int] {
        var level = Self.distanceLevels / 2
        return steps.map { step in
            if let own = step.distance {
                level = min(Self.distanceLevels - 1, max(0, own))
            } else if step.drift == .closer {
                level = max(0, level - 1)
            } else if step.drift == .farther {
                level = min(Self.distanceLevels - 1, level + 1)
            }
            return level
        }
    }

    /// 四步以上、一直停在同一格：这条线是平的。只是描述，不是评分。
    var runsFlat: Bool {
        let levels = distances
        return levels.count >= 4 && Set(levels.suffix(4)).count == 1
    }

    /// 这一处观众猜过的走向。被猜中只是一条信息：避不避开由作者定（`avoiding`）。
    func avoided(for target: StoryJourneyTarget) -> [String] {
        guessed[target.key] ?? []
    }

    /// 作者说了这一处要避开，才把猜过的走向交给模型。
    func avoidedIfAsked(for target: StoryJourneyTarget) -> [String] {
        avoiding[target.key] == true ? avoided(for: target) : []
    }

    /// 作者亲手写的这一处：最近的那一句。
    func ownLine(for target: StoryJourneyTarget) -> String? {
        notes(for: target).last { $0.kind == .own }?.answer
    }

    /// 写正文时在这一处长出来的、和原来想的不一样的地方。
    func grown(for target: StoryJourneyTarget) -> [String] {
        notes(for: target).filter { $0.kind == .grown }.map(\.answer)
    }

    /// 记下一次试映：猜过的走向累加起来，不因为换了一个就忘掉前面猜过的。
    mutating func record(_ screening: StoryJourneyScreening, for target: StoryJourneyTarget) {
        screenings[target.key] = screening
        var known = guessed[target.key] ?? []
        for guess in screening.guesses where !known.contains(guess.text) {
            known.append(guess.text)
        }
        guessed[target.key] = known
    }

    /// 作者在这一处最近一次新看见的。故事线上留着它：这部戏是作者一眼一眼看出来的。
    func noticed(for target: StoryJourneyTarget) -> String? {
        notes(for: target).last { $0.kind == .noticed }?.answer
    }

    /// 作者为这一处说的话。
    func notes(for target: StoryJourneyTarget) -> [StoryJourneyNote] {
        notes[target.key] ?? []
    }

    /// 这一处之前各回合里作者说过的话：前面说的仍然算数。
    func earlierNotes(before target: StoryJourneyTarget) -> [StoryJourneyNote] {
        var order: [StoryJourneyTarget] = [.who, .stake, .world]
        order += people.map { StoryJourneyTarget.person($0.id) }
        order += steps.map { StoryJourneyTarget.step($0.id) }
        order.append(.ending)
        order += episodes.sorted { $0.episode < $1.episode }.map { StoryJourneyTarget.episode($0.episode) }
        guard let index = order.firstIndex(of: target) else {
            // 还没落进存档的新一步、新一个人：前面所有回合都算前面
            return order.filter { $0.stage.orderIndex <= target.stage.orderIndex }.flatMap { notes(for: $0) }
        }
        let earlier = order.prefix(index).flatMap { notes(for: $0) }
        // 重出中间已有的一步：前面各步上回头看写下的，是知道了后面的事才写的，不给——看得到，
        // 模型就把后面的戏提前演到这一步。走新的一步、收场时，它们说的都在前面，照给。
        if case .step = target { return earlier.filter { $0.lookBack != true } }
        return earlier
    }

    /// 这一处的编号回头还找不找得到。讲谁、他要什么、他活在哪、收场、分集都有固定的位置，还没出过也找得到；
    /// 新的一步、新立的人还没落进存档时，编号只活在这一回合里，走开就找不回来。
    func holds(_ target: StoryJourneyTarget) -> Bool {
        switch target {
        case .step(let id): return steps.contains { $0.id == id }
        case .person(let id): return people.contains { $0.id == id }
        default: return true
        }
    }

    /// 出戏回来，只把这一处新出的放进眼下的存档。出戏要等好几分钟，这段时间作者在别处记下的、改的
    /// （形状、避不避开、正文里长出来的、写入大纲的记录……）都留着；整份换成出戏前的那一份会把它们冲掉。
    /// 收场只取模型写的那几栏：拿到没有、交出了什么只由作者定。一步重出了，形状上作者点的那一格也照样留着。
    mutating func take(_ target: StoryJourneyTarget, from drafted: StoryJourneyRecord) {
        switch target {
        case .who:
            who = drafted.who
        case .stake:
            stake = drafted.stake
        case .world:
            world = drafted.world
        case .person(let id):
            guard let person = drafted.people.first(where: { $0.id == id }) else { return }
            if let index = people.firstIndex(where: { $0.id == id }) { people[index] = person } else { people.append(person) }
        case .step(let id):
            guard var step = drafted.steps.first(where: { $0.id == id }) else { return }
            if let index = steps.firstIndex(where: { $0.id == id }) {
                step.distance = steps[index].distance
                steps[index] = step
            } else {
                steps.append(step)
            }
        case .ending:
            guard let new = drafted.ending else { return }
            var mine = ending ?? new
            mine.title = new.title
            mine.action = new.action
            mine.from = new.from
            ending = mine
        case .episode:
            return
        }
    }

    /// 分集回来：只换这一批的几集。
    mutating func take(episodes batch: ClosedRange<Int>, from drafted: StoryJourneyRecord) {
        episodes.removeAll { batch.contains($0.episode) }
        episodes = (episodes + drafted.episodes.filter { batch.contains($0.episode) }).sorted { $0.episode < $1.episode }
    }

    /// 分集那一批看得到的、前面说过的话：各关的、前面几集的、演到这一批为止的各步（这一批演到收场才带收场的）。
    /// 这一批之后各步说过的话不给；回头看写下的，是知道了后面的事才看出来的，也不给——看得到，模型就把后面的戏提前演掉。
    /// 回头看到的要进戏，回到那一处重出。
    func earlierNotes(forEpisodes batch: StoryJourneyAllocation.Batch) -> [StoryJourneyNote] {
        var order: [StoryJourneyTarget] = [.who, .stake, .world]
        order += people.map { StoryJourneyTarget.person($0.id) }
        order += steps.prefix(batch.steps.upperBound).map { StoryJourneyTarget.step($0.id) }
        if batch.steps.upperBound > steps.count { order.append(.ending) }
        order += episodes.filter { $0.episode < batch.episodes.lowerBound }
            .sorted { $0.episode < $1.episode }
            .map { StoryJourneyTarget.episode($0.episode) }
        return order.flatMap { notes(for: $0) }.filter { $0.lookBack != true }
    }

    /// 作者说过的所有话连成的一段字：核对「来自你说的」用它。
    func authorWords(upTo target: StoryJourneyTarget) -> String {
        (earlierNotes(before: target) + notes(for: target)).map(\.answer).joined(separator: "\n")
    }
}

// MARK: - 作者改这条路

nonisolated extension StoryJourneyRecord {
    /// 改站名或这一站做什么。走过的站也能改：改的是叫法和往后重出时照的话，落下的字不动。
    mutating func editStation(at index: Int, title: String? = nil, job: String? = nil) {
        var stations = stations
        guard stations.indices.contains(index) else { return }
        if let title {
            let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            stations[index].title = text
        }
        if let job { stations[index].job = job.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard stations[index] != self.stations[index] else { return }
        stations[index].edited = true
        path = stations
    }

    /// 跳过还没走到的一站。至少留一站可走。
    mutating func skipStation(at index: Int) {
        var stations = stations
        guard index >= steps.count, stations.indices.contains(index), stations.count > steps.count + 1 else { return }
        stations.remove(at: index)
        path = stations
    }

    /// 在还没走到的地方加一站，叫什么、做什么由作者写。
    mutating func insertStation(at index: Int) {
        var stations = stations
        guard form == .hero, index >= steps.count, index <= stations.count else { return }
        stations.insert(.own(), at: index)
        path = stations
    }

    /// 跳过的那几站。
    var skippedStations: [StoryJourneyStation] {
        guard form == .hero, let path else { return [] }
        let kept = Set(path.map(\.number))
        return StoryJourneyStation.all.filter { !kept.contains($0.number) }
    }

    /// 把跳过的站摆回来：只摆回还没走到的那一段，照原来的先后插进去。
    mutating func restoreStations() {
        guard var stations = path else { return }
        for missing in skippedStations {
            let slot = stations.indices.first { $0 >= steps.count && stations[$0].number > missing.number } ?? stations.count
            guard slot >= steps.count else { continue }
            stations.insert(missing, at: slot)
        }
        path = stations
    }
}

// MARK: - 只给作者自己看的记数

/// 这部戏里作者做过的事。只是数，不是分数：没有高低，也不给模型看。
nonisolated struct StoryJourneyTrace: Equatable, Sendable {
    /// 走过的回合
    var turns = 0
    /// 写下「新看见的」几回
    var looked = 0
    /// 其中只把前面的话又说了一遍的
    var echoed = 0
    /// 自己问自己的几问
    var ownQuestions = 0
    /// 出戏之前亲手写的几处
    var written = 0
    /// 几版摆在一起时留下自己那一版、留下 AI 落的
    var keptOwn = 0
    var keptDrafted = 0
    /// 落出来以后亲手改过的几处
    var edited = 0
    /// 从正文写回来的几处
    var grown = 0
    /// 改过名、改过做什么或自己加的站
    var reshaped = 0
    /// 翻牌之前先猜了一句的
    var foresaw = 0
    /// 走过几站以后回头看、写下了的
    var lookedBack = 0

    var isEmpty: Bool { self == StoryJourneyTrace() }
}

nonisolated extension StoryJourneyRecord {
    var trace: StoryJourneyTrace {
        let all = notes.values.flatMap { $0 }
        var trace = StoryJourneyTrace()
        trace.turns = turns
        trace.looked = all.filter { $0.kind == .noticed }.count
        trace.echoed = all.filter { $0.kind == .noticed && $0.echo == true }.count
        trace.ownQuestions = all.filter { $0.ownQuestion == true }.count
        trace.written = all.filter { $0.kind == .own }.count
        trace.keptOwn = keptOwn
        trace.keptDrafted = keptDrafted
        trace.grown = all.filter { $0.kind == .grown }.count
        var edited = [who?.authorEdited, stake?.authorEdited, world?.authorEdited, ending?.authorEdited]
        edited += people.map(\.authorEdited) + steps.map(\.authorEdited) + episodes.map(\.authorEdited)
        trace.edited = edited.filter { $0 == true }.count
        trace.reshaped = (path ?? []).filter { $0.edited == true || $0.isOwn }.count + skippedStations.count
        trace.foresaw = foresaw
        trace.lookedBack = all.filter { $0.lookBack == true }.count
        return trace
    }
}

nonisolated extension StoryJourneyStage {
    var orderIndex: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

// MARK: - 各步分给各集

nonisolated enum StoryJourneyAllocation {
    /// 每一集管哪几步（从 1 数起）。步数含收场那一步。
    /// 集不少于步：各步均分，余数从第一步起各多一集；集少于步：把各步连续切给各集。
    static func episodeSpans(steps: Int, episodes: Int) -> [ClosedRange<Int>] {
        let stepCount = max(1, steps)
        let count = max(1, episodes)
        var spans: [ClosedRange<Int>] = []
        if count >= stepCount {
            let base = count / stepCount, extra = count % stepCount
            for step in 1...stepCount {
                let size = base + (step <= extra ? 1 : 0)
                spans.append(contentsOf: Array(repeating: step...step, count: size))
            }
        } else {
            let base = stepCount / count, extra = stepCount % count
            var start = 1
            for episode in 1...count {
                let size = base + (episode <= extra ? 1 : 0)
                spans.append(start...(start + size - 1))
                start += size
            }
        }
        return spans
    }
}

nonisolated extension StoryJourneyAllocation {
    /// 一批一起出的几集，和它们演的是哪几步。
    nonisolated struct Batch: Equatable, Sendable {
        var episodes: ClosedRange<Int>
        var steps: ClosedRange<Int>
    }

    /// 挨着的、演同一步的几集并成一批：一批一次调用、一个回合。
    static func batches(steps: Int, episodes: Int) -> [Batch] {
        var batches: [Batch] = []
        for (index, span) in episodeSpans(steps: steps, episodes: episodes).enumerated() {
            let episode = index + 1
            if let last = batches.last, last.steps == span {
                batches[batches.count - 1].episodes = last.episodes.lowerBound...episode
            } else {
                batches.append(Batch(episodes: episode...episode, steps: span))
            }
        }
        return batches
    }
}

nonisolated extension StoryJourneyRecord {
    /// 走过的各步，收场那一步排在最后：分集按它来分。
    var units: [(title: String, action: String, hook: String)] {
        var units = steps.map { (title: $0.title, action: $0.action, hook: $0.hook) }
        if let ending, ending.isDrafted { units.append((title: ending.title, action: ending.action, hook: "")) }
        return units
    }

    /// 全剧各批。还没走出一步就没有。
    func batches(total: Int) -> [StoryJourneyAllocation.Batch] {
        units.isEmpty ? [] : StoryJourneyAllocation.batches(steps: units.count, episodes: total)
    }

    /// 这一集所在的那一批。
    func batch(holding episode: Int, total: Int) -> StoryJourneyAllocation.Batch? {
        batches(total: total).first { $0.episodes.contains(episode) }
    }
}

private nonisolated extension String {
    var isBlankLine: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
