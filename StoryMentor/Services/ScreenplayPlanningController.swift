import AppKit
import SwiftData
import CoreGraphics
import Observation

@MainActor @Observable
final class ScreenplayPlanningController: WorkspaceBackupFlushing {
    let session: ScreenplayStudioSession
    var workshop: WorkshopSession?
    private(set) var plan: ScreenplayStoryPlan
    /// The board card picked.
    var selectedBeatID: UUID? {
        didSet {
            if !pickedBoardBeatIDs.isEmpty { pickedBoardBeatIDs = [] }
        }
    }
    var selectedConnectionID: UUID?
    var editingBeat: ScreenplayBeat?
    var connectingFrom: UUID?
    var revealBeatID: UUID?
    var focusTitleBeatID: UUID?
    var activeTextBeatID: UUID?
    /// Set when a beat click should own Delete and ⌘Z until the script is focused again.
    var keyboardOwnedByBoard = false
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
    @ObservationIgnored private var textSaveTask: Task<Void, Never>?
    @ObservationIgnored private var textUndoGroupID: UUID?
    @ObservationIgnored private var hasPendingText = false

    init(session: ScreenplayStudioSession, workshop: WorkshopSession? = nil) {
        self.session = session
        let boundWorkshop = workshop?.document.projectID == session.project.id ? workshop : nil
        do {
            plan = try Self.loadSeriesPlan(session: session, workshop: boundWorkshop)
        } catch {
            plan = ScreenplayStoryPlan()
            storageProblem = "资料与大纲无法读取，已停止写入并保留原文件。\(error.localizedDescription)"
            session.report(WorkbenchError.message(storageProblem ?? "资料读取失败"))
        }
        self.workshop = boundWorkshop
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
        return card.activeLockID != nil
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

    /// Picks the card and puts the caret in its title.
    func focus(_ id: UUID) {
        let beatID = plan.beats.first(where: { $0.id == id || $0.workshopCardID == id })?.id ?? id
        selectedBeatID = beatID
        focusTitleBeatID = beatID
        revealBeatID = beatID
    }

    /// The 资料 entry with this ID; nil for a board card or nothing.
    func material(_ id: UUID) -> ScreenplayBeat? {
        plan.beats.first { $0.id == id && $0.templateArea != nil }
    }

    /// Picks the card on the board and scrolls to it.
    func reveal(_ id: UUID) {
        guard plan.beats.contains(where: { $0.id == id }), flushTextEdits() else { return }
        selectedBeatID = id
        selectedConnectionID = nil
        selectionOnTimeline = false
        revealBeatID = id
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
    }

    // MARK: 资料: versions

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

    /// An earlier version becomes the current one; the one it replaces stays in the history.
    func restore(_ version: MaterialVersion, in beatID: UUID) {
        guard let beat = plan.beats.first(where: { $0.id == beatID }), !isReadOnly(beat) else { return }
        guard flushTextEdits() else { return }
        do { _ = try requiredVersion(of: beat, source: .author, note: "") }
        catch { session.report(error); return }
        editText(beatID, title: version.title, body: version.text)
        guard flushTextEdits(), let restored = plan.beats.first(where: { $0.id == beatID }) else { return }
        recordVersion(of: restored, source: .restore, note: "恢复第 \(version.number) 版")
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
