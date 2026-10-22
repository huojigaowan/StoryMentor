import Foundation

// 「故事」页：一回合一屏。作者答一句真事或挑一条素材，AI 把它落成戏，
// 盲猜观众只凭已经看到的猜接下来会怎样；猜中的地方就是套路，换一个再来。
// 这里只有存档与纯算术：谁看得到什么由程序裁定，不靠提示词让模型装作没看见。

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

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blocks: return "拦他的"
        case .backs: return "撑他的"
        case .shielded: return "他要护的"
        case .alongside: return "同路的"
        case .undercuts: return "断他后路的"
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

        var title: String {
            switch self {
            case .lived: return "真事"
            case .material: return "素材"
            case .wish: return "想法"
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
    /// 题库里问过的题，换一问时先给没问过的
    var askedQuestions: [String] = []
    var updatedAt: Date = Date()
}

nonisolated extension StoryJourneyRecord {
    enum CodingKeys: String, CodingKey {
        case who, stake, world, people, steps, ending, episodes
        case notes, screenings, guessed, rivals, accepted, adoption, askedQuestions, updatedAt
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
        askedQuestions = try c.decodeIfPresent([String].self, forKey: .askedQuestions) ?? []
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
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
            return "这个人会被什么拦住？要拿到他要的，他最后得交出什么？"
        case .world:
            return "这个地方最要命的一条规矩是什么，违了要付什么？这里最要紧的一件东西是什么？"
        case .person(let id):
            let name = people.first { $0.id == id }?.name ?? "这个人"
            return "\(name)想要什么？他会怎么对主角？"
        case .step:
            return "接下来这一步会发生什么？这一步结束时，观众心里放不下的是什么？"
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
    var runsTooSmooth: Bool { runsTooSmooth(before: steps.count) }

    /// 第 index 步（从 0 数起）之前的三步是不是都「近了」。重出中间某一步时用。
    func runsTooSmooth(before index: Int) -> Bool {
        let recent = steps.prefix(max(0, index)).suffix(3)
        return recent.count == 3 && recent.allSatisfy { $0.drift == .closer }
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

    /// 这一处观众猜过的走向，换一个时一种都不许用。
    func avoided(for target: StoryJourneyTarget) -> [String] {
        guessed[target.key] ?? []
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
        return order.prefix(index).flatMap { notes(for: $0) }
    }

    /// 作者说过的所有话连成的一段字：核对「来自你说的」用它。
    func authorWords(upTo target: StoryJourneyTarget) -> String {
        (earlierNotes(before: target) + notes(for: target)).map(\.answer).joined(separator: "\n")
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
