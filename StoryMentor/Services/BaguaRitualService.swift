import Foundation
import Observation

/// 一次八卦周天演算的会话状态。各道工序各自独立成阶段，前一道的成果是后一道的输入；
/// 作者可以只重推某一道，也可以回去改问卦的回答再往下走。
@MainActor
@Observable
final class BaguaRitualSession {
    var stage: BaguaRitualStage = .inquire
    var runningStage: BaguaRitualStage?
    /// 分批推演时正在推哪一批：「第3折推演中」
    var runningNote: String?
    var errorMessage: String?
    /// 当前在八卦上选中的卦位；详情固定显示在右侧，不靠悬停
    var selectedTrigram: BaguaTrigram? = .zhen

    /// 作者起卦前自己写下的这一问：所问何事，先说给人听
    var invocation: String = ""
    var questions: [BaguaRitualQuestion] = []
    var answers: [BaguaRitualAnswer] = []

    var cast: BaguaCast?
    var castSeed: String = ""
    var castAt: Date?

    var oracle: BaguaOracleReading?
    var world: BaguaWorld?
    var personas: [BaguaPersona] = []
    var folds: [BaguaArcFold] = []
    var stagings: [BaguaStagingScene] = []
    var episodeOutlines: [BaguaZhouTianEpisode] = []

    /// 八卦写进计划的账：只改自己写过、作者没动过的
    var adoption = BaguaAdoptionLedger()
    /// 作者改过的全剧收场形态；空着按作品框架（最后一集大收煞）
    var endingOverride: BaguaEndingMode?
    /// 各道工序之前作者说的话：固定几问与追问的回答、自由写的想法。换卦不清。
    var briefs: [BaguaRitualStage: BaguaStageBrief] = [:]
    /// 上一次写入或推演留给作者的话：哪些作者改过没覆盖、哪几集没推出来
    var adoptionNotes: [String] = []

    /// 生旦谱各人在正文里出场的集，只认精确的名字
    var appearances: [String: [Int]] = [:]
    /// 每折之下各集写到哪
    var foldProgress: [Int: [BaguaEpisodeProgress]] = [:]

    @ObservationIgnored var pendingSave: Task<Void, Never>?
    /// 各集正文的哈希与其中出场的人名：正文没变就不重读
    @ObservationIgnored var castingCache: [Int: BaguaCastingIndex.Entry] = [:]

    var lastGeneratedAt: Date?
    var engineTitle: String?

    var isRunning: Bool { runningStage != nil }

    func isComplete(_ stage: BaguaRitualStage) -> Bool {
        switch stage {
        case .inquire: return questions.count >= 5
        case .cast: return cast != nil
        case .oracle: return oracle != nil
        case .world: return world.map { !$0.isEmpty } ?? false
        case .personas: return !personas.isEmpty
        case .arc: return folds.count == BaguaZhouTian.folds.count
        case .staging: return !stagings.isEmpty
        case .episodes: return !episodeOutlines.isEmpty
        }
    }

    /// 能往下走的最远一道
    var furthestReadyStage: BaguaRitualStage {
        var last: BaguaRitualStage = .inquire
        for stage in BaguaRitualStage.allCases where isComplete(stage) {
            last = stage
        }
        return last
    }

    func answer(for question: BaguaRitualQuestion) -> String {
        answers.first { $0.question == question.question }?.answer ?? ""
    }

    func setAnswer(_ text: String, for question: BaguaRitualQuestion) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = answers.firstIndex(where: { $0.question == question.question }) {
            if trimmed.isEmpty {
                answers.remove(at: index)
            } else {
                answers[index].answer = trimmed
            }
        } else if !trimmed.isEmpty {
            answers.append(BaguaRitualAnswer(question: question.question, answer: trimmed))
        }
    }

    func brief(for stage: BaguaRitualStage) -> BaguaStageBrief {
        briefs[stage] ?? BaguaStageBrief()
    }

    func setBriefAnswer(_ text: String, to question: String, for stage: BaguaRitualStage) {
        var brief = brief(for: stage)
        brief.setAnswer(text, to: question)
        briefs[stage] = brief
    }

    func setBriefNote(_ text: String, for stage: BaguaRitualStage) {
        var brief = brief(for: stage)
        brief.note = text
        briefs[stage] = brief
    }

    /// AI 新问的几问：答过的旧追问留着（作者的回答连着它），没答的换成新的。
    func addBriefQuestions(_ questions: [BaguaRitualQuestion], for stage: BaguaRitualStage) {
        var brief = brief(for: stage)
        let kept = brief.questions.filter { !brief.answer(to: $0.question).isEmpty }
        let fresh = questions.filter { question in !kept.contains { $0.question == question.question } }
        brief.questions = kept + fresh
        briefs[stage] = brief
    }

    /// 起卦：以所问之事为种（所问何事与五问的回答），同一问同一卦；换种子即换一卦。
    /// 模型推的成果随新卦清掉，作者亲手改过的条目留着，下一道重推时原样传回。
    func castHexagram(salt: Int = 0) {
        let seed = BaguaRitualService.seed(invocation: invocation, answers: answers, salt: salt)
        castSeed = seed
        castAt = Date()
        cast = BaguaDivination.cast(seed: seed, castAt: castAt ?? Date())
        oracle = nil
        world = world?.authorEdited
        if world?.isEmpty == true { world = nil }
        personas = personas.filter(\.isAuthorEdited)
        folds = folds.filter(\.isAuthorEdited)
        stagings = []
        episodeOutlines = episodeOutlines.filter(\.isAuthorEdited)
    }

    /// 清空这一次演算。账本留着：计划里八卦写过的卡还在，下次写入时原地更新，不重复建卡。
    func reset() {
        stage = .inquire
        runningStage = nil
        runningNote = nil
        errorMessage = nil
        invocation = ""
        questions = []
        answers = []
        cast = nil
        castSeed = ""
        castAt = nil
        oracle = nil
        world = nil
        personas = []
        folds = []
        stagings = []
        episodeOutlines = []
        endingOverride = nil
        briefs = [:]
        adoptionNotes = []
        lastGeneratedAt = nil
        engineTitle = nil
    }

    /// 读回一次旧演算
    func apply(_ record: BaguaRitualRecord) {
        invocation = record.invocation
        castSeed = record.seed
        answers = record.answers
        cast = record.cast
        castAt = record.cast?.castAt
        oracle = record.oracle
        world = record.world
        personas = record.personas
        folds = record.folds
        stagings = record.stagings
        episodeOutlines = record.episodeOutlines
        adoption = record.adoption ?? BaguaAdoptionLedger()
        endingOverride = record.endingOverride
        var briefs: [BaguaRitualStage: BaguaStageBrief] = [:]
        for (key, brief) in record.briefs ?? [:] {
            if let stage = BaguaRitualStage(key: key) { briefs[stage] = brief }
        }
        self.briefs = briefs
        lastGeneratedAt = record.updatedAt
        stage = furthestReadyStage
    }

    /// 存档用
    var record: BaguaRitualRecord {
        BaguaRitualRecord(
            invocation: invocation,
            seed: castSeed,
            cast: cast,
            answers: answers,
            oracle: oracle,
            world: world,
            personas: personas,
            folds: folds,
            stagings: stagings,
            episodeOutlines: episodeOutlines,
            adoption: adoption,
            endingOverride: endingOverride,
            briefs: briefsRecord
        )
    }

    /// 存档里的作者的话：作者一个字没说、也没有追问的工序不存
    private var briefsRecord: [String: BaguaStageBrief]? {
        var stored: [String: BaguaStageBrief] = [:]
        for (stage, brief) in briefs where !brief.isEmpty || !brief.questions.isEmpty {
            stored[stage.key] = brief
        }
        return stored.isEmpty ? nil : stored
    }
}

/// 一集写到哪：没字、动笔、到篇幅。阈值用作品框架的每集篇幅下限，与进度一致。
nonisolated struct BaguaEpisodeProgress: Equatable, Sendable, Identifiable {
    nonisolated enum Level: Int, Sendable { case empty, started, reached }
    var episode: Int
    var level: Level
    var id: Int { episode }

    static func level(measured: Double, minimum: Int?) -> Level {
        guard measured > 0 else { return .empty }
        guard let minimum, minimum > 0 else { return .started }
        return measured >= Double(minimum) ? .reached : .started
    }
}

/// 八卦周天演算的取数与解析。卦象一律由程序算定，模型只做读象落戏。
@MainActor
enum BaguaRitualService {
    struct CardBrief: Encodable, Sendable {
        var title: String
        var text: String
    }

    // MARK: - 种子与卦象

    /// 同一问同一卦：种子由作者所问之事与五问的回答拼成，salt 变了才另起一卦。
    /// 一句话不入种：改一句话不会换卦，旧存档的卦线已经存下，也不受影响。
    static func seed(invocation: String = "", answers: [BaguaRitualAnswer], salt: Int = 0) -> String {
        var parts: [String] = []
        let asked = invocation.trimmingCharacters(in: .whitespacesAndNewlines)
        if !asked.isEmpty { parts.append(asked) }
        for answer in answers {
            parts.append(answer.question.trimmingCharacters(in: .whitespacesAndNewlines))
            parts.append(answer.answer.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if salt != 0 { parts.append("salt:\(salt)") }
        if parts.isEmpty { parts = ["未问之事"] }
        return parts.joined(separator: "｜")
    }

    static func castDescription(_ cast: BaguaCast) -> [String: Any] {
        func describe(_ hexagram: BaguaHexagram) -> [String: Any] {
            [
                "卦名": hexagram.fullName,
                "上下卦": "上\(hexagram.upper.rawValue)下\(hexagram.lower.rawValue)",
                "序": hexagram.ordinal,
                "大象": BaguaDaXiang.line(for: hexagram) ?? ""
            ]
        }
        let lines = cast.lines.enumerated().map { index, line -> String in
            "第\(index + 1)爻：\(cast.primaryLineName(index + 1))，\(line.title)（\(line.rawValue)）"
        }
        let governing = cast.governing
        var main: [String: Any] = [
            "占": governing.focus.rawValue,
            "所占之爻": governing.lines,
            "说明": governing.summary
        ]
        if let line = governing.mainLine { main["以何爻为主"] = line }
        var opposite = describe(cast.opposite)
        opposite["立场"] = "六爻皆反：立场完全相反的一方，忌神一方与对立的势力从这里取象"
        return [
            "本卦": describe(cast.primary),
            "变卦": describe(cast.relating),
            "互卦": describe(cast.nuclear),
            "错卦": opposite,
            "综卦": describe(cast.reversedHexagram),
            "六爻": lines,
            "动爻": cast.movingLines,
            "主爻": main,
            "动爻落折": movingFolds(cast),
            "结构": cast.structuralNotes
        ]
    }

    /// 「第2爻（九二）动 → 第2折（巽）」
    static func movingFolds(_ cast: BaguaCast) -> [String] {
        cast.movingLines.compactMap { line in
            BaguaZhouTian.fold(forMovingLine: line).map { fold in
                "第\(line)爻（\(cast.primaryLineName(line))）动 → 第\(fold)折（\(BaguaZhouTian.order[fold - 1].rawValue)）"
            }
        }
    }

    /// 八折的卦、节气、消息卦、火候与戏理；有卦时附上每折的定象。
    static func foldDescriptions(cast: BaguaCast? = nil) -> [[String: Any]] {
        let anchors = cast.map(BaguaZhouTian.anchors(for:)) ?? [:]
        return BaguaZhouTian.folds.map { fold in
            var entry: [String: Any] = [
                "index": fold.index,
                "trigramRaw": fold.trigram.rawValue,
                "monthBranch": fold.monthBranch,
                "solarTerm": fold.solarTerm,
                "messageHexagram": fold.messageHexagram,
                "firePhase": fold.firePhase,
                "dramaticFunction": fold.dramaticFunction
            ]
            if let notes = anchors[fold.index], !notes.isEmpty { entry["anchors"] = notes }
            return entry
        }
    }

    /// 八卦对用神的六亲位，程序按五行算定；用神卦未定时为空。
    static func relationTable(_ oracle: BaguaOracleReading) -> [[String: String]] {
        guard let yong = BaguaTrigram(rawValue: oracle.yongShenTrigramRaw) else { return [] }
        let yongShen = BaguaYongShen(trigram: yong, subject: "", fear: "", support: "")
        return BaguaZhouTian.order.map { trigram in
            [
                "trigramRaw": trigram.rawValue,
                "五行": trigram.wuXing.rawValue,
                "relation": trigram == yong ? "用神（主角在此卦）或比肩" : yongShen.relation(of: trigram)
            ]
        }
    }

    private static func encode(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    /// 作者的卡：不含一句话（另有 premise 一栏）与八卦自己写进计划的卡。
    static func cards(from plan: ScreenplayStoryPlan, excluding beatIDs: Set<UUID> = []) -> [CardBrief] {
        plan.beats
            .filter { !$0.isPremise && !beatIDs.contains($0.id) }
            .map { beat in
                CardBrief(
                    title: beat.title.trimmingCharacters(in: .whitespacesAndNewlines),
                    text: beat.body.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
            .filter { !$0.title.isEmpty || !$0.text.isEmpty }
    }

    private static func cardsJSON(_ plan: ScreenplayStoryPlan, excluding: Set<UUID>) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(cards(from: plan, excluding: excluding)))
    }

    private static func answersJSON(_ answers: [BaguaRitualAnswer]) -> [[String: Any]] {
        answers.map { ["question": $0.question, "answer": $0.answer] }
    }

    private static func oracleJSON(_ oracle: BaguaOracleReading) -> [String: Any] {
        [
            "image": oracle.image,
            "yongShenTrigram": oracle.yongShenTrigramRaw,
            "yongShen": oracle.yongShen,
            "jiShen": oracle.jiShen,
            "yuanShen": oracle.yuanShen,
            "mainBrain": oracle.mainBrain,
            "yangCore": oracle.yangCore,
            "yinCore": oracle.yinCore,
            "coreTension": oracle.coreTension,
            "shiWei": oracle.shiWei,
            "verdict": oracle.verdict
        ]
    }

    private static func personaJSON(_ persona: BaguaPersona) -> [String: Any] {
        [
            "name": persona.name,
            "trigramRaw": persona.trigramRaw,
            "wuXing": persona.wuXing.rawValue,
            "relation": persona.relation,
            "role": persona.role,
            "desire": persona.desire,
            "cost": persona.cost,
            "tieToMain": persona.tieToMain
        ]
    }

    private static func foldJSON(_ fold: BaguaArcFold) -> [String: Any] {
        [
            "index": fold.index,
            "trigramRaw": fold.trigramRaw,
            "title": fold.title,
            "guanMu": fold.guanMu,
            "action": fold.action,
            "reversal": fold.reversal
        ]
    }

    private static func stagingJSON(_ scene: BaguaStagingScene) -> [String: Any] {
        [
            "foldIndex": scene.foldIndex,
            "episodeRange": scene.episodeRange,
            "title": scene.title,
            "hook": scene.hook,
            "cliffhanger": scene.cliffhanger
        ]
    }

    private static func episodeJSON(_ episode: BaguaZhouTianEpisode) -> [String: Any] {
        [
            "episode": episode.episode,
            "folds": episode.foldLabel,
            "title": episode.title,
            "situation": episode.situation,
            "conflict": episode.conflict,
            "cliffhanger": episode.cliffhanger
        ]
    }

    private static func bondsJSON(_ personas: [BaguaPersona]) -> [[String: Any]] {
        BaguaPersonaBond.web(of: personas).map {
            ["from": $0.from, "to": $0.to, "relation": $0.relation, "text": $0.text]
        }
    }

    static func worldJSON(_ world: BaguaWorld?) -> [String: Any] {
        guard let world, !world.isEmpty else { return [:] }
        return [
            "currents": world.currents,
            "deadline": world.deadline,
            "timeline": world.timeline.sorted { $0.foldIndex < $1.foldIndex }
                .map { ["foldIndex": $0.foldIndex, "moment": $0.moment] as [String: Any] },
            "places": world.places.map { ["name": $0.name, "trigramRaw": $0.trigramRaw, "detail": $0.detail] },
            "props": world.props.map { ["name": $0.name, "place": $0.place, "detail": $0.detail] },
            "rules": world.rules.map { ["rule": $0.rule, "price": $0.price] },
            "factions": world.factions.map { ["name": $0.name, "trigramRaw": $0.trigramRaw, "stance": $0.stance] }
        ]
    }

    private static func endingJSON(_ mode: BaguaEndingMode) -> [String: Any] {
        ["mode": mode.title, "rule": mode.rule]
    }

    /// 作者在各道工序之前说的话：从解卦起到这一道为止。这一道的标 current，前面各道说的仍然算数。
    static func briefsJSON(_ briefs: [BaguaRitualStage: BaguaStageBrief],
                           upTo stage: BaguaRitualStage) -> [[String: Any]] {
        BaguaRitualStage.allCases
            .filter { $0.asksAuthorFirst && $0.rawValue <= stage.rawValue }
            .compactMap { asked -> [String: Any]? in
                guard let brief = briefs[asked], !brief.isEmpty else { return nil }
                var entry: [String: Any] = ["stage": asked.title, "current": asked == stage]
                let note = brief.note.trimmingCharacters(in: .whitespacesAndNewlines)
                if !note.isEmpty { entry["note"] = note }
                let answers = brief.answers.compactMap { answer -> [String: Any]? in
                    let text = answer.answer.trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : ["question": answer.question, "answer": text]
                }
                if !answers.isEmpty { entry["answers"] = answers }
                return entry
            }
    }

    /// 有作者的话才放进输入
    private static func addBriefs(_ briefs: [BaguaRitualStage: BaguaStageBrief], upTo stage: BaguaRitualStage,
                                  to payload: inout [String: Any]) {
        let authored = briefsJSON(briefs, upTo: stage)
        if !authored.isEmpty { payload["authorBriefs"] = authored }
    }

    private static func call(_ task: StoryAITask, _ payload: [String: Any], store: LockedBundleStore,
                             client: any StoryAICompleting) async throws -> String {
        try await client.perform(task: task, input: try encode(payload), store: store, revising: nil).content
    }

    // MARK: - 一、问卦

    static func inquire(
        plan: ScreenplayStoryPlan,
        frame: String?,
        invocation: String,
        previous: [BaguaRitualAnswer],
        excluding: Set<UUID> = [],
        store: LockedBundleStore,
        client: any StoryAICompleting
    ) async throws -> [BaguaRitualQuestion] {
        let payload: [String: Any] = [
            "invocation": invocation,
            "premise": plan.premiseText ?? "",
            "frame": frame ?? "",
            "cards": try cardsJSON(plan, excluding: excluding),
            "answers": answersJSON(previous)
        ]
        return try parseQuestions(from: try await call(.baguaInquiry, payload, store: store, client: client))
    }

    // MARK: - 工序之前问作者

    /// 下一道工序推演之前，按目前推出的卦象问作者两三问：只问创意、情感与取舍，结构与常识模型自己担。
    static func askBeforeStage(
        _ stage: BaguaRitualStage,
        cast: BaguaCast,
        oracle: BaguaOracleReading?,
        world: BaguaWorld?,
        personas: [BaguaPersona],
        folds: [BaguaArcFold],
        briefs: [BaguaRitualStage: BaguaStageBrief],
        plan: ScreenplayStoryPlan,
        frame: String?,
        invocation: String,
        answers: [BaguaRitualAnswer],
        excluding: Set<UUID> = [],
        store: LockedBundleStore,
        client: any StoryAICompleting
    ) async throws -> [BaguaRitualQuestion] {
        var payload: [String: Any] = [
            "stage": stage.title,
            "stageTask": stage.subtitle + "。" + stage.briefIntro,
            "fixedQuestions": stage.briefQuestions.map(\.question),
            "cast": castDescription(cast),
            "invocation": invocation,
            "answers": answersJSON(answers),
            "premise": plan.premiseText ?? "",
            "frame": frame ?? "",
            "cards": try cardsJSON(plan, excluding: excluding)
        ]
        if let oracle { payload["oracle"] = oracleJSON(oracle) }
        let worldEntry = worldJSON(world)
        if !worldEntry.isEmpty { payload["world"] = worldEntry }
        if !personas.isEmpty { payload["personas"] = personas.map(personaJSON) }
        if !folds.isEmpty { payload["folds"] = folds.map(foldJSON) }
        addBriefs(briefs, upTo: stage, to: &payload)
        // 上次问过的：再问时往前一层，不复读
        let asked = briefs[stage]?.questions.map(\.question) ?? []
        if !asked.isEmpty { payload["asked"] = asked }
        return try parseQuestions(from: try await call(.baguaStageAsk, payload, store: store, client: client),
                                  limit: 3, failure: "模型这次没有问出可用的问题，可以再问一次，或直接写下你的想法。")
    }

    // MARK: - 二、解卦

    static func readOracle(
        cast: BaguaCast,
        plan: ScreenplayStoryPlan,
        frame: String?,
        invocation: String = "",
        answers: [BaguaRitualAnswer],
        briefs: [BaguaRitualStage: BaguaStageBrief] = [:],
        excluding: Set<UUID> = [],
        store: LockedBundleStore,
        client: any StoryAICompleting
    ) async throws -> BaguaOracleReading {
        let cards = cards(from: plan, excluding: excluding)
        var payload: [String: Any] = [
            "cast": castDescription(cast),
            "answers": answersJSON(answers),
            "invocation": invocation,
            "premise": plan.premiseText ?? "",
            "frame": frame ?? "",
            "cards": try JSONSerialization.jsonObject(with: JSONEncoder().encode(cards))
        ]
        addBriefs(briefs, upTo: .oracle, to: &payload)
        var known: [String] = [invocation, plan.premiseText ?? "", frame ?? ""]
        known += answers.flatMap { [$0.question, $0.answer] }
        known += cards.flatMap { [$0.title, $0.text] }
        // 作者在问卡上写的话也算出处
        for brief in briefs.values {
            known.append(brief.note)
            known += brief.answers.map(\.answer)
        }
        return try parseOracle(from: try await call(.baguaOracle, payload, store: store, client: client), known: known)
    }

    // MARK: - 三、立世界

    static func castWorld(
        cast: BaguaCast,
        oracle: BaguaOracleReading,
        plan: ScreenplayStoryPlan,
        frame: String?,
        invocation: String = "",
        answers: [BaguaRitualAnswer],
        existing: BaguaWorld?,
        briefs: [BaguaRitualStage: BaguaStageBrief] = [:],
        excluding: Set<UUID> = [],
        store: LockedBundleStore,
        client: any StoryAICompleting
    ) async throws -> BaguaWorld {
        let kept = existing?.authorEdited
        var payload: [String: Any] = [
            "frame": frame ?? "",
            "cast": castDescription(cast),
            "oracle": oracleJSON(oracle),
            "answers": answersJSON(answers),
            "invocation": invocation,
            "premise": plan.premiseText ?? "",
            "cards": try cardsJSON(plan, excluding: excluding),
            "xiangLei": BaguaXiangLei.table,
            "folds": foldDescriptions(cast: cast),
            "existing": worldJSON(kept)
        ]
        addBriefs(briefs, upTo: .world, to: &payload)
        return try parseWorld(from: try await call(.baguaWorld, payload, store: store, client: client), existing: kept)
    }

    // MARK: - 四、生旦谱

    /// existing 是现有的全部人物：只把作者改过的传回给模型，结果里原样留着它们。
    static func castPersonas(
        cast: BaguaCast,
        oracle: BaguaOracleReading,
        world: BaguaWorld? = nil,
        plan: ScreenplayStoryPlan,
        frame: String?,
        answers: [BaguaRitualAnswer],
        existing: [BaguaPersona],
        briefs: [BaguaRitualStage: BaguaStageBrief] = [:],
        excluding: Set<UUID> = [],
        store: LockedBundleStore,
        client: any StoryAICompleting
    ) async throws -> [BaguaPersona] {
        let kept = existing.filter(\.isAuthorEdited)
        var payload: [String: Any] = [
            "cast": castDescription(cast),
            "oracle": oracleJSON(oracle),
            "relations": relationTable(oracle),
            "world": worldJSON(world),
            "xiangLei": BaguaXiangLei.table,
            "answers": answersJSON(answers),
            "premise": plan.premiseText ?? "",
            "frame": frame ?? "",
            "cards": try cardsJSON(plan, excluding: excluding),
            "existingPersonas": kept.map(personaJSON)
        ]
        addBriefs(briefs, upTo: .personas, to: &payload)
        let content = try await call(.baguaPersonas, payload, store: store, client: client)
        let fresh = try parsePersonas(from: content, yongShen: BaguaTrigram(rawValue: oracle.yongShenTrigramRaw))
        let keptNames = Set(kept.map(\.name))
        return kept + fresh.filter { !keptNames.contains($0.name) }
    }

    // MARK: - 五、周天折

    static func castArc(
        cast: BaguaCast,
        oracle: BaguaOracleReading,
        personas: [BaguaPersona],
        world: BaguaWorld? = nil,
        ending: BaguaEndingMode = .gather,
        plan: ScreenplayStoryPlan,
        frame: String?,
        existing: [BaguaArcFold],
        briefs: [BaguaRitualStage: BaguaStageBrief] = [:],
        excluding: Set<UUID> = [],
        store: LockedBundleStore,
        client: any StoryAICompleting
    ) async throws -> [BaguaArcFold] {
        let kept = existing.filter(\.isAuthorEdited)
        var payload: [String: Any] = [
            "cast": castDescription(cast),
            "oracle": oracleJSON(oracle),
            "personas": personas.map(personaJSON),
            "bonds": bondsJSON(personas),
            "world": worldJSON(world),
            "folds": foldDescriptions(cast: cast),
            "ending": endingJSON(ending),
            "premise": plan.premiseText ?? "",
            "frame": frame ?? "",
            "cards": try cardsJSON(plan, excluding: excluding),
            "existingFolds": kept.map(foldJSON)
        ]
        addBriefs(briefs, upTo: .arc, to: &payload)
        let fresh = try parseFolds(from: try await call(.baguaArc, payload, store: store, client: client))
        return fresh.map { fold in kept.first { $0.index == fold.index } ?? fold }
    }

    // MARK: - 六、排场录

    static func castStaging(
        folds: [BaguaArcFold],
        oracle: BaguaOracleReading,
        personas: [BaguaPersona],
        world: BaguaWorld? = nil,
        episodeCount: Int,
        ending: BaguaEndingMode = .gather,
        plan: ScreenplayStoryPlan,
        frame: String?,
        briefs: [BaguaRitualStage: BaguaStageBrief] = [:],
        store: LockedBundleStore,
        client: any StoryAICompleting
    ) async throws -> [BaguaStagingScene] {
        var payload: [String: Any] = [
            "folds": folds.map(foldJSON),
            "oracle": oracleJSON(oracle),
            "personas": personas.map(personaJSON),
            "bonds": bondsJSON(personas),
            "world": worldJSON(world),
            "episodeCount": episodeCount,
            "allocation": allocationJSON(total: episodeCount, episodes: Array(1...max(1, episodeCount)), cast: nil,
                                         finalOverride: ending == .gather ? nil : ending),
            "ending": endingJSON(ending),
            "hookRule": BaguaEndingMode.hook.rule,
            "premise": plan.premiseText ?? "",
            "frame": frame ?? ""
        ]
        addBriefs(briefs, upTo: .staging, to: &payload)
        return try parseStagings(from: try await call(.baguaStaging, payload, store: store, client: client))
    }

    // MARK: - 七、分集纪（每集梗概）

    /// 一次分集纪推演要的东西。from 之前的集与作者改过的集是定局，只推其余各集。
    struct EpisodeRequest {
        var total: Int
        var from: Int = 1
        var folds: [BaguaArcFold]
        var stagings: [BaguaStagingScene]
        var oracle: BaguaOracleReading
        var personas: [BaguaPersona]
        var cast: BaguaCast?
        var world: BaguaWorld?
        var existing: [BaguaZhouTianEpisode] = []
        var finalOverride: BaguaEndingMode?
        /// 已经写了正文的集：正文的结尾，以它为准
        var writtenEndings: [Int: String] = [:]
        /// 各道工序之前作者说的话
        var briefs: [BaguaRitualStage: BaguaStageBrief] = [:]
    }

    struct EpisodeResult {
        var episodes: [BaguaZhouTianEpisode]
        /// 这一次该推却没推出来的集
        var missing: [Int]
    }

    /// 集数超过这个数就按折分批推，每批带上前面各集的收尾
    static let episodeBatchThreshold = 12

    static func allocationJSON(total: Int, episodes: [Int], cast: BaguaCast?,
                               finalOverride: BaguaEndingMode?) -> [[String: Any]] {
        let spans = BaguaZhouTian.episodeFoldSpans(total: total)
        let anchors = cast.map(BaguaZhouTian.anchors(for:)) ?? [:]
        return episodes.compactMap { episode -> [String: Any]? in
            guard episode >= 1, episode <= spans.count else { return nil }
            let span = spans[episode - 1]
            let trigrams = span.map { BaguaZhouTian.order[$0 - 1].rawValue }
            let mode = BaguaEndingMode.mode(forEpisode: episode, total: total, finalOverride: finalOverride)
            var entry: [String: Any] = [
                "episode": episode,
                "foldIndex": span.lowerBound,
                "folds": span.count > 1 ? "第\(span.lowerBound)–\(span.upperBound)折" : "第\(span.lowerBound)折",
                "trigramRaw": trigrams.joined(separator: "、"),
                "ending": mode.title
            ]
            let notes = span.flatMap { anchors[$0] ?? [] }
            if !notes.isEmpty { entry["anchors"] = notes }
            return entry
        }
    }

    static func castEpisodes(
        _ request: EpisodeRequest,
        plan: ScreenplayStoryPlan,
        frame: String?,
        store: LockedBundleStore,
        client: any StoryAICompleting,
        progress: (@MainActor (String) -> Void)? = nil
    ) async throws -> EpisodeResult {
        let total = max(1, request.total)
        let spans = BaguaZhouTian.episodeFoldSpans(total: total)
        let start = min(max(1, request.from), total)
        var byEpisode: [Int: BaguaZhouTianEpisode] = [:]
        for episode in request.existing where (1...total).contains(episode.episode)
            && (episode.episode < start || episode.isAuthorEdited) {
            byEpisode[episode.episode] = episode
        }
        let fixedNumbers = Set(byEpisode.keys)
        let targets = (start...total).filter { !fixedNumbers.contains($0) }
        guard !targets.isEmpty else {
            return EpisodeResult(episodes: byEpisode.values.sorted { $0.episode < $1.episode }, missing: [])
        }

        // 集数多时按折分批；不足时一次推完。
        var batches: [[Int]] = []
        if total > episodeBatchThreshold {
            var current: [Int] = []
            var currentFold = 0
            for episode in targets {
                let fold = spans[episode - 1].lowerBound
                if fold != currentFold, !current.isEmpty {
                    batches.append(current)
                    current = []
                }
                currentFold = fold
                current.append(episode)
            }
            if !current.isEmpty { batches.append(current) }
        } else {
            batches = [targets]
        }

        var base: [String: Any] = [
            "episodeCount": total,
            "oracle": oracleJSON(request.oracle),
            "personas": request.personas.map(personaJSON),
            "bonds": bondsJSON(request.personas),
            "folds": request.folds.map(foldJSON),
            "stagings": request.stagings.map(stagingJSON),
            "world": worldJSON(request.world),
            "finalRule": (request.finalOverride ?? .gather).rule,
            "hookRule": BaguaEndingMode.hook.rule,
            "premise": plan.premiseText ?? "",
            "frame": frame ?? ""
        ]
        addBriefs(request.briefs, upTo: .episodes, to: &base)

        var produced: Set<Int> = []
        for batch in batches {
            guard let first = batch.first, let last = batch.last else { continue }
            if batches.count > 1 {
                let folds = Set(batch.map { spans[$0 - 1].lowerBound }).sorted()
                progress?("第\(folds.map(String.init).joined(separator: "、"))折推演中")
            }
            var payload = base
            payload["episodes"] = batch
            payload["allocation"] = allocationJSON(total: total, episodes: batch, cast: request.cast,
                                                   finalOverride: request.finalOverride)
            // 定局里挨着这一批的那几集，原样给出
            let fixed = byEpisode.values
                .filter { fixedNumbers.contains($0.episode) && $0.episode >= first - 1 && $0.episode <= last + 1 }
                .sorted { $0.episode < $1.episode }
                .map { episode -> [String: Any] in
                    var entry = episodeJSON(episode)
                    if let ending = request.writtenEndings[episode.episode] { entry["writtenEnding"] = ending }
                    return entry
                }
            payload["fixed"] = fixed
            if first > 1 {
                if let before = byEpisode[first - 1] {
                    var entry: [String: Any] = ["episode": before.episode, "title": before.title, "cliffhanger": before.cliffhanger]
                    if let ending = request.writtenEndings[first - 1] { entry["writtenEnding"] = ending }
                    payload["previous"] = entry
                } else if let ending = request.writtenEndings[first - 1] {
                    payload["previous"] = ["episode": first - 1, "writtenEnding": ending]
                }
                // 这一批之前各集的戏题与收尾，免得前后重复
                payload["earlier"] = byEpisode.values.filter { $0.episode < first }
                    .sorted { $0.episode < $1.episode }
                    .map { ["episode": $0.episode, "title": $0.title, "cliffhanger": $0.cliffhanger] as [String: Any] }
            }
            let content: String
            do {
                content = try await call(.baguaEpisodes, payload, store: store, client: client)
            } catch {
                // 一批没推成，前面推成的留着；一集都没推成才报错。
                if produced.isEmpty { throw error }
                break
            }
            let parsed = (try? parseEpisodes(from: content, expected: batch, total: total)) ?? []
            for episode in parsed where !fixedNumbers.contains(episode.episode) {
                byEpisode[episode.episode] = episode
                produced.insert(episode.episode)
            }
        }
        progress?("")
        guard !produced.isEmpty else {
            throw WorkbenchError.message("模型没有推演出可用的分集梗概。")
        }
        return EpisodeResult(
            episodes: byEpisode.values.sorted { $0.episode < $1.episode },
            missing: targets.filter { !produced.contains($0) }
        )
    }

    // MARK: - 解析

    private static func jsonObject(from content: String) throws -> [String: Any] {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.firstIndex(of: "{"),
              let last = trimmed.lastIndex(of: "}") else {
            throw WorkbenchError.message("模型没有返回可解析的卦象数据。")
        }
        let json = String(trimmed[first...last])
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WorkbenchError.message("卦象数据不是合法的 JSON。")
        }
        return object
    }

    private static func string(_ value: Any?) -> String {
        ((value as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func integer(_ value: Any?) -> Int? {
        if let number = value as? Int { return number }
        if let text = value as? String { return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    static func parseQuestions(from content: String, limit: Int = 5,
                               failure: String = "模型没有问出可用的卦前五问。") throws -> [BaguaRitualQuestion] {
        let object = try jsonObject(from: content)
        let raw = (object["questions"] as? [[String: Any]]) ?? []
        var questions: [BaguaRitualQuestion] = []
        for item in raw {
            let text = string(item["question"])
            guard !text.isEmpty else { continue }
            let options = ((item["options"] as? [Any]) ?? []).compactMap { $0 as? String }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            questions.append(
                BaguaRitualQuestion(
                    question: text,
                    options: Array(options.prefix(3)),
                    note: (item["note"] as? String) ?? ""
                )
            )
            if questions.count == limit { break }
        }
        guard !questions.isEmpty else {
            throw WorkbenchError.message(failure)
        }
        return questions
    }

    /// known 是程序给模型的原文（作者的话、卡片）；大象表与易理底座总在其中。
    /// 引号里的句子都找不到出处的，记进 unverifiedQuotes，详情栏注明「未核对」。
    static func parseOracle(from content: String, known: [String] = []) throws -> BaguaOracleReading {
        let object = try jsonObject(from: content)
        func text(_ key: String, _ fallback: String) -> String {
            let value = string(object[key])
            return value.isEmpty ? fallback : value
        }
        let yongShenTrigram = BaguaTrigram(rawValue: string(object["yongShenTrigram"]))?.rawValue ?? ""
        var reading = BaguaOracleReading(
            image: text("image", "象未显。"),
            yongShenTrigramRaw: yongShenTrigram,
            yongShen: text("yongShen", "用神未定。"),
            jiShen: text("jiShen", "忌神未明。"),
            yuanShen: text("yuanShen", "原神未明。"),
            mainBrain: text("mainBrain", "主脑未立。"),
            yangCore: text("yangCore", "阳未明。"),
            yinCore: text("yinCore", "阴未明。"),
            coreTension: text("coreTension", "阴阳未交。"),
            shiWei: text("shiWei", "时位未判。"),
            verdict: text("verdict", "势未定。")
        )
        let written = [reading.image, reading.yongShen, reading.jiShen, reading.yuanShen, reading.mainBrain,
                       reading.yangCore, reading.yinCore, reading.coreTension, reading.shiWei, reading.verdict]
        let quotes = written.flatMap(BaguaDaXiang.quotations(in:))
        let unverified = BaguaDaXiang.unverified(quotes, known: BaguaDaXiang.lines + [BaguaRitualPrompt.doctrine] + known)
        reading.unverifiedQuotes = unverified.isEmpty ? nil : unverified
        return reading
    }

    /// 用神卦已定时，六亲位以程序按五行算的为准；主角本人（与用神同卦、模型标作用神）留作用神。
    static func parsePersonas(from content: String, yongShen: BaguaTrigram? = nil) throws -> [BaguaPersona] {
        let object = try jsonObject(from: content)
        let raw = (object["personas"] as? [[String: Any]]) ?? (object["characters"] as? [[String: Any]]) ?? []
        let table = yongShen.map { BaguaYongShen(trigram: $0, subject: "", fear: "", support: "") }
        var personas: [BaguaPersona] = []
        for item in raw {
            let name = string(item["name"])
            guard !name.isEmpty else { continue }
            let trigram = BaguaTrigram(rawValue: string(item["trigramRaw"])) ?? .zhen
            let said = string(item["relation"])
            var relation = said.isEmpty ? "比肩" : said
            if let table {
                let computed = table.relation(of: trigram)
                relation = (computed == "比肩" && said == "用神") ? "用神" : computed
            }
            personas.append(
                BaguaPersona(
                    trigramRaw: trigram.rawValue,
                    relation: relation,
                    name: name,
                    role: string(item["role"]).isEmpty ? "生" : string(item["role"]),
                    desire: string(item["desire"]),
                    cost: string(item["cost"]),
                    tieToMain: string(item["tieToMain"])
                )
            )
        }
        guard !personas.isEmpty else {
            throw WorkbenchError.message("模型没有排出可用的人物谱系。")
        }
        return personas
    }

    /// 八折的卦与次序由程序定死：模型给错卦位或漏折，一律按程序补齐，不让结构漂移。
    static func parseFolds(from content: String) throws -> [BaguaArcFold] {
        let object = try jsonObject(from: content)
        let raw = (object["folds"] as? [[String: Any]]) ?? []
        var byIndex: [Int: [String: Any]] = [:]
        for (offset, item) in raw.enumerated() {
            let index = integer(item["index"]) ?? (offset + 1)
            byIndex[index] = item
        }
        var folds: [BaguaArcFold] = []
        for template in BaguaZhouTian.folds {
            let item = byIndex[template.index] ?? [:]
            let title = string(item["title"])
            folds.append(
                BaguaArcFold(
                    index: template.index,
                    trigramRaw: template.trigram.rawValue,
                    title: title.isEmpty ? "第\(template.index)折 · \(template.dramaticFunction)" : title,
                    guanMu: string(item["guanMu"]),
                    action: string(item["action"]),
                    reversal: string(item["reversal"])
                )
            )
        }
        guard folds.contains(where: { !$0.guanMu.isEmpty || !$0.action.isEmpty }) else {
            throw WorkbenchError.message("模型没有排出可用的八折。")
        }
        return folds
    }

    static func parseStagings(from content: String) throws -> [BaguaStagingScene] {
        let object = try jsonObject(from: content)
        let raw = (object["scenes"] as? [[String: Any]]) ?? (object["episodeOutlines"] as? [[String: Any]]) ?? []
        var scenes: [BaguaStagingScene] = []
        for (offset, item) in raw.enumerated() {
            let title = string(item["title"]).isEmpty ? string(item["episodeTitle"]) : string(item["title"])
            let range = string(item["episodeRange"]).isEmpty ? "第\(offset + 1)出" : string(item["episodeRange"])
            let foldIndex = integer(item["foldIndex"]) ?? min(8, max(1, offset + 1))
            scenes.append(
                BaguaStagingScene(
                    foldIndex: min(8, max(1, foldIndex)),
                    episodeRange: range,
                    title: title,
                    hook: string(item["hook"]).isEmpty ? string(item["coreHook"]) : string(item["hook"]),
                    cliffhanger: string(item["cliffhanger"])
                )
            )
        }
        guard !scenes.isEmpty else {
            throw WorkbenchError.message("模型没有排出可用的出目。")
        }
        return scenes
    }

    /// expected 是这一次要的集号；集归何折一律照程序分配写回，模型给的折与卦不作数。
    static func parseEpisodes(from content: String, expected: [Int], total: Int) throws -> [BaguaZhouTianEpisode] {
        let object = try jsonObject(from: content)
        let raw = (object["episodes"] as? [[String: Any]])
            ?? (object["scenes"] as? [[String: Any]])
            ?? (object["episodeOutlines"] as? [[String: Any]]) ?? []
        let spans = BaguaZhouTian.episodeFoldSpans(total: total)
        let wanted = Set(expected)
        var result: [Int: BaguaZhouTianEpisode] = [:]
        for (offset, item) in raw.enumerated() {
            let fallback: Int? = offset < expected.count ? expected[offset] : nil
            guard let episode = integer(item["episode"]) ?? fallback,
                  wanted.contains(episode), result[episode] == nil, episode >= 1, episode <= spans.count else { continue }
            let span = spans[episode - 1]
            let title = string(item["title"])
            let situation = string(item["situation"]).isEmpty ? string(item["hook"]) : string(item["situation"])
            let conflict = string(item["conflict"]).isEmpty ? string(item["action"]) : string(item["conflict"])
            let cliffhanger = string(item["cliffhanger"]).isEmpty ? string(item["reversal"]) : string(item["cliffhanger"])
            guard !title.isEmpty || !situation.isEmpty || !conflict.isEmpty else { continue }
            result[episode] = BaguaZhouTianEpisode(
                episode: episode,
                foldIndex: span.lowerBound,
                trigramRaw: BaguaZhouTian.order[span.lowerBound - 1].rawValue,
                title: title.isEmpty ? "第\(episode)集" : title,
                situation: situation,
                conflict: conflict,
                cliffhanger: cliffhanger,
                foldEnd: span.count > 1 ? span.upperBound : nil
            )
        }
        guard !result.isEmpty else {
            throw WorkbenchError.message("模型没有推演出可用的分集梗概。")
        }
        return result.values.sorted { $0.episode < $1.episode }
    }

    /// 作者改过的世界条目原样留着，模型的补在后面；同名的不重复。
    static func parseWorld(from content: String, existing: BaguaWorld?) throws -> BaguaWorld {
        let object = try jsonObject(from: content)
        let kept = existing ?? BaguaWorld()
        var world = kept
        if kept.currentsEdited != true {
            world.currents = string(object["currents"])
            world.deadline = string(object["deadline"])
        }

        var moments: [Int: BaguaTimePoint] = Dictionary(kept.timeline.map { ($0.foldIndex, $0) },
                                                        uniquingKeysWith: { first, _ in first })
        for item in (object["timeline"] as? [[String: Any]]) ?? [] {
            guard let fold = integer(item["foldIndex"]), (1...BaguaZhouTian.folds.count).contains(fold),
                  moments[fold] == nil else { continue }
            let moment = string(item["moment"])
            if !moment.isEmpty { moments[fold] = BaguaTimePoint(foldIndex: fold, moment: moment) }
        }
        world.timeline = moments.values.sorted { $0.foldIndex < $1.foldIndex }

        func items(_ key: String) -> [[String: Any]] { (object[key] as? [[String: Any]]) ?? [] }
        let placeNames = Set(kept.places.map(\.name))
        for item in items("places").prefix(5) {
            let name = string(item["name"])
            guard !name.isEmpty, !placeNames.contains(name), !world.places.contains(where: { $0.name == name }) else { continue }
            let trigram = BaguaTrigram(rawValue: string(item["trigramRaw"]))?.rawValue ?? ""
            world.places.append(BaguaPlace(name: name, trigramRaw: trigram, detail: string(item["detail"])))
        }
        for item in items("props").prefix(6) {
            let name = string(item["name"])
            guard !name.isEmpty, !world.props.contains(where: { $0.name == name }) else { continue }
            world.props.append(BaguaProp(name: name, place: string(item["place"]), detail: string(item["detail"])))
        }
        for item in items("rules").prefix(4) {
            let rule = string(item["rule"])
            guard !rule.isEmpty, !world.rules.contains(where: { $0.rule == rule }) else { continue }
            world.rules.append(BaguaWorldRule(rule: rule, price: string(item["price"])))
        }
        for item in items("factions").prefix(2) where world.factions.count < 2 {
            let name = string(item["name"])
            guard !name.isEmpty, !world.factions.contains(where: { $0.name == name }) else { continue }
            let trigram = BaguaTrigram(rawValue: string(item["trigramRaw"]))?.rawValue ?? ""
            world.factions.append(BaguaFaction(name: name, trigramRaw: trigram, stance: string(item["stance"])))
        }
        guard !world.isEmpty else {
            throw WorkbenchError.message("模型没有立出可用的世界。")
        }
        return world
    }
}

/// 一次演算随项目落盘：关掉页面、重开应用，卦与各道工序都还在。
nonisolated enum BaguaRitualStore {
    static let path = "planning/bagua-ritual.json"

    static func read(projectID: UUID) -> BaguaRitualRecord? {
        guard let store = try? LockedBundleStore.project(projectID) else { return nil }
        return try? read(store: store)
    }

    static func read(store: LockedBundleStore) throws -> BaguaRitualRecord? {
        let url = try store.url(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(BaguaRitualRecord.self, from: Data(contentsOf: url))
    }

    static func write(_ record: BaguaRitualRecord, projectID: UUID) {
        guard let store = try? LockedBundleStore.project(projectID) else { return }
        write(record, store: store)
    }

    static func write(_ record: BaguaRitualRecord, store: LockedBundleStore) {
        var stamped = record
        stamped.updatedAt = Date()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(stamped) else { return }
        try? store.write(String(decoding: data, as: UTF8.self), to: path)
    }
}
