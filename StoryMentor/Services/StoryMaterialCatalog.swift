import Foundation

/// The 资料 the author has right now, as the model should see it: every entry
/// is its current version and binds the model, except the 分集 entries of
/// other episodes, which are context for those episodes only. Archived cards,
/// episode-text cards and the untyped cards of the beat board (brainstorming)
/// are left out; `board` hands those cards to 资料试写 on their own.
@MainActor
enum StoryMaterialCatalog {
    /// No 资料 file at all is an empty shelf. A file that exists but cannot be
    /// read stops the request: sending without the author's settings would
    /// break the promise that 资料 is always respected. `episode` is the
    /// episode being written, if any.
    static func current(store: LockedBundleStore, episode: Int? = nil) throws -> [CreativeStoryMaterial] {
        let source = try read(store)
        return materials(plan: source.plan, workshop: source.workshop, episode: episode, frame: source.frame)
    }

    /// What the timeline holds for one episode, with the text the 资料 cards show
    /// for typed cards. nil when no episode has a card.
    static func episodePlan(store: LockedBundleStore, episode: Int) throws -> CreativeEpisodePlan? {
        let source = try read(store)
        let merged = source.workshop.map { source.plan.mergingWorkshop($0) } ?? source.plan
        return merged.episodePlan(episode)
    }

    /// Every untyped card on the beat board, on an outline or not, in reading
    /// order, with the lines drawn between cards. 资料试写 reads them all;
    /// 推回 leaves out the cards it is about.
    static func board(store: LockedBundleStore, excluding beatIDs: Set<UUID> = []) throws -> MaterialBoard {
        let source = try read(store)
        return board(plan: source.plan, workshop: source.workshop, excluding: beatIDs)
    }

    private static func read(_ store: LockedBundleStore) throws -> (plan: ScreenplayStoryPlan, workshop: StoryWorkshop?,
                                                                   frame: WorkFrame?) {
        do {
            let workshop = try WorkshopStore.existing(store)
            return (try SeriesStoryPlanStore.read(store: store) ?? ScreenplayStoryPlan(), workshop,
                    try WorkFrameStore.read(store: store))
        } catch {
            throw WorkbenchError.message("资料读取失败，无法确认锁定的设定，这一笔没有发送。可以先在节拍板上检查资料后重试，正文照常可写。（\(error.localizedDescription)）")
        }
    }

    static func board(plan: ScreenplayStoryPlan, workshop: StoryWorkshop?, excluding beatIDs: Set<UUID> = []) -> MaterialBoard {
        let merged = workshop.map { plan.mergingWorkshop($0) } ?? plan
        let cards = merged.beats.filter { $0.templateArea == nil && $0.workshopCardID == nil && !beatIDs.contains($0.id) }
            .sorted { $0.y != $1.y ? $0.y < $1.y : $0.x < $1.x }
            .compactMap { beat -> MaterialBoardCard? in
                let title = beat.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let text = beat.body.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty || !text.isEmpty else { return nil }
                return MaterialBoardCard(title: title, text: text, outline: outline(of: beat.id, in: merged))
            }
        let titles = Dictionary(merged.beats.map { ($0.id, $0.title.trimmingCharacters(in: .whitespacesAndNewlines)) },
                                uniquingKeysWith: { first, _ in first })
        let connections = merged.connections.compactMap { link -> String? in
            guard let source = titles[link.sourceID], let target = titles[link.targetID] else { return nil }
            return (source.isEmpty ? "未命名卡片" : source) + (link.bidirectional ? " ↔ " : " → ")
                + (target.isEmpty ? "未命名卡片" : target)
        }
        return MaterialBoard(cards: cards, connections: connections)
    }

    /// "第1集 · 大纲 1 · 4–5.125" when the card sits on an outline.
    static func outline(of beatID: UUID, in plan: ScreenplayStoryPlan) -> String? {
        plan.slot(for: beatID).map { slot in
            let episode = slot.episode.map { "第\($0)集" } ?? "未定集"
            return episode + " · " + plan.laneTitle(slot.lane) + " · " + (plan.pageRange(of: beatID) ?? "")
        }
    }

    /// The 作品框架 goes first: no request is written without the genre and
    /// the length the author set, whatever else it carries. The 一句话 comes
    /// next: what the whole drama is, in the author's own sentence.
    static func materials(plan: ScreenplayStoryPlan, workshop: StoryWorkshop?,
                          episode: Int? = nil, frame: WorkFrame? = nil) -> [CreativeStoryMaterial] {
        let framed = frame.flatMap { frame -> CreativeStoryMaterial? in
            let text = frame.materialText
            guard !text.isEmpty else { return nil }
            return CreativeStoryMaterial(id: frame.id, group: .genre, kind: WorkFrame.title,
                                         title: WorkFrame.title, status: .current, text: text)
        }
        let premise = plan.premise.flatMap { card in
            plan.premiseText.map {
                CreativeStoryMaterial(id: card.id, group: .premise, kind: ScreenplayBeatRole.premiseTitle,
                                      title: ScreenplayBeatRole.premiseTitle, status: .current, text: $0)
            }
        }
        return (framed.map { [$0] } ?? []) + (premise.map { [$0] } ?? [])
            + entries(plan: plan, workshop: workshop, episode: episode)
    }

    private static func entries(plan: ScreenplayStoryPlan, workshop: StoryWorkshop?,
                                episode: Int?) -> [CreativeStoryMaterial] {
        let merged = workshop.map { plan.mergingWorkshop($0) } ?? plan
        let cards = Dictionary(uniqueKeysWithValues: (workshop?.cards ?? []).map { ($0.id, $0) })
        func status(of entryEpisode: Int?) -> CreativeStoryMaterial.Status {
            guard let episode, let entryEpisode, entryEpisode != episode else { return .current }
            return .reference
        }
        return merged.beats.compactMap { beat -> CreativeStoryMaterial? in
            let title = beat.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if let cardID = beat.workshopCardID, let card = cards[cardID] {
                guard !card.archived, card.area != .manuscript else { return nil }
                // A card created while some episode was open keeps that number
                // even when it is about the whole story; only 分集 types have one.
                let entryEpisode = card.area.usesEpisode ? card.episodeOrdinal : nil
                let text = (card.lock?.text ?? card.draft).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty || !text.isEmpty else { return nil }
                return CreativeStoryMaterial(id: beat.id, group: card.area.materialGroup, kind: card.area.title,
                                             title: title, status: status(of: entryEpisode), text: text,
                                             episode: entryEpisode, references: merged.references(for: beat.id))
            }
            // An untyped card is a beat-board idea, not 资料. It reaches a request
            // only through an episode's timeline.
            guard let area = beat.templateArea else { return nil }
            let text = beat.body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty || !text.isEmpty else { return nil }
            return CreativeStoryMaterial(id: beat.id, group: area.materialGroup, kind: area.title,
                                         title: title, status: .current, text: text, episode: area.usesEpisode ? merged.slot(for: beat.id)?.episode : nil,
                                         references: merged.references(for: beat.id))
        }
    }
}
