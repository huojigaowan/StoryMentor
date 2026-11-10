import Foundation

/// 看一眼 and 换个分法. 看一眼 looks at the whole board, one card, a line, an
/// episode's outline or the 正文 on the paper, from a place the author picks
/// or a few the model picks; it reads the author's cards (资料 among them),
/// the lines, the 作品框架 and the cast. Only the author changes the board and
/// the 正文: an item they keep becomes a 发现 card beside the place it stands
/// on, an answer to its question a card of the author's own, and 找到它 picks
/// the quoted words on the paper. A way of dividing is a view that moves nothing.
extension ScreenplayPlanningController {
    /// The board as it is now, in reading order. Cards drawn from a deck and
    /// 发现 kept before go along as practice, not as the author's words.
    func glanceBoard() -> BoardGlanceBoard {
        let found = glanceCards()
        let frame = self.frame.materialText
        let names = castNames()
        if glanceCast != names { glanceCast = names }
        let premise = plan.premise.flatMap { card in
            plan.premiseText.map { BoardGlanceBoard.Premise(id: card.id, text: $0, earlier: plan.premiseVersions) }
        }
        return BoardGlanceBoard(frame: frame.isEmpty ? nil : frame, cards: found.cards, practice: found.practice,
                                connections: StoryMaterialCatalog.board(plan: plan, workshop: nil).connections,
                                people: names, premise: premise)
    }

    /// The author's own cards with words on them — 资料 among them — and the
    /// practice cards, in reading order. Cheap: no 正文 is read.
    func glanceCards() -> (cards: [BoardPushbackSubject.Card], practice: [BoardPushbackSubject.Card]) {
        var cards: [BoardPushbackSubject.Card] = []
        var practice: [BoardPushbackSubject.Card] = []
        for beat in plan.beats.sorted(by: { $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }) {
            let card = subjectCard(beat)
            if isPractice(beat) {
                if !card.text.isEmpty { practice.append(card) }
            } else if !card.isBlank {
                cards.append(card)
            }
        }
        return (cards, practice)
    }

    /// A card drawn from a deck, or a 发现: on the board, not the author's words.
    func isPractice(_ beat: ScreenplayBeat) -> Bool {
        beat.templateArea == nil
            && ScreenplayConstraintDeck.titles.contains(beat.title.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The author's cards written or changed since the latest look at the whole board.
    func cardsChangedSinceGlance() -> Int {
        guard let look = glances.latestOfBoard else { return 0 }
        return glanceCards().cards.filter { look.fingerprints[$0.id.uuidString] != BoardGlanceBoard.fingerprint($0) }.count
    }

    /// The card, line or outline a look is about, as the author has it now.
    /// nil when it is gone, is a deck's card or a 发现, or has none of the author's words.
    func glanceSubject(_ scope: GlanceScope) -> BoardPushbackSubject? {
        anySubject(scope).flatMap { $0.isBlank ? nil : $0 }
    }

    private func anySubject(_ scope: GlanceScope) -> BoardPushbackSubject? {
        func authors(_ id: UUID) -> ScreenplayBeat? {
            plan.beats.first { $0.id == id && !isPractice($0) }
        }
        switch scope {
        case .board, .manuscript:
            return nil
        case .card(let id):
            return authors(id).map { .init(shape: .card(subjectCard($0))) }
        case .link(let id):
            guard let link = plan.connections.first(where: { $0.id == id }),
                  let from = authors(link.sourceID), let to = authors(link.targetID) else { return nil }
            return .init(shape: .link(from: subjectCard(from), to: subjectCard(to), bidirectional: link.bidirectional))
        case .outline(let episode):
            guard let outline = plan.episodePlan(episode) else { return nil }
            let beats = Dictionary(plan.beats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let lanes = outline.lanes.compactMap { lane -> BoardPushbackSubject.Lane? in
                let cards = lane.cards.compactMap { card -> BoardPushbackSubject.Card? in
                    guard let beat = beats[card.id], !isPractice(beat) else { return nil }
                    return .init(id: card.id, title: card.title, text: card.text,
                                 kind: beat.templateArea?.materialArea.title, pages: card.pages)
                }
                return cards.isEmpty ? nil : .init(title: lane.title, level: lane.level, cards: cards)
            }
            return lanes.isEmpty ? nil : .init(shape: .outline(episode: episode, lanes: lanes))
        }
    }

    /// 看一眼 on the 正文 without a choice: the words picked, or the scene at the caret.
    var defaultReach: GlanceReach { session.selection.length > 0 ? .selection : .scene }

    /// 看一眼: what to look at and where from, and a kind of the model's own
    /// naming to look for again. One request runs at a time; while one is
    /// out, this only opens the panel. What is looked at is read now: the
    /// 正文 as it is on the paper.
    func glance(_ scope: GlanceScope = .board, from seat: GlanceSeat? = nil, kind kindFocus: String? = nil,
                settings: AISettingsStore) {
        guard flushTextEdits() else { return }
        if case .card(let id) = scope { glances.focusCardID = id } else { glances.focusCardID = nil }
        glances.shownLookID = nil
        materialPanel = .glance
        guard !glances.isSending else { return }
        if session.isCurrentDocument { _ = session.editor.flushEditing() }
        let projectID = session.project.id
        glances.look(settings: settings) {
            let store = try LockedBundleStore.project(projectID)
            var request = BoardGlanceRequest(board: self.glanceBoard(), scope: scope, seat: seat,
                                             declined: self.declinedAngles(), kindFocus: kindFocus)
            switch scope {
            case .board:
                break
            case .card, .link, .outline:
                guard let subject = self.glanceSubject(scope) else {
                    throw WorkbenchError.message("要看的地方已经不在节拍板上了，或者上面还没有你写的字。")
                }
                request.subject = subject
            case .manuscript(let reach):
                request.manuscript = try self.manuscriptExcerpt(reach)
            }
            if case .episode(let number) = seat { request.otherEpisode = try self.otherEpisode(number) }
            if seat == .vantage(.bagua) {
                switch scope {
                case .manuscript: request.bagua = self.glanceJourney(episode: self.deskEpisode) ?? self.glanceBagua(episode: self.deskEpisode)
                case .outline(let number): request.bagua = self.glanceJourney(episode: number) ?? self.glanceBagua(episode: number)
                case .board, .card, .link: break
                }
            }
            return (store, request)
        }
    }

    /// The 正文 looked at: the words picked, the scene the caret is in (from
    /// its heading to the next), or the whole episode, as the paper has them now.
    func manuscriptExcerpt(_ reach: GlanceReach) throws -> GlanceManuscript {
        guard session.isCurrentDocument else {
            throw WorkbenchError.message("先在正文页打开要看的那一集。")
        }
        let text = session.editor.flushEditing() ?? session.text
        let episode = session.project.currentEpisode?.ordinal ?? 1
        let length = text.utf16.count
        let selection = session.selection
        let caret = selection.location == NSNotFound ? 0 : min(max(0, selection.location), length)
        let range: NSRange
        let place: String
        switch reach {
        case .selection:
            guard selection.location != NSNotFound, selection.length > 0, NSMaxRange(selection) <= length else {
                throw WorkbenchError.message("先在正文里选几句，再看所选文字。")
            }
            range = selection
            place = "第\(episode)集 · 所选文字"
        case .scene:
            let overrides = ScreenplayScenes.headingOverrides(assignments: session.paragraphAssignments,
                                                              styles: session.workspace.elementStyles)
            let headings = ResolvedScreenplaySceneIndex.headings(in: text, overrides: overrides).map(\.utf16Range.location)
            let index = headings.lastIndex { $0 <= caret }
            let start = index.map { headings[$0] } ?? 0
            let end = headings.first { $0 > caret } ?? length
            range = NSRange(location: start, length: end - start)
            place = "第\(episode)集" + (headings.isEmpty ? "" : " · " + (index.map { "第\($0 + 1)场" } ?? "开场之前"))
        case .episode:
            range = NSRange(location: 0, length: length)
            place = "第\(episode)集"
        }
        let manuscript = GlanceManuscript(episode: episode, reach: reach, text: text, location: range.location,
                                          length: range.length, place: place)
        guard !manuscript.isBlank else {
            throw WorkbenchError.message(reach == .selection ? "选中的地方没有字。" : "这里还没有正文，先写几句再看一眼。")
        }
        return manuscript
    }

    /// Another episode to look from: its 正文 and its outline.
    func otherEpisode(_ number: Int) throws -> GlanceOtherEpisode {
        let text = flowTexts().first { $0.ordinal == number }?.text ?? ""
        var lines: [String] = []
        for lane in plan.episodePlan(number)?.lanes ?? [] {
            lines.append(lane.title + "：")
            for card in lane.cards {
                var line = "  " + (card.title.isEmpty ? "未命名卡片" : card.title)
                if let pages = card.pages { line += "（第\(pages)页）" }
                if !card.text.isEmpty { line += "：" + card.text }
                lines.append(line)
            }
        }
        let outline: String? = lines.isEmpty ? nil : lines.joined(separator: "\n")
        let other = GlanceOtherEpisode(episode: number, text: text, outline: outline)
        guard !other.isBlank else { throw WorkbenchError.message("第\(number)集还没有正文和大纲，从那里看不到东西。") }
        return other
    }

    /// The panel: the newest look with open items on `cardID`, those items first.
    func openGlance(focus cardID: UUID? = nil) {
        guard flushTextEdits() else { return }
        glances.focusCardID = cardID
        glances.shownLookID = cardID.flatMap { id in
            glances.glances.last { look in look.items.contains { $0.anchorID == id && isOpen($0) } }?.id
        }
        materialPanel = .glance
    }

    /// 自己写一个位置: the panel opens with room to write where to look from.
    func askCustomSeat(for scope: GlanceScope) {
        guard flushTextEdits() else { return }
        glances.customSeatScope = scope
        materialPanel = .glance
    }

    /// The episodes there are to look from, the one looked at left out:
    /// those with 正文 or an outline.
    func glanceEpisodes(besides scope: GlanceScope) -> [Int] {
        let own: Int? = switch scope {
        case .outline(let episode): episode
        case .manuscript: session.project.currentEpisode?.ordinal
        case .board, .card, .link: nil
        }
        let numbers = Set(session.project.episodes.map(\.ordinal)).union(plan.timeline.compactMap(\.episode))
        return numbers.filter { $0 > 0 && $0 != own }.sorted()
    }

    /// Opens or closes the 看一眼 panel, on either page.
    func toggleGlancePanel() {
        if materialPanel == .glance { closeMaterialPanel() } else { openGlance() }
    }

    /// What the author set aside from 推回 and 换镜头, in the words it was
    /// said in. 看一眼's own set-aside items its session adds.
    private func declinedAngles() -> [String] {
        pushbacks.rounds.values.joined().filter(\.isSetAside).sorted { $0.createdAt < $1.createdAt }.map { round in
            round.isLens
                ? (round.readings ?? []).map { $0.lens + "：" + $0.reading }.joined(separator: "；")
                : (round.guesses + [round.question]).joined(separator: "；")
        }
    }

    /// The 发现 card an item became, while it is on the board: undo takes
    /// the card away and the item is open again.
    func discoveryCard(of item: BoardGlanceItem) -> UUID? {
        guard item.status == .kept, let id = item.cardID, plan.beats.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// Not kept, put away or set aside yet; or kept as a card that is gone again.
    func isOpen(_ item: BoardGlanceItem) -> Bool {
        switch item.status {
        case nil: true
        case .kept: discoveryCard(of: item) == nil
        case .dismissed, .setAside: false
        }
    }

    /// The card an item's cards go beside: the card it stands on, or for
    /// the 正文 that episode's 第N集 card, the one on its outline first.
    func glanceAnchor(of item: BoardGlanceItem) -> ScreenplayBeat? {
        if let id = item.anchorID { return plan.beats.first { $0.id == id } }
        guard let episode = item.quotes.first?.episode else { return nil }
        let named = plan.beats.filter { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == "第\(episode)集" }
        return named.first { plan.slot(for: $0.id)?.episode == episode } ?? named.first
    }

    /// Whether 放上节拍板 has somewhere to put the item: beside the card it
    /// stands on while that card is there; an item on the 正文 can always go.
    func canKeep(_ item: BoardGlanceItem) -> Bool {
        isOpen(item) && (item.anchorID == nil || glanceAnchor(of: item) != nil)
    }

    /// 放上节拍板: the item as a 发现 card beside the place it stands on, with
    /// a line from each card it quotes. One undo step. The title says the
    /// words are not the author's, so nothing reads them as a setting.
    @discardableResult func keepGlanceItem(_ item: BoardGlanceItem) -> UUID? {
        guard canKeep(item) else { return nil }
        let anchor = glanceAnchor(of: item)
        let text = item.cardText
        var beat = ScreenplayBeat(title: BoardGlance.cardTitle, body: text)
        // Room for the sentence: about seventeen characters a line on a standard card.
        beat.height = text.count <= 50 ? 100 : text.count <= 90 ? 140 : 180
        let spot = anchor.map { plan.openSpot(beside: $0.boardFrame, width: beat.width, height: beat.height) }
            ?? plan.openSpot(width: beat.width, height: beat.height)
        beat.x = spot.x
        beat.y = spot.y
        let quoted = item.quotes.compactMap(\.cardID).filter { id in plan.beats.contains { $0.id == id } }
        change { plan in
            plan.beats.append(beat)
            var linked = Set<UUID>()
            for id in quoted where linked.insert(id).inserted { plan.connect(id, to: beat.id) }
        }
        guard plan.beats.contains(where: { $0.id == beat.id }) else { return nil }
        glances.mark(item.id, .kept, cardID: beat.id)
        selectedBeatID = beat.id
        selectionOnTimeline = false
        revealBeatID = beat.id
        return beat.id
    }

    /// The card that answers a question, while it is on the board: undo
    /// takes it away and the question is open again.
    func answerCard(of item: BoardGlanceItem) -> UUID? {
        item.answerCardID.flatMap { id in plan.beats.contains { $0.id == id } ? id : nil }
    }

    /// The author's answer to a question, as a card of their own beside the
    /// card the question stands on, with a line from that card to it; for
    /// the 正文, beside the episode's 第N集 card or in the first open place.
    /// One undo step; the words are the author's, unchanged: the first line
    /// is the title, the rest its text.
    @discardableResult func answerGlanceQuestion(_ item: BoardGlanceItem, with words: String) -> UUID? {
        let answer = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard item.kind == .question, !answer.isEmpty, answerCard(of: item) == nil, flushTextEdits() else { return nil }
        let anchor = glanceAnchor(of: item)
        let lines = answer.components(separatedBy: .newlines)
        var beat = ScreenplayBeat(title: lines[0].trimmingCharacters(in: .whitespaces),
                                  body: lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
        let spot = anchor.map { plan.openSpot(beside: $0.boardFrame, width: beat.width, height: beat.height) }
            ?? plan.openSpot(width: beat.width, height: beat.height)
        beat.x = spot.x
        beat.y = spot.y
        change { plan in
            plan.beats.append(beat)
            if let anchor { plan.connect(anchor.id, to: beat.id) }
        }
        guard plan.beats.contains(where: { $0.id == beat.id }) else { return nil }
        glances.noteAnswer(answer, cardID: beat.id, item: item.id)
        selectedBeatID = beat.id
        selectionOnTimeline = false
        revealBeatID = beat.id
        return beat.id
    }

    /// 找到它: the quoted words picked on the paper, the episode they are in
    /// opened first. While its text is as it was when looked at they are
    /// where they were; otherwise the words are found again, nearest the old
    /// place. nil once they are picked; otherwise what to tell the author.
    func locate(_ quote: BoardGlanceItem.Quote, in look: BoardGlance) -> String? {
        guard let episode = quote.episode else { return nil }
        guard flushTextEdits() else { return "节拍板上刚写的字还没存好，稍后再找。" }
        let project = session.project
        if session.isCurrentDocument { _ = session.editor.flushEditing() }
        if project.currentEpisode?.ordinal != episode {
            guard let target = project.episodes.first(where: { $0.ordinal == episode }) else {
                return "第\(episode)集已经不在了。"
            }
            do {
                // The page is built again for that episode; the panel opens there again.
                glances.keepsPanelOpen = materialPanel == .glance
                _ = try StoryEpisodeStore.activate(episodeID: target.id, project: project, in: session.modelContext)
                try ProjectPersistenceStore.savePendingChanges(in: session.modelContext)
            } catch {
                glances.keepsPanelOpen = false
                return "没有打开第\(episode)集：\(error.localizedDescription)"
            }
        }
        let text = project.screenplayText
        let unchanged = look.episode == episode && look.manuscriptHash == LockedBundleStore.hash(text)
        guard let range = BoardGlanceService.place(of: quote, in: text, unchanged: unchanged) else {
            return "正文改过了，找不到这一句。"
        }
        ScreenplayPlanningMode.show(.script)
        let editor = session.editor
        Task { @MainActor in
            // An episode just opened reaches the paper on the next update.
            var tries = 0
            while editor.shownText != text, tries < 40 {
                tries += 1
                try? await Task.sleep(for: .milliseconds(25))
            }
            editor.selectRange(range)
            editor.focusEditor()
        }
        return nil
    }

    /// 收起. Again to bring it back.
    func dismissGlanceItem(_ item: BoardGlanceItem) {
        glances.mark(item.id, item.status == .dismissed ? nil : .dismissed)
    }

    /// 有道理，但不适合这个故事: later looks keep off it. Again to take it back.
    func setAsideGlanceItem(_ item: BoardGlanceItem) {
        glances.mark(item.id, item.status == .setAside ? nil : .setAside)
    }

    /// How many open items stand on each card, from the newest look that
    /// said anything about that card, while the card is as it was when
    /// looked at.
    func openGlanceCounts() -> [UUID: Int] {
        let beats = Dictionary(plan.beats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var settled = Set<UUID>()
        var counts: [UUID: Int] = [:]
        for look in glances.glances.reversed() {
            var here: [UUID: Int] = [:]
            for item in look.items {
                guard let id = item.anchorID, !settled.contains(id) else { continue }
                if here[id] == nil { here[id] = 0 }
                guard isOpen(item), let beat = beats[id],
                      look.fingerprints[id.uuidString] == BoardGlanceBoard.fingerprint(subjectCard(beat)) else { continue }
                here[id, default: 0] += 1
            }
            for (id, count) in here {
                settled.insert(id)
                if count > 0 { counts[id] = count }
            }
        }
        return counts
    }

    // MARK: 换个分法

    /// Opens 换个分法 and asks for ways to divide the board's cards, or for
    /// one along the author's own axis.
    func regroup(axis: String? = nil, settings: AISettingsStore) {
        guard flushTextEdits() else { return }
        materialPanel = .regroup
        guard !glances.isSending else { return }
        let projectID = session.project.id
        glances.regroup(axis: axis, settings: settings) {
            (try LockedBundleStore.project(projectID), self.glanceBoard())
        }
    }

    /// The panel, showing the newest way on the board.
    func openRegroup() {
        guard flushTextEdits() else { return }
        if glances.shownWay == nil { glances.shownWayID = glances.ways.last?.id }
        materialPanel = .regroup
    }

    /// The group each card is in under the way on show, while 换个分法 is
    /// open beside the board; nil while the board shows no way.
    func regroupMarks() -> [UUID: Int]? {
        guard materialPanel == .regroup, let way = glances.shownWay else { return nil }
        var marks: [UUID: Int] = [:]
        for (index, group) in way.groups.enumerated() {
            for id in group.cardIDs where marks[id] == nil { marks[id] = index }
        }
        return marks
    }

    /// 落实分法：把选中分法中各组的颜色落实到节拍板卡片上，支持 ⌘Z 撤销。
    @discardableResult func applyRegroup(_ way: BoardRegroupWay) -> Set<UUID> {
        var updated = Set<UUID>()
        change { plan in
            for (index, group) in way.groups.enumerated() {
                let color = ScreenplayGroupMark.beatColor(index)
                for id in group.cardIDs {
                    if let beatIndex = plan.beats.firstIndex(where: { $0.id == id }) {
                        plan.beats[beatIndex].color = color
                        updated.insert(id)
                    }
                }
            }
        }
        return updated
    }
}
