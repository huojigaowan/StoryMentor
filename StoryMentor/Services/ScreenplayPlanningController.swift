import AppKit
import SwiftData
import CoreGraphics
import Observation

@MainActor @Observable
final class ScreenplayPlanningController: WorkspaceBackupFlushing {
    let session: ScreenplayStudioSession
    var workshop: WorkshopSession?
    private(set) var plan: ScreenplayStoryPlan
    /// The 资料 entry or board card picked. It and `selectedDigestID` are never both set.
    var selectedBeatID: UUID? {
        didSet {
            if !pickedBoardBeatIDs.isEmpty { pickedBoardBeatIDs = [] }
            guard selectedBeatID != nil else { return }
            if selectedDigestID != nil { selectedDigestID = nil }
            if !pickedMaterialIDs.isEmpty { pickedMaterialIDs = [] }
        }
    }
    /// The 正文整理 entry picked in the 资料 panel beside the board.
    var selectedDigestID: UUID? {
        didSet {
            guard selectedDigestID != nil else { return }
            if !pickedMaterialIDs.isEmpty { pickedMaterialIDs = [] }
            if selectedBeatID != nil { selectedBeatID = nil }
            if selectedConnectionID != nil { selectedConnectionID = nil }
        }
    }
    /// Entries and 整理 suggestions picked together with ⇧ or
    /// ⌘. While any are here they, not the single pick above, are what Delete
    /// acts on; picking one the ordinary way empties this.
    private(set) var pickedMaterialIDs: Set<UUID> = []
    var selectedConnectionID: UUID?
    /// What the panel beside the 节拍板 shows; nil when it is closed.
    var materialPanel: MaterialPanelContent?
    var editingBeat: ScreenplayBeat?
    var connectingFrom: UUID?
    var revealBeatID: UUID?
    var focusTitleBeatID: UUID?
    var activeTextBeatID: UUID?
    /// Set when a beat click should own Delete and ⌘Z until the script is focused again.
    var keyboardOwnedByBoard = false
    /// The trial just kept on a 资料 entry, while it can still be taken back.
    var keptTrial: KeptMaterialTrial?
    @ObservationIgnored private var trialSessions: [UUID: MaterialTrialSession] = [:]
    /// 推回 rounds on cards, lines and outlines, saved with the project.
    let pushbacks: BoardPushbackSession
    /// 看一眼 and 换个分法, saved with the project; one record a project, so a
    /// look under way outlives the page built again for another episode.
    let glances: BoardGlanceSession
    /// 主题设计：依据编剧理论提炼一句话前提方案
    let themeDesignSession = ThemeDesignSession()
    /// 八卦周天演算会话：问卦、起卦、解卦、立世界、生旦谱、周天折、排场录、分集纪
    let baguaRitualSession = BaguaRitualSession()
    /// 故事页：一回合一屏
    let storyJourney = StoryJourneySession()
    /// The cast as 看一眼's 人物 menu offers it: refreshed when a look is
    /// sent and when the board or the paper opens, not on every change.
    var glanceCast: [String] = []
    /// Set when the selection was made on the outline: Delete then takes the
    /// card off the outline and leaves it on the board.
    var selectionOnTimeline = false
    // Drag state that views read is assigned only when it changes. A pointer
    // position is never stored here: every card and timeline cell would redraw
    // on each mouse move.
    var draggingBeatID: UUID?
    /// Board-only selection and a shared, unsaved translation during group moves.
    var pickedBoardBeatIDs: Set<UUID> = []
    var boardMoveIDs: Set<UUID> = []
    var boardMoveDelta = CGSize.zero
    @ObservationIgnored var boardMoveOrigins: [UUID: CGPoint] = [:]
    var dragHoverBeatID: UUID?
    var boardDragActive = false
    /// Live card size while the corner handle is down. Not persisted until release.
    var resizingBeatID: UUID?
    var resizePreviewFrame: CGRect?
    /// Where the pointer last was on the board, in board points; 粘贴 from
    /// the board's menu puts the card there.
    @ObservationIgnored var boardPointer: CGPoint?
    /// The outline card being dragged along the outline.
    var timelineDragBeatID: UUID?
    /// Where the dragged card would land on the outline.
    private(set) var timelineDropTarget: ScreenplayTimelineDropTarget?
    /// Set once when a board drag starts so scrolling cannot move the coordinate space under the pointer.
    @ObservationIgnored var boardContentFrame = CGRect.zero
    /// The visible board, in the planning space. A card released outside it goes back.
    @ObservationIgnored var boardViewport = CGRect.zero
    /// Each outline lane from page 1 on, and the visible part of the lanes,
    /// in the planning space. A lane's frame moves as the outline scrolls.
    @ObservationIgnored var outlineLaneFrames: [String: CGRect] = [:]
    @ObservationIgnored var timelineViewport = CGRect.zero
    /// The outline's zoom, which the outline sets.
    @ObservationIgnored var outlinePointsPerPage = ScreenplayTimelineLayout.defaultPointsPerPage
    private(set) var storageProblem: String?
    private(set) var undoStack: [ScreenplayStoryPlan] = []
    private(set) var redoStack: [ScreenplayStoryPlan] = []
    /// Survives workshop sync, which drops the plan-wide undo stack when card text changes.
    private var deletedBeatUndo: [DeletedBeatUndo] = []
    private var deletedBeatRedo: [DeletedBeatUndo] = []
    /// Where 正文整理 entries live. Tests give the controller their own.
    @ObservationIgnored var digests = StoryDigestCoordinator.shared
    @ObservationIgnored private var textSaveTask: Task<Void, Never>?
    @ObservationIgnored private var textUndoGroupID: UUID?
    @ObservationIgnored private var hasPendingText = false

    init(session: ScreenplayStudioSession, workshop: WorkshopSession? = nil) {
        self.session = session
        let store = try? LockedBundleStore.project(session.project.id)
        pushbacks = BoardPushbackSession(store: store)
        glances = BoardGlanceSession.shared(for: session.project.id)
        let boundWorkshop = workshop?.document.projectID == session.project.id ? workshop : nil
        do {
            plan = try Self.loadSeriesPlan(session: session, workshop: boundWorkshop)
        } catch {
            plan = ScreenplayStoryPlan()
            storageProblem = "资料与大纲无法读取，已停止写入并保留原文件。\(error.localizedDescription)"
            session.report(WorkbenchError.message(storageProblem ?? "资料读取失败"))
        }
        self.workshop = boundWorkshop
        if storageProblem == nil {
            pushbacks.prune(keepingCards: Set(plan.beats.map(\.id)), links: Set(plan.connections.map(\.id)))
        }
        if glances.keepsPanelOpen {
            materialPanel = .glance
            glances.keepsPanelOpen = false
        }
        session.planningController = self
        WorkspaceBackupFlushRegistry.register(self)
    }

    /// One board for the whole series. Episode text stays per episode; the plan does not.
    private static func loadSeriesPlan(session: ScreenplayStudioSession, workshop: WorkshopSession?) throws -> ScreenplayStoryPlan {
        let store = try LockedBundleStore.project(session.project.id)
        if var saved = try SeriesStoryPlanStore.read(store: store) {
            if let workshop { saved = saved.mergingWorkshop(workshop.document) }
            return saved
        }
        let ids = Set(session.project.episodes.map(\.id)).union([session.project.id])
        let states = (try? session.modelContext.fetch(FetchDescriptor<ScreenplayWorkspaceState>())) ?? []
        let collected = states.compactMap { state -> ScreenplayStoryPlan? in
            guard ids.contains(state.projectID), !state.documentOptionsData.isEmpty,
                  let options = try? JSONDecoder().decode(ScreenplayDocumentOptions.self, from: state.documentOptionsData),
                  !options.storyPlan.beats.isEmpty else { return nil }
            return options.storyPlan
        }.sorted { $0.beats.count > $1.beats.count }
        var seeded = ScreenplayStoryPlan()
        for episodePlan in collected { seeded = seeded.unioning(episodePlan) }
        if let workshop { seeded = seeded.mergingWorkshop(workshop.document) }
        try SeriesStoryPlanStore.write(seeded, store: store)
        return seeded
    }

    /// Every board has its 一句话, put there when the board is first shown;
    /// not as an undo step: the author did nothing.
    func ensurePremise() {
        guard storageProblem == nil, plan.premise == nil, !hasPendingText else { return }
        var next = plan
        next.ensurePremise()
        do {
            try SeriesStoryPlanStore.write(next, projectID: session.project.id)
            plan = next
        } catch { session.report(error) }
    }

    func flushForBackup() throws {
        if let storageProblem { throw WorkbenchError.message(storageProblem) }
        guard !session.isCurrentDocument || flushTextEdits() else {
            throw WorkbenchError.message("资料尚未保存，备份已暂停。")
        }
    }

    func workshopCard(for beat: ScreenplayBeat) -> WorkshopCard? { workshop?.card(beat.workshopCardID) }
    func isReadOnly(_ beat: ScreenplayBeat) -> Bool {
        if storageProblem != nil { return true }
        guard let card = workshopCard(for: beat) else { return false }
        return card.activeLockID != nil || workshop?.busy == true
    }

    func synchronizeWorkshop() {
        guard let workshop, workshop.document.projectID == session.project.id, flushTextEdits() else { return }
        let next = plan.mergingWorkshop(workshop.document)
        guard next != plan else { return }
        if persist(next) { undoStack = []; redoStack = [] }
    }

    /// A new entry starts empty: the type says what it is about, but nothing
    /// is written for the author. `replacing` gives a board card a type and
    /// keeps its words and place. `ordinal` files an episode card (分集方案、具体场景)
    /// under that episode instead of the one open in the editor. A new card
    /// goes at `point` on the board, or the first open place there.
    @discardableResult func addTemplate(_ area: WorkshopArea, replacing beatID: UUID? = nil,
                                        ordinal requestedOrdinal: Int? = nil, at point: CGPoint? = nil,
                                        focusing: Bool = true) -> UUID? {
        guard storageProblem == nil, area != .manuscript else { return nil }
        guard flushTextEdits() else { return nil }
        let original = plan.beats.first { $0.id == beatID }
        guard original?.workshopCardID == nil else { return nil }
        do {
            var beat = original ?? ScreenplayBeat(title: area.title)
            if let workshop {
                let ordinal = max(1, min(requestedOrdinal ?? session.project.currentEpisode?.ordinal ?? 1,
                                         workshop.document.spec.episodeCount))
                let id = try workshop.add(area, ordinal: ordinal, sourceText: session.text)
                // 主题 and 情节 are one table each: no number.
                let numbered = area.pillar?.isSingle == true ? nil : workshop.card(id)?.title
                let title = original.flatMap { $0.title.isEmpty ? nil : $0.title } ?? numbered ?? area.title
                let body = original?.body ?? ""
                try workshop.edit(id, title: title, text: body)
                beat.title = title; beat.body = body; beat.workshopCardID = id
                if original == nil { beat.id = id }
            } else {
                if beat.title.isEmpty { beat.title = area.title }
            }
            beat.templateAreaRaw = area.rawValue
            beat.color = area.beatColor
            if original == nil {
                if area.pillar != nil { beat.width = ScreenplayBeat.materialWidth }
                let grid = plan.snapsToGrid ? ScreenplayBeatBoardLayout.grid : 1
                let spot = point.map { CGPoint(x: max(0, ($0.x / grid).rounded() * grid),
                                               y: max(0, ($0.y / grid).rounded() * grid)) }
                    ?? plan.openSpot(width: beat.width, height: beat.height)
                beat.x = spot.x
                beat.y = spot.y
            }
            var next = plan
            if let i = next.beats.firstIndex(where: { $0.id == beat.id }) { next.beats[i] = beat }
            else { next.beats.append(beat) }
            if persist(next) {
                undoStack = []; redoStack = []
                if focusing { focus(beat.id) } else { revealBeatID = beat.id }
                return beat.id
            }
        } catch { session.report(error) }
        return nil
    }

    /// Picks the card and puts the caret in its title. A 资料 card is
    /// written in the panel beside the board, so that opens on it.
    func focus(_ id: UUID) {
        let beatID = plan.beats.first(where: { $0.id == id || $0.workshopCardID == id })?.id ?? id
        selectedBeatID = beatID
        focusTitleBeatID = beatID
        revealBeatID = beatID
        if material(beatID) != nil { materialPanel = .entry(beatID) }
    }

    // MARK: 资料 beside the board

    /// 资料 is cards on the 节拍板. An entry's table, 试一笔 and history open
    /// beside the board; so does what 正文整理 found that 资料 lacks.
    nonisolated enum MaterialPanelContent: Equatable {
        case entry(UUID)
        case digest
        /// 推回 on a board card, a line or an episode's outline. A 资料
        /// card's rounds show in its own entry instead.
        case pushback(BoardPushbackTarget)
        /// 用旧的词: descriptions the author keeps reusing. Counted here, no model.
        case wornWords
        /// 看一眼: new information on the board, a card, a line, an outline
        /// or the 正文, from somewhere other than the author's seat.
        case glance
        /// 换个分法: the board's cards divided another way, shown on the board.
        case regroup
        /// 共创: the author asks with a line and picks; the board's main
        /// place to trade with the model. Open when the board opens.
        case ideas
        /// 主题设计：依据编剧理论，结合节拍板卡片提炼一句话故事/前提
        case themeDesign

        /// Picking a 资料 card on the board shows it here instead. 看一眼
        /// and 换个分法 are about the whole board, so they stay.
        var followsSelection: Bool {
            switch self {
            case .glance, .regroup, .ideas, .themeDesign: false
            case .entry, .digest, .pushback, .wornWords: true
            }
        }
    }

    /// The 资料 entry with this ID; nil for a board card or nothing.
    func material(_ id: UUID) -> ScreenplayBeat? {
        plan.beats.first { $0.id == id && $0.templateArea != nil }
    }

    func openMaterial(_ id: UUID) {
        guard material(id) != nil, materialPanel != .entry(id), flushTextEdits() else { return }
        materialPanel = .entry(id)
    }

    func openDigestInbox() {
        guard flushTextEdits() else { return }
        materialPanel = .digest
    }

    // MARK: 推回 and 约束牌

    /// What 推回 would read for the target, as the author has it now: one
    /// card (a board card or 资料), a line between two cards, or an
    /// episode's outline. nil when it is gone, belongs to the older
    /// workshop, or the outline is empty.
    func pushbackSubject(_ target: BoardPushbackTarget) -> BoardPushbackSubject? {
        switch target {
        case .card(let id):
            return pushbackBeat(id).map { .init(shape: .card(subjectCard($0))) }
        case .link(let id):
            guard let link = plan.connections.first(where: { $0.id == id }),
                  let from = pushbackBeat(link.sourceID), let to = pushbackBeat(link.targetID) else { return nil }
            return .init(shape: .link(from: subjectCard(from), to: subjectCard(to), bidirectional: link.bidirectional))
        case .outline(let episode):
            guard let outline = plan.episodePlan(episode), !outline.isEmpty else { return nil }
            let kinds = Dictionary(plan.beats.map { ($0.id, $0.templateArea?.materialArea.title) },
                                   uniquingKeysWith: { first, _ in first })
            return .init(shape: .outline(episode: episode, lanes: outline.lanes.map { lane in
                .init(title: lane.title, level: lane.level, cards: lane.cards.map { card in
                    .init(id: card.id, title: card.title, text: card.text, kind: kinds[card.id] ?? nil, pages: card.pages)
                })
            }))
        }
    }

    /// A 资料 card is the author's like any other: the workshop it is linked
    /// to holds the same words.
    private func pushbackBeat(_ id: UUID) -> ScreenplayBeat? {
        plan.beats.first { $0.id == id }
    }

    func subjectCard(_ beat: ScreenplayBeat) -> BoardPushbackSubject.Card {
        .init(id: beat.id, title: beat.title.trimmingCharacters(in: .whitespacesAndNewlines),
              text: beat.body.trimmingCharacters(in: .whitespacesAndNewlines),
              // Its title is only a name: an unwritten 一句话 is blank.
              kind: beat.isPremise ? ScreenplayBeatRole.premiseTitle : beat.templateArea?.materialArea.title,
              outline: StoryMaterialCatalog.outline(of: beat.id, in: plan))
    }

    /// Shows the target's rounds: a 资料 card's in its own entry beside the
    /// board, anything else in the 推回 panel. False when the target is gone
    /// or typed words could not be saved.
    @discardableResult func openPushback(_ target: BoardPushbackTarget) -> Bool {
        guard pushbackSubject(target) != nil, flushTextEdits() else { return false }
        if case .card(let id) = target, material(id) != nil {
            materialPanel = .entry(id)
        } else {
            materialPanel = .pushback(target)
        }
        return true
    }

    /// The card that answers the round, while it is on the board: undo
    /// takes it away and opens the question again, redo answers it again.
    func answerCard(of round: BoardPushbackRound) -> UUID? {
        round.answerCardID.flatMap { id in plan.beats.contains { $0.id == id } ? id : nil }
    }

    /// Opens the target's rounds and asks about it as it is now. One round
    /// runs at a time; while another is out, this only opens the panel.
    func pushBack(_ target: BoardPushbackTarget, settings: AISettingsStore) {
        ask(.pushback, about: target, settings: settings)
    }

    /// 换镜头: the same words read under two or three borrowed descriptions,
    /// then one question. Shares 推回's rounds, panel and answer.
    func changeLens(_ target: BoardPushbackTarget, settings: AISettingsStore) {
        ask(.lens, about: target, settings: settings)
    }

    /// 有道理，但不适合这个故事: later rounds anywhere on the board keep off
    /// that angle. Again to take it back.
    func setAside(_ round: BoardPushbackRound, on target: BoardPushbackTarget) {
        pushbacks.setAside(round.id, on: target, !round.isSetAside)
    }

    private func ask(_ kind: BoardPushbackRound.Kind, about target: BoardPushbackTarget, settings: AISettingsStore) {
        guard pushbackSubject(target)?.isBlank == false, openPushback(target), !pushbacks.isSending else { return }
        let projectID = session.project.id
        pushbacks.push(target, kind: kind, settings: settings) {
            guard let subject = self.pushbackSubject(target) else {
                throw WorkbenchError.message("要推回的内容已经不在节拍板上了。")
            }
            let store = try LockedBundleStore.project(projectID)
            let ids = Set(subject.cards.map(\.id))
            return (store, subject, try StoryMaterialCatalog.current(store: store).filter { !ids.contains($0.id) },
                    try StoryMaterialCatalog.board(store: store, excluding: ids))
        }
    }

    /// The author's answer to a round, as a new board card beside the card
    /// the question was about, with a line from that card to it. One undo
    /// step; the words are the author's, unchanged. The first line is the
    /// title, the rest its text.
    @discardableResult func answerPushback(_ round: BoardPushbackRound, on target: BoardPushbackTarget,
                                           with words: String) -> UUID? {
        let answer = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty, answerCard(of: round) == nil else { return nil }
        let anchorID: UUID? = switch target {
        case .card(let id): id
        case .link(let id): round.quotedCardID ?? plan.connections.first { $0.id == id }?.targetID
        case .outline: round.quotedCardID
        }
        guard let anchorID, let anchor = plan.beats.first(where: { $0.id == anchorID }) else { return nil }
        let lines = answer.components(separatedBy: .newlines)
        var beat = ScreenplayBeat(title: lines[0].trimmingCharacters(in: .whitespaces),
                                  body: lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
        let spot = plan.openSpot(beside: anchor.boardFrame, width: beat.width, height: beat.height)
        beat.x = spot.x
        beat.y = spot.y
        change { plan in
            plan.beats.append(beat)
            plan.connect(anchorID, to: beat.id)
        }
        guard plan.beats.contains(where: { $0.id == beat.id }) else { return nil }
        pushbacks.noteAnswer(answer, cardID: beat.id, round: round.id, on: target)
        selectedBeatID = beat.id
        selectionOnTimeline = false
        revealBeatID = beat.id
        return beat.id
    }

    /// Picks the card on the board and scrolls to it.
    func reveal(_ id: UUID) {
        guard plan.beats.contains(where: { $0.id == id }), flushTextEdits() else { return }
        selectedBeatID = id
        selectedConnectionID = nil
        selectionOnTimeline = false
        revealBeatID = id
    }

    /// 约束牌: one constraint from the local deck as a new board card, one
    /// undo step. Drawn for a card, it goes beside that card with a line
    /// from the constraint to it. No model is asked.
    @discardableResult func drawConstraint(for beatID: UUID? = nil) -> UUID? {
        draw(.constraints, for: beatID)
    }

    /// 换条件牌: an "if…" from the local deck beside the card, linked to it,
    /// to look at the card again under that condition. No model is asked.
    @discardableResult func drawCondition(for beatID: UUID) -> UUID? {
        draw(.conditions, for: beatID)
    }

    private func draw(_ deck: ScreenplayConstraintDeck.Deck, for beatID: UUID?) -> UUID? {
        var generator = SystemRandomNumberGenerator()
        let onBoard = Set(plan.beats.filter { $0.title == deck.title }
            .map { $0.body.trimmingCharacters(in: .whitespacesAndNewlines) })
        var beat = ScreenplayBeat(title: deck.title,
                                  body: ScreenplayConstraintDeck.draw(from: deck, excluding: onBoard, using: &generator))
        let anchor = beatID.flatMap { id in plan.beats.first { $0.id == id } }
        let spot = anchor.map { plan.openSpot(beside: $0.boardFrame, width: beat.width, height: beat.height) }
            ?? plan.openSpot(width: beat.width, height: beat.height)
        beat.x = spot.x
        beat.y = spot.y
        change { plan in
            plan.beats.append(beat)
            if let anchor { plan.connect(beat.id, to: anchor.id) }
        }
        guard plan.beats.contains(where: { $0.id == beat.id }) else { return nil }
        selectedBeatID = beat.id
        selectionOnTimeline = false
        revealBeatID = beat.id
        return beat.id
    }

    // MARK: 用旧的词 (retired)

    func openWornWords() {
        guard flushTextEdits() else { return }
        if materialPanel == .wornWords { materialPanel = nil }
    }

    /// What 用旧的词 reads, as it is now: the author's board cards and 资料
    /// (not the cards drawn from a deck), and this episode's action and
    /// dialogue. The cast's names come along so they are not counted.
    func wornWordSources() -> (sources: [WornWords.Source], names: Set<String>) {
        var sources: [WornWords.Source] = []
        var names = Set<String>()
        for beat in plan.beats where !ScreenplayConstraintDeck.titles.contains(beat.title) {
            let title = beat.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if let area = beat.templateArea {
                if area.pillar == .character, !title.isEmpty, title != area.materialArea.title { names.insert(title) }
                sources.append(.init(id: beat.id, title: title.isEmpty ? area.materialArea.title : title, text: beat.body))
            } else {
                sources.append(.init(id: beat.id, title: title.isEmpty ? "未命名卡片" : title,
                                     text: [title, beat.body].joined(separator: "\n")))
            }
        }
        let paragraphs = episodeParagraphs()
        names.formUnion(cues(in: paragraphs))
        let prose = paragraphs.filter { [.action, .dialogue, .dualDialogue].contains($0.type) }.map(\.text)
        if !prose.isEmpty { sources.append(.init(id: nil, title: "本集正文", text: prose.joined(separator: "\n"))) }
        return (sources, names)
    }

    /// The cast's names: the character cues in every episode's 正文 — this
    /// one's first, as the paper has it, the others each read with its own
    /// element settings — and the titles of older 人物 资料.
    func castNames() -> [String] {
        var names: [String] = []
        func add(_ name: String) {
            let clean = name.trimmingCharacters(in: CharacterSet(charactersIn: "^").union(.whitespaces))
            if !clean.isEmpty, !names.contains(clean) { names.append(clean) }
        }
        for name in cues(in: episodeParagraphs()) { add(name) }
        for name in session.otherEpisodeSpeakers() { add(name) }
        for beat in plan.beats {
            guard let area = beat.templateArea, area.pillar == .character else { continue }
            let title = beat.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if title != area.materialArea.title { add(title) }
        }
        return names
    }

    /// Reads the cast again for 看一眼's 人物 menu.
    func refreshCast() {
        let names = castNames()
        if glanceCast != names { glanceCast = names }
    }

    private func episodeParagraphs() -> [ScreenplayResolvedParagraph] {
        ScreenplayElementResolver.paragraphs(in: session.text, assignments: session.paragraphAssignments,
                                             styles: session.workspace.elementStyles)
    }

    /// The cues in order of first appearance, each without its marks and
    /// extension: 林舟 for @林舟（画外音）, and for a dual-dialogue cue too.
    private func cues(in paragraphs: [ScreenplayResolvedParagraph]) -> [String] {
        var names: [String] = []
        for paragraph in paragraphs where paragraph.type == .character {
            let name = ScreenplayCueName.name(from: paragraph.text)
                .trimmingCharacters(in: CharacterSet(charactersIn: "^@").union(.whitespaces))
            if !name.isEmpty, !names.contains(name) { names.append(name) }
        }
        return names
    }

    func closeMaterialPanel() {
        guard flushTextEdits() else { return }
        materialPanel = nil
        selectedDigestID = nil
    }

    /// Once, 资料 cards move off the board's own cards into columns beside
    /// them. They are plain cards now: no small cards inside, no heights
    /// fitted to them; the author sizes them like any other card.
    func placeMaterialsOnBoard() {
        guard storageProblem == nil, session.isCurrentDocument, !plan.materialsOnBoard,
              flushTextEdits() else { return }
        persist(plan.placingMaterialsOnBoard())
    }

    func beatID(atBoardPoint point: CGPoint, excluding id: UUID) -> UUID? {
        plan.beats.first { beat in
            beat.id != id &&
            point.x >= beat.x && point.x <= beat.x + beat.width &&
            point.y >= beat.y && point.y <= beat.y + beat.height
        }?.id
    }

    static func boardPoint(fromPlanning location: CGPoint, boardFrame: CGRect, zoom: Double) -> CGPoint {
        let scale = zoom > 0 ? zoom : 1
        return CGPoint(x: (location.x - boardFrame.minX) / scale, y: (location.y - boardFrame.minY) / scale)
    }

    /// Board-space point to the planning overlay. `scaleEffect` uses a top-leading anchor,
    /// so the unscaled board location scales from `boardFrame.origin`.
    static func planningPoint(forBoardLocation location: CGPoint, boardFrame: CGRect, zoom: Double) -> CGPoint {
        let scale = zoom > 0 ? zoom : 1
        return CGPoint(x: boardFrame.minX + location.x * scale, y: boardFrame.minY + location.y * scale)
    }

    func beginBoardDrag() {
        boardDragActive = true
    }

    /// A board card under the pointer. Over the outline it shows where it would
    /// land; over another card, that the release connects them.
    func updateBoardDrag(_ id: UUID, at planningPoint: CGPoint, boardFrame: CGRect, zoom: Double) {
        if draggingBeatID != id { draggingBeatID = id }
        updateTimelineDrop(id, at: planningPoint)
        let hover = timelineDropTarget == nil
            ? beatID(atBoardPoint: Self.boardPoint(fromPlanning: planningPoint, boardFrame: boardFrame, zoom: zoom), excluding: id)
            : nil
        if dragHoverBeatID != hover { dragHoverBeatID = hover }
    }

    func endBoardDrag() {
        boardMoveIDs = []
        boardMoveDelta = .zero
        boardMoveOrigins = [:]
        if boardDragActive { boardDragActive = false }
        if draggingBeatID != nil { draggingBeatID = nil }
        if dragHoverBeatID != nil { dragHoverBeatID = nil }
        cancelTimelineDrop()
    }

    func beginTimelineDrag(_ id: UUID) {
        if timelineDragBeatID != id { timelineDragBeatID = id }
        selectOnTimeline(id)
    }

    func endTimelineDrag() {
        if timelineDragBeatID != nil { timelineDragBeatID = nil }
        cancelTimelineDrop()
    }

    /// `grab` is how many pages right of the card's start the pointer holds
    /// it: a card dragged along the outline keeps that, one coming from the
    /// board starts under the pointer.
    func updateTimelineDrop(_ id: UUID, at planningPoint: CGPoint, grab: Double = 0) {
        let target = timelineTarget(for: id, at: planningPoint, grab: grab)
        if target != timelineDropTarget { timelineDropTarget = target }
    }

    func cancelTimelineDrop() {
        if timelineDropTarget != nil { timelineDropTarget = nil }
    }

    /// The episode the outline shows: the one open in 正文.
    var outlineEpisode: Int { session.project.currentEpisode?.ordinal ?? 1 }

    /// The lane under the point and the page there, in eighths of a page.
    /// 资料 is read whole on every request, so its cards do not go onto an outline.
    func timelineTarget(for id: UUID, at planningPoint: CGPoint, grab: Double = 0) -> ScreenplayTimelineDropTarget? {
        guard material(id) == nil, plan.beats.first(where: { $0.id == id })?.isPremise != true,
              timelineViewport.contains(planningPoint),
              let hit = outlineLaneFrames.first(where: { $0.value.minY <= planningPoint.y && planningPoint.y < $0.value.maxY }),
              outlinePointsPerPage > 0 else { return nil }
        let page = 1 + (planningPoint.x - hit.value.minX) / outlinePointsPerPage - grab
        return ScreenplayTimelineDropTarget(lane: hit.key, start: ScreenplayTimelineSlot.clampedStart(page),
                                            length: plan.slot(for: id)?.length ?? ScreenplayTimelineSlot.defaultLength)
    }

    /// How far into its bar a card was taken hold of, in pages, so it moves
    /// with the pointer where it was grabbed.
    func grabPages(_ id: UUID, at planningPoint: CGPoint) -> Double {
        guard let slot = plan.slot(for: id), slot.episode == outlineEpisode,
              let frame = outlineLaneFrames[slot.lane], outlinePointsPerPage > 0 else { return 0 }
        let page = 1 + (planningPoint.x - frame.minX) / outlinePointsPerPage
        return min(slot.length, max(0, page - slot.start))
    }

    /// Puts the card where the outline shows it. False when no lane is under it.
    @discardableResult func dropOnTimeline(_ id: UUID) -> Bool {
        guard let target = timelineDropTarget else { return false }
        cancelTimelineDrop()
        let episode = outlineEpisode
        change { $0.place(id, episode: episode, lane: target.lane, start: target.start) }
        return true
    }

    /// Where an outline card starts and how many pages it covers.
    func resizeOnTimeline(_ id: UUID, start: Double? = nil, length: Double) {
        change { $0.resize(id, start: start, length: length) }
    }

    // MARK: Outline lanes

    func addLane(after id: String) { change { $0.addLane(after: id) } }
    func removeLane(_ id: String) { change { $0.removeLane(id) } }
    func renameLane(_ id: String, to title: String) { change { $0.renameLane(id, to: title) } }
    func indentLane(_ id: String, by step: Int) { change { $0.indentLane(id, by: step) } }
    func moveLane(_ id: String, by step: Int) { change { $0.moveLane(id, by: step) } }
    func resizeLane(_ id: String, height: Double) {
        claimKeyboard()
        change { $0.resizeLane(id, height: height) }
    }

    /// Pages this episode is meant to run, as Final Draft's target script
    /// length. A short-drama episode is one page and cannot be changed here.
    var outlineTargetPages: Int { max(1, session.documentOptions.targetScriptLength) }
    var canChangeOutlineTarget: Bool { session.project.projectFormat != .shortDrama }

    func setOutlineTargetPages(_ pages: Int) {
        guard canChangeOutlineTarget, session.isCurrentDocument else { return }
        var options = session.documentOptions
        let value = min(Int(ScreenplayTimelineSlot.lastPage), max(1, pages))
        guard options.targetScriptLength != value else { return }
        options.targetScriptLength = value
        session.documentOptions = options
    }

    func refresh() {
        guard !hasPendingText else { return }
        let saved = SeriesStoryPlanStore.read(projectID: session.project.id) ?? plan
        guard saved != plan else { return }
        plan = saved
        undoStack = []
        redoStack = []
        deletedBeatUndo = []
        deletedBeatRedo = []
        if !plan.beats.contains(where: { $0.id == selectedBeatID }) { selectedBeatID = nil }
        editingBeat = nil
        connectingFrom = nil
    }

    func change(_ mutation: (inout ScreenplayStoryPlan) -> Void) {
        guard storageProblem == nil, session.isCurrentDocument else { return }
        guard flushTextEdits() else { return }
        let old = plan
        var next = old
        mutation(&next)
        guard next != old else { return }
        if persist(next) {
            undoStack.append(old)
            if undoStack.count > 100 { undoStack.removeFirst() }
            redoStack = []
            deletedBeatRedo = []
        }
    }

    @discardableResult private func persist(_ value: ScreenplayStoryPlan) -> Bool {
        guard storageProblem == nil, session.isCurrentDocument else { return false }
        do {
            if let workshop {
                for beat in value.beats {
                    guard let id = beat.workshopCardID, let card = workshop.card(id), !card.archived,
                          card.title != beat.title || card.draft != beat.body else { continue }
                    try workshop.edit(id, title: beat.title, text: beat.body)
                }
            }
            try SeriesStoryPlanStore.write(value, projectID: session.project.id)
            plan = value
            return true
        } catch { session.report(error); return false }
    }

    /// Keep typing local and responsive (including Chinese marked text); batch
    /// disk writes, and flush synchronously before navigation or any board action.
    func editText(_ id: UUID, title: String? = nil, body: String? = nil) {
        guard storageProblem == nil, session.isCurrentDocument, let i = plan.beats.firstIndex(where: { $0.id == id }), !isReadOnly(plan.beats[i]) else { return }
        var next = plan
        // The 一句话 keeps its name; only its sentence is the author's to write.
        if let title, !plan.beats[i].isPremise { next.beats[i].title = title }
        if let body { next.beats[i].body = body }
        guard next != plan else { return }
        if textUndoGroupID != id {
            guard flushTextEdits() else { return }
            // Going back into the sentence keeps the wording it had.
            if next.beats[i].isPremise { next.keepPremiseVersion(plan.beats[i].body) }
            undoStack.append(plan)
            if undoStack.count > 100 { undoStack.removeFirst() }
            redoStack = []
            deletedBeatRedo = []
            textUndoGroupID = id
        }
        plan = next
        hasPendingText = true
        textSaveTask?.cancel()
        textSaveTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            if self.persist(self.plan) { self.hasPendingText = false }
        }
    }

    @discardableResult func flushTextEdits() -> Bool {
        textSaveTask?.cancel()
        textSaveTask = nil
        if hasPendingText, !persist(plan) { return false }
        hasPendingText = false
        textUndoGroupID = nil
        return true
    }

    var canUndo: Bool { !undoStack.isEmpty || !deletedBeatUndo.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty || !deletedBeatRedo.isEmpty }

    func undo() {
        guard flushTextEdits(), session.isCurrentDocument else { return }
        if let previous = undoStack.last {
            let current = plan
            restoreArchivedCards(keeping: previous, dropping: current)
            if persist(previous) {
                undoStack.removeLast()
                redoStack.append(current)
                deletedBeatUndo.removeAll { previous.beats.contains($0.beat) }
                reselectRestoredBeat(from: previous, comparedTo: current)
            }
            return
        }
        guard let batch = deletedBeatUndo.last?.batch else { return }
        let group = deletedBeatUndo.filter { $0.batch == batch }
        deletedBeatUndo.removeAll { $0.batch == batch }
        for saved in group {
            if restoreDeletedBeat(saved) { deletedBeatRedo.append(saved) }
            else { deletedBeatUndo.append(saved) }
        }
    }

    func redo() {
        guard flushTextEdits(), session.isCurrentDocument else { return }
        if let next = redoStack.last {
            let current = plan
            restoreArchivedCards(keeping: next, dropping: current)
            if persist(next) {
                redoStack.removeLast()
                undoStack.append(current)
                if let id = selectedBeatID, !next.beats.contains(where: { $0.id == id }) { selectedBeatID = nil }
            }
            return
        }
        guard let batch = deletedBeatRedo.last?.batch else { return }
        let group = deletedBeatRedo.filter { $0.batch == batch }
        deletedBeatRedo.removeAll { $0.batch == batch }
        for saved in group {
            if redeleteBeat(saved) { deletedBeatUndo.append(saved) }
            else { deletedBeatRedo.append(saved) }
        }
    }

    /// Deleting a story element archives its workshop card. Undo must put that card back.
    private func restoreArchivedCards(keeping restored: ScreenplayStoryPlan, dropping removed: ScreenplayStoryPlan) {
        guard let workshop else { return }
        let keep = Set(restored.beats.compactMap(\.workshopCardID))
        let drop = Set(removed.beats.compactMap(\.workshopCardID))
        for id in keep.subtracting(drop) where workshop.card(id)?.archived == true {
            try? workshop.archive(id, archived: false)
        }
        for id in drop.subtracting(keep) where workshop.card(id)?.archived == false {
            try? workshop.archive(id, archived: true)
        }
    }

    private struct DeletedBeatUndo: Equatable {
        /// Entries deleted together share one, so ⌘Z brings them back together.
        var batch = UUID()
        var beat: ScreenplayBeat
        var slot: ScreenplayTimelineSlot?
        var connections: [ScreenplayBeatConnection]
        var references: [MaterialReference]
    }

    private func reselectRestoredBeat(from restored: ScreenplayStoryPlan, comparedTo removed: ScreenplayStoryPlan) {
        let removedIDs = Set(removed.beats.map(\.id))
        guard let beat = restored.beats.first(where: { !removedIDs.contains($0.id) }) else { return }
        selectedBeatID = beat.id
        revealBeatID = beat.id
    }

    @discardableResult private func restoreDeletedBeat(_ saved: DeletedBeatUndo) -> Bool {
        if let cardID = saved.beat.workshopCardID, workshop?.card(cardID)?.archived == true {
            try? workshop?.archive(cardID, archived: false)
        }
        var next = plan
        guard !next.beats.contains(where: { $0.id == saved.beat.id }) else { return persist(next) }
        next.beats.append(saved.beat)
        if let slot = saved.slot {
            next.timeline.append(slot)
            next.normalizeTimeline()
        }
        for link in saved.connections {
            let endsExist = next.beats.contains { $0.id == link.sourceID } && next.beats.contains { $0.id == link.targetID }
            if endsExist, !next.connections.contains(where: { $0.id == link.id }) {
                next.connections.append(link)
            }
        }
        for link in saved.references where next.canReference(link.sourceID, to: link.targetID, kind: link.kind) {
            next.materialReferences.append(link)
        }
        guard persist(next) else { return false }
        selectedBeatID = saved.beat.id
        revealBeatID = saved.beat.id
        return true
    }

    private func redeleteBeat(_ saved: DeletedBeatUndo) -> Bool {
        if let cardID = saved.beat.workshopCardID, workshop?.card(cardID)?.archived == false {
            do { try workshop?.archive(cardID, archived: true) } catch { return false }
        }
        var next = plan
        next.removeBeat(saved.beat.id)
        guard persist(next) else { return false }
        if selectedBeatID == saved.beat.id { selectedBeatID = nil }
        return true
    }

    /// A new board card, its title ready to type, its corner on the grid
    /// nearest `point`. With an episode it also goes straight onto that
    /// episode's outline, as one undo step.
    @discardableResult func addBeat(at point: CGPoint? = nil, episode: Int? = nil,
                                    lane: String = ScreenplayOutlineLane.standard[0].id, start: Double? = nil) -> UUID {
        var beat = ScreenplayBeat(title: "")
        let grid = plan.snapsToGrid ? ScreenplayBeatBoardLayout.grid : 1
        if let point {
            beat.x = max(0, (point.x / grid).rounded() * grid)
            beat.y = max(0, (point.y / grid).rounded() * grid)
        } else {
            let spot = plan.openSpot(width: beat.width, height: beat.height)
            beat.x = spot.x
            beat.y = spot.y
        }
        change { plan in
            plan.beats.append(beat)
            if let episode { plan.place(beat.id, episode: episode, lane: lane, start: start) }
        }
        selectedBeatID = beat.id
        selectionOnTimeline = false
        focusTitleBeatID = beat.id
        revealBeatID = beat.id
        return beat.id
    }

    func claimKeyboard() {
        activeTextBeatID = nil
        keyboardOwnedByBoard = true
    }

    func selectOnTimeline(_ id: UUID) {
        claimKeyboard()
        selectedBeatID = id
        selectedConnectionID = nil
        selectionOnTimeline = true
    }

    func releaseKeyboardToScript() {
        keyboardOwnedByBoard = false
    }

    func select(_ id: UUID) {
        claimKeyboard()
        if let source = connectingFrom {
            change { $0.connect(source, to: id) }
            connectingFrom = nil
        }
        selectedBeatID = id
        selectedConnectionID = nil
        selectionOnTimeline = false
    }

    func selectConnection(_ id: UUID) {
        claimKeyboard()
        selectedConnectionID = id
        selectedBeatID = nil
        activeTextBeatID = nil
    }

    func deleteSelectedConnection() {
        guard let id = selectedConnectionID else { return }
        change { $0.connections.removeAll { $0.id == id } }
        selectedConnectionID = nil
    }

    func recolorConnection(_ id: UUID, color: ScreenplayBeatColor?) {
        change { plan in
            guard let index = plan.connections.firstIndex(where: { $0.id == id }) else { return }
            plan.connections[index].color = color
        }
    }

    func deleteConnection(_ id: UUID) {
        change { $0.connections.removeAll { $0.id == id } }
        if selectedConnectionID == id { selectedConnectionID = nil }
    }

    func reverseConnection(_ id: UUID) {
        change { plan in
            guard let index = plan.connections.firstIndex(where: { $0.id == id }) else { return }
            let source = plan.connections[index].sourceID
            let target = plan.connections[index].targetID
            plan.connections[index].sourceID = target
            plan.connections[index].targetID = source
        }
    }

    func toggleBidirectional(_ id: UUID) {
        change { plan in
            guard let index = plan.connections.firstIndex(where: { $0.id == id }) else { return }
            plan.connections[index].bidirectional.toggle()
        }
    }

    /// nil episode takes the card off the outline. Staying in the same lane keeps its place.
    func schedule(_ beatID: UUID, episode: Int?, lane: String) {
        change { value in
            guard let episode else { value.unplace(beatID); return }
            let current = value.slot(for: beatID)
            guard current?.episode != episode || current?.lane != lane else { return }
            value.place(beatID, episode: episode, lane: lane)
        }
        editingBeat = nil
    }

    /// Off the outline; the card stays on the board.
    func unplace(_ beatID: UUID) {
        change { $0.unplace(beatID) }
    }

    func setColor(_ beatID: UUID, _ color: ScreenplayBeatColor) {
        change { value in
            guard let i = value.beats.firstIndex(where: { $0.id == beatID }) else { return }
            value.beats[i].color = color
        }
    }

    func moveBeat(_ id: UUID, to point: CGPoint) {
        change { value in
            guard let i = value.beats.firstIndex(where: { $0.id == id }) else { return }
            let grid = value.snapsToGrid ? ScreenplayBeatBoardLayout.grid : 1.0
            value.beats[i].x = min(20_000, max(0, (point.x / grid).rounded() * grid))
            value.beats[i].y = min(20_000, max(0, (point.y / grid).rounded() * grid))
        }
    }

    /// Final Draft's 对齐网格: the card's corner to the nearest grid point.
    func alignToGrid(_ id: UUID) {
        guard let beat = plan.beats.first(where: { $0.id == id }) else { return }
        let grid = ScreenplayBeatBoardLayout.grid
        change { value in
            guard let i = value.beats.firstIndex(where: { $0.id == id }) else { return }
            value.beats[i].x = max(0, (beat.x / grid).rounded() * grid)
            value.beats[i].y = max(0, (beat.y / grid).rounded() * grid)
        }
    }

    /// Top-left stays put. One undo step, snapped the same way a move is.
    func resizeBeat(_ id: UUID, to size: CGSize) {
        guard let beat = plan.beats.first(where: { $0.id == id }) else { return }
        resizeBeat(id, to: CGRect(origin: beat.boardFrame.origin, size: size))
    }

    /// A card pulled by any edge or corner: the edges that moved go to the
    /// grid, the others stay where they were. One undo step.
    func resizeBeat(_ id: UUID, to frame: CGRect) {
        change { value in
            guard let i = value.beats.firstIndex(where: { $0.id == id }) else { return }
            let grid = value.snapsToGrid ? ScreenplayBeatBoardLayout.grid : 1.0
            let old = value.beats[i].boardFrame
            func snap(_ edge: Double, _ was: Double) -> Double {
                abs(edge - was) < 0.5 ? was : (edge / grid).rounded() * grid
            }
            func span(_ low: Double, _ high: Double, movedLow: Bool, minimum: Double, maximum: Double) -> (Double, Double) {
                let size = min(maximum, max(minimum, high - low))
                return movedLow ? (high - size, size) : (low, size)
            }
            // The board starts at its top-left corner; an edge pulled past it stops there.
            let left = max(0, snap(frame.minX, old.minX)), right = snap(frame.maxX, old.maxX)
            let top = max(0, snap(frame.minY, old.minY)), bottom = snap(frame.maxY, old.maxY)
            let horizontal = span(left, right, movedLow: left != old.minX, minimum: ScreenplayBeat.minWidth,
                                  maximum: ScreenplayBeat.maxWidth)
            let vertical = span(top, bottom, movedLow: top != old.minY, minimum: ScreenplayBeat.minHeight,
                                maximum: ScreenplayBeat.maxHeight)
            value.beats[i].x = max(0, horizontal.0)
            value.beats[i].width = horizontal.1
            value.beats[i].y = max(0, vertical.0)
            value.beats[i].height = vertical.1
        }
    }

    /// Reorder a beat in the plan sequence by an offset (+1 or -1).
    func moveBeatOrder(_ id: UUID, offset: Int) {
        change { plan in
            guard let from = plan.beats.firstIndex(where: { $0.id == id }) else { return }
            let to = max(0, min(plan.beats.count - 1, from + offset))
            guard from != to else { return }
            let beat = plan.beats.remove(at: from)
            plan.beats.insert(beat, at: to)
        }
    }

    /// Move a beat directly to a specific position in the plan sequence.
    func moveBeatOrder(_ id: UUID, toIndex: Int) {
        change { plan in
            guard let from = plan.beats.firstIndex(where: { $0.id == id }) else { return }
            let to = max(0, min(plan.beats.count - 1, toIndex))
            guard from != to else { return }
            let beat = plan.beats.remove(at: from)
            plan.beats.insert(beat, at: to)
        }
    }

    /// Reorder all beats sequentially based on their position on the board (top-to-bottom, left-to-right).
    func reorderBeatsByPosition() {
        change { plan in
            plan.beats.sort { lhs, rhs in
                if abs(lhs.y - rhs.y) > 30 {
                    return lhs.y < rhs.y
                }
                return lhs.x < rhs.x
            }
        }
    }

    /// Reorder all beats sequentially based on board columns (left-to-right, top-to-bottom within column).
    func reorderBeatsByColumns() {
        change { plan in
            plan.beats.sort { lhs, rhs in
                if abs(lhs.x - rhs.x) > 60 {
                    return lhs.x < rhs.x
                }
                return lhs.y < rhs.y
            }
        }
    }

    // MARK: Cut, copy and paste

    /// The card on the pasteboard as the app's own type, and its title and
    /// text as plain text for other apps.
    func copyBeat(_ id: UUID) {
        guard flushTextEdits(), let beat = plan.beats.first(where: { $0.id == id }),
              let data = try? JSONEncoder().encode(beat) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: Self.beatPasteboardType)
        pasteboard.setString([beat.title, beat.body].filter { !$0.isEmpty }.joined(separator: "\n"), forType: .string)
    }

    func cutBeat(_ id: UUID) {
        guard plan.beats.first(where: { $0.id == id })?.isPremise != true else { return }
        copyBeat(id)
        deleteBeat(id)
    }

    var canPasteBeat: Bool { NSPasteboard.general.data(forType: Self.beatPasteboardType) != nil }

    /// A new card from the pasteboard, at `point` on the board or beside the
    /// card it was copied from. It is on the board only, as a fresh card.
    @discardableResult func pasteBeat(at point: CGPoint? = nil) -> UUID? {
        guard let data = NSPasteboard.general.data(forType: Self.beatPasteboardType),
              var beat = try? JSONDecoder().decode(ScreenplayBeat.self, from: data) else { return nil }
        let grid = ScreenplayBeatBoardLayout.grid
        beat.id = UUID()
        beat.workshopCardID = nil
        beat.templateAreaRaw = nil
        beat.role = nil
        if beat.title == ScreenplayBeatRole.premiseTitle { beat.title += "（副本）" }
        beat.x = point.map { max(0, ($0.x / grid).rounded() * grid) } ?? beat.x + grid
        beat.y = point.map { max(0, ($0.y / grid).rounded() * grid) } ?? beat.y + grid
        change { $0.beats.append(beat) }
        select(beat.id)
        revealBeatID = beat.id
        return beat.id
    }

    nonisolated static let beatPasteboardType = NSPasteboard.PasteboardType("com.storymentor.beat")

    func deleteBeat(_ id: UUID) { deleteBeats([id]) }

    /// Several cards or entries as one undo step. Ones the workshop holds
    /// stay; the rest go, or none do if the change cannot be saved.
    func deleteBeats(_ ids: [UUID]) {
        guard storageProblem == nil, session.isCurrentDocument, flushTextEdits() else { return }
        // The 一句话 stays: the board is built around it.
        let beats = ids.compactMap { id in plan.beats.first { $0.id == id } }.filter { !isReadOnly($0) && !$0.isPremise }
        guard !beats.isEmpty else { return }
        keyboardOwnedByBoard = true
        let batch = UUID()
        let records = beats.map { beat in
            DeletedBeatUndo(
                batch: batch,
                beat: beat,
                slot: plan.slot(for: beat.id),
                connections: plan.connections.filter { $0.sourceID == beat.id || $0.targetID == beat.id },
                references: plan.references(for: beat.id)
            )
        }
        let snapshot = plan
        var next = plan
        var archived: [UUID] = []
        func unarchive() { for card in archived { try? workshop?.archive(card, archived: false) } }
        for beat in beats {
            if let source = beat.workshopCardID, let workshop {
                do { try workshop.archive(source, archived: true) }
                catch { unarchive(); session.report(error); return }
                archived.append(source)
            }
            next.removeBeat(beat.id)
        }
        guard next != snapshot, persist(next) else { unarchive(); return }
        undoStack.append(snapshot)
        if undoStack.count > 100 { undoStack.removeFirst() }
        redoStack = []
        deletedBeatRedo = []
        deletedBeatUndo.append(contentsOf: records)
        if deletedBeatUndo.count > 100 { deletedBeatUndo.removeFirst(deletedBeatUndo.count - 100) }
        if let id = selectedBeatID, beats.contains(where: { $0.id == id }) { selectedBeatID = nil }
        if let id = connectingFrom, beats.contains(where: { $0.id == id }) { connectingFrom = nil }
        if case .entry(let id)? = materialPanel, beats.contains(where: { $0.id == id }) { materialPanel = nil }
        if case .pushback(.card(let id))? = materialPanel, beats.contains(where: { $0.id == id }) { materialPanel = nil }
    }

    // MARK: Delete 资料

    enum MaterialDeletion: Equatable {
        case deleted
        /// The entry cannot change right now: a lock from an earlier version
        /// not yet retired, or the workshop busy with an import.
        case locked
        /// Some of several went; the rest are locked and stayed.
        case partlyLocked
        case nothing
    }

    /// The 资料 entry the author picked. A card picked on the 节拍板 is not one.
    private var selectedMaterial: ScreenplayBeat? {
        guard let id = selectedBeatID else { return nil }
        return plan.beats.first { $0.id == id && $0.templateArea != nil }
    }

    /// Whether Delete on 资料 has an entry to act on: one of the
    /// author's own, or a 整理 suggestion that is still listed.
    var hasDeletableMaterialSelection: Bool {
        if !pickedMaterialIDs.isEmpty { return !deletablePicks().isEmpty }
        if let id = selectedDigestID {
            return digests.episodeID(ofOpenEntry: id, projectID: session.project.id) != nil
        }
        return selectedMaterial != nil
    }

    /// Delete on 资料. An entry of the author's own goes the way it
    /// does from its menu (⌘Z brings it back); a 整理 suggestion is ignored,
    /// the same as its 忽略 button. Nothing else is touched: a card picked on
    /// the 节拍板 stays where it is.
    @discardableResult func deleteSelectedMaterial() -> MaterialDeletion {
        if !pickedMaterialIDs.isEmpty { return deleteMaterials(pickedMaterialIDs) }
        if let id = selectedDigestID { return dismissDigest(id) ? .deleted : .nothing }
        guard let beat = selectedMaterial else { return .nothing }
        guard !isReadOnly(beat) else { return .locked }
        deleteBeat(beat.id)
        return plan.beats.contains { $0.id == beat.id } ? .nothing : .deleted
    }

    /// The picked ones that still exist on the page: the author's entries and
    /// 整理 suggestions that are still listed.
    private func deletablePicks() -> Set<UUID> {
        let entries = Set(plan.beats.filter { $0.templateArea != nil }.map(\.id))
        return pickedMaterialIDs.filter { id in
            entries.contains(id) || digests.episodeID(ofOpenEntry: id, projectID: session.project.id) != nil
        }
    }

    /// ⇧ or ⌘ picks of 资料. Unlike a single pick this opens nothing:
    /// the paper beside the list gives way to the count.
    @discardableResult func pickMaterials(_ ids: Set<UUID>) -> Bool {
        guard flushTextEdits() else { return false }
        claimKeyboard()
        focusTitleBeatID = nil
        selectedBeatID = nil
        selectedDigestID = nil
        selectedConnectionID = nil
        selectionOnTimeline = false
        pickedMaterialIDs = ids
        return true
    }

    func unpickMaterials(_ ids: Set<UUID>) {
        pickedMaterialIDs.subtract(ids)
    }

    /// Delete several at once. Entries are one ⌘Z step; 整理 suggestions are
    /// ignored the way their 忽略 button does it. Locked entries stay.
    @discardableResult func deleteMaterials(_ ids: Set<UUID>) -> MaterialDeletion {
        let entries = plan.beats.filter { ids.contains($0.id) && $0.templateArea != nil }
        let free = entries.filter { !isReadOnly($0) }
        let locked = entries.count - free.count
        var deleted = false
        if !free.isEmpty {
            deleteBeats(free.map(\.id))
            deleted = free.contains { beat in !plan.beats.contains { $0.id == beat.id } }
        }
        let digestPicks = ids.subtracting(entries.map(\.id))
        if !digestPicks.isEmpty {
            let found = digestResolution()
            let entryIDs = digestPicks.flatMap { found.cluster(id: $0)?.entries.map(\.id) ?? [$0] }
            if dismissDigestEntries(entryIDs) { deleted = true }
        }
        pickedMaterialIDs.subtract(ids)
        if let id = selectedDigestID, ids.contains(id) { selectedDigestID = nil }
        switch (deleted, locked > 0) {
        case (true, true): return .partlyLocked
        case (true, false): return .deleted
        case (false, true): return .locked
        case (false, false): return .nothing
        }
    }

    /// Ignore a 整理 suggestion, a cluster of them, or a conflict. It leaves
    /// the page and does not come back.
    @discardableResult func dismissDigest(_ id: UUID) -> Bool {
        let ids = digestResolution().cluster(id: id)?.entries.map(\.id) ?? [id]
        guard dismissDigestEntries(ids) else { return false }
        if selectedDigestID == id { selectedDigestID = nil }
        return true
    }

    @discardableResult func dismissDigestEntries(_ ids: [UUID]) -> Bool {
        let projectID = session.project.id
        var dismissed = false
        do {
            let store = try LockedBundleStore.project(projectID)
            for id in ids {
                guard let episodeID = digests.episodeID(ofOpenEntry: id, projectID: projectID) else { continue }
                try digests.dismiss(entryID: id, episodeID: episodeID, projectID: projectID, store: store)
                dismissed = true
            }
        } catch {
            session.report(error)
        }
        return dismissed
    }

    // MARK: 资料: versions and trials

    /// 正文整理 as the board and its 资料 panel show it now.
    func digestResolution(search: String = "") -> StoryDigestResolution {
        let project = session.project
        var texts: [UUID: String] = [:]
        for episode in project.episodes { texts[episode.id] = episode.bodyText }
        texts[project.currentDocumentID] = project.screenplayText
        // A deleted episode's 整理 is not suggested any more, even one that
        // was still running when the episode went.
        let live = digests.digests(for: project.id).filter { texts[$0.id] != nil || ($0.isWholeStory && $0.id == project.id) }
        return StoryDigestPresentation.resolve(live, beats: plan.beats, texts: texts, search: search)
    }

    /// 整理本集, now: the episode open in the editor, as the editor has it.
    func runDigestNow(settings: AISettingsStore) {
        let project = session.project
        guard let store = try? LockedBundleStore.project(project.id) else { return }
        // The live editor may hold keystrokes the model has not seen yet.
        ScreenplayEditorSync.flush(projectID: project.id)
        let episode = StoryDigestEpisode(id: project.currentDocumentID,
            title: project.currentEpisode?.title ?? "", ordinal: project.currentEpisode?.ordinal ?? 1,
            text: project.screenplayText)
        digests.start(episode, projectID: project.id, store: store, settings: settings, force: true)
    }

    /// 整理全剧, now: every episode as the editor has it, or the script
    /// imported last when 正文 is still empty.
    func runWholeStoryDigest(settings: AISettingsStore) {
        let project = session.project
        guard let store = try? LockedBundleStore.project(project.id) else { return }
        ScreenplayEditorSync.flush(projectID: project.id)
        digests.startWholeStory(text: Self.wholeStoryText(project, store: store), projectID: project.id,
                                store: store, settings: settings)
    }

    static func wholeStoryText(_ project: StoryProject, store: LockedBundleStore) -> String {
        let written = project.episodes.sorted { $0.ordinal < $1.ordinal }.map { episode in
            let text = episode.id == project.currentDocumentID ? project.screenplayText : episode.bodyText
            let heading = episode.title.isEmpty ? "第\(episode.ordinal)集" : episode.title
            return (heading, text.trimmingCharacters(in: .whitespacesAndNewlines))
        }.filter { !$0.1.isEmpty }
        if written.isEmpty {
            return (try? store.read("research/source-original.md")) ?? (try? store.read("research/source.md")) ?? ""
        }
        if written.count == 1 { return written[0].1 }
        return written.map { "【\($0.0)】\n" + $0.1 }.joined(separator: "\n\n")
    }

    /// 资料 has no locks any more. Cards an earlier version locked become
    /// ordinary entries, once, before anything on the page is edited.
    func retireLocks() {
        guard let workshop else { return }
        do {
            if try workshop.retireMaterialLocks() { synchronizeWorkshop() }
        } catch { session.report(error) }
    }

    /// Entries no longer start with their type's headings. One that still
    /// holds exactly those headings, untouched, has nothing of the author's
    /// in it and is emptied.
    func clearUntouchedTemplates() {
        guard flushTextEdits() else { return }
        var next = plan
        for index in next.beats.indices {
            guard let area = next.beats[index].templateArea else { continue }
            let body = next.beats[index].body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty, Self.presetTexts(of: area).contains(body) else { continue }
            next.beats[index].body = ""
        }
        guard next != plan else { return }
        _ = persist(next)
    }

    /// The headings each type used to start with, today's and older ones.
    nonisolated static func presetTexts(of area: WorkshopArea) -> Set<String> {
        var texts: Set<String> = [area.template.trimmingCharacters(in: .whitespacesAndNewlines)]
        // Untouched forms from before the seven-category material library.
        switch area {
        case .premise: texts.insert("一句话主线：\n核心处境：\n值得追问的问题：\n观众期待的体验：\n待决定：")
        case .theme: texts.insert("想探索的问题：\n不同立场：\n通过什么选择检验：\n待决定：")
        case .characters: texts.insert("姓名、别名与身份事实：\n欲望与动机：\n内在需要与核心误信：\n不能失去的东西：\n能力、弱点与行为边界：\n秘密与说话方式：\n起点与终点的变化：")
        case .conflict: texts.insert("相关人物与目标：\n不能同时满足的条件：\n阻力与压力：\n选择及代价：")
        case .structure: texts.insert("采用的模型与适用理由（可自定义或不套模型）：\n节拍顺序及对应事件、集数：\n关键转折与人物变化：\n缺失、重复或因果断点：\n偏离模型的创作决定：")
        case .world: texts.insert("时代与地域背景：\n社会阶层与权力关系：\n日常生活与资源条件：\n怎样影响人物处境：")
        case .outline: texts.insert("本集推进的问题：\n开场钩子：\n采用的事件与故事线：\n人物选择与因果：\n本集变化：\n伏笔、信息投放与回收：\n结尾悬念与下集承接：")
        default: break
        }
        if area == .structure {
            texts.insert("采用的模型与适用理由（可自定义或不套模型）：\n知识库参考与适用范围：\n节拍顺序及对应事件、集数：\n关键转折与人物变化：\n缺失、重复或因果断点：\n偏离模型的创作决定：")
        }
        if area == .premise {
            // Before 故事类型 had its own entry, 前提 asked for 类型与基调.
            texts.insert("一句话主线：\n类型与基调：\n核心处境：\n值得追问的问题：\n观众期待的体验：\n待决定：")
        }
        texts.remove("")
        return texts
    }

    /// The trial round of one entry, kept for as long as the page is open.
    func trialSession(for beat: ScreenplayBeat) -> MaterialTrialSession? {
        if let existing = trialSessions[beat.id] { return existing }
        guard let store = try? LockedBundleStore.project(session.project.id) else { return nil }
        let created = MaterialTrialSession(entryID: beat.id, store: store)
        trialSessions[beat.id] = created
        return created
    }

    /// The episode a 分集 entry belongs to; nil for the whole story.
    func episode(of beat: ScreenplayBeat) -> Int? {
        guard beat.templateArea?.usesEpisode == true else { return nil }
        return workshopCard(for: beat)?.episodeOrdinal ?? plan.slot(for: beat.id)?.episode
    }

    func history(of beat: ScreenplayBeat) throws -> MaterialHistory {
        try MaterialHistoryStore.load(entryID: beat.id, title: beat.title, text: beat.body,
                                      earlier: workshopCard(for: beat)?.versions ?? [],
                                      store: LockedBundleStore.project(session.project.id))
    }

    /// What the author typed becomes a version, if it differs from the last one.
    @discardableResult func checkpoint(_ beatID: UUID) -> MaterialVersion? {
        guard flushTextEdits(), let beat = plan.beats.first(where: { $0.id == beatID }), beat.templateArea != nil else {
            return nil
        }
        return recordVersion(of: beat, source: .author, note: "")
    }

    func beginTrial(_ beatID: UUID, scope: MaterialTrialScope, instruction: String,
                    notes: [MaterialTrialNote] = [], settings: AISettingsStore) {
        guard let beat = plan.beats.first(where: { $0.id == beatID }), let area = beat.templateArea,
              !isReadOnly(beat), let trial = trialSession(for: beat) else { return }
        checkpoint(beatID)
        keptTrial = nil
        trial.begin(area: area, episode: episode(of: beat), title: beat.title, text: beat.body, scope: scope,
                    instruction: instruction, notes: notes, settings: settings)
    }

    /// 正文整理's columns put straight into the table as a trial: no model,
    /// nothing changes until 留下. False when the model has to read them:
    /// news written as free text, or two suggestions for the same column.
    func offerColumns(_ news: [StoryDigestEntry], to beatID: UUID) -> Bool {
        guard !news.isEmpty, news.allSatisfy({ !$0.fields.isEmpty }) else { return false }
        checkpoint(beatID)
        guard let beat = plan.beats.first(where: { $0.id == beatID }), let pillar = beat.templateArea?.pillar,
              !isReadOnly(beat), let trial = trialSession(for: beat), !trial.isSending,
              let candidate = StoryForm.filling(beat.body, with: news.map(\.fields), as: pillar) else { return false }
        keptTrial = nil
        let notes = news.compactMap { entry -> MaterialTrialNote? in
            guard case .item(let item) = entry.kind else { return nil }
            return MaterialTrialNote(itemID: item.id, episodeID: entry.episodeID, episode: entry.episodeLabel,
                                     text: item.text, quote: item.quote)
        }
        let reply = news.flatMap { entry in
            entry.fields.map { "「\($0.label)」" + ($0.reason.isEmpty ? "来自\(entry.episodeLabel)的正文" : $0.reason) }
        }.joined(separator: "\n")
        trial.offer(title: beat.title, text: beat.body, proposal: candidate, reply: reply, notes: notes)
        return true
    }

    /// The trial on the paper becomes the entry's next version.
    @discardableResult func keepTrial(_ beatID: UUID) -> Bool {
        guard let beat = plan.beats.first(where: { $0.id == beatID }), !isReadOnly(beat),
              let trial = trialSessions[beatID], let record = trial.record, let candidate = record.draft,
              !trial.isSending, !trial.isStale(text: beat.body) else { return false }
        guard flushTextEdits() else { return false }
        let merging = record.scope.kind == .merge
        let request = record.activeRevision?.request.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let note = merging ? "整合" + Self.episodeList(record.notes) + "的正文整理"
            : (request.isEmpty ? record.scope.title : request)
        do {
            // Both recoverable versions must exist before replacing the current entry.
            // If a later plan write fails, the candidate remains recoverable in history and in its trial.
            _ = try requiredVersion(of: beat, source: .author, note: "")
            var candidateBeat = beat
            candidateBeat.body = candidate
            let version = try requiredVersion(of: candidateBeat, source: merging ? .digest : .ai, note: note)
            let before = plan
            var next = plan
            guard let index = next.beats.firstIndex(where: { $0.id == beatID }) else { return false }
            next.beats[index] = candidateBeat
            guard persist(next) else { return false }
            undoStack.append(before)
            redoStack = []
            if merging { markWorkedIn(record.notes, beatID: beatID) }
            trial.finish()
            if let version {
                keptTrial = KeptMaterialTrial(beatID: beatID, versionID: version.id, number: version.number,
                                              workedIn: merging ? record.notes : [])
            }
        } catch {
            session.report(error)
            return false
        }
        return true
    }

    /// 撤回: back to the version before the kept trial, while the entry still
    /// holds exactly what was kept.
    func takeBackKeptTrial() {
        guard let kept = keptTrial else { return }
        keptTrial = nil
        guard let beat = plan.beats.first(where: { $0.id == kept.beatID }), !isReadOnly(beat), flushTextEdits() else { return }
        do {
            let store = try LockedBundleStore.project(session.project.id)
            let history = try history(of: beat)
            guard history.latest?.id == kept.versionID, history.latest?.text == beat.body,
                  let previous = try MaterialHistoryStore.removeLatest(entryID: beat.id, ifID: kept.versionID, store: store) else {
                throw WorkbenchError.message("这条资料在留下之后又改过，不能直接撤回；可以在历史里恢复更早的版本。")
            }
            editText(beat.id, title: previous.title, body: previous.text)
            flushTextEdits()
            for note in kept.workedIn {
                try digests.reopen(itemID: note.itemID, episodeID: note.episodeID, projectID: session.project.id, store: store)
            }
        } catch { session.report(error) }
    }

    /// An earlier version becomes the current one; the one it replaces stays in the history.
    func restore(_ version: MaterialVersion, in beatID: UUID) {
        guard let beat = plan.beats.first(where: { $0.id == beatID }), !isReadOnly(beat) else { return }
        guard flushTextEdits() else { return }
        do { _ = try requiredVersion(of: beat, source: .author, note: "") }
        catch { session.report(error); return }
        keptTrial = nil
        editText(beatID, title: version.title, body: version.text)
        guard flushTextEdits(), let restored = plan.beats.first(where: { $0.id == beatID }) else { return }
        recordVersion(of: restored, source: .restore, note: "恢复第 \(version.number) 版")
    }

    /// A new entry from suggestions about something the 资料 does not have
    /// yet. The earliest becomes its first version; the others become news
    /// about it, ready to be worked in.
    @discardableResult func createEntry(from cluster: StoryDigestCluster) -> UUID? {
        guard case .item(let first) = cluster.entries[0].kind else { return nil }
        let projectID = session.project.id
        let ordinal = digests.digest(episodeID: cluster.entries[0].episodeID, projectID: projectID)?.episodeOrdinal
        guard let beatID = addTemplate(cluster.group.blankArea,
                                       ordinal: cluster.group == .episodes ? ordinal : nil) else { return nil }
        // A table starts with its columns filled, not with the suggestion as loose text.
        let body = cluster.group.pillar.flatMap { pillar in
            first.columns.isEmpty ? nil : StoryForm.filling("", with: [first.columns], as: pillar)
        } ?? first.text
        editText(beatID, title: first.title, body: body)
        guard flushTextEdits(), let beat = plan.beats.first(where: { $0.id == beatID }) else { return beatID }
        recordVersion(of: beat, source: .digest, note: "来自\(cluster.entries[0].episodeLabel)的正文整理")
        do {
            let store = try LockedBundleStore.project(projectID)
            try digests.markAdopted(itemID: first.id, beatID: beatID, episodeID: cluster.entries[0].episodeID,
                                    projectID: projectID, store: store)
            for entry in cluster.entries.dropFirst() {
                try digests.retarget(itemID: entry.id, episodeID: entry.episodeID, to: beatID,
                                     projectID: projectID, store: store)
            }
        } catch { session.report(error) }
        selectedDigestID = nil
        select(beatID)
        return beatID
    }

    private func requiredVersion(of beat: ScreenplayBeat, source: MaterialVersion.Source, note: String) throws -> MaterialVersion? {
        try MaterialHistoryStore.record(entryID: beat.id, title: beat.title, text: beat.body, source: source,
                                        note: note, earlier: workshopCard(for: beat)?.versions ?? [],
                                        store: LockedBundleStore.project(session.project.id))
    }

    @discardableResult
    private func recordVersion(of beat: ScreenplayBeat, source: MaterialVersion.Source, note: String) -> MaterialVersion? {
        do {
            return try MaterialHistoryStore.record(entryID: beat.id, title: beat.title, text: beat.body, source: source,
                                                   note: note, earlier: workshopCard(for: beat)?.versions ?? [],
                                                   store: LockedBundleStore.project(session.project.id))
        } catch {
            session.report(error)
            return nil
        }
    }

    private func markWorkedIn(_ notes: [MaterialTrialNote], beatID: UUID) {
        do {
            let store = try LockedBundleStore.project(session.project.id)
            for note in notes {
                try digests.markAdopted(itemID: note.itemID, beatID: beatID, episodeID: note.episodeID,
                                        projectID: session.project.id, store: store)
            }
        } catch { session.report(error) }
    }

    nonisolated static func episodeList(_ notes: [MaterialTrialNote]) -> String {
        var seen: [String] = []
        for note in notes where !seen.contains(note.episode) { seen.append(note.episode) }
        return seen.joined(separator: "、")
    }

    func duplicate(_ beat: ScreenplayBeat) {
        var copy = beat
        copy.id = UUID()
        copy.workshopCardID = nil
        copy.role = nil
        copy.title += "（副本）"
        copy.x += ScreenplayBeatBoardLayout.grid
        copy.y += ScreenplayBeatBoardLayout.grid
        change { $0.beats.append(copy) }
        selectedBeatID = copy.id
    }
}
