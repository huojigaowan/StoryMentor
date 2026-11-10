import Foundation

/// The 资料 the author has right now, for search: every entry is its current
/// version. Archived cards, episode-text cards and the untyped cards of the
/// beat board are left out.
@MainActor
enum StoryMaterialCatalog {
    /// No 资料 file at all is an empty shelf. `episode` is the episode being
    /// written, if any.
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

    private static func read(_ store: LockedBundleStore) throws -> (plan: ScreenplayStoryPlan, workshop: StoryWorkshop?,
                                                                   frame: WorkFrame?) {
        do {
            let workshop = try WorkshopStore.existing(store)
            return (try SeriesStoryPlanStore.read(store: store) ?? ScreenplayStoryPlan(), workshop,
                    try WorkFrameStore.read(store: store))
        } catch {
            throw WorkbenchError.message("资料读取失败。可以先在资料页检查后重试，正文照常可写。（\(error.localizedDescription)）")
        }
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
