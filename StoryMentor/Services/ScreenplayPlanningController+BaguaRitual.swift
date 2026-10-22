import CoreGraphics
import Foundation

/// 八卦周天演算：问卦 → 起卦 → 解卦 → 立世界 → 生旦谱 → 周天折 → 排场录 → 分集纪。
/// 每一道工序都是一次独立的模型调用，前一道的成果是后一道的输入；
/// 作者可以只重推某一道，也可以退回去改问卦的回答再往下走。
/// 写进计划时只改八卦自己写过、作者没动过的卡；作者改过的跳过，并告诉作者。
extension ScreenplayPlanningController {
    // MARK: - 各道工序

    /// 全剧集数：以作品框架为准，没写就按已建的集数，至少一集（电影即一集）。
    var baguaEpisodeTotal: Int {
        max(1, frame.episodeCount ?? session.project.episodes.count)
    }

    /// 全剧最后一集（电影即第一集）的收场形态：默认大收煞，作者可改成留扣。
    var baguaFinalEnding: BaguaEndingMode {
        BaguaEndingMode.mode(forEpisode: baguaEpisodeTotal, total: baguaEpisodeTotal,
                             finalOverride: baguaRitualSession.endingOverride)
    }

    /// 作品框架里有没有写时代与世界：立世界只在作者给的框里落地。
    var baguaHasWorldFrame: Bool {
        !frame.world.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 这一道现在推得动吗：前一道的成果是后一道的输入。
    func baguaCanRun(_ stage: BaguaRitualStage) -> Bool {
        let session = baguaRitualSession
        switch stage {
        case .inquire, .cast: return true
        case .oracle: return session.cast != nil
        case .world: return session.oracle != nil && baguaHasWorldFrame
        case .personas, .arc: return session.oracle != nil
        case .staging: return !session.folds.isEmpty || session.oracle != nil
        case .episodes: return !session.stagings.isEmpty || !session.folds.isEmpty || session.oracle != nil
        }
    }

    func runBaguaRitualStage(_ stage: BaguaRitualStage, settings: AISettingsStore) {
        let session = baguaRitualSession
        guard session.runningStage == nil else { return }
        let excluding = session.adoption.adoptedBeatIDs

        switch stage {
        case .inquire:
            guard settings.hasSelectedAPIKey else {
                session.errorMessage = "问卦需要在线调用 API 读懂作者的卡片，请先在设置里配置 API Key。"
                return
            }
            runStage(.inquire) {
                let questions = try await BaguaRitualService.inquire(
                    plan: self.plan,
                    frame: self.frame.materialText,
                    invocation: session.invocation,
                    previous: session.answers,
                    excluding: excluding,
                    store: try LockedBundleStore.project(self.session.project.id),
                    client: try await self.baguaRitualClient(settings: settings)
                )
                session.questions = questions
            }
        case .cast:
            session.castHexagram(salt: session.cast == nil ? 0 : Int(Date().timeIntervalSince1970))
            session.stage = .cast
            persistBaguaRitual()
        case .oracle:
            guard let cast = session.cast else {
                session.errorMessage = "先起一卦，才有的可解。"
                return
            }
            runStage(.oracle) {
                session.oracle = try await BaguaRitualService.readOracle(
                    cast: cast,
                    plan: self.plan,
                    frame: self.frame.materialText,
                    invocation: session.invocation,
                    answers: session.answers,
                    briefs: session.briefs,
                    excluding: excluding,
                    store: try LockedBundleStore.project(self.session.project.id),
                    client: try await self.baguaRitualClient(settings: settings)
                )
            }
        case .world:
            guard let cast = session.cast, let oracle = session.oracle else {
                session.errorMessage = "先解卦，世界才知道往哪里取象。"
                return
            }
            guard baguaHasWorldFrame else {
                session.errorMessage = "先写下这部戏的时代与世界：八卦只在你给的框里立世界，不替你定时代。"
                return
            }
            runStage(.world) {
                session.world = try await BaguaRitualService.castWorld(
                    cast: cast,
                    oracle: oracle,
                    plan: self.plan,
                    frame: self.frame.materialText,
                    invocation: session.invocation,
                    answers: session.answers,
                    existing: session.world,
                    briefs: session.briefs,
                    excluding: excluding,
                    store: try LockedBundleStore.project(self.session.project.id),
                    client: try await self.baguaRitualClient(settings: settings)
                )
            }
        case .personas:
            guard let cast = session.cast, let oracle = session.oracle else {
                session.errorMessage = "先解卦，才知道用神与六亲，人物才有出处。"
                return
            }
            runStage(.personas) {
                session.personas = try await BaguaRitualService.castPersonas(
                    cast: cast,
                    oracle: oracle,
                    world: session.world,
                    plan: self.plan,
                    frame: self.frame.materialText,
                    answers: session.answers,
                    existing: session.personas,
                    briefs: session.briefs,
                    excluding: excluding,
                    store: try LockedBundleStore.project(self.session.project.id),
                    client: try await self.baguaRitualClient(settings: settings)
                )
                self.refreshBaguaAppearances()
            }
        case .arc:
            guard let cast = session.cast, let oracle = session.oracle else {
                session.errorMessage = "先解卦，八折才知道往哪儿走。"
                return
            }
            runStage(.arc) {
                session.folds = try await BaguaRitualService.castArc(
                    cast: cast,
                    oracle: oracle,
                    personas: session.personas,
                    world: session.world,
                    ending: self.baguaFinalEnding,
                    plan: self.plan,
                    frame: self.frame.materialText,
                    existing: session.folds,
                    briefs: session.briefs,
                    excluding: excluding,
                    store: try LockedBundleStore.project(self.session.project.id),
                    client: try await self.baguaRitualClient(settings: settings)
                )
            }
        case .staging:
            guard let oracle = session.oracle else {
                session.errorMessage = "先解卦，再排场。"
                return
            }
            runStage(.staging) {
                session.stagings = try await BaguaRitualService.castStaging(
                    folds: session.folds,
                    oracle: oracle,
                    personas: session.personas,
                    world: session.world,
                    episodeCount: self.baguaEpisodeTotal,
                    ending: self.baguaFinalEnding,
                    plan: self.plan,
                    frame: self.frame.materialText,
                    briefs: session.briefs,
                    store: try LockedBundleStore.project(self.session.project.id),
                    client: try await self.baguaRitualClient(settings: settings)
                )
            }
        case .episodes:
            rerunBaguaEpisodes(from: 1, settings: settings)
        }
    }

    /// 从第 from 集起重推分集纪。之前的集是定局：已写了正文的，以正文结尾为准；
    /// 作者改过的集不论前后都留着。只推其余各集，集数多时按折分批。
    func rerunBaguaEpisodes(from start: Int, settings: AISettingsStore) {
        let session = baguaRitualSession
        guard session.runningStage == nil else { return }
        guard let oracle = session.oracle else {
            session.errorMessage = "先解卦，再推演每集梗概。"
            return
        }
        let total = baguaEpisodeTotal
        let from = min(max(1, start), total)
        var endings: [Int: String] = [:]
        for (ordinal, text) in flowTexts() where ordinal < from {
            if let ending = CreativeWritingContextBuilder.episodeEnding(of: text) { endings[ordinal] = ending }
        }
        let request = BaguaRitualService.EpisodeRequest(
            total: total,
            from: from,
            folds: session.folds,
            stagings: session.stagings,
            oracle: oracle,
            personas: session.personas,
            cast: session.cast,
            world: session.world,
            existing: session.episodeOutlines,
            finalOverride: session.endingOverride,
            writtenEndings: endings,
            briefs: session.briefs
        )
        runStage(.episodes) {
            let result = try await BaguaRitualService.castEpisodes(
                request,
                plan: self.plan,
                frame: self.frame.materialText,
                store: try LockedBundleStore.project(self.session.project.id),
                client: try await self.baguaRitualClient(settings: settings),
                progress: { note in session.runningNote = note.isEmpty ? nil : note }
            )
            session.episodeOutlines = result.episodes
            session.adoptionNotes = result.missing.isEmpty ? [] : [
                "第\(Self.episodeList(result.missing))集这次没推出来：可以从第\(result.missing[0])集起重推。"
            ]
            self.refreshBaguaFoldProgress()
        }
    }

    /// 工序之前让 AI 问作者两三问。问到的放进这一道的问卡；作者答了才算数，不答也能推。
    func askBeforeBaguaStage(_ stage: BaguaRitualStage, settings: AISettingsStore) {
        let session = baguaRitualSession
        guard session.runningStage == nil, stage.asksAuthorFirst else { return }
        guard let cast = session.cast else {
            session.errorMessage = "先起一卦，才知道往哪里问。"
            return
        }
        let excluding = session.adoption.adoptedBeatIDs
        runStage(stage) {
            session.runningNote = "\(stage.title)之前，正在想问你什么"
            let questions = try await BaguaRitualService.askBeforeStage(
                stage,
                cast: cast,
                oracle: session.oracle,
                world: session.world,
                personas: session.personas,
                folds: session.folds,
                briefs: session.briefs,
                plan: self.plan,
                frame: self.frame.materialText,
                invocation: session.invocation,
                answers: session.answers,
                excluding: excluding,
                store: try LockedBundleStore.project(self.session.project.id),
                client: try await self.baguaRitualClient(settings: settings)
            )
            session.addBriefQuestions(questions, for: stage)
        }
    }

    private func runStage(_ stage: BaguaRitualStage, _ work: @escaping @MainActor () async throws -> Void) {
        let session = baguaRitualSession
        session.runningStage = stage
        session.runningNote = nil
        session.errorMessage = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await work()
                session.stage = stage
                session.lastGeneratedAt = Date()
                persistBaguaRitual()
            } catch {
                session.errorMessage = error.localizedDescription
            }
            session.runningStage = nil
            session.runningNote = nil
        }
    }

    private func baguaRitualClient(settings: AISettingsStore) async throws -> any StoryAICompleting {
        #if DEBUG
        if CreativePreviewClient.isEnabled {
            return CreativePreviewClient()
        }
        #endif
        let config = try await settings.readyConfiguration(for: .draft)
        return DeepSeekClient(configuration: config)
    }

    /// 「3、7」
    static func episodeList(_ numbers: [Int]) -> String {
        numbers.map(String.init).joined(separator: "、")
    }

    // MARK: - 写进计划（按账本）

    enum BaguaWriteOutcome { case created(UUID), updated(UUID), unchanged(UUID), skipped }

    static func cardText(title: String, body: String) -> String { title + "\n\n" + body }

    /// 按账本写一张卡：卡还在、字还是上次写的，就改；作者改过，跳过；卡没了，新建。
    static func upsertBaguaCard(key: String, title: String, body: String,
                                        in plan: inout ScreenplayStoryPlan, ledger: inout BaguaAdoptionLedger,
                                        make: (inout ScreenplayStoryPlan) -> ScreenplayBeat) -> BaguaWriteOutcome {
        let text = cardText(title: title, body: body)
        if let id = ledger.beatIDs[key], let index = plan.beats.firstIndex(where: { $0.id == id }) {
            let now = cardText(title: plan.beats[index].title, body: plan.beats[index].body)
            if now == text {
                ledger.written[key] = text
                return .unchanged(id)
            }
            if let last = ledger.written[key], last != now { return .skipped }
            plan.beats[index].title = title
            plan.beats[index].body = body
            ledger.written[key] = text
            return .updated(id)
        }
        var beat = make(&plan)
        beat.title = title
        beat.body = body
        plan.beats.append(beat)
        ledger.beatIDs[key] = beat.id
        ledger.written[key] = text
        return .created(beat.id)
    }

    /// 主脑那一行：一句话卡里，八卦写的就这一行。
    static func baguaMainBrainLine(_ oracle: BaguaOracleReading) -> String {
        "主脑：" + oracle.mainBrain.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 把解卦立下的主脑写进一句话卡：作者的原句一字不动，在下面加一行「主脑：……」；
    /// 再写时只换这一行。一句话还空着，主脑就是这一句话。作者改过那一行，不覆盖。
    func adoptBaguaRitualMainBrain() {
        let session = baguaRitualSession
        guard let oracle = session.oracle else { return }
        let sentence = oracle.mainBrain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sentence.isEmpty else { return }
        let line = Self.baguaMainBrainLine(oracle)
        let key = BaguaAdoptionLedger.premiseKey
        var ledger = session.adoption
        var skipped = false

        change { next in
            next.ensurePremise()
            guard let index = next.beats.firstIndex(where: \.isPremise) else { return }
            let body = next.beats[index].body
            var lines = body.components(separatedBy: "\n")
            let written = ledger.written[key]
            if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                next.beats[index].body = sentence
                ledger.written[key] = sentence
                return
            }
            if lines.contains(line) || lines.contains(sentence) {
                if written == nil { ledger.written[key] = lines.contains(line) ? line : sentence }
                return
            }
            if let written, let at = lines.firstIndex(of: written) {
                next.keepPremiseVersion(body)
                lines[at] = written.hasPrefix("主脑：") ? line : sentence
                next.beats[index].body = lines.joined(separator: "\n")
                ledger.written[key] = lines[at]
                return
            }
            if lines.contains(where: { $0.hasPrefix("主脑：") }) {
                skipped = true
                return
            }
            next.keepPremiseVersion(body)
            next.beats[index].body = body.trimmingCharacters(in: .newlines) + "\n" + line
            ledger.written[key] = line
        }
        session.adoption = ledger
        session.adoptionNotes = skipped ? ["一句话卡里的「主脑」那一行作者改过，没有覆盖。"] : []
        if let premiseID = plan.premise?.id {
            revealBeatID = premiseID
        }
        persistBaguaRitual()
    }

    // MARK: - 写入状态

    var isBaguaMainBrainAdopted: Bool {
        guard let oracle = baguaRitualSession.oracle,
              !oracle.mainBrain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let premise = plan.premise else { return false }
        let lines = premise.body.components(separatedBy: "\n")
        return lines.contains(Self.baguaMainBrainLine(oracle))
            || lines.contains(oracle.mainBrain.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var isBaguaPersonasAdopted: Bool {
        let personas = baguaRitualSession.personas
        guard !personas.isEmpty else { return false }
        let ledger = baguaRitualSession.adoption
        return personas.allSatisfy { ledger.beatIDs[BaguaAdoptionLedger.personaKey($0.id)] != nil }
    }

    var isBaguaFoldsAdopted: Bool {
        let folds = baguaRitualSession.folds
        guard !folds.isEmpty else { return false }
        let ledger = baguaRitualSession.adoption
        return folds.allSatisfy { ledger.beatIDs[BaguaAdoptionLedger.foldKey($0.index)] != nil }
    }

    var isBaguaEpisodesAdopted: Bool {
        let outlines = baguaRitualSession.episodeOutlines
        guard !outlines.isEmpty else { return false }
        let ledger = baguaRitualSession.adoption
        return outlines.allSatisfy { ledger.beatIDs[BaguaAdoptionLedger.episodeKey($0.episode)] != nil }
    }

    var isBaguaWorldAdopted: Bool {
        guard let world = baguaRitualSession.world, !world.isEmpty else { return false }
        return baguaRitualSession.adoption.hasCards(withPrefix: "world:")
    }

    // MARK: - 生旦谱、八折

    private static func personaBody(_ persona: BaguaPersona) -> String {
        """
        【\(persona.trigram.rawValue)卦 · \(persona.wuXing.rawValue) · \(persona.relation)】行当：\(persona.role)
        【要什么】\(persona.desire)
        【付什么】\(persona.cost)
        【与主脑的牵缠】\(persona.tieToMain)
        """
    }

    /// 把生旦谱落到八卦的八个方位上：按账本原地更新，新人才建卡，新卡才连到一句话。
    func adoptBaguaRitualPersonas() {
        let session = baguaRitualSession
        let personas = session.personas
        guard !personas.isEmpty else { return }
        let center = baguaCenterPoint()
        var ledger = session.adoption
        var skipped: [String] = []
        var firstNew: UUID?

        change { next in
            next.ensurePremise()
            let premiseID = next.premise?.id
            var slots: [BaguaTrigram: Int] = [:]
            for persona in personas {
                let slot = slots[persona.trigram, default: 0]
                slots[persona.trigram] = slot + 1
                let outcome = Self.upsertBaguaCard(
                    key: BaguaAdoptionLedger.personaKey(persona.id),
                    title: "\(persona.name) · \(persona.trigram.rawValue)（\(persona.role)）",
                    body: Self.personaBody(persona),
                    in: &next, ledger: &ledger
                ) { _ in
                    let radius = 520 + CGFloat(slot) * 120
                    let point = ScreenplayYinYangBaguaService.position(for: persona.trigram, boardCenter: center, ringRadius: radius)
                    return ScreenplayBeat(color: persona.trigram.suggestedBeatColor,
                                          x: point.x + CGFloat(slot) * 24, y: point.y + CGFloat(slot) * 20)
                }
                switch outcome {
                case .created(let id):
                    if firstNew == nil { firstNew = id }
                    if let premiseID { next.connect(premiseID, to: id) }
                case .skipped:
                    skipped.append(persona.name)
                case .updated, .unchanged:
                    break
                }
            }
        }
        session.adoption = ledger
        session.adoptionNotes = skipped.isEmpty ? [] : ["\(skipped.joined(separator: "、"))的卡作者改过，没有覆盖。"]
        if let firstNew { revealBeatID = firstNew }
        persistBaguaRitual()
    }

    /// 把周天八折按「帝出乎震」的方位落成一条环线：按账本原地更新，新建的折才连线。
    func adoptBaguaRitualFolds() {
        let session = baguaRitualSession
        let folds = session.folds.sorted { $0.index < $1.index }
        guard !folds.isEmpty else { return }
        let center = baguaCenterPoint()
        var ledger = session.adoption
        var skipped: [Int] = []
        var firstNew: UUID?

        change { next in
            var ids: [UUID?] = []
            var created: [Bool] = []
            for fold in folds {
                let outcome = Self.upsertBaguaCard(
                    key: BaguaAdoptionLedger.foldKey(fold.index),
                    title: "第\(fold.index)折 · \(fold.trigram.rawValue)卦",
                    body: "【折目】\(fold.title)\n【关目】\(fold.guanMu)\n【动作】\(fold.action)\n【反扣】\(fold.reversal)",
                    in: &next, ledger: &ledger
                ) { _ in
                    let radius: CGFloat = 760 + CGFloat(fold.index) * 16
                    let point = ScreenplayYinYangBaguaService.position(for: fold.trigram, boardCenter: center, ringRadius: radius)
                    return ScreenplayBeat(color: fold.trigram.suggestedBeatColor, x: point.x, y: point.y)
                }
                switch outcome {
                case .created(let id):
                    ids.append(id)
                    created.append(true)
                    if firstNew == nil { firstNew = id }
                case .updated(let id), .unchanged(let id):
                    ids.append(id)
                    created.append(false)
                case .skipped:
                    ids.append(ledger.beatIDs[BaguaAdoptionLedger.foldKey(fold.index)])
                    created.append(false)
                    skipped.append(fold.index)
                }
            }
            for index in 0..<max(0, ids.count - 1) where created[index] || created[index + 1] {
                if let source = ids[index], let target = ids[index + 1] { next.connect(source, to: target) }
            }
        }
        session.adoption = ledger
        session.adoptionNotes = skipped.isEmpty ? [] : ["第\(Self.episodeList(skipped))折的卡作者改过，没有覆盖。"]
        if let firstNew { revealBeatID = firstNew }
        persistBaguaRitual()
    }

    // MARK: - 分集纪

    static func baguaEpisodeBody(_ outline: BaguaZhouTianEpisode, ending: BaguaEndingMode) -> String {
        "【情境】\(outline.situation)\n【交锋】\(outline.conflict)\n" + (ending == .gather ? "【收煞】" : "【留扣】") + outline.cliffhanger
    }

    static func baguaLogline(_ outline: BaguaZhouTianEpisode) -> String {
        "【\(outline.foldLabel) · \(outline.trigramRaw)卦】《\(outline.title)》情境：\(outline.situation)；交锋：\(outline.conflict)；收尾：\(outline.cliffhanger)"
    }

    /// 把分集纪写进分集大纲：只改八卦建过、作者没动过的卡，没有就在那一集的大纲上新建；
    /// 作者自己的卡一张不碰。一句话梗概（logline）只写空着的，或仍是八卦上次写的；
    /// 只写已经建了的集。
    func adoptBaguaRitualEpisodeOutlines() {
        let session = baguaRitualSession
        let outlines = session.episodeOutlines.sorted { $0.episode < $1.episode }
        guard !outlines.isEmpty else { return }
        let total = baguaEpisodeTotal
        let finalOverride = session.endingOverride
        var ledger = session.adoption
        var skippedCards: [Int] = []
        var skippedLoglines: [Int] = []
        var firstNew: UUID?

        change { next in
            let lane = next.lanes.first?.id
            for outline in outlines {
                let ending = BaguaEndingMode.mode(forEpisode: outline.episode, total: total, finalOverride: finalOverride)
                let outcome = Self.upsertBaguaCard(
                    key: BaguaAdoptionLedger.episodeKey(outline.episode),
                    title: "第\(outline.episode)集 · \(outline.title)",
                    body: Self.baguaEpisodeBody(outline, ending: ending),
                    in: &next, ledger: &ledger
                ) { plan in
                    var beat = ScreenplayBeat()
                    let spot = plan.openSpot(width: beat.width, height: beat.height)
                    beat.x = spot.x
                    beat.y = spot.y
                    return beat
                }
                switch outcome {
                case .created(let id):
                    if let lane { next.place(id, episode: outline.episode, lane: lane) }
                    if firstNew == nil { firstNew = id }
                case .skipped:
                    skippedCards.append(outline.episode)
                case .updated, .unchanged:
                    break
                }
            }
        }

        for outline in outlines {
            guard let episode = session_project.episodes.first(where: { $0.ordinal == outline.episode }) else { continue }
            let key = BaguaAdoptionLedger.loglineKey(outline.episode)
            let line = Self.baguaLogline(outline)
            let now = episode.logline
            if now == line { ledger.written[key] = line; continue }
            if now.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || now == ledger.written[key] {
                episode.logline = line
                ledger.written[key] = line
            } else {
                skippedLoglines.append(outline.episode)
            }
        }

        session.adoption = ledger
        var notes: [String] = []
        if !skippedCards.isEmpty { notes.append("第\(Self.episodeList(skippedCards))集的大纲卡作者改过，没有覆盖。") }
        if !skippedLoglines.isEmpty { notes.append("第\(Self.episodeList(skippedLoglines))集的一句话梗概作者写过，没有覆盖。") }
        session.adoptionNotes = notes
        if let firstNew { revealBeatID = firstNew }
        persistBaguaRitual()
    }

    // MARK: - 立世界写进资料

    private struct BaguaWorldCard {
        var key: String
        var area: WorkshopArea
        var title: String
        var body: String
    }

    private static func worldCards(_ world: BaguaWorld) -> [BaguaWorldCard] {
        var cards: [BaguaWorldCard] = []
        if !world.currents.isEmpty || !world.deadline.isEmpty {
            var lines: [String] = []
            if !world.currents.isEmpty { lines.append("【大势】\(world.currents)") }
            if !world.deadline.isEmpty { lines.append("【时限】\(world.deadline)") }
            cards.append(BaguaWorldCard(key: "world:currents", area: .world, title: "天时 · 大势与时限",
                                        body: lines.joined(separator: "\n")))
        }
        let moments = world.timeline.sorted { $0.foldIndex < $1.foldIndex }.filter { !$0.moment.isEmpty }
        if !moments.isEmpty {
            let body = moments.map { point in
                let trigram = BaguaZhouTian.order[max(0, min(7, point.foldIndex - 1))].rawValue
                return "第\(point.foldIndex)折（\(trigram)）：\(point.moment)"
            }.joined(separator: "\n")
            cards.append(BaguaWorldCard(key: "world:timeline", area: .timeline, title: "时间线 · 周天八折", body: body))
        }
        for faction in world.factions {
            let image = faction.trigramRaw.isEmpty ? "" : "【取象：\(faction.trigramRaw)】"
            cards.append(BaguaWorldCard(key: BaguaAdoptionLedger.worldKey(faction.id), area: .world,
                                        title: "势力 · \(faction.name)", body: image + faction.stance))
        }
        for rule in world.rules {
            cards.append(BaguaWorldCard(key: BaguaAdoptionLedger.worldKey(rule.id), area: .rule,
                                        title: "规矩 · \(rule.rule)", body: "【规矩】\(rule.rule)\n【违者】\(rule.price)"))
        }
        for place in world.places {
            let image = place.trigram.map { "【取象：\($0.rawValue) · \($0.natureName)】" } ?? ""
            cards.append(BaguaWorldCard(key: BaguaAdoptionLedger.worldKey(place.id), area: .location,
                                        title: place.name, body: image + place.detail))
        }
        for prop in world.props {
            let at = prop.place.isEmpty ? "" : "【在】\(prop.place)\n"
            cards.append(BaguaWorldCard(key: BaguaAdoptionLedger.worldKey(prop.id), area: .prop,
                                        title: prop.name, body: at + prop.detail))
        }
        return cards
    }

    /// 把立世界写进资料：每一条成一张带类型的计划卡（世界、规矩、地点、物件、时间线），
    /// 正文的 AI 把它们当作必须遵守的资料。按账本原地更新，作者改过的不覆盖；不经工坊，撤销照常。
    func adoptBaguaWorld() {
        let session = baguaRitualSession
        guard let world = session.world, !world.isEmpty else { return }
        let cards = Self.worldCards(world)
        var ledger = session.adoption
        var skipped: [String] = []
        var firstNew: UUID?

        change { next in
            for card in cards {
                let outcome = Self.upsertBaguaCard(key: card.key, title: card.title, body: card.body,
                                                   in: &next, ledger: &ledger) { plan in
                    var beat = ScreenplayBeat(color: card.area.beatColor, templateAreaRaw: card.area.rawValue)
                    let spot = plan.openSpot(width: beat.width, height: beat.height)
                    beat.x = spot.x
                    beat.y = spot.y
                    return beat
                }
                switch outcome {
                case .created(let id): if firstNew == nil { firstNew = id }
                case .skipped: skipped.append(card.title)
                case .updated, .unchanged: break
                }
            }
        }
        session.adoption = ledger
        session.adoptionNotes = skipped.isEmpty ? [] : ["「\(skipped.joined(separator: "」「"))」作者改过，没有覆盖。"]
        if let firstNew { revealBeatID = firstNew }
        persistBaguaRitual()
    }

    // MARK: - 详情栏里改字

    /// 详情栏里改了一个字：标作者改过，0.8 秒后存盘（连着打字只存最后一次）。
    func noteBaguaEdit() {
        let session = baguaRitualSession
        session.pendingSave?.cancel()
        session.pendingSave = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            self?.persistBaguaRitual()
        }
    }

    /// 离开输入框时马上存，不等防抖。
    func flushBaguaEdits() {
        let session = baguaRitualSession
        guard session.pendingSave != nil else { return }
        session.pendingSave?.cancel()
        session.pendingSave = nil
        persistBaguaRitual()
    }

    func editBaguaPersona(_ id: UUID, _ field: BaguaPersona.Field, _ text: String) {
        let session = baguaRitualSession
        guard let index = session.personas.firstIndex(where: { $0.id == id }),
              session.personas[index][field: field] != text else { return }
        session.personas[index][field: field] = text
        session.personas[index].authorEdited = true
        noteBaguaEdit()
    }

    func editBaguaFold(_ id: UUID, _ field: BaguaArcFold.Field, _ text: String) {
        let session = baguaRitualSession
        guard let index = session.folds.firstIndex(where: { $0.id == id }),
              session.folds[index][field: field] != text else { return }
        session.folds[index][field: field] = text
        session.folds[index].authorEdited = true
        noteBaguaEdit()
    }

    func editBaguaEpisode(_ id: UUID, _ field: BaguaZhouTianEpisode.Field, _ text: String) {
        let session = baguaRitualSession
        guard let index = session.episodeOutlines.firstIndex(where: { $0.id == id }),
              session.episodeOutlines[index][field: field] != text else { return }
        session.episodeOutlines[index][field: field] = text
        session.episodeOutlines[index].authorEdited = true
        noteBaguaEdit()
    }

    func editBaguaWorld(_ field: BaguaWorld.Field, _ text: String) {
        let session = baguaRitualSession
        var world = session.world ?? BaguaWorld()
        guard world[field: field] != text else { return }
        world[field: field] = text
        world.currentsEdited = true
        session.world = world
        noteBaguaEdit()
    }

    func editBaguaPlace(_ id: UUID, _ field: BaguaPlace.Field, _ text: String) {
        let session = baguaRitualSession
        guard var world = session.world, let index = world.places.firstIndex(where: { $0.id == id }),
              world.places[index][field: field] != text else { return }
        world.places[index][field: field] = text
        world.places[index].authorEdited = true
        session.world = world
        noteBaguaEdit()
    }

    func editBaguaProp(_ id: UUID, _ field: BaguaProp.Field, _ text: String) {
        let session = baguaRitualSession
        guard var world = session.world, let index = world.props.firstIndex(where: { $0.id == id }),
              world.props[index][field: field] != text else { return }
        world.props[index][field: field] = text
        world.props[index].authorEdited = true
        session.world = world
        noteBaguaEdit()
    }

    func editBaguaRule(_ id: UUID, _ field: BaguaWorldRule.Field, _ text: String) {
        let session = baguaRitualSession
        guard var world = session.world, let index = world.rules.firstIndex(where: { $0.id == id }),
              world.rules[index][field: field] != text else { return }
        world.rules[index][field: field] = text
        world.rules[index].authorEdited = true
        session.world = world
        noteBaguaEdit()
    }

    func editBaguaFaction(_ id: UUID, _ field: BaguaFaction.Field, _ text: String) {
        let session = baguaRitualSession
        guard var world = session.world, let index = world.factions.firstIndex(where: { $0.id == id }),
              world.factions[index][field: field] != text else { return }
        world.factions[index][field: field] = text
        world.factions[index].authorEdited = true
        session.world = world
        noteBaguaEdit()
    }

    func editBaguaMoment(_ id: UUID, _ text: String) {
        let session = baguaRitualSession
        guard var world = session.world, let index = world.timeline.firstIndex(where: { $0.id == id }),
              world.timeline[index].moment != text else { return }
        world.timeline[index].moment = text
        world.timeline[index].authorEdited = true
        session.world = world
        noteBaguaEdit()
    }

    /// 作品框架的「时代与世界」：立世界之前由作者写下
    func setBaguaWorldFrame(_ text: String) {
        var frame = self.frame
        guard frame.world != text else { return }
        frame.world = text
        WorkFrameStore.shared.save(frame, for: session.project.id)
    }

    /// 全剧收场：nil 照作品框架（最后一集大收煞），.hook 留给续集或下一季
    func setBaguaEndingOverride(_ mode: BaguaEndingMode?) {
        let session = baguaRitualSession
        guard session.endingOverride != mode else { return }
        session.endingOverride = mode
        persistBaguaRitual()
    }

    // MARK: - 工序之前问作者

    /// 问卡上一问的回答：空白就是没答。0.8 秒后存盘，离开输入框时马上存。
    func setBaguaBriefAnswer(_ text: String, question: String, stage: BaguaRitualStage) {
        let session = baguaRitualSession
        guard session.brief(for: stage).answer(to: question) != text else { return }
        session.setBriefAnswer(text, to: question, for: stage)
        noteBaguaEdit()
    }

    /// 问卡上「你的想法」
    func setBaguaBriefNote(_ text: String, stage: BaguaRitualStage) {
        let session = baguaRitualSession
        guard session.brief(for: stage).note != text else { return }
        session.setBriefNote(text, for: stage)
        noteBaguaEdit()
    }

    // MARK: - 正文回流

    /// 一集在周天上的位置：第几折、何卦、本集戏题、上集留扣、收尾形态。没有演算时为空。
    struct BaguaPlacement: Equatable {
        var episode: Int
        var foldLabel: String
        var trigram: BaguaTrigram
        var title: String?
        var previousHook: String?
        var ending: BaguaEndingMode
    }

    func baguaPlacement(for episode: Int) -> BaguaPlacement? {
        let session = baguaRitualSession
        guard session.cast != nil || !session.folds.isEmpty || !session.episodeOutlines.isEmpty else { return nil }
        let total = baguaEpisodeTotal
        guard episode >= 1, episode <= total else { return nil }
        let span = BaguaZhouTian.episodeFoldSpans(total: total)[episode - 1]
        let outline = session.episodeOutlines.first { $0.episode == episode }
        let previous = session.episodeOutlines.first { $0.episode == episode - 1 }
        let label = span.count > 1 ? "第\(span.lowerBound)–\(span.upperBound)折" : "第\(span.lowerBound)折"
        return BaguaPlacement(
            episode: episode,
            foldLabel: label,
            trigram: BaguaZhouTian.order[span.lowerBound - 1],
            title: outline?.title,
            previousHook: previous.map(\.cliffhanger).flatMap { $0.isEmpty ? nil : $0 },
            ending: BaguaEndingMode.mode(forEpisode: episode, total: total, finalOverride: session.endingOverride)
        )
    }

    /// 从「八卦」看一集时随请求带去的参照：本集的折与卦、八卦推给它的梗概、主脑。本集还没有梗概时为空。
    func glanceBagua(episode: Int) -> GlanceBagua? {
        loadBaguaRitualIfNeeded()
        let session = baguaRitualSession
        guard let outline = session.episodeOutlines.first(where: { $0.episode == episode }) else { return nil }
        let ending = BaguaEndingMode.mode(forEpisode: episode, total: baguaEpisodeTotal,
                                          finalOverride: session.endingOverride)
        let mainBrain = session.oracle?.mainBrain.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return GlanceBagua(
            episode: episode,
            fold: outline.foldLabel,
            trigram: "\(outline.trigram.rawValue)卦（\(outline.trigram.de)）",
            mainBrain: mainBrain.isEmpty ? nil : mainBrain,
            title: outline.title,
            situation: outline.situation,
            conflict: outline.conflict,
            ending: outline.cliffhanger,
            endingMode: ending == .gather ? "大收煞" : "留扣"
        )
    }

    /// 生旦谱各人在正文里出场的集：只认人物提示行上一字不差的名字。只在八卦页看得见时调。
    func refreshBaguaAppearances() {
        let session = baguaRitualSession
        let names = session.personas.map(\.name)
        guard !names.isEmpty else {
            if !session.appearances.isEmpty { session.appearances = [:] }
            return
        }
        let found = BaguaCastingIndex.appearances(of: names, in: flowTexts(), cache: &session.castingCache)
        if found != session.appearances { session.appearances = found }
    }

    /// 每折之下各集写到哪：没字、动笔、到篇幅（作品框架的每集篇幅下限）。只在八卦页看得见时调。
    func refreshBaguaFoldProgress() {
        let session = baguaRitualSession
        let total = baguaEpisodeTotal
        let spans = BaguaZhouTian.episodeFoldSpans(total: total)
        let frame = self.frame
        let texts = Dictionary(flowTexts().map { ($0.ordinal, $0.text) }, uniquingKeysWith: { first, _ in first })
        var progress: [Int: [BaguaEpisodeProgress]] = [:]
        for episode in 1...total {
            let measured = texts[episode].map { WorkFrame.measure($0, in: frame.unit) } ?? 0
            let level = BaguaEpisodeProgress.level(measured: measured, minimum: frame.target?.lowerBound)
            for fold in spans[episode - 1] {
                progress[fold, default: []].append(BaguaEpisodeProgress(episode: episode, level: level))
            }
        }
        if progress != session.foldProgress { session.foldProgress = progress }
    }

    // MARK: - 起卦与存档

    func recastBaguaRitual(salt: Int) {
        baguaRitualSession.castHexagram(salt: salt)
        persistBaguaRitual()
    }

    /// 把这一次演算写进项目；卦与各道工序随项目保存。
    func persistBaguaRitual() {
        let session = baguaRitualSession
        session.pendingSave?.cancel()
        session.pendingSave = nil
        guard session.cast != nil || !session.answers.isEmpty || !session.adoption.beatIDs.isEmpty else { return }
        BaguaRitualStore.write(session.record, projectID: session_projectID)
    }

    /// 打开八卦页或正文页时读回上一次的演算；已有内容时不动。
    func loadBaguaRitualIfNeeded() {
        let session = baguaRitualSession
        guard session.cast == nil, session.answers.isEmpty, session.questions.isEmpty else { return }
        guard let record = BaguaRitualStore.read(projectID: session_projectID),
              record.cast != nil || record.oracle != nil else { return }
        session.apply(record)
    }

    private var session_projectID: UUID { session.project.id }
    private var session_project: StoryProject { session.project }
}
