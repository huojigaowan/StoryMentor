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
    /// 作者自己问自己的那一问；写了就用它，不用题库里的
    var ownQuestion = ""
    /// 作者亲手写的这一处：出戏之前他自己先说的那一句
    var own = ""
    /// 这一回合请作者「再看一眼」的那一种看法
    var move: StoryJourneyMove = .notice
    /// 作者再看一眼时新注意到的
    var noticed = ""
    /// 作者点开了「再看一眼」。一回合默认只摊开一个框，别的收成一行，点了才展开
    var asksAgain = false
    /// 作者点开了「你先写」
    var writesOwn = false
    /// 作者点开了「自己问自己一句」
    var asksOwn = false
    /// 翻牌之前作者猜的那一句，还没翻。走开时跟着那一轮扣着的牌存下，回来还在
    var foreseen = ""
    /// 作者点开了回头看那一栏
    var looksBack = false
    /// 回头看时作者写的，还没记下
    var lookBack = ""
    /// 正在做什么：「出戏中」「盲猜观众在猜」
    var running: String?
    var errorMessage: String?
    /// 上一次写入各集大纲留给作者的话：写了几集、哪几集作者改过没覆盖
    var adoptionNotes: [String] = []
    /// 走开时各处写了一半的，回来还在。只在这次开着 app 时留着
    var drafts: [String: StoryJourneyDraft] = [:]
    /// 这一趟出戏把作者的字记下之前的样子。没出成（失败或取消）就照它把字放回输入框，像这一趟没出过
    var drawUndo: StoryJourneyDrawUndo?

    /// 正在跑的那一趟：作者可以取消
    @ObservationIgnored var work: Task<Void, Never>?

    var isRunning: Bool { running != nil }
    /// 正在出戏：这一处的字出完就换掉，这时改它白改
    var isDrafting: Bool { running == "出戏中" }

    /// 这一回合眼下写着的几栏，连同对着的那几问和那一种看法
    var words: StoryJourneyDraft {
        StoryJourneyDraft(questions: questions, chosenQuestion: chosenQuestion, ownQuestion: ownQuestion,
                          answer: answer, own: own, noticed: noticed, move: move)
    }

    /// 新的一回合：除了「看眼前」那一个框，别的都收成一行。
    func foldUp() {
        asksAgain = false
        writesOwn = false
        asksOwn = false
        looksBack = false
    }
}

/// 一回合写了一半的：答的那一句、自己问的那一句、亲手写的、新看见的，连同当时对着的那几问和那一种看法
/// （字是对着它们写的，回来要对得上）。
nonisolated struct StoryJourneyDraft: Equatable, Sendable {
    var questions: [String]
    var chosenQuestion: String?
    var ownQuestion: String
    var answer: String
    var own: String
    var noticed: String
    var move: StoryJourneyMove

    var hasWords: Bool {
        [ownQuestion, answer, own, noticed].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// 照着摆出来的某一问写了答：那几问得跟着字留下，字是答它的
    var answersAQuestion: Bool { !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// 一趟出戏把作者的字记下之前的样子：没出成就照它退回去。
nonisolated struct StoryJourneyDrawUndo: Sendable {
    var target: StoryJourneyTarget
    var bond: StoryJourneyBond?
    /// 作者写下的那几栏，连同对着的那几问和那一种看法
    var words: StoryJourneyDraft
    /// 这一趟记在那一处名下的几条（只退这几条：等的时候别处记到同一处的，比如正文里长出来的，照样留着）
    var added: [UUID] = []
    /// 这一趟才记成「问过」的那一问
    var asked: String?
    /// 这一趟才记下的那一种看法
    var usedMove: String?
    var quietTurns: Int
    var turns: Int
}

nonisolated extension StoryJourneyRecord {
    /// 退回一趟没出成的出戏记下的：那几条、问过的那一问、用过的那一种看法、回合数。
    mutating func revert(_ undo: StoryJourneyDrawUndo) {
        let kept = notes(for: undo.target).filter { !undo.added.contains($0.id) }
        notes[undo.target.key] = kept.isEmpty ? nil : kept
        if let asked = undo.asked, let index = askedQuestions.lastIndex(of: asked) { askedQuestions.remove(at: index) }
        if let move = undo.usedMove, let index = usedMoves.lastIndex(of: move) { usedMoves.remove(at: index) }
        quietTurns = undo.quietTurns
        turns = undo.turns
    }
}

/// 故事页：一回合一屏。作者答一句真事，AI 把它落成戏，再把牌摊开——观众会怎么猜、
/// 局面变了没有、离他要的近了还是远了、哪句来自作者。过不过由作者判，AI 不判。
extension ScreenplayPlanningController {
    /// 身边至少先立这三个位置的人
    var journeyCoreBonds: [StoryJourneyBond] { StoryJourneyBond.core(in: storyJourney.record.form) }

    // MARK: - 读写

    func loadStoryJourneyIfNeeded() {
        let journey = storyJourney
        guard !journey.loaded else { return }
        journey.loaded = true
        if let record = StoryJourneyStore.read(projectID: session.project.id) { journey.record = record }
        openJourneyFrontier()
    }

    func persistStoryJourney() {
        var record = storyJourney.record
        // 正在出戏：这一趟记下的还不算数，先不写进存档——出成了才写。等的时候关了 app，存档里不留作者看不见的字
        // （新的一步、新立的人更会挂在一个再也打不开的编号下；讲谁这类第一次出戏的，框是空的、字却悄悄跟着下一回发出去），
        // 记数也不多算。代价是这一趟写的字跟没交出去的框里的字一样，只在这次开着 app 时留着
        if let undo = storyJourney.drawUndo { record.revert(undo) }
        StoryJourneyStore.write(record, projectID: session.project.id)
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
        if let bond = journeyCoreBonds.first(where: { bond in !record.people.contains { $0.bond == bond } }) {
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
        // 英雄之旅十二站走完就到头：一集的戏停在最后一站
        if record.isJourneyComplete {
            if let batch = journeyBatches.first(where: { journeyBatchState($0) != .settled }) {
                return openJourney(.episode(batch.episodes.lowerBound))
            }
            if let last = record.steps.last { return openJourney(.step(last.id)) }
        }
        openJourney(.step(UUID()))
    }

    /// 打开一回合。立一个新的人时给出他站在哪一边。
    func openJourney(_ target: StoryJourneyTarget, bond: StoryJourneyBond? = nil) {
        let journey = storyJourney
        guard !journey.isRunning else { return }
        let here = journey.words
        var draft: StoryJourneyDraft?
        if target != journey.target {
            // 走开时作者写下的字不白丢：回头看写了的记下（没写的不算看过，回来还问）；
            // 翻牌前写了一半的猜，跟着那一轮扣着的牌存下；这一回合别的几栏写了一半的，按这一处存着。回来都还在
            if journeyLookBack != nil, !journey.lookBack.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                settleJourneyLookBack(keeping: true)
            }
            stashJourneyForesight()
            journey.drafts[journeyDraftKey(journey.target, bond: journey.pendingBond)] = here.hasWords ? here : nil
            draft = journey.drafts.removeValue(forKey: journeyDraftKey(target, bond: bond))
            let waiting = journey.record.screenings[target.key]
            journey.foreseen = waiting?.faceDown == true ? (waiting?.foreseen ?? "") : ""
            journey.lookBack = ""
        } else if here.hasWords {
            // 同一处重开（换了走法、跳过或加了一站、把跳过的站摆回来、点了左栏正对着的这一处）：写下的字原样留着
            draft = here
        }
        journey.target = target
        journey.pendingBond = bond
        journey.foldUp()
        journey.errorMessage = nil
        journey.answer = draft?.answer ?? ""
        journey.ownQuestion = draft?.ownQuestion ?? ""
        journey.own = draft?.own ?? ""
        journey.noticed = draft?.noticed ?? ""
        journey.move = draft?.move ?? StoryJourneyMove.next(after: journey.record.usedMoves)
        // 问题跟着答的那一句走：照着某一问写了答，那几问原样留着（字是答它的，悄悄换了问，答就对不上了）；
        // 没答，就按这一处现在的样子重抽——站可能跳过了、换了，走法也可能换了
        if let draft, draft.answersAQuestion {
            journey.questions = draft.questions
            journey.chosenQuestion = draft.chosenQuestion
        } else {
            journey.questions = StoryJourneyQuestions.pick(for: target, in: journey.record)
            journey.chosenQuestion = journey.questions.first
        }
    }

    /// 写了一半的按哪一处存。还没落进存档的新一步只有一个位置（排在最后），新立的人按他站哪一边。
    private func journeyDraftKey(_ target: StoryJourneyTarget, bond: StoryJourneyBond?) -> String {
        guard !storyJourney.record.holds(target) else { return target.key }
        switch target {
        case .step: return "step:new"
        case .person: return "person:new:" + (bond?.rawValue ?? "")
        default: return target.key
        }
    }

    // MARK: - 这条路由作者定

    /// 还什么都没落的时候，走法可以换。落了第一样以后，前面几关的意思已经跟着走法定了。
    var journeyCanChooseForm: Bool {
        let record = storyJourney.record
        return record.who == nil && record.stake == nil && record.people.isEmpty && record.steps.isEmpty
    }

    func setJourneyForm(_ form: StoryJourneyForm) {
        let journey = storyJourney
        guard !journey.isRunning, journeyCanChooseForm, journey.record.form != form else { return }
        journey.record.form = form
        persistStoryJourney()
        openJourneyFrontier()
    }

    /// 这一回合对着的是这条路上的第几站（从 0 数起）。不是一站一站走的戏，或这一回合不在站上，就没有。
    var journeyStationIndex: Int? {
        let journey = storyJourney
        guard journey.record.form == .hero, case .step(let id) = journey.target else { return nil }
        let index = journey.record.steps.firstIndex { $0.id == id } ?? journey.record.steps.count
        return journey.record.stations.indices.contains(index) ? index : nil
    }

    /// 这一站还没走到：可以跳过，也可以在它前面加一站。
    var journeyStationIsAhead: Bool {
        guard let index = journeyStationIndex else { return false }
        return index >= storyJourney.record.steps.count
    }

    /// 作者改站名或这一站做什么。
    func editJourneyStation(title: String? = nil, job: String? = nil) {
        // 等的时候不改：出戏、出另一版都照原来的站名出，这时改了，出回来的就和站名对不上。
        // 观众盲猜那一会儿用不着站名，也一起不改，跟左栏一样：等完了再改
        guard !storyJourney.isRunning, let index = journeyStationIndex else { return }
        let before = storyJourney.record
        storyJourney.record.editStation(at: index, title: title, job: job)
        guard storyJourney.record != before else { return }
        persistStoryJourney()
    }

    /// 跳过这一站：下一站顶上来。
    func skipJourneyStation() {
        let journey = storyJourney
        guard !journey.isRunning, journeyStationIsAhead, let index = journeyStationIndex else { return }
        journey.record.skipStation(at: index)
        persistStoryJourney()
        openJourney(journey.target)
    }

    /// 在这一站前面加一站，叫什么、做什么由作者写。
    func insertJourneyStation() {
        let journey = storyJourney
        guard !journey.isRunning, journeyStationIsAhead, let index = journeyStationIndex else { return }
        journey.record.insertStation(at: index)
        persistStoryJourney()
        openJourney(journey.target)
    }

    /// 把跳过的站摆回来。
    func restoreJourneyStations() {
        let journey = storyJourney
        guard !journey.isRunning else { return }
        journey.record.restoreStations()
        persistStoryJourney()
        openJourney(journey.target)
    }

    // MARK: - 观众猜到的，避不避由作者定

    /// 这一处观众猜到过走向，作者才有得选。
    var journeyHasGuessed: Bool { !storyJourney.record.avoided(for: storyJourney.target).isEmpty }

    var journeyAvoidsGuessed: Bool {
        get { storyJourney.record.avoiding[storyJourney.target.key] == true }
        set {
            storyJourney.record.avoiding[storyJourney.target.key] = newValue ? true : nil
            persistStoryJourney()
        }
    }

    // MARK: - 作者先写

    /// 请作者先写一句时，输入框里的话。
    var journeyOwnPrompt: String {
        let journey = storyJourney
        switch journey.target {
        case .who: return "你先说一句：他是谁，日子怎么过"
        case .stake: return journey.record.form == .hero ? "你先说一句：他心里缺的是什么" : "你先说一句：他要什么，怕失去什么"
        case .world: return "你先说一句：这件事发生在什么样的地方"
        case .person: return "你先说一句：这个人怎么对他"
        case .step: return journey.record.form == .hero ? "你先说一句：这一站发生了什么" : "你先说一句：这一步发生了什么"
        case .ending: return "你先说一句：最后那一下是什么样"
        case .episode: return "你先说一句：这几集怎么走到那儿"
        }
    }

    /// 这一步有几版摆着等作者挑：AI 落的另一版，或作者亲手写的那一版。
    var journeyChoicePending: Bool {
        let key = storyJourney.target.key
        return storyJourney.record.rivals[key] != nil || storyJourney.record.owns[key] != nil
    }

    /// 作者亲手写的那一版，等着和 AI 落的摆在一起挑。
    var journeyOwnVersion: String? { storyJourney.record.owns[storyJourney.target.key] }

    // MARK: - 正文里长出来的

    /// 这一集演的是故事线上的哪一处。
    func journeyTarget(forEpisode episode: Int) -> StoryJourneyTarget? {
        loadStoryJourneyIfNeeded()
        let record = storyJourney.record
        let total = journeyEpisodeTotal
        let units = record.units
        guard !units.isEmpty, episode >= 1, episode <= total else { return nil }
        let span = StoryJourneyAllocation.episodeSpans(steps: units.count, episodes: total)[episode - 1]
        if record.ending?.isDrafted == true, span.upperBound == units.count { return .ending }
        return record.steps.indices.contains(span.upperBound - 1) ? .step(record.steps[span.upperBound - 1].id) : nil
    }

    /// 写正文时长出来的、和原来想的不一样的地方，记回故事线上那一处。正文为准：这不是偏差，是新看见的。
    @discardableResult
    func noteJourneyGrowth(episode: Int, text: String) -> Bool {
        let grown = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !grown.isEmpty, let target = journeyTarget(forEpisode: episode) else { return false }
        storyJourney.record.notes[target.key, default: []].append(
            StoryJourneyNote(kind: .grown, question: "第 \(episode) 集的正文里", answer: grown))
        persistStoryJourney()
        return true
    }

    /// 换一问：本地轮换，不调模型。
    func swapJourneyQuestions() {
        let journey = storyJourney
        // 正在出戏：没出成要原样放回这几问，这时换了就对不上
        guard !journey.isDrafting else { return }
        journey.record.askedQuestions.append(contentsOf: journey.questions.filter { !journey.record.askedQuestions.contains($0) })
        journey.questions = StoryJourneyQuestions.pick(for: journey.target, in: journey.record, skipping: journey.questions)
        journey.chosenQuestion = journey.questions.first
    }

    // MARK: - 再看一眼

    /// 这一回合请作者怎么再看一眼：还没出戏，对着他自己刚写的话；出了戏，对着那版戏。
    var journeyMovePrompt: String {
        let journey = storyJourney
        guard journeyTurnState != .empty else { return journey.move.aboutYours }
        var station: String?
        if case .step(let id) = journey.target { station = journey.record.station(for: id)?.title }
        return journey.move.aboutDraft(station: station)
    }

    /// 换一种看法：本地轮换。写了字就不换：那一句是对着这一种看法写的，记下时要记对。
    func swapJourneyMove() {
        let journey = storyJourney
        guard !journey.isDrafting, journey.noticed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        journey.move = StoryJourneyMove.next(after: journey.record.usedMoves + [journey.move.rawValue], skipping: journey.move)
    }

    /// 「再看一眼」写下的：成一条「新看见的」，连同那一种看法；用过的看法记下，下一回换一种。没写就没有。
    /// 出戏、往下走都走这里。
    private func takeJourneyNoticed() -> StoryJourneyNote? {
        let journey = storyJourney
        let noticed = journey.noticed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !noticed.isEmpty else { return nil }
        let note = StoryJourneyNote(kind: .noticed, question: journeyMovePrompt, answer: noticed,
                                    echo: journeyNoticeEchoes ? true : nil)
        journey.record.usedMoves.append(journey.move.rawValue)
        journey.record.quietTurns = 0
        return note
    }

    /// 「再看一眼」摊开着没有：作者点开了，或已经写了字。默认收成一行，那一行就是这一回合那一问本身，问法每回合换。
    var journeyLooksAgainOpen: Bool {
        storyJourney.asksAgain || !storyJourney.noticed.isEmpty
    }

    /// 「你先写」摊开着没有。
    var journeyWritesOwnOpen: Bool {
        storyJourney.writesOwn || !storyJourney.own.isEmpty
    }

    /// 「自己问自己一句」摊开着没有。
    var journeyAsksOwnOpen: Bool {
        storyJourney.asksOwn || !storyJourney.ownQuestion.isEmpty
    }

    /// 连着几回合没再看一眼：收着的那一行也淡下去，不再招呼。作者想看时照样点得开。
    var journeyIsQuiet: Bool {
        storyJourney.record.quietTurns >= StoryJourneyNoticing.quietAfter && !storyJourney.asksAgain
    }

    // MARK: - 先猜后翻

    /// 这一处眼下那一轮牌。内容改过，牌就作废，那时没有。
    var journeyScreening: StoryJourneyScreening? {
        let record = storyJourney.record
        let target = storyJourney.target
        guard let screening = record.screenings[target.key], screening.tested == record.fingerprint(for: target) else { return nil }
        return screening
    }

    /// 翻牌之前请作者猜的那一句。
    var journeyForesightPrompt: String {
        StoryJourneyForesight.prompt(for: storyJourney.target, in: storyJourney.record)
    }

    /// 翻牌。作者猜了一句，就跟牌摆在一起；不算对错，只记一个数。
    /// 正在出戏时不翻：出完了这一轮牌就换掉，翻了也白翻。
    func flipJourneyCards() {
        let journey = storyJourney
        guard !journey.isRunning, var screening = journeyScreening, screening.faceDown == true else { return }
        let guess = journey.foreseen.trimmingCharacters(in: .whitespacesAndNewlines)
        screening.faceDown = nil
        screening.foreseen = guess.isEmpty ? nil : guess
        journey.record.screenings[journey.target.key] = screening
        // 近了远了也是一张牌：翻开了才落到那一步上，故事线上的箭头和形状这时才跟着出来
        if case .step(let id) = journey.target, let drift = screening.drift,
           let index = journey.record.steps.firstIndex(where: { $0.id == id }) {
            journey.record.steps[index].drift = drift
        }
        if !guess.isEmpty { journey.record.foresaw += 1 }
        journey.foreseen = ""
        persistStoryJourney()
    }

    /// 走开时，翻牌前写了一半的猜跟着这一处扣着的那一轮牌存下（改过字、牌作废了也存：再猜一次时还在）。
    private func stashJourneyForesight() {
        let journey = storyJourney
        let key = journey.target.key
        guard var screening = journey.record.screenings[key], screening.faceDown == true else { return }
        let guess = journey.foreseen.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept: String? = guess.isEmpty ? nil : guess
        guard screening.foreseen != kept else { return }
        screening.foreseen = kept
        journey.record.screenings[key] = screening
        persistStoryJourney()
    }

    // MARK: - 回头看

    /// 回头看的那一处。
    struct JourneyLookBack: Equatable {
        var step: StoryJourneyStep
        /// 它在这条路上排第几（从 1 数起）
        var number: Int
        /// 「第 2 站「拒绝召唤」」，或「第 2 步「……」」
        var label: String
        var prompt: String
    }

    /// 走过几站，到了新的一站还没出戏时，挑一处先这样了的摆出来；没到时候就没有。
    var journeyLookBack: JourneyLookBack? {
        let record = storyJourney.record
        guard case .step(let id) = storyJourney.target, !record.steps.contains(where: { $0.id == id }),
              let index = StoryJourneyLookBack.pick(in: record) else { return nil }
        let step = record.steps[index]
        let label: String
        if let station = record.station(at: index) {
            label = "第 \(index + 1) 站「\(station.title)」"
        } else {
            label = step.title.isEmpty ? "第 \(index + 1) 步" : "第 \(index + 1) 步「\(step.title)」"
        }
        return JourneyLookBack(step: step, number: index + 1, label: label, prompt: StoryJourneyLookBack.prompt(in: record))
    }

    /// 回头看那一栏摊开着没有。默认收成一行，那一行就是那一问本身；点开或写了字才摊开。
    var journeyLooksBackOpen: Bool {
        storyJourney.looksBack || !storyJourney.lookBack.isEmpty
    }

    /// 记下回头看到的：记在那一处，算它的「新看见的」，故事线上那一行跟着换。那一处仍是先这样了的。
    func noteJourneyLookBack() {
        guard !storyJourney.isRunning else { return }
        settleJourneyLookBack(keeping: true)
    }

    /// 这次不看。写了一半的也不记。
    func skipJourneyLookBack() {
        guard !storyJourney.isRunning else { return }
        settleJourneyLookBack(keeping: false)
    }

    /// 回到那一处：看着它改，或照新看见的再出。写了的先记下。
    func openJourneyLookBack() {
        guard let look = journeyLookBack, !storyJourney.isRunning else { return }
        settleJourneyLookBack(keeping: true)
        openJourney(.step(look.step.id))
    }

    /// 回头看这一张收起来：keeping 时写了的记下；摆出来过就记一笔，过几站再问，不追着问。
    private func settleJourneyLookBack(keeping: Bool) {
        let journey = storyJourney
        guard let look = journeyLookBack else { return }
        let key = StoryJourneyTarget.step(look.step.id).key
        let text = journey.lookBack.trimmingCharacters(in: .whitespacesAndNewlines)
        if keeping, !text.isEmpty {
            journey.record.notes[key, default: []].append(
                StoryJourneyNote(kind: .noticed, question: look.prompt, answer: text, lookBack: true))
        }
        journey.record.lookBacks[key] = journey.record.steps.count
        journey.lookBack = ""
        persistStoryJourney()
    }

    /// 作者写下的「新看见的」是不是只把原话又说了一遍。只提醒，不拦。
    var journeyNoticeEchoes: Bool {
        let journey = storyJourney
        let original = journeyTurnState == .empty ? journey.answer
            : StoryJourneyService.writtenText(journey.target, in: journey.record)
        return StoryJourneyNoticing.echoes(journey.noticed, of: original)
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
        let record = storyJourney.record
        // 英雄之旅要十二站走完才分集：站数没定下来，集就分不准
        if record.form == .hero, !record.isJourneyComplete { return [] }
        return journeyEpisodeTotal > 1 ? record.batches(total: journeyEpisodeTotal) : []
    }

    /// 这一回合对着的那一批。
    var journeyBatch: StoryJourneyAllocation.Batch? {
        guard case .episode(let number) = storyJourney.target else { return nil }
        return journeyBatches.first { $0.episodes.contains(number) }
    }

    /// 正在出几集：这时写入各集大纲，写进去的是马上要被换掉的旧字。出别处时照常能写（各集不动）
    var journeyDraftingEpisodes: Bool { storyJourney.isDrafting && journeyBatch != nil }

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
        guard !episodes.isEmpty, !journeyDraftingEpisodes else { return }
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
        let unit = record.form == .hero ? "站" : "步"
        let label = span.count > 1 ? "第\(span.lowerBound)–\(span.upperBound)\(unit)"
            : (isEnding ? "收场" : (record.station(at: span.lowerBound - 1)?.title ?? "第\(span.lowerBound)\(unit)"))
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
           record.ending?.isDrafted == true || record.isJourneyComplete {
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
            if journey.record.form == .hero {
                if !journey.record.isJourneyComplete { return "先把各站走完，再分集。" }
            } else if journey.record.ending?.isDrafted != true {
                return "先收场，再分集：分集要照着走完的各步来分。"
            }
            return journeyBatch == nil ? "这一集不在集数之内。" : nil
        }
    }

    // MARK: - 出戏、摊牌

    /// 把作者这一回合说的话记下，出戏；试映的关接着摊牌。同一次点击。
    func drawJourney(settings: AISettingsStore) {
        let journey = storyJourney
        guard !journey.isRunning, journeyBlocker == nil else { return }
        // 回头看那一张摆着、作者没点「记下」就出戏：写了的照样记下；没写的就算这次不看，不再追着问
        if journeyLookBack != nil { settleJourneyLookBack(keeping: true) }
        let target = journey.target
        let bond = journeyBond
        let answer = journey.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        let own = journey.own.trimmingCharacters(in: .whitespacesAndNewlines)
        let asked = journey.ownQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        // 先记下原样：这一趟没出成（失败或取消），照它把字放回输入框，像没出过一样
        var undo = StoryJourneyDrawUndo(target: target, bond: bond, words: journey.words,
                                        quietTurns: journey.record.quietTurns, turns: journey.record.turns)
        var added: [StoryJourneyNote] = []
        if !answer.isEmpty {
            // 作者自己问了自己一句，就用他那一问
            let question = asked.isEmpty ? (journey.chosenQuestion ?? "") : asked
            added.append(StoryJourneyNote(kind: .lived, question: question, answer: answer,
                                          ownQuestion: asked.isEmpty ? nil : true))
            if asked.isEmpty, !question.isEmpty, !journey.record.askedQuestions.contains(question) {
                journey.record.askedQuestions.append(question)
                undo.asked = question
            }
        }
        if !own.isEmpty { added.append(StoryJourneyNote(kind: .own, answer: own)) }
        let lookedFrom = journey.move
        if let noticed = takeJourneyNoticed() {
            added.append(noticed)
            undo.usedMove = lookedFrom.rawValue
        } else {
            journey.record.quietTurns += 1
        }
        undo.added = added.map(\.id)
        journey.record.notes[target.key] = journey.record.notes(for: target) + added
        journey.record.turns += 1
        journey.drawUndo = undo
        journey.answer = ""
        journey.ownQuestion = ""
        journey.own = ""
        journey.noticed = ""
        // 翻牌前猜的那一句不清：它猜的是观众看了前面以后会以为什么，这一处重出了，前面没变，下一轮牌照样用得上
        journey.foldUp()
        journey.move = StoryJourneyMove.next(after: journey.record.usedMoves, skipping: journey.move)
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
                // 出回来只把这一处新出的放进眼下的存档（`take`）：等的这几分钟里作者在别处记下的、改的都留着。
                // 作者已经取消了，回来的就不放：他可能已经开始了下一趟
                if let batch = self.journeyBatch {
                    let total = self.journeyEpisodeTotal
                    let drafted = try await Self.journeyTimed(Self.journeyDraftLimit, "出戏") {
                        try await StoryJourneyService.draftEpisodes(batch, total: total, record: before,
                                                                    frame: frameText, store: store, client: client)
                    }
                    guard !Task.isCancelled else { return }
                    journey.record.take(episodes: batch.episodes, from: drafted)
                } else {
                    let drafted = try await Self.journeyTimed(Self.journeyDraftLimit, "出戏") {
                        try await StoryJourneyService.draftChecked(target, bond: bond, record: before,
                                                                   frame: frameText, store: store, client: client)
                    }
                    guard !Task.isCancelled else { return }
                    journey.record.take(target, from: drafted)
                    guard journey.record.holds(target) else { throw WorkbenchError.message("这一处没出来，再出一次试试。") }
                    // 一步戏：作者亲手写的那一版留着，和 AI 落的摆在一起由他挑。出成了、又写了新的一句才换；
                    // 这回没写，上一回留着等他挑的那一版照样摆着（他要 AI 再出一版，不等于不要自己那一版）；没出成，什么都不动
                    if case .step = target, !own.isEmpty { journey.record.owns[target.key] = own }
                }
                // 出成了：字算数了。马上存下，等另一版的时候关了 app 也不丢
                journey.drawUndo = nil
                self.persistStoryJourney()
                journey.pendingBond = nil
                journey.record.rivals[target.key] = nil
                // 一步戏一次出两版，走不同的路，作者二选一；另一版出不来就只有一版。
                // 作者这时已经取消了：出好的这一版留着，另一版不出了
                if case .step(let id) = target, !Task.isCancelled {
                    journey.running = "再出另一版"
                    let drafted = journey.record
                    let rival = try? await Self.journeyTimed(Self.journeyDraftLimit, "另一版") {
                        try await StoryJourneyService.draftRival(of: id, record: drafted, frame: frameText, store: store, client: client)
                    }
                    if !Task.isCancelled { journey.record.rivals[target.key] = rival }
                }
                self.persistStoryJourney()
                if target.stage.isScreened, journey.record.rivals[target.key] == nil,
                   journey.record.owns[target.key] == nil, !Task.isCancelled {
                    await self.showJourneyCards(target, frame: frameText, store: store, client: client)
                }
            } catch {
                if !Task.isCancelled {
                    let restored = self.restoreJourneyDraw()
                    journey.errorMessage = error.localizedDescription + (restored ? " 你写下的放回原处了。" : "")
                }
            }
            // 被取消的那一趟不收尾：作者可能已经开始了下一趟
            guard !Task.isCancelled else { return }
            journey.drawUndo = nil
            journey.running = nil
            journey.work = nil
        }
    }

    /// 一趟出戏没出成（失败或取消）：这一趟记下的退回去，这一回合回到出戏之前的样子，字放回输入框。
    /// 新的一步、新立的人更非退不可：它们还没落进存档，字记在它们名下，走开就再也打不开，模型也收不到。
    /// 等的时候这一回合的几栏是锁着的（`isDrafting`），放回来的就是原样，不用拼。放回了字就是 true。
    @discardableResult
    private func restoreJourneyDraw() -> Bool {
        let journey = storyJourney
        guard let undo = journey.drawUndo else { return false }
        journey.drawUndo = nil
        journey.record.revert(undo)
        persistStoryJourney()
        let words = undo.words
        guard journey.target == undo.target else {
            // 出戏时走不开，走到这里多半还是那一处；万一不是，就按那一处存着，回去还在
            journey.drafts[journeyDraftKey(undo.target, bond: undo.bond)] = words.hasWords ? words : nil
            return words.hasWords
        }
        journey.questions = words.questions
        journey.chosenQuestion = words.chosenQuestion
        journey.ownQuestion = words.ownQuestion
        journey.answer = words.answer
        journey.own = words.own
        journey.noticed = words.noticed
        journey.move = words.move
        return words.hasWords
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
            // 作者已经先这样往下走了：这一轮不摆了
            guard !Task.isCancelled else { return }
            // 牌先扣着：作者可以先坐到观众席上猜一句再翻，也可以直接翻。
            // 近了远了也是一张牌，先存在这一轮里，翻开才落到那一步上；那一步上一轮的先拿掉，免得扣着牌时露出旧的
            var screening = screened.screening
            screening.faceDown = true
            screening.drift = screened.drift
            if case .step(let id) = target, let index = journey.record.steps.firstIndex(where: { $0.id == id }) {
                journey.record.steps[index].drift = nil
            }
            journey.record.record(screening, for: target)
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
        // 新的一步、新立的人还没出来就取消了：写下的此刻就放回输入框。被取消的那一趟醒过来时作者可能已经走开了，不能等它
        journey.errorMessage = restoreJourneyDraw() ? "已取消。你写下的放回原处了。" : "已取消。已经出好的戏留着。"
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

    /// 作者在几版里留下了 AI 落的一版：留下的那一版接着摊牌。
    func chooseJourney(rival: Bool, settings: AISettingsStore) {
        let journey = storyJourney
        let key = journey.target.key
        guard !journey.isRunning, journeyChoicePending, case .step(let id) = journey.target,
              let index = journey.record.steps.firstIndex(where: { $0.id == id }) else { return }
        if rival {
            guard var other = journey.record.rivals[key] else { return }
            // 形状上那一格是作者点的：换成另一版也留着
            other.distance = journey.record.steps[index].distance
            journey.record.steps[index] = other
        }
        journey.record.rivals[key] = nil
        journey.record.owns[key] = nil
        journey.record.keptDrafted += 1
        persistStoryJourney()
        screenJourney(settings: settings)
    }

    /// 作者留下了自己亲手写的那一版：这一步就是他那一句，题和钩子他想写再写。
    func chooseJourneyOwn(settings: AISettingsStore) {
        let journey = storyJourney
        let key = journey.target.key
        guard !journey.isRunning, case .step(let id) = journey.target, let own = journey.record.owns[key],
              let index = journey.record.steps.firstIndex(where: { $0.id == id }) else { return }
        journey.record.steps[index] = StoryJourneyStep(id: id, title: "", action: own, hook: "",
                                                       distance: journey.record.steps[index].distance, authorEdited: true)
        journey.record.rivals[key] = nil
        journey.record.owns[key] = nil
        journey.record.keptOwn += 1
        persistStoryJourney()
        screenJourney(settings: settings)
    }

    /// 作者直接改落出来的字。改过的标「作者改过」；摊过的牌随之作废，要再落定。
    /// 改的是哪一处由那一栏自己带着（target）：离开那一处时才存的那一下，不能落到新打开的一处上。
    /// base 是作者开始改时那一栏底下的字：底下已经换了（重出了），这一下就不存，免得把新出的盖掉。
    func editJourneyLine(_ line: String, to text: String, in target: StoryJourneyTarget? = nil, from base: String? = nil) {
        let journey = storyJourney
        var record = journey.record
        let parts = line.split(separator: ":").map(String.init)
        guard let field = parts.last else { return }
        var stale = false
        func put(_ value: inout String) {
            if let base, value != base { stale = true } else { value = text }
        }
        switch target ?? journey.target {
        case .who:
            guard var who = record.who else { return }
            switch field { case "name": put(&who.name); case "identity": put(&who.identity); case "task": put(&who.task); default: return }
            who.authorEdited = true
            record.who = who
        case .stake:
            guard var stake = record.stake else { return }
            switch field { case "want": put(&stake.want); case "fear": put(&stake.fear); case "block": put(&stake.block); case "price": put(&stake.price); default: return }
            stake.authorEdited = true
            record.stake = stake
        case .person(let id):
            guard let index = record.people.firstIndex(where: { $0.id == id }) else { return }
            switch field { case "name": put(&record.people[index].name); case "identity": put(&record.people[index].identity); case "want": put(&record.people[index].want); case "price": put(&record.people[index].price); case "pull": put(&record.people[index].pull); default: return }
            record.people[index].authorEdited = true
        case .step(let id):
            guard let index = record.steps.firstIndex(where: { $0.id == id }) else { return }
            switch field { case "title": put(&record.steps[index].title); case "action": put(&record.steps[index].action); case "hook": put(&record.steps[index].hook); default: return }
            record.steps[index].authorEdited = true
        case .ending:
            guard var ending = record.ending else { return }
            switch field { case "title": put(&ending.title); case "action": put(&ending.action); default: return }
            ending.authorEdited = true
            record.ending = ending
        case .episode:
            guard parts.count == 2, let number = Int(parts[0]),
                  let index = record.episodes.firstIndex(where: { $0.episode == number }) else { return }
            switch field { case "title": put(&record.episodes[index].title); case "situation": put(&record.episodes[index].situation); case "conflict": put(&record.episodes[index].conflict); case "close": put(&record.episodes[index].close); default: return }
            record.episodes[index].authorEdited = true
        case .world:
            return
        }
        guard !stale, record != journey.record else { return }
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
        // 牌还扣着就往下走：先翻开。翻牌前写了的猜照样跟牌摆在一起，近了远了照样落到那一步上
        if journeyScreening?.faceDown == true { flipJourneyCards() }
        // 「再看一眼」写下的，往下走也记在这一处：看见的不白丢，故事线上那一行跟着换。
        // 别的几栏写了一半的不替他用，走开时按这一处存着，回来还在
        if let noticed = takeJourneyNoticed() {
            journey.record.notes[journey.target.key, default: []].append(noticed)
            journey.noticed = ""
        }
        if let batch = journeyBatch {
            for episode in batch.episodes { journey.record.accept(.episode(episode)) }
        } else {
            journey.record.accept(journey.target)
        }
        persistStoryJourney()
        openJourneyFrontier()
    }

    /// 再走一步。英雄之旅走完十二站就不再加。
    func addJourneyStep() {
        guard !storyJourney.record.isJourneyComplete else { return }
        openJourney(.step(UUID()))
    }

    /// 再立一个人。
    func addJourneyPerson(_ bond: StoryJourneyBond) { openJourney(.person(UUID()), bond: bond) }

    /// 去收场。
    func openJourneyEnding() { openJourney(.ending) }

    /// 收场只由作者定：他拿到了没有。正在照它出戏时不改：出回来的戏和它对不上。
    func setJourneyEnding(got: StoryJourneyEnding.Got) {
        guard !storyJourney.isDrafting else { return }
        var ending = storyJourney.record.ending ?? StoryJourneyEnding()
        ending.got = got
        storyJourney.record.ending = ending
        persistStoryJourney()
    }

    /// 收场只由作者定：他交出了什么。
    func setJourneyEnding(paid: String) {
        guard !storyJourney.isDrafting else { return }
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
            return [line("谁", who.name, "name"), line("身份", who.identity, "identity"),
                    line(record.form == .hero ? "他的日子" : "非做不可", who.task, "task")]
        case .stake:
            guard let stake = record.stake, !stake.isEmpty else { return [] }
            if record.form == .hero {
                return [line("以为要的", stake.want, "want"), line("心里缺的", stake.fear, "fear"),
                        line("挡着他的", stake.block, "block"), line("带回的礼物", stake.price, "price")]
            }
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
        let form = record.form
        var parts: [String] = []
        func section(_ stage: StoryJourneyStage, _ target: StoryJourneyTarget) {
            let lines = journeyLines(target).map { $0.label.isEmpty ? $0.text : "\($0.label)　\($0.text)" }
            if !lines.isEmpty { parts.append("【\(stage.title(in: form))】\n" + lines.joined(separator: "\n")) }
        }
        section(.who, .who)
        section(.stake, .stake)
        section(.world, .world)
        if !record.people.isEmpty {
            parts.append("【\(StoryJourneyStage.people.title(in: form))】\n" + record.people.map {
                "\($0.bond.title)　\($0.name)，\($0.identity)。要的：\($0.want)。\($0.pull)"
            }.joined(separator: "\n"))
        }
        if !record.steps.isEmpty {
            parts.append("【\(StoryJourneyStage.steps.title(in: form))】\n" + record.steps.enumerated().map { index, step in
                let station = record.station(at: index).map { "\($0.title)　" } ?? ""
                return "\(index + 1). \(station)\(step.title)\n\(step.action)\n　\(step.hook)"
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
