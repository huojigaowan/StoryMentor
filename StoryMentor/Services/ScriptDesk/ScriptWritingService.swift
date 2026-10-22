import Foundation

/// 停笔代选's first stage: one way the next few lines could go, said as the
/// directives a writer settles before writing (after DSR's narrative
/// directives): pace, whose feeling moves where, who moves where, and what
/// the audience or a character gets to know. The author picks; nothing is
/// written until then.
nonisolated struct ScriptDirection: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var pacing: String
    var emotion: String
    var blocking: String
    var disclosure: String
    /// 手段: how it moves the scene, kept so later 走向 try another.
    var mechanism: String?
    var cost: String?
}

/// Where 接着写 picks up: after the paragraph at `anchor`, as long as that
/// paragraph still reads `anchorText`.
nonisolated struct ScriptContinuePoint: Equatable, Sendable {
    let episode: Int
    let anchor: Int
    let anchorText: String
    let before: String
    let after: String
    /// The outline beat the caret's page is in, and the one after it.
    let beat: String?
    let nextBeat: String?
    /// Every beat of the episode's outline row, in order.
    let beats: [String]
    /// Whether the paper writes its action lines with △.
    let marksAction: Bool
}

nonisolated struct ScriptDraftLine: Equatable, Sendable {
    let element: FountainElementType
    let text: String
}

/// The lines 接着写 wrote for the 走向 the author picked, until they go on the paper.
nonisolated struct ScriptDraft: Equatable, Sendable {
    let direction: ScriptDirection
    let lines: [ScriptDraftLine]
}

/// One place 核对这一场 found where the scene and the ledger part ways,
/// on the scene's own words.
nonisolated struct ScriptSceneFinding: Identifiable, Equatable, Sendable {
    nonisolated enum Kind: String, CaseIterable, Sendable {
        /// 一个人说出或照着做了他还不知道的事。
        case knowing
        /// 违背了世界铁律。
        case rule
        /// 人物的位置、服装、伤势、手里的东西或道具的状态对不上。
        case state
        /// 时间先后或因果接不上。
        case time
        /// 用到了前面没交代过的人、物或信息。
        case unset

        var title: String {
            switch self {
            case .knowing: "认知越界"
            case .rule: "违背铁律"
            case .state: "状态对不上"
            case .time: "时间与因果"
            case .unset: "凭空用到"
            }
        }
    }

    let id = UUID()
    let kind: Kind
    let quote: String
    /// The ledger's line it runs against, if it names one.
    let fact: String?
    let why: String
}

/// 核对这一场's result, for the scene it read.
nonisolated struct ScriptSceneCheck: Equatable, Sendable {
    let place: String
    let findings: [ScriptSceneFinding]
}

/// The 正文 desk's writing requests: 接着写 in two stages — three 走向, then
/// the lines of the one picked — and 核对这一场. All are sent only when the
/// author clicks and go through `StoryAITask.instruction`. What comes back
/// is checked by rule before the author sees it.
@MainActor
enum ScriptWritingService {
    static let beforeUTF16 = 6_000
    static let afterUTF16 = 800
    static let movesSent = 30
    static let maximumDirectionField = 60
    static let maximumLines = 14
    static let maximumLine = 80
    static let maximumFindings = 6

    private static let unusable = "模型没给出能用的结果，正文没有改动，可以再试一次。"

    // MARK: 接着写：三个走向

    static func directionsInput(_ point: ScriptContinuePoint, ledger: ScriptLedger, frame: String?,
                                people: [String]) throws -> String {
        try json(context(point, ledger: ledger, frame: frame, people: people).merging([
            "used": ledger.moves.suffix(movesSent).map { move in
                move.mechanism.map { "\(move.title)（\($0)）" } ?? move.title
            },
        ]) { _, new in new })
    }

    static func decodeDirections(_ content: String) throws -> [ScriptDirection] {
        guard let root = object(content), let list = root["directions"] as? [Any] else {
            throw WorkbenchError.message(unusable)
        }
        var found: [ScriptDirection] = []
        for entry in list {
            guard let item = entry as? [String: Any],
                  let title = field(item, "title", 16), !found.contains(where: { $0.title == title }),
                  let pacing = field(item, "pacing", maximumDirectionField),
                  let emotion = field(item, "emotion", maximumDirectionField),
                  let blocking = field(item, "blocking", maximumDirectionField),
                  let disclosure = field(item, "disclosure", maximumDirectionField) else { continue }
            found.append(ScriptDirection(title: title, pacing: pacing, emotion: emotion, blocking: blocking,
                                         disclosure: disclosure, mechanism: field(item, "mechanism", 12),
                                         cost: field(item, "cost", maximumDirectionField)))
            if found.count == 3 { break }
        }
        guard found.count >= 2 else { throw WorkbenchError.message(unusable) }
        return found
    }

    // MARK: 接着写：照走向写

    static func continueInput(_ point: ScriptContinuePoint, direction: ScriptDirection, ledger: ScriptLedger,
                              frame: String?, people: [String]) throws -> String {
        let picked: [String: Any] = [
            "title": direction.title, "pacing": direction.pacing, "emotion": direction.emotion,
            "blocking": direction.blocking, "disclosure": direction.disclosure,
            "mechanism": direction.mechanism ?? NSNull(),
        ]
        return try json(context(point, ledger: ledger, frame: frame, people: people)
            .merging(["direction": picked]) { _, new in new })
    }

    /// The lines, if every one of them may go on the paper: known elements,
    /// one line each, no thought the camera cannot see in an action line, no
    /// one who is not in the cast, nobody dead speaking, no prop the ledger
    /// says is gone, and every speech under a name. One slip and the whole
    /// reply is asked for again (ConWriter's verify-before-commit).
    static func decodeLines(_ content: String, people: [String], ledger: ScriptLedger, episode: Int) throws -> [ScriptDraftLine] {
        guard let root = object(content), let list = root["lines"] as? [Any] else {
            throw WorkbenchError.message(unusable)
        }
        let cast = Set(people + ledger.people.map(\.name))
        let dead = Set(ledger.departed(before: episode).map(\.name))
        let gone = ledger.gone(before: episode).map(\.name)
        var lines: [ScriptDraftLine] = []
        for entry in list {
            guard let item = entry as? [String: Any], let raw = item["element"] as? String,
                  let element = element(raw), var text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            text = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }.joined(separator: " ")
            while let first = text.first, "△▲".contains(first) { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
            guard !text.isEmpty, text.count <= maximumLine else { throw WorkbenchError.message(unusable) }
            switch element {
            case .action, .sceneHeading:
                if element == .action, let word = ScriptLineChecks.innerWord(in: text) {
                    throw WorkbenchError.message("写出来的动作行里有「\(word)」，镜头拍不出；没有上纸，可以再试一次。")
                }
            case .character:
                let name = ScreenplayCueName.name(from: text)
                if !cast.isEmpty, !cast.contains(name) {
                    throw WorkbenchError.message("写出来的戏里多了一个人物「\(name)」；没有上纸，可以再试一次。")
                }
                if dead.contains(name) {
                    throw WorkbenchError.message("账本里「\(name)」已经死了，写出来的戏里他又开口；没有上纸，可以再试一次。")
                }
            case .parenthetical:
                if !text.hasPrefix("（"), !text.hasPrefix("(") { text = "（" + text + "）" }
            case .dialogue:
                guard let last = lines.last, last.element == .character || last.element == .parenthetical else {
                    throw WorkbenchError.message(unusable)
                }
            default:
                break
            }
            if element != .character, let prop = gone.first(where: { text.contains($0) }) {
                throw WorkbenchError.message("账本里「\(prop)」已经没有了，写出来的戏里又用到它；没有上纸，可以再试一次。")
            }
            lines.append(ScriptDraftLine(element: element, text: text))
        }
        // A name or a 括注 with nothing said after it is cut off; drop the tail.
        while let last = lines.last, last.element == .character || last.element == .parenthetical { lines.removeLast() }
        guard lines.count >= 2, lines.count <= maximumLines else { throw WorkbenchError.message(unusable) }
        return lines
    }

    // MARK: 核对这一场

    static func checkInput(_ scene: ScriptLedgerScene, before: String, ledger: ScriptLedger, frame: String?,
                           people: [String]) throws -> String {
        guard !scene.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("这一场还没有正文。")
        }
        guard scene.text.utf16.count <= ScriptDeskService.sceneUTF16 else {
            throw WorkbenchError.message("这一场太长（超过 \(ScriptDeskService.sceneUTF16 / 1000) 千字），先把光标放进较短的一场。")
        }
        return try json([
            "scene": ["place": scene.place, "text": scene.text],
            "before": ScriptDeskService.tail(before, 2_400),
            "ledger": ScriptDeskService.summary(of: ledger),
            "knowing": ledger.knowing(among: people),
            "frame": frame ?? NSNull(),
            "people": people,
        ])
    }

    /// The findings whose words are in the scene; the rest are dropped.
    static func decodeCheck(_ content: String, scene: String) throws -> [ScriptSceneFinding] {
        guard let root = object(content), let list = root["findings"] as? [Any] else {
            throw WorkbenchError.message("模型没给出能用的结果，账本和正文都没有改动，可以再试一次。")
        }
        let source = ScriptDeskService.squeezed(scene)
        var found: [ScriptSceneFinding] = []
        for entry in list {
            guard let item = entry as? [String: Any],
                  let kind = (item["kind"] as? String).flatMap(ScriptSceneFinding.Kind.init(rawValue:)),
                  let quote = (item["quote"] as? String).map(ScriptDeskService.unquoted), !quote.isEmpty,
                  quote.count <= ScriptDeskService.maximumQuote, source.contains(ScriptDeskService.squeezed(quote)),
                  let why = field(item, "why", 90),
                  !found.contains(where: { $0.quote == quote && $0.kind == kind }) else { continue }
            found.append(ScriptSceneFinding(kind: kind, quote: quote, fact: field(item, "fact", 90), why: why))
            if found.count == maximumFindings { break }
        }
        return found
    }

    // MARK: Shared

    /// What both stages of 接着写 read: the paper around the caret, the beat,
    /// the ledger with its locked rules first, and PICTURE's explicit lines of
    /// who does and does not know each secret.
    private static func context(_ point: ScriptContinuePoint, ledger: ScriptLedger, frame: String?,
                                people: [String]) -> [String: Any] {
        [
            "episode": point.episode,
            "before": ScriptDeskService.tail(point.before, beforeUTF16),
            "after": ScriptDeskService.head(point.after, afterUTF16),
            "beat": point.beat ?? NSNull(),
            "nextBeat": point.nextBeat ?? NSNull(),
            "episodeBeats": point.beats,
            "frame": frame ?? NSNull(),
            "people": people,
            "ledger": ScriptDeskService.summary(of: ledger),
            "knowing": ledger.knowing(among: people),
        ]
    }

    private static func element(_ raw: String) -> FountainElementType? {
        switch raw.trimmingCharacters(in: .whitespaces).lowercased() {
        case "scene", "sceneheading", "heading": .sceneHeading
        case "action": .action
        case "character", "cue": .character
        case "parenthetical": .parenthetical
        case "dialogue": .dialogue
        case "transition": .transition
        default: nil
        }
    }

    private static func object(_ content: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(GeminiWebBridge.normalizedJSON(content).utf8))) as? [String: Any]
    }

    private static func field(_ item: [String: Any], _ key: String, _ limit: Int) -> String? {
        guard let value = (item[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value.count <= limit ? value : String(value.prefix(limit))
    }

    private static func json(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}
