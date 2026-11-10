import Foundation
import Observation

/// 故事页的会话：存档、眼下这一回合对着哪一处、作者正在答的那一句。
@MainActor
@Observable
final class StoryJourneySession {
    var record = StoryJourneyRecord()
    var loaded = false
    /// 这一回合对着的那一处
    var target: StoryJourneyTarget = .who
    /// 这一回合要立的人站在哪一边；只在立一个新的人时用
    var pendingBond: StoryJourneyBond?
    /// 这一回合摆出来的几问
    var questions: [String] = []
    /// 作者挑来答的那一问
    var chosenQuestion: String?
    /// 作者答的真事
    var answer = ""
    /// 作者直接要的走向：「我想让他……」
    var wish = ""
    /// 正在做什么：「出戏中」「盲猜观众在猜」
    var running: String?
    var errorMessage: String?
    /// 上一次写入各集大纲留给作者的话：写了几集、哪几集作者改过没覆盖
    var adoptionNotes: [String] = []

    /// 正在跑的那一趟：作者可以取消
    @ObservationIgnored var work: Task<Void, Never>?

    var isRunning: Bool { running != nil }
}

/// 故事页：一回合一屏。作者答一句真事，AI 把它落成戏，再把牌摊开——观众会怎么猜、
/// 局面变了没有、离他要的近了还是远了、哪句来自作者。过不过由作者判，AI 不判。
extension ScreenplayPlanningController {
    /// 身边至少先立这三个位置的人
    static let journeyCoreBonds: [StoryJourneyBond] = [.blocks, .backs, .shielded]

    // MARK: - 读写

    func loadStoryJourneyIfNeeded() {
        let journey = storyJourney
        guard !journey.loaded else { return }
        journey.loaded = true
        if let record = StoryJourneyStore.read(projectID: session.project.id) { journey.record = record }
        openJourneyFrontier()
    }

    func persistStoryJourney() {
        StoryJourneyStore.write(storyJourney.record, projectID: session.project.id)
    }

    // MARK: - 走到哪了

    /// 故事线上最靠前的、还没落定的那一处；都落定了就是新的一步。
    func openJourneyFrontier() {
        let record = storyJourney.record
        for target in [StoryJourneyTarget.who, .stake, .world] where record.state(of: target) != .settled {
            return openJourney(target)
        }
        if let person = record.people.first(where: { record.state(of: .person($0.id)) != .settled }) {
            return openJourney(.person(person.id))
        }
        if let bond = Self.journeyCoreBonds.first(where: { bond in !record.people.contains { $0.bond == bond } }) {
            return openJourney(.person(UUID()), bond: bond)
        }
        if let step = record.steps.first(where: { record.state(of: .step($0.id)) != .settled }) {
            return openJourney(.step(step.id))
        }
        if let ending = record.ending, ending.isDrafted {
            if record.state(of: .ending) != .settled { return openJourney(.ending) }
            // 收了场，多于一集的戏接着分集：最靠前还没落定的那一批
            if let batch = journeyBatches.first(where: { journeyBatchState($0) != .settled }) {
                return openJourney(.episode(batch.episodes.lowerBound))
            }
            return openJourney(.ending)
        }
        openJourney(.step(UUID()))
    }

    /// 打开一回合。立一个新的人时给出他站在哪一边。
    func openJourney(_ target: StoryJourneyTarget, bond: StoryJourneyBond? = nil) {
        let journey = storyJourney
        guard !journey.isRunning else { return }
        journey.target = target
        journey.pendingBond = bond
        journey.answer = ""
        journey.wish = ""
        journey.errorMessage = nil
        journey.questions = StoryJourneyQuestions.pick(for: target.stage, asked: journey.record.askedQuestions)
        journey.chosenQuestion = journey.questions.first
    }

    /// 换一问：本地轮换，不调模型。
    func swapJourneyQuestions() {
        let journey = storyJourney
        journey.record.askedQuestions.append(contentsOf: journey.questions.filter { !journey.record.askedQuestions.contains($0) })
        journey.questions = StoryJourneyQuestions.pick(for: journey.target.stage, asked: journey.record.askedQuestions,
                                                       skipping: journey.questions)
        journey.chosenQuestion = journey.questions.first
    }

    /// 这一回合立的人站在哪一边。
    var journeyBond: StoryJourneyBond? {
        let journey = storyJourney
        if case .person(let id) = journey.target, let person = journey.record.people.first(where: { $0.id == id }) {
            return person.bond
        }
        return journey.pendingBond
    }

    /// 这一步是第几步。还没落进存档的新一步排在最后。
    func journeyStepNumber(_ id: UUID) -> Int {
        (storyJourney.record.steps.firstIndex { $0.id == id } ?? storyJourney.record.steps.count) + 1
    }

    // MARK: - 分集

    /// 全剧集数：以作品框架为准，没写就按已建的集数。
    var journeyEpisodeTotal: Int { max(1, frame.episodeCount ?? session.project.episodes.count) }

    /// 全剧各批：挨着的、演同一步的几集一批。只有一集的戏不分集。
    var journeyBatches: [StoryJourneyAllocation.Batch] {
        journeyEpisodeTotal > 1 ? storyJourney.record.batches(total: journeyEpisodeTotal) : []
    }

    /// 这一回合对着的那一批。
    var journeyBatch: StoryJourneyAllocation.Batch? {
        guard case .episode(let number) = storyJourney.target else { return nil }
        return journeyBatches.first { $0.episodes.contains(number) }
    }

    /// 一批的状态：有一集没出就是空；都落定才算落定。
    func journeyBatchState(_ batch: StoryJourneyAllocation.Batch) -> StoryJourneyState {
        let states = batch.episodes.map { storyJourney.record.state(of: .episode($0)) }
        if states.contains(.empty) { return .empty }
        return states.allSatisfy { $0 == .settled } ? .settled : .shown
    }

    /// 这一回合的状态：分集看整批，别的看这一处。
    var journeyTurnState: StoryJourneyState {
        if let batch = journeyBatch { return journeyBatchState(batch) }
        return storyJourney.record.state(of: storyJourney.target)
    }

    static func journeyBatchTitle(_ batch: StoryJourneyAllocation.Batch) -> String {
        batch.episodes.count == 1 ? "第 \(batch.episodes.lowerBound) 集"
            : "第 \(batch.episodes.lowerBound)–\(batch.episodes.upperBound) 集"
    }

    static func journeyEpisodeBody(_ episode: StoryJourneyEpisode, isLast: Bool) -> String {
        "【情境】\(episode.situation)\n【交锋】\(episode.conflict)\n" + (isLast ? "【收场】" : "【留扣】") + episode.close
    }

    static func journeyLogline(_ episode: StoryJourneyEpisode) -> String {
        "《\(episode.title)》\(episode.situation)\(episode.conflict)收尾：\(episode.close)"
    }

    /// 把分集写进各集大纲：只改故事页建过、作者没动过的卡，没有就在那一集的大纲上新建；
    /// 作者自己的卡一张不碰。一句话梗概只写空着的，或仍是上次写的。全部经 `change`，一步撤销。
    func adoptJourneyEpisodes() {
        let journey = storyJourney
        let episodes = journey.record.episodes.sorted { $0.episode < $1.episode }
        guard !episodes.isEmpty else { return }
        let total = journeyEpisodeTotal
        var ledger = journey.record.adoption ?? BaguaAdoptionLedger()
        var written = 0
        var skippedCards: [Int] = []
        var skippedLoglines: [Int] = []
        var firstNew: UUID?

        change { next in
            let lane = next.lanes.first?.id
            for episode in episodes {
                let outcome = Self.upsertBaguaCard(
                    key: BaguaAdoptionLedger.episodeKey(episode.episode),
                    title: "第\(episode.episode)集 · \(episode.title)",
                    body: Self.journeyEpisodeBody(episode, isLast: episode.episode >= total),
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
                    if let lane { next.place(id, episode: episode.episode, lane: lane) }
                    if firstNew == nil { firstNew = id }
                    written += 1
                case .updated:
                    written += 1
                case .skipped:
                    skippedCards.append(episode.episode)
                case .unchanged:
                    break
                }
            }
        }

        var missing: [Int] = []
        for episode in episodes {
            guard let target = session.project.episodes.first(where: { $0.ordinal == episode.episode }) else {
                missing.append(episode.episode)
                continue
            }
            let key = BaguaAdoptionLedger.loglineKey(episode.episode)
            let line = Self.journeyLogline(episode)
            let now = target.logline
            if now == line { ledger.written[key] = line; continue }
            if now.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || now == ledger.written[key] {
                target.logline = line
                ledger.written[key] = line
            } else {
                skippedLoglines.append(episode.episode)
            }
        }

        journey.record.adoption = ledger
        var notes = [written == 0 ? "各集大纲已经是最新的。" : "写进了 \(written) 集的大纲，正文页的节拍条上看得到。"]
        if !skippedCards.isEmpty { notes.append("第\(Self.episodeList(skippedCards))集的大纲卡你改过，没有覆盖。") }
        if !skippedLoglines.isEmpty { notes.append("第\(Self.episodeList(skippedLoglines))集的一句话梗概你写过，没有覆盖。") }
        if !missing.isEmpty { notes.append("第\(Self.episodeList(missing))集还没建，只写了大纲卡，没写一句话梗概。") }
        journey.adoptionNotes = notes
        if let firstNew { revealBeatID = firstNew }
        persistStoryJourney()
    }

    // MARK: - 回到正文

    /// 正文页节拍条上的位置：本集演的是故事页的第几步。
    struct JourneyPlacement: Equatable {
        var episode: Int
        var stepLabel: String
        var stepTitle: String
        var title: String?
        var previousClose: String?
        var isLast: Bool
    }

    /// 本集在故事线上的位置。故事页还没走出一步，或这一集不在集数之内，就没有。
    func journeyPlacement(for episode: Int) -> JourneyPlacement? {
        loadStoryJourneyIfNeeded()
        let record = storyJourney.record
        let total = journeyEpisodeTotal
        let units = record.units
        guard !units.isEmpty, episode >= 1, episode <= total else { return nil }
        let span = StoryJourneyAllocation.episodeSpans(steps: units.count, episodes: total)[episode - 1]
        let isEnding = record.ending?.isDrafted == true && span.upperBound == units.count
        let label = span.count > 1 ? "第\(span.lowerBound)–\(span.upperBound)步"
            : (isEnding ? "收场" : "第\(span.lowerBound)步")
        let previous = record.episodes.first { $0.episode == episode - 1 }?.close
        return JourneyPlacement(
            episode: episode, stepLabel: label, stepTitle: units[span.upperBound - 1].title,
            title: record.episodes.first { $0.episode == episode }?.title,
            previousClose: previous.flatMap { $0.isEmpty ? nil : $0 }, isLast: episode >= total)
    }

    /// 从正文页回故事页，落在这一集所在的那一处。
    func openJourney(episode: Int) {
        loadStoryJourneyIfNeeded()
        let record = storyJourney.record
        if let batch = record.batch(holding: episode, total: journeyEpisodeTotal), journeyEpisodeTotal > 1,
           record.ending?.isDrafted == true {
            return openJourney(.episode(batch.episodes.lowerBound))
        }
        openJourneyFrontier()
    }

    /// 「看一眼」对照本集梗概时带去的参照。本集在故事页还没有梗概就没有。
    func glanceJourney(episode: Int) -> GlanceBagua? {
        loadStoryJourneyIfNeeded()
        let record = storyJourney.record
        guard let outline = record.episodes.first(where: { $0.episode == episode }),
              let placement = journeyPlacement(for: episode) else { return nil }
        let lead = record.who.map { "\($0.name)：\($0.task)" }
        return GlanceBagua(
            episode: episode, fold: "\(placement.stepLabel)《\(placement.stepTitle)》", trigram: "故事页",
            mainBrain: lead, title: outline.title, situation: outline.situation, conflict: outline.conflict,
            ending: outline.close, endingMode: placement.isLast ? "收场" : "留扣")
    }

    /// 这一回合现在出不了戏的缘故；出得了就是 nil。
    var journeyBlocker: String? {
        let journey = storyJourney
        if !frame.hasGenre { return "先在上面的作品框架里写下类型：AI 不替你猜这是什么戏。" }
        switch journey.target.stage {
        case .who:
            return nil
        case .stake:
            return journey.record.who == nil ? "先定下讲谁。" : nil
        case .world:
            if frame.world.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "先在作品框架里写下时代与世界：AI 不替你定时代。"
            }
            return journey.record.stake == nil ? "先定下他要什么。" : nil
        case .people, .steps:
            return journey.record.stake == nil ? "先定下他要什么。" : nil
        case .ending:
            if journey.record.steps.isEmpty { return "先走几步，再收场。" }
            return journey.record.ending?.got == nil ? "先定下他拿到了没有：收场只由你定。" : nil
        case .episodes:
            if journeyEpisodeTotal <= 1 { return "这部戏只有一集，不用分集。集数写在作品框架里。" }
            if journey.record.ending?.isDrafted != true { return "先收场，再分集：分集要照着走完的各步来分。" }
            return journeyBatch == nil ? "这一集不在集数之内。" : nil
        }
    }

    // MARK: - 出戏、摊牌

    /// 把作者这一回合说的话记下，出戏；试映的关接着摊牌。同一次点击。
    func drawJourney(settings: AISettingsStore) {
        let journey = storyJourney
        guard !journey.isRunning, journeyBlocker == nil else { return }
        let target = journey.target
        let bond = journeyBond
        let answer = journey.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let wish = journey.wish.trimmingCharacters(in: .whitespacesAndNewlines)
        var notes = journey.record.notes(for: target)
        if !answer.isEmpty {
            let question = journey.chosenQuestion ?? ""
            notes.append(StoryJourneyNote(kind: .lived, question: question, answer: answer))
            if !question.isEmpty, !journey.record.askedQuestions.contains(question) {
                journey.record.askedQuestions.append(question)
            }
        }
        if !wish.isEmpty { notes.append(StoryJourneyNote(kind: .wish, answer: wish)) }
        journey.record.notes[target.key] = notes
        journey.answer = ""
        journey.wish = ""
        journey.errorMessage = nil
        journey.running = "出戏中"
        persistStoryJourney()

        let frameText = frame.materialText
        let projectID = session.project.id
        journey.work = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let store = try LockedBundleStore.project(projectID)
                let client = try await self.journeyClient(settings: settings)
                let before = journey.record
                if let batch = self.journeyBatch {
                    let total = self.journeyEpisodeTotal
                    journey.record = try await Self.journeyTimed(Self.journeyDraftLimit, "出戏") {
                        try await StoryJourneyService.draftEpisodes(batch, total: total, record: before,
                                                                    frame: frameText, store: store, client: client)
                    }
                } else {
                    journey.record = try await Self.journeyTimed(Self.journeyDraftLimit, "出戏") {
                        try await StoryJourneyService.draftChecked(target, bond: bond, record: before,
                                                                   frame: frameText, store: store, client: client)
                    }
                }
                journey.pendingBond = nil
                journey.record.rivals[target.key] = nil
                // 一步戏一次出两版，走不同的路，作者二选一；另一版出不来就只有一版
                if case .step(let id) = target {
                    journey.running = "再出另一版"
                    let drafted = journey.record
                    journey.record.rivals[target.key] = try? await Self.journeyTimed(Self.journeyDraftLimit, "另一版") {
                        try await StoryJourneyService.draftRival(of: id, record: drafted, frame: frameText, store: store, client: client)
                    }
                }
                self.persistStoryJourney()
                if target.stage.isScreened, journey.record.rivals[target.key] == nil, !Task.isCancelled {
                    await self.showJourneyCards(target, frame: frameText, store: store, client: client)
                }
            } catch {
                if !Task.isCancelled { journey.errorMessage = error.localizedDescription }
            }
            // 被取消的那一趟不收尾：作者可能已经开始了下一趟
            guard !Task.isCancelled else { return }
            journey.running = nil
            journey.work = nil
        }
    }

    /// 出戏最多等这么久；摊牌是两次短调用，等得短一些。网页版的模型慢，留得宽。
    static let journeyDraftLimit = 300
    static let journeyCardsLimit = 180

    /// 摊牌。牌只是参考：猜不回来不算这一回合失败，戏已经在了，作者照样可以落定。
    private func showJourneyCards(_ target: StoryJourneyTarget, frame frameText: String, store: LockedBundleStore,
                                  client: any StoryAICompleting) async {
        let journey = storyJourney
        journey.running = "盲猜观众在猜"
        let record = journey.record
        do {
            let screened = try await Self.journeyTimed(Self.journeyCardsLimit, "盲猜") {
                try await StoryJourneyService.screen(target, record: record, frame: frameText, store: store, client: client)
            }
            if case .step(let id) = target, let index = journey.record.steps.firstIndex(where: { $0.id == id }) {
                journey.record.steps[index].drift = screened.drift
            }
            journey.record.record(screened.screening, for: target)
            persistStoryJourney()
        } catch {
            guard !Task.isCancelled else { return }
            journey.errorMessage = "盲猜观众这次没猜回来（\(error.localizedDescription)）。戏已经出了，牌只是参考：可以直接落定，也可以再让观众猜一次。"
        }
    }

    /// 等一件事，最多等 seconds 秒；到点就掐掉并说明白，不让界面一直转。
    static func journeyTimed<T: Sendable>(_ seconds: Int, _ what: String,
                                          _ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let worker = Task { @MainActor in try await work() }
        let timer = Task {
            try await Task.sleep(for: .seconds(seconds))
            worker.cancel()
        }
        defer { timer.cancel() }
        do {
            return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        } catch {
            if !Task.isCancelled, worker.isCancelled {
                throw WorkbenchError.message("\(what)等了 \(seconds) 秒模型还没回话，先停下了。多半是模型那边卡住或拒答，可以再试一次")
            }
            throw error
        }
    }

    /// 作者取消正在跑的这一趟。已经出好的戏留着。
    func cancelJourney() {
        let journey = storyJourney
        guard journey.isRunning else { return }
        journey.work?.cancel()
        journey.work = nil
        journey.running = nil
        journey.errorMessage = "已取消。已经出好的戏留着。"
    }

    /// 只摊牌：改过字以后再看一次观众怎么猜。
    func screenJourney(settings: AISettingsStore) {
        let journey = storyJourney
        let target = journey.target
        guard !journey.isRunning, target.stage.isScreened, journey.record.actual(for: target) != nil else { return }
        journey.errorMessage = nil
        journey.running = "盲猜观众在猜"
        let frameText = frame.materialText
        let projectID = session.project.id
        journey.work = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                await self.showJourneyCards(target, frame: frameText, store: try LockedBundleStore.project(projectID),
                                            client: try await self.journeyClient(settings: settings))
            } catch {
                journey.errorMessage = error.localizedDescription
            }
            // 被取消的那一趟不收尾：作者可能已经开始了下一趟
            guard !Task.isCancelled else { return }
            journey.running = nil
            journey.work = nil
        }
    }

    private func journeyClient(settings: AISettingsStore) async throws -> any StoryAICompleting {
        #if DEBUG
        if CreativePreviewClient.isEnabled { return CreativePreviewClient() }
        #endif
        return DeepSeekClient(configuration: try await settings.readyConfiguration(for: .draft))
    }

    // MARK: - 二选一、手改、形状

    /// 这一回合等作者挑的另一版。
    var journeyRival: StoryJourneyStep? { storyJourney.record.rivals[storyJourney.target.key] }

    /// 作者在两版里挑了一版：挑的那一版留下，接着摊牌。
    func chooseJourney(rival: Bool, settings: AISettingsStore) {
        let journey = storyJourney
        guard !journey.isRunning, case .step(let id) = journey.target,
              let other = journey.record.rivals[journey.target.key],
              let index = journey.record.steps.firstIndex(where: { $0.id == id }) else { return }
        if rival { journey.record.steps[index] = other }
        journey.record.rivals[journey.target.key] = nil
        persistStoryJourney()
        screenJourney(settings: settings)
    }

    /// 作者直接改落出来的字。改过的标「作者改过」；摊过的牌随之作废，要再落定。
    func editJourneyLine(_ line: String, to text: String) {
        let journey = storyJourney
        var record = journey.record
        let parts = line.split(separator: ":").map(String.init)
        guard let field = parts.last else { return }
        switch journey.target {
        case .who:
            guard var who = record.who else { return }
            switch field { case "name": who.name = text; case "identity": who.identity = text; case "task": who.task = text; default: return }
            who.authorEdited = true
            record.who = who
        case .stake:
            guard var stake = record.stake else { return }
            switch field { case "want": stake.want = text; case "fear": stake.fear = text; case "block": stake.block = text; case "price": stake.price = text; default: return }
            stake.authorEdited = true
            record.stake = stake
        case .person(let id):
            guard let index = record.people.firstIndex(where: { $0.id == id }) else { return }
            switch field { case "name": record.people[index].name = text; case "identity": record.people[index].identity = text; case "want": record.people[index].want = text; case "price": record.people[index].price = text; case "pull": record.people[index].pull = text; default: return }
            record.people[index].authorEdited = true
        case .step(let id):
            guard let index = record.steps.firstIndex(where: { $0.id == id }) else { return }
            switch field { case "title": record.steps[index].title = text; case "action": record.steps[index].action = text; case "hook": record.steps[index].hook = text; default: return }
            record.steps[index].authorEdited = true
        case .ending:
            guard var ending = record.ending else { return }
            switch field { case "title": ending.title = text; case "action": ending.action = text; default: return }
            ending.authorEdited = true
            record.ending = ending
        case .episode:
            guard parts.count == 2, let number = Int(parts[0]),
                  let index = record.episodes.firstIndex(where: { $0.episode == number }) else { return }
            switch field { case "title": record.episodes[index].title = text; case "situation": record.episodes[index].situation = text; case "conflict": record.episodes[index].conflict = text; case "close": record.episodes[index].close = text; default: return }
            record.episodes[index].authorEdited = true
        case .world:
            return
        }
        guard record != journey.record else { return }
        journey.record = record
        persistStoryJourney()
    }

    /// 作者自己定：这一步之后，他离要的东西有多远。再点同一格就交还给 AI 说的近了远了。
    func setJourneyDistance(_ level: Int, step id: UUID) {
        guard let index = storyJourney.record.steps.firstIndex(where: { $0.id == id }) else { return }
        let now = storyJourney.record.steps[index].distance
        storyJourney.record.steps[index].distance = now == level ? nil : level
        persistStoryJourney()
    }

    // MARK: - 作者判

    /// 作者说这一处落定，走向下一处。
    func acceptJourney() {
        let journey = storyJourney
        // 牌只是参考：观众还在猜的时候作者也可以落定，那一趟就不等了
        if journey.running == "盲猜观众在猜" {
            journey.work?.cancel()
            journey.running = nil
        }
        guard !journey.isRunning else { return }
        if let batch = journeyBatch {
            for episode in batch.episodes { journey.record.accept(.episode(episode)) }
        } else {
            journey.record.accept(journey.target)
        }
        persistStoryJourney()
        openJourneyFrontier()
    }

    /// 再走一步。
    func addJourneyStep() { openJourney(.step(UUID())) }

    /// 再立一个人。
    func addJourneyPerson(_ bond: StoryJourneyBond) { openJourney(.person(UUID()), bond: bond) }

    /// 去收场。
    func openJourneyEnding() { openJourney(.ending) }

    /// 收场只由作者定：他拿到了没有。
    func setJourneyEnding(got: StoryJourneyEnding.Got) {
        var ending = storyJourney.record.ending ?? StoryJourneyEnding()
        ending.got = got
        storyJourney.record.ending = ending
        persistStoryJourney()
    }

    /// 收场只由作者定：他交出了什么。
    func setJourneyEnding(paid: String) {
        var ending = storyJourney.record.ending ?? StoryJourneyEnding()
        guard ending.paid != paid else { return }
        ending.paid = paid
        storyJourney.record.ending = ending
        persistStoryJourney()
    }

    // MARK: - 给界面的字

    /// 这一处写下的内容，一栏一行。key 不为空的那几栏作者可以直接改。
    func journeyLines(_ target: StoryJourneyTarget) -> [StoryJourneyLineItem] {
        let record = storyJourney.record
        func line(_ label: String, _ text: String, _ key: String? = nil) -> StoryJourneyLineItem {
            StoryJourneyLineItem(label: label, text: text, key: key)
        }
        switch target {
        case .who:
            guard let who = record.who, !who.isEmpty else { return [] }
            return [line("谁", who.name, "name"), line("身份", who.identity, "identity"), line("非做不可", who.task, "task")]
        case .stake:
            guard let stake = record.stake, !stake.isEmpty else { return [] }
            return [line("他要的", stake.want, "want"), line("最怕失去", stake.fear, "fear"),
                    line("拦住他的", stake.block, "block"), line("得交出", stake.price, "price")]
        case .world:
            guard let world = record.world, !world.isEmpty else { return [] }
            return world.places.map { line("地方", "\($0.name)：\($0.detail)") }
                + world.props.map { line("东西", "\($0.name)：\($0.detail)") }
                + world.rules.map { line("规矩", "\($0.rule)。违者：\($0.price)") }
        case .person(let id):
            guard let person = record.people.first(where: { $0.id == id }) else { return [] }
            return [line("谁", person.name, "name"), line("身份", person.identity, "identity"), line("他要的", person.want, "want"),
                    line("得付出", person.price, "price"), line("对主角", person.pull, "pull")]
        case .step(let id):
            guard let step = record.steps.first(where: { $0.id == id }) else { return [] }
            return [line("", step.title, "title"), line("发生的事", step.action, "action"), line("留下的钩子", step.hook, "hook")]
        case .ending:
            guard let ending = record.ending, ending.isDrafted else { return [] }
            return [line("", ending.title, "title"), line("最后一步", ending.action, "action")]
        case .episode(let number):
            let numbers = journeyBatch.map { Array($0.episodes) } ?? [number]
            return record.episodes.filter { numbers.contains($0.episode) }.sorted { $0.episode < $1.episode }.flatMap { episode in
                [line("第 \(episode.episode) 集", episode.title, "\(episode.episode):title"),
                 line("情境", episode.situation, "\(episode.episode):situation"),
                 line("交锋", episode.conflict, "\(episode.episode):conflict"),
                 line(episode.episode >= journeyEpisodeTotal ? "收场" : "留扣", episode.close, "\(episode.episode):close")]
            }
        }
    }

    /// 这一处是从作者哪句话长出来的。核对过才有。
    func journeyFrom(_ target: StoryJourneyTarget) -> String? {
        let record = storyJourney.record
        switch target {
        case .who: return record.who?.from
        case .stake: return record.stake?.from
        case .world: return record.world?.from
        case .person(let id): return record.people.first { $0.id == id }?.from
        case .step(let id): return record.steps.first { $0.id == id }?.from
        case .ending: return record.ending?.from
        case .episode(let number): return record.episodes.first { $0.episode == number }?.from
        }
    }

    /// 全剧一页：把落下的各处按次序拼成一份白话的故事。纯拼装，不调模型。
    var journeySheet: String {
        let record = storyJourney.record
        var parts: [String] = []
        if let who = record.who, !who.isEmpty {
            parts.append("【讲谁】\(who.name)，\(who.identity)。\(who.task)")
        }
        if let stake = record.stake, !stake.isEmpty {
            parts.append("【他要什么】要的：\(stake.want)\n最怕失去：\(stake.fear)\n拦住他的：\(stake.block)\n得交出：\(stake.price)")
        }
        let world = journeyLines(.world).map { "\($0.label)　\($0.text)" }
        if !world.isEmpty { parts.append("【他活在哪】\n" + world.joined(separator: "\n")) }
        if !record.people.isEmpty {
            parts.append("【身边的人】\n" + record.people.map {
                "\($0.bond.title)　\($0.name)，\($0.identity)。要的：\($0.want)。\($0.pull)"
            }.joined(separator: "\n"))
        }
        if !record.steps.isEmpty {
            parts.append("【一步一步】\n" + record.steps.enumerated().map {
                "\($0 + 1). \($1.title)\n\($1.action)\n　\($1.hook)"
            }.joined(separator: "\n\n"))
        }
        if let ending = record.ending, ending.isDrafted {
            parts.append("【收场】\(ending.title)\n\(ending.action)")
        }
        if !record.episodes.isEmpty {
            parts.append("【一集一集】\n" + record.episodes.sorted { $0.episode < $1.episode }.map {
                "第 \($0.episode) 集 · \($0.title)\n\($0.situation)\($0.conflict)\n　\($0.close)"
            }.joined(separator: "\n\n"))
        }
        return parts.joined(separator: "\n\n")
    }
}

/// 故事页上一栏字。key 不为空，作者可以直接改。
nonisolated struct StoryJourneyLineItem: Identifiable, Equatable, Sendable {
    var label: String
    var text: String
    var key: String?
    var id: String { (key ?? label) + "|" + text }
}
