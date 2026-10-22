import Foundation

/// 共创 on the 节拍板: the author gives a line (or nothing) and picks; the
/// model gives five options. A picked option becomes a card on the board —
/// the author's choice, so later requests read it as the design — a picked
/// 作品框架 becomes the frame, and picked beats go on an episode's outline.
nonisolated enum BoardIdeaKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case frame, direction, character, twist, beats
    /// 从结局倒推: from an ending card, the chain of things that must happen
    /// first, each the cause the one after it needs (DraMaze's backward
    /// dependency tree).
    case backward
    /// 按理论看结构: five places on the board a chosen theory would point at,
    /// each with one way to change it and its cost (Laper's Script Doctor).
    case doctor

    var id: Self { self }

    var title: String {
        switch self {
        case .frame: "作品框架"
        case .direction: "故事方向"
        case .character: "人物"
        case .twist: "冲突与反转"
        case .beats: "分集节拍"
        case .backward: "从结局倒推"
        case .doctor: "按理论看结构"
        }
    }

    var symbol: String {
        switch self {
        case .frame: "square.dashed"
        case .direction: "point.topleft.down.to.point.bottomright.curvepath"
        case .character: "person.2"
        case .twist: "bolt"
        case .beats: "list.number"
        case .backward: "arrow.uturn.backward"
        case .doctor: "stethoscope"
        }
    }

    var task: StoryAITask { self == .beats ? .boardBeats : .boardIdeas }

    /// The author ticks these and places the ones kept, in order.
    var isOrdered: Bool { self == .beats || self == .backward }
}

/// 按理论看结构's lens: one way of reading structure, offered as a reference
/// that may not fit this story.
nonisolated enum BoardDoctorLens: String, Codable, CaseIterable, Identifiable, Sendable {
    case any, aristotle, field, mckee, saveTheCat, heroJourney, truby, mamet

    var id: Self { self }

    var title: String {
        switch self {
        case .any: "随它挑"
        case .aristotle: "亚里士多德"
        case .field: "Syd Field"
        case .mckee: "McKee"
        case .saveTheCat: "Save the Cat"
        case .heroJourney: "英雄之旅"
        case .truby: "Truby"
        case .mamet: "Mamet"
        }
    }

    /// What it looks at, as the request says it.
    var brief: String {
        switch self {
        case .any: "从下面几种里挑最能照出这块板的问题的一种，在 lens 字段写明用的是哪一种：亚里士多德、Syd Field、McKee、Save the Cat、英雄之旅、Truby、Mamet"
        case .aristotle: "亚里士多德：动作、突转、发现、因果链与情节的整一"
        case .field: "Syd Field：三幕的承重点——第一、第二情节点与中点"
        case .mckee: "McKee：每场戏的价值正负转换、期望与结果的落差、序列的升级"
        case .saveTheCat: "Save the Cat：十五个节拍的位置与功能"
        case .heroJourney: "英雄之旅：召唤、抗拒、跨越门槛、磨难、蜕变与归来"
        case .truby: "Truby：外在欲望、内在需求、道德弱点、对手的建构与自我发现"
        case .mamet: "Mamet：戏剧动作——人物此刻要什么、用什么策略、潜台词与对白里的追逐"
        }
    }
}

nonisolated struct BoardIdeaOption: Codable, Equatable, Identifiable, Sendable {
    nonisolated enum Status: String, Codable, Sendable { case chosen, rejected }

    var id = UUID()
    var title: String
    var text: String
    /// What picking it costs: the scenes it needs later, the setup it needs before.
    var cost: String?
    /// For a 作品框架.
    var genre: String?
    var world: String?
    var episodes: Int?
    var lengthMin: Int?
    var lengthMax: Int?
    var unit: String?
    var status: Status?
    /// The card it became, while that card is on the board.
    var cardID: UUID?
    /// 手段: how it moves the story (误会、偷听、物证……). Picked ones go with
    /// later requests so they try another (DraMaze's trope memory).
    var mechanism: String?
    /// 按理论看结构: the title of the board card it is about, checked to be on the board.
    var card: String?
    /// 按理论看结构: one way to change it.
    var fix: String?
    /// 从结局倒推: the latest episode it has to be planted in.
    var plantBy: Int?

    var frame: WorkFrame? {
        guard let genre, !genre.isEmpty else { return nil }
        return WorkFrame(genre: genre, world: world ?? "", episodeCount: episodes,
                         unit: unit.flatMap(WorkFrame.Unit.init(rawValue:)) ?? .characters,
                         lengthMin: lengthMin, lengthMax: lengthMax ?? lengthMin)
    }

    var cardBody: String {
        [text, fix.map { "可以这样改：" + $0 }, plantBy.map { "最晚埋在第\($0)集" }, cost.map { "代价：" + $0 }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

nonisolated struct BoardIdeaRound: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var createdAt = Date()
    var kind: BoardIdeaKind
    var prompt: String
    var focusID: UUID?
    var focusTitle: String?
    var episode: Int?
    var options: [BoardIdeaOption]
    var lens: BoardDoctorLens?

    var heading: String {
        var parts = [kind == .beats ? "第\(episode ?? 1)集节拍" : kind.title]
        if let lens, lens != .any { parts.append("按 " + lens.title) }
        if let focusTitle { parts.append("围绕「\(focusTitle)」") }
        if !prompt.isEmpty { parts.append(prompt) }
        return parts.joined(separator: " · ")
    }
}

extension BoardDoctorLens {
    /// A card title as the model may quote it: without 「」 or quotes.
    nonisolated static func cardTitle(_ raw: String) -> String {
        raw.trimmingCharacters(in: CharacterSet(charactersIn: "「」“”\"'『』 \n"))
    }
}

/// What one 共创 request sends.
nonisolated struct BoardIdeasRequest: Sendable {
    var kind: BoardIdeaKind
    var prompt: String
    var board: BoardGlanceBoard
    var focus: BoardPushbackSubject.Card?
    var episode: Int?
    /// Cards already on that episode's outline, in order.
    var outline: [String] = []
    /// Other episodes' outlines, one line each: 第2集：A / B / C.
    var otherEpisodes: [String] = []
    var episodeCount: Int?
    var chosen: [String] = []
    var rejected: [String] = []
    /// 按理论看结构's lens.
    var lens: BoardDoctorLens?
    /// 手段 already in the story: those of the options the author picked.
    var usedMechanisms: [String] = []
}

@MainActor
enum BoardIdeasService {
    static let cardsUTF16 = 30_000
    static let optionCount = 5
    static let maximumTitle = 24
    static let maximumText = 240
    static let maximumCost = 90
    static let historySent = 40

    private static let unusable = "模型没给出能用的方案，节拍板没有改动，可以再要一次。"

    static func prepare(_ request: BoardIdeasRequest) throws -> String {
        let prompt = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if request.kind != .frame, prompt.isEmpty, request.focus == nil, request.board.isBlank, request.board.frame == nil {
            throw WorkbenchError.message("板上还是空的：先要一个「作品框架」，或者给一句提示。")
        }
        if request.kind == .beats, request.board.frame == nil, request.board.isBlank {
            throw WorkbenchError.message("排节拍前先选一个作品框架和故事方向，AI 才知道这一集在讲什么。")
        }
        if request.kind == .backward, request.focus == nil, prompt.isEmpty {
            throw WorkbenchError.message("先选中一张结局或高潮的卡，或在提示里写下结局，才能倒推。")
        }
        if request.kind == .doctor, request.board.cards.isEmpty {
            throw WorkbenchError.message("板上还没有卡：先排几张，才有结构可看。")
        }
        var cards: [[String: Any]] = []
        var used = 0
        for card in request.board.cards where card.id != request.focus?.id {
            let cost = card.title.utf16.count + card.text.utf16.count
            var entry: [String: Any] = ["title": card.title]
            if used + cost <= cardsUTF16 {
                entry["text"] = card.text
                used += cost
            }
            if let outline = card.outline { entry["outline"] = outline }
            cards.append(entry)
        }
        var input: [String: Any] = [
            "kind": request.kind.rawValue,
            "prompt": prompt,
            "frame": request.board.frame ?? NSNull(),
            "cards": cards,
            "connections": request.board.connections,
            "people": request.board.people,
            "chosen": Array(request.chosen.suffix(historySent)),
            "rejected": Array(request.rejected.suffix(historySent)),
        ]
        if let focus = request.focus { input["focus"] = ["title": focus.title, "text": focus.text] }
        if let episode = request.episode {
            input["episode"] = episode
            input["outline"] = request.outline
            input["otherEpisodes"] = request.otherEpisodes
        }
        if let count = request.episodeCount { input["episodeCount"] = count }
        if request.kind == .doctor { input["lens"] = (request.lens ?? .any).brief }
        if !request.usedMechanisms.isEmpty { input["usedMechanisms"] = Array(request.usedMechanisms.suffix(historySent)) }
        let data = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    static func ask(_ request: BoardIdeasRequest, store: LockedBundleStore, client: any StoryAICompleting,
                    requestID: UUID) async throws -> [BoardIdeaOption] {
        let input = try prepare(request)
        var slip: Error?
        for attempt in 0..<2 {
            let completion = try await client.perform(task: request.kind.task, input: input, store: store, revising: nil,
                                                      context: nil, requestID: attempt == 0 ? requestID : UUID())
            try Task.checkCancellation()
            let titles = request.kind == .doctor ? Set(request.board.cards.map(\.title)) : nil
            do { return try decode(completion.content, kind: request.kind, cardTitles: titles) } catch { slip = error }
        }
        throw slip ?? WorkbenchError.message(unusable)
    }

    /// Options fit to become cards; the rest are dropped. Beats and a
    /// backward chain keep their order. A 按理论看结构 option must name a card
    /// on the board (`cardTitles`), or it is dropped.
    static func decode(_ content: String, kind: BoardIdeaKind, cardTitles: Set<String>? = nil) throws -> [BoardIdeaOption] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(GeminiWebBridge.normalizedJSON(content).utf8)),
              let root = object as? [String: Any],
              let list = (root[kind == .beats ? "beats" : "options"] ?? root["options"]) as? [Any] else {
            throw WorkbenchError.message(unusable)
        }
        func text(_ item: [String: Any], _ key: String, _ limit: Int) -> String? {
            guard let value = (item[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return nil }
            return value.count <= limit ? value : String(value.prefix(limit))
        }
        func number(_ item: [String: Any], _ key: String) -> Int? {
            if let value = item[key] as? Int { return value }
            if let value = item[key] as? Double { return Int(value) }
            return (item[key] as? String).flatMap { Int($0.filter(\.isNumber)) }
        }
        var options: [BoardIdeaOption] = []
        for entry in list {
            guard let item = entry as? [String: Any], let title = text(item, "title", maximumTitle),
                  let body = text(item, "text", maximumText),
                  !options.contains(where: { $0.title == title }) else { continue }
            var option = BoardIdeaOption(title: title, text: body, cost: text(item, "cost", maximumCost))
            if kind == .frame {
                option.genre = text(item, "genre", 40)
                option.world = text(item, "world", 40)
                option.episodes = number(item, "episodes").map { min(max(1, $0), WorkFrame.maximumEpisodes) }
                option.lengthMin = number(item, "lengthMin")
                option.lengthMax = number(item, "lengthMax")
                option.unit = (item["unit"] as? String).flatMap { WorkFrame.Unit(rawValue: $0)?.rawValue }
                guard option.genre != nil else { continue }
            } else {
                option.mechanism = text(item, "mechanism", 12)
            }
            if kind == .doctor {
                guard let named = text(item, "card", 60).map({ BoardDoctorLens.cardTitle($0) }),
                      cardTitles?.contains(named) ?? true else { continue }
                option.card = named
                option.fix = text(item, "fix", 160)
            }
            if kind == .backward { option.plantBy = number(item, "plantBy").map { max(1, $0) } }
            options.append(option)
            if !kind.isOrdered, options.count == optionCount { break }
            if kind == .backward, options.count == 6 { break }
            if options.count == 12 { break }
        }
        guard options.count >= (kind.isOrdered ? 3 : 2) else { throw WorkbenchError.message(unusable) }
        return options
    }
}

/// The project's 共创 rounds, saved as `board-ideas/rounds.json`. One request
/// at a time. A round only adds options; the board changes when the author picks.
@MainActor
@Observable
final class BoardIdeasSession: StrokeRequestOwner {
    nonisolated static let path = "board-ideas/rounds.json"
    nonisolated static let roundsKept = 40

    private static var open: [UUID: BoardIdeasSession] = [:]

    static func shared(for projectID: UUID) -> BoardIdeasSession {
        if let session = open[projectID] { return session }
        let session = BoardIdeasSession(store: try? LockedBundleStore.project(projectID))
        open[projectID] = session
        return session
    }

    /// Oldest first.
    private(set) var rounds: [BoardIdeaRound] = []
    private(set) var sending: BoardIdeaKind?
    private(set) var error: String?
    private(set) var storageProblem: String?
    var isSending: Bool { sending != nil }

    /// Every option the author picked or turned down, by title, for the next request.
    var chosenTitles: [String] { rounds.flatMap(\.options).filter { $0.status == .chosen }.map { $0.title + "：" + $0.text } }
    var rejectedTitles: [String] { rounds.flatMap(\.options).filter { $0.status == .rejected }.map(\.title) }

    @ObservationIgnored private let store: LockedBundleStore?
    @ObservationIgnored private var readOnly = false
    @ObservationIgnored private var requestTask: Task<Void, Never>?
    @ObservationIgnored private var requestID: UUID?

    init(store: LockedBundleStore? = nil) {
        self.store = store
        guard let store, let url = try? store.url(Self.path), FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let saved = try JSONDecoder().decode(Saved.self, from: Data(contentsOf: url))
            guard saved.schemaVersion == 1 else { throw WorkbenchError.message("版本不对") }
            rounds = saved.rounds
        } catch {
            readOnly = true
            storageProblem = "以前的共创记录读不出来，原文件没有动；这次的结果不会保存。"
        }
    }

    func ask(_ base: BoardIdeasRequest, focusTitle: String?, settings: AISettingsStore?,
             client injected: (any StoryAICompleting)? = nil) {
        guard !isSending else { return }
        guard let store else {
            error = "这个项目的文件夹打不开，共创用不了。"
            return
        }
        var request = base
        request.chosen = chosenTitles
        request.usedMechanisms = rounds.flatMap(\.options).filter { $0.status == .chosen }.compactMap(\.mechanism)
        // What was shown and not taken goes along too, so the next five are new.
        request.rejected = rejectedTitles + rounds.suffix(3).filter { $0.kind == base.kind }.flatMap(\.options)
            .filter { $0.status == nil }.map(\.title)
        do { _ = try BoardIdeasService.prepare(request) } catch {
            self.error = error.localizedDescription
            return
        }
        error = nil
        let token = UUID()
        requestID = token
        sending = request.kind
        StoryDigestCoordinator.shared.strokeStarted(self)
        let frozen = request
        requestTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.requestID == token {
                    self.requestID = nil
                    self.requestTask = nil
                    self.sending = nil
                    StoryDigestCoordinator.shared.strokeFinished()
                }
            }
            do {
                let client: any StoryAICompleting
                if let injected { client = injected } else { client = try await Self.client(settings: settings) }
                try Task.checkCancellation()
                let options = try await BoardIdeasService.ask(frozen, store: store, client: client, requestID: token)
                guard self.requestID == token else { return }
                self.rounds.append(BoardIdeaRound(kind: frozen.kind, prompt: frozen.prompt.trimmingCharacters(in: .whitespacesAndNewlines),
                                                  focusID: frozen.focus?.id, focusTitle: frozen.focus.map(BoardPushbackSubject.name),
                                                  episode: frozen.episode, options: options,
                                                  lens: frozen.kind == .doctor ? (frozen.lens ?? .any) : nil))
                if self.rounds.count > Self.roundsKept { self.rounds.removeFirst(self.rounds.count - Self.roundsKept) }
                self.save()
            } catch is CancellationError {
            } catch {
                guard self.requestID == token else { return }
                self.error = error.localizedDescription
            }
        }
    }

    func mark(_ optionID: UUID, _ status: BoardIdeaOption.Status?, cardID: UUID? = nil) {
        for round in rounds.indices {
            guard let index = rounds[round].options.firstIndex(where: { $0.id == optionID }) else { continue }
            rounds[round].options[index].status = status
            rounds[round].options[index].cardID = cardID
            save()
            return
        }
    }

    func clearError() { error = nil }
    func reportError(_ message: String) { error = message }

    func stop() {
        let wasSending = requestID != nil
        requestID = nil
        requestTask?.cancel()
        requestTask = nil
        sending = nil
        if wasSending { StoryDigestCoordinator.shared.strokeFinished() }
    }

    private func save() {
        guard let store, !readOnly else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            try store.write(String(decoding: try encoder.encode(Saved(rounds: rounds)), as: UTF8.self), to: Self.path)
            storageProblem = nil
        } catch {
            storageProblem = "共创记录没能保存：\(error.localizedDescription)"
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
        var rounds: [BoardIdeaRound]
    }
}
