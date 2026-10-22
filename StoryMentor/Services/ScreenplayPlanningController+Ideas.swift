import Foundation

/// 共创 on the 节拍板. The author asks with a line (or none) and picks: a
/// picked option is a card beside the card it was asked about, linked to it;
/// a picked 作品框架 is the frame; picked beats go on the episode's outline in
/// order. Each pick is one undo step on the board.
extension ScreenplayPlanningController {
    var ideas: BoardIdeasSession { BoardIdeasSession.shared(for: session.project.id) }

    /// The selected card the next request is about, if it has words.
    var ideasFocus: BoardPushbackSubject.Card? {
        guard let id = selectedBeatID, let beat = plan.beats.first(where: { $0.id == id }), !isPractice(beat) else { return nil }
        let card = subjectCard(beat)
        return card.isBlank ? nil : card
    }

    /// Opens 共创 beside the board (retired - clears panel if set).
    func openIdeas() {
        guard flushTextEdits() else { return }
        if materialPanel == .ideas { materialPanel = nil }
    }

    func askIdeas(_ kind: BoardIdeaKind, prompt: String, episode: Int? = nil, lens: BoardDoctorLens? = nil,
                  settings: AISettingsStore) {
        guard flushTextEdits() else { return }
        materialPanel = .ideas
        let focus = kind == .frame || kind == .beats ? nil : ideasFocus
        var request = BoardIdeasRequest(kind: kind, prompt: prompt, board: glanceBoard(), focus: focus,
                                        episodeCount: frame.episodeCount)
        if kind == .doctor { request.lens = lens ?? .any }
        if kind == .beats {
            let number = episode ?? outlineEpisode
            request.episode = number
            request.outline = plan.episodePlan(number)?.lanes.flatMap(\.cards).map { card in
                card.text.isEmpty ? card.title : card.title + "：" + card.text
            } ?? []
            request.otherEpisodes = Set(plan.timeline.compactMap(\.episode)).subtracting([number]).sorted().compactMap { other in
                let titles = plan.episodePlan(other)?.lanes.flatMap(\.cards).map(\.title).filter { !$0.isEmpty } ?? []
                return titles.isEmpty ? nil : "第\(other)集：" + titles.joined(separator: " / ")
            }
        }
        ideas.ask(request, focusTitle: focus.map(BoardPushbackSubject.name), settings: settings)
    }

    /// The card an option became, while it is on the board.
    func ideaCard(of option: BoardIdeaOption) -> UUID? {
        guard option.status == .chosen, let id = option.cardID, plan.beats.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// Picked: a card, or the 作品框架. Undo on the board takes the card away
    /// and the option is open again.
    @discardableResult
    func choose(_ option: BoardIdeaOption, in round: BoardIdeaRound) -> UUID? {
        guard flushTextEdits() else { return nil }
        if round.kind == .frame {
            if let picked = option.frame {
                var frame = self.frame
                frame.genre = picked.genre
                frame.world = picked.world
                frame.episodeCount = picked.episodeCount ?? frame.episodeCount
                frame.unit = picked.unit
                frame.lengthMin = picked.lengthMin ?? frame.lengthMin
                frame.lengthMax = picked.lengthMax ?? frame.lengthMax
                guard WorkFrameStore.shared.save(frame, for: session.project.id) else {
                    ideas.reportError("作品框架没能保存。")
                    return nil
                }
            }

            if let existingID = option.cardID, plan.beats.contains(where: { $0.id == existingID }) {
                for other in round.options where other.id != option.id && other.status == .chosen {
                    ideas.mark(other.id, nil)
                }
                ideas.mark(option.id, .chosen, cardID: existingID)
                revealIdea(existingID)
                return existingID
            }

            var bodyParts: [String] = []
            if let frame = option.frame {
                let meta = frame.materialText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !meta.isEmpty {
                    bodyParts.append(meta)
                }
            }
            let text = option.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                bodyParts.append(text)
            }
            if let cost = option.cost?.trimmingCharacters(in: .whitespacesAndNewlines), !cost.isEmpty {
                bodyParts.append("代价：" + cost)
            }
            let cardBody = bodyParts.joined(separator: "\n\n")

            let title = option.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? WorkFrame.title : option.title
            var beat = ScreenplayBeat(title: title, body: cardBody)
            beat.height = cardBody.count <= 80 ? 160.0 : cardBody.count <= 160 ? 200.0 : 240.0

            let anchor = round.focusID.flatMap { id in plan.beats.first { $0.id == id } }
            let spot = anchor.map { plan.openSpot(beside: $0.boardFrame, width: beat.width, height: beat.height) }
                ?? plan.openSpot(width: beat.width, height: beat.height)
            beat.x = spot.x
            beat.y = spot.y

            change { plan in
                for other in round.options where other.id != option.id && other.status == .chosen {
                    if let oldID = other.cardID {
                        plan.beats.removeAll(where: { $0.id == oldID })
                    }
                }
                plan.beats.append(beat)
                if let anchor { plan.connect(anchor.id, to: beat.id) }
            }

            guard plan.beats.contains(where: { $0.id == beat.id }) else { return nil }
            for other in round.options where other.id != option.id && other.status == .chosen {
                ideas.mark(other.id, nil)
            }
            ideas.mark(option.id, .chosen, cardID: beat.id)
            revealIdea(beat.id)
            return beat.id
        }
        if round.kind == .beats { return placeBeats([option], of: round).first }
        if round.kind == .backward { return placeChain([option], of: round).first }
        // 按理论看结构: the new card goes beside the card the option is about.
        let named = option.card.flatMap { title in
            plan.beats.first { !isPractice($0) && $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == title }
        }
        let anchor = named ?? round.focusID.flatMap { id in plan.beats.first { $0.id == id } }
        var beat = ScreenplayBeat(title: option.title, body: option.cardBody)
        beat.height = option.cardBody.count <= 60 ? 120 : option.cardBody.count <= 120 ? 160 : 200
        let spot = anchor.map { plan.openSpot(beside: $0.boardFrame, width: beat.width, height: beat.height) }
            ?? plan.openSpot(width: beat.width, height: beat.height)
        beat.x = spot.x
        beat.y = spot.y
        change { plan in
            plan.beats.append(beat)
            if let anchor { plan.connect(anchor.id, to: beat.id) }
        }
        guard plan.beats.contains(where: { $0.id == beat.id }) else { return nil }
        ideas.mark(option.id, .chosen, cardID: beat.id)
        revealIdea(beat.id)
        return beat.id
    }

    /// 排进大纲: the beats not turned down, in their order, after the cards
    /// already on the episode's first outline row. One undo step.
    @discardableResult
    func placeBeats(_ options: [BoardIdeaOption]? = nil, of round: BoardIdeaRound) -> [UUID] {
        guard round.kind == .beats, let lane = plan.lanes.first?.id, flushTextEdits() else { return [] }
        let episode = round.episode ?? outlineEpisode
        let picked = (options ?? round.options).filter { $0.status != .rejected && ideaCard(of: $0) == nil }
        guard !picked.isEmpty else { return [] }
        var made: [(UUID, UUID)] = []
        change { plan in
            var previous: UUID?
            for option in picked {
                var beat = ScreenplayBeat(title: option.title, body: option.text)
                beat.height = option.text.count <= 60 ? 120 : 160
                let spot = previous.flatMap { id in plan.beats.first { $0.id == id } }
                    .map { plan.openSpot(beside: $0.boardFrame, width: beat.width, height: beat.height) }
                    ?? plan.openSpot(width: beat.width, height: beat.height)
                beat.x = spot.x
                beat.y = spot.y
                plan.beats.append(beat)
                plan.place(beat.id, episode: episode, lane: lane)
                if let previous { plan.connect(previous, to: beat.id) }
                previous = beat.id
                made.append((option.id, beat.id))
            }
        }
        let kept = made.filter { pair in plan.beats.contains { $0.id == pair.1 } }
        for (option, card) in kept { ideas.mark(option, .chosen, cardID: card) }
        if let first = kept.first?.1 { revealIdea(first) }
        return kept.map(\.1)
    }

    /// 从结局倒推: the links not turned down, as a chain of cause and effect —
    /// each card linked to the one it makes possible, the first to the ending
    /// card. Beside the ending card, one undo step.
    @discardableResult
    func placeChain(_ options: [BoardIdeaOption]? = nil, of round: BoardIdeaRound) -> [UUID] {
        guard round.kind == .backward, flushTextEdits() else { return [] }
        let picked = (options ?? round.options).filter { $0.status != .rejected && ideaCard(of: $0) == nil }
        guard !picked.isEmpty else { return [] }
        let ending = round.focusID.flatMap { id in plan.beats.first { $0.id == id } }
        // Which already placed link each new one leads into: the next nearer the ending.
        let order = round.options.map(\.id)
        var made: [(UUID, UUID)] = []
        change { plan in
            for option in picked {
                var beat = ScreenplayBeat(title: option.title, body: option.cardBody)
                beat.height = option.cardBody.count <= 60 ? 120 : option.cardBody.count <= 120 ? 160 : 200
                let position = order.firstIndex(of: option.id) ?? 0
                var nearer: UUID?
                for id in order[..<position].reversed() {
                    if let placed = made.first(where: { $0.0 == id }) {
                        nearer = placed.1
                    } else if let earlier = round.options.first(where: { $0.id == id }), earlier.status == .chosen,
                              let card = earlier.cardID, plan.beats.contains(where: { $0.id == card }) {
                        nearer = card
                    }
                    if nearer != nil { break }
                }
                let target = nearer ?? ending?.id
                let spot = target.flatMap { id in plan.beats.first { $0.id == id } }
                    .map { plan.openSpot(beside: $0.boardFrame, width: beat.width, height: beat.height) }
                    ?? plan.openSpot(width: beat.width, height: beat.height)
                beat.x = spot.x
                beat.y = spot.y
                plan.beats.append(beat)
                if let target { plan.connect(beat.id, to: target) }
                made.append((option.id, beat.id))
            }
        }
        let kept = made.filter { pair in plan.beats.contains { $0.id == pair.1 } }
        for (option, card) in kept { ideas.mark(option, .chosen, cardID: card) }
        if let last = kept.last?.1 { revealIdea(last) }
        return kept.map(\.1)
    }

    /// 不要: later requests keep off it. Again to take it back.
    func reject(_ option: BoardIdeaOption) {
        if option.status == .chosen, let cardID = option.cardID {
            change { plan in plan.beats.removeAll { $0.id == cardID } }
        }
        ideas.mark(option.id, option.status == .rejected ? nil : .rejected)
    }

    private func revealIdea(_ id: UUID) {
        selectedBeatID = id
        selectionOnTimeline = false
        revealBeatID = id
    }
}
