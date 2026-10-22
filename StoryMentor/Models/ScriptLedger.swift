import Foundation

/// 活体账本：where each person is, what they wear and hold, how they are,
/// what became of each prop, who knows each secret, the world's rules (the
/// author may lock one) and the setups still waiting for a payoff — as of the
/// scenes the author has brought it up to. 「更新账本」 reads a scene and gives changes, each with
/// the words it stands on; the author can change any line by hand. Saved in
/// the project folder as `script-ledger/ledger.json`.
nonisolated struct ScriptLedger: Codable, Equatable, Sendable {
    /// Where a line of the ledger was last changed: the scene and the words.
    nonisolated struct Place: Codable, Equatable, Hashable, Sendable {
        var episode: Int
        var scene: Int
        var quote: String

        var label: String { scene > 0 ? "第\(episode)集第\(scene)场" : "第\(episode)集开场前" }
    }

    nonisolated struct Note: Codable, Equatable, Sendable {
        var text: String
        var at: Place?
    }

    nonisolated struct Person: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var name: String
        var whereabouts: Note?
        var outfit: Note?
        var holding: [String] = []
        /// 状态：伤势、病、被困……
        var condition: Note?
        /// Where they died, if they did. A cue with their name after it is 穿帮.
        var diedAt: Place?
    }

    nonisolated enum PropState: String, Codable, CaseIterable, Sendable {
        case inPlay, destroyed, lost

        var title: String {
            switch self {
            case .inPlay: "在用"
            case .destroyed: "损毁"
            case .lost: "遗失"
            }
        }

        var isGone: Bool { self != .inPlay }
    }

    nonisolated struct Prop: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var name: String
        var state: PropState = .inPlay
        var holder: String?
        var note: String?
        var at: Place?
    }

    nonisolated struct Secret: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var text: String
        var knownBy: [String] = []
        var at: Place?
    }

    /// 世界铁律：a rule of the story's world. A locked one is the author's:
    /// it goes first in every request that writes or checks the 正文.
    nonisolated struct Rule: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var text: String
        var locked = false
        var at: Place?
    }

    /// 伏笔：something planted that the audience will expect to come back.
    nonisolated struct Setup: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var text: String
        var at: Place?
        /// Where it came back; nil while it is still open.
        var paidAt: Place?
    }

    /// One change read from a scene. `kind` is whereabouts, outfit, takes,
    /// drops, prop, secret, condition, rule, setup or payoff; `quote` is the
    /// scene's own words.
    nonisolated struct Change: Codable, Equatable, Sendable {
        var kind: String
        var who: String?
        var what: String?
        var value: String?
        var state: String?
        var knownBy: [String]?
        var quote: String
    }

    /// A prop gone before the paper being checked, as the line checks need it.
    nonisolated struct GoneProp: Equatable, Sendable {
        let name: String
        let state: String
        let place: String
        let quote: String
        /// Gone in the episode on the paper: only lines after `quote` count.
        let sameEpisode: Bool
    }

    /// A person dead before the paper being checked.
    nonisolated struct Departed: Equatable, Sendable {
        let name: String
        let place: String
        let quote: String
        let sameEpisode: Bool
    }

    /// 走向 the author took with 接着写, so later ones try another means.
    nonisolated struct Move: Codable, Equatable, Sendable {
        var episode: Int
        var title: String
        var mechanism: String?
    }

    var schemaVersion = 1
    var people: [Person] = []
    var props: [Prop] = []
    var secrets: [Secret] = []
    var rules: [Rule] = []
    var setups: [Setup] = []
    var moves: [Move] = []

    init() {}

    // Files written before rules, setups and moves read as having none.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        people = try container.decodeIfPresent([Person].self, forKey: .people) ?? []
        props = try container.decodeIfPresent([Prop].self, forKey: .props) ?? []
        secrets = try container.decodeIfPresent([Secret].self, forKey: .secrets) ?? []
        rules = try container.decodeIfPresent([Rule].self, forKey: .rules) ?? []
        setups = try container.decodeIfPresent([Setup].self, forKey: .setups) ?? []
        moves = try container.decodeIfPresent([Move].self, forKey: .moves) ?? []
    }

    var isEmpty: Bool { people.isEmpty && props.isEmpty && secrets.isEmpty && rules.isEmpty && setups.isEmpty }

    var openSetups: [Setup] { setups.filter { $0.paidAt == nil } }

    /// People who died in this episode or before it.
    func departed(before episode: Int) -> [Departed] {
        people.compactMap { person in
            guard let at = person.diedAt, at.episode <= episode else { return nil }
            return Departed(name: person.name, place: at.label, quote: at.quote, sameEpisode: at.episode == episode)
        }
    }

    /// PICTURE's explicit lack of knowledge: for each person, the secrets
    /// they know and, said outright, the ones they do not.
    func knowing(among names: [String]) -> [String] {
        guard !secrets.isEmpty else { return [] }
        var everyone = people.map(\.name)
        for name in names where !everyone.contains(name) { everyone.append(name) }
        return everyone.compactMap { name in
            let known = secrets.filter { $0.knownBy.contains(name) }.map { "「\($0.text)」" }
            let unknown = secrets.filter { !$0.knownBy.contains(name) }.map { "「\($0.text)」" }
            var parts: [String] = []
            if !known.isEmpty { parts.append("知道" + known.joined(separator: "、")) }
            if !unknown.isEmpty { parts.append("不知道" + unknown.joined(separator: "、")) }
            return parts.isEmpty ? nil : name + "：" + parts.joined(separator: "；")
        }
    }

    /// Props destroyed or lost in this episode or before it.
    func gone(before episode: Int) -> [GoneProp] {
        props.compactMap { prop in
            guard prop.state.isGone, let at = prop.at, at.episode <= episode else { return nil }
            return GoneProp(name: prop.name, state: prop.state.title, place: at.label, quote: at.quote,
                            sameEpisode: at.episode == episode)
        }
    }

    /// The changes, applied in order. Returns one line for each change used,
    /// for the author to read what this update did.
    @discardableResult
    mutating func apply(_ changes: [Change], at place: (episode: Int, scene: Int)) -> [String] {
        var said: [String] = []
        for change in changes {
            let here = Place(episode: place.episode, scene: place.scene, quote: change.quote)
            let who = change.who?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let what = change.what?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let value = change.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            switch change.kind {
            case "whereabouts" where !who.isEmpty && !value.isEmpty:
                people[person(who)].whereabouts = Note(text: value, at: here)
                said.append("\(who) 在 \(value)")
            case "outfit" where !who.isEmpty && !value.isEmpty:
                people[person(who)].outfit = Note(text: value, at: here)
                said.append("\(who) 穿着 \(value)")
            case "takes" where !who.isEmpty && !what.isEmpty:
                for index in people.indices { people[index].holding.removeAll { $0 == what } }
                people[person(who)].holding.append(what)
                let index = prop(what)
                props[index].holder = who
                props[index].state = .inPlay
                props[index].at = here
                said.append("\(who) 拿着 \(what)")
            case "drops" where !who.isEmpty && !what.isEmpty:
                people[person(who)].holding.removeAll { $0 == what }
                let index = prop(what)
                if props[index].holder == who { props[index].holder = nil }
                props[index].at = here
                if !value.isEmpty { props[index].note = value }
                said.append("\(who) 放下 \(what)")
            case "prop" where !what.isEmpty:
                let index = prop(what)
                if let state = change.state.flatMap(PropState.init(rawValue:)) {
                    props[index].state = state
                    if state.isGone {
                        props[index].holder = nil
                        for owner in people.indices { people[owner].holding.removeAll { $0 == what } }
                    }
                }
                if !value.isEmpty { props[index].note = value }
                props[index].at = here
                said.append("\(what)：\(props[index].state.title)" + (value.isEmpty ? "" : "，\(value)"))
            case "secret" where !value.isEmpty:
                let knowers = (change.knownBy ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if let index = secrets.firstIndex(where: { $0.text == value }) {
                    for name in knowers where !secrets[index].knownBy.contains(name) { secrets[index].knownBy.append(name) }
                    secrets[index].at = here
                } else {
                    secrets.append(Secret(text: value, knownBy: knowers, at: here))
                }
                for name in knowers { _ = person(name) }
                said.append("「\(value)」" + (knowers.isEmpty ? "" : "：\(knowers.joined(separator: "、")) 知道"))
            case "condition" where !who.isEmpty && !value.isEmpty:
                let index = person(who)
                people[index].condition = Note(text: value, at: here)
                if change.state == "dead" { people[index].diedAt = here }
                said.append("\(who)：\(value)")
            case "rule" where !value.isEmpty:
                if !rules.contains(where: { $0.text == value }) { rules.append(Rule(text: value, at: here)) }
                said.append("铁律：\(value)")
            case "setup" where !value.isEmpty:
                if !setups.contains(where: { $0.text == value }) { setups.append(Setup(text: value, at: here)) }
                said.append("埋下：\(value)")
            case "payoff" where !value.isEmpty:
                guard let index = setups.firstIndex(where: { $0.paidAt == nil && Self.same($0.text, value) }) else { continue }
                setups[index].paidAt = here
                said.append("回收：\(setups[index].text)")
            default:
                continue
            }
        }
        return said
    }

    /// A payoff names its setup in the ledger's words, or nearly.
    private static func same(_ setup: String, _ named: String) -> Bool {
        let a = ScriptDeskService.squeezed(setup)
        let b = ScriptDeskService.squeezed(named)
        return a == b || (b.count >= 4 && a.contains(b)) || (a.count >= 4 && b.contains(a))
    }

    /// The index of the person with this name, added when there is none.
    private mutating func person(_ name: String) -> Int {
        if let index = people.firstIndex(where: { $0.name == name }) { return index }
        people.append(Person(name: name))
        return people.count - 1
    }

    private mutating func prop(_ name: String) -> Int {
        if let index = props.firstIndex(where: { $0.name == name }) { return index }
        props.append(Prop(name: name))
        return props.count - 1
    }
}
