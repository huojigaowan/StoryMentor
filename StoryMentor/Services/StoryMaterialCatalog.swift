import Foundation

/// The 资料 the author has right now, as the model should see it: every entry
/// is its current version and binds the model, except the 分集 entries of
/// other episodes, which are context for those episodes only. Archived cards,
/// episode-text cards and the untyped cards of the beat board (brainstorming)
/// are left out.
@MainActor
enum StoryMaterialCatalog {
    /// No 资料 file at all is an empty shelf. A file that exists but cannot be
    /// read stops the request: sending without the author's settings would
    /// break the promise that 资料 is always respected. `episode` is the
    /// episode being written, if any.
    static func current(store: LockedBundleStore, episode: Int? = nil) throws -> [CreativeStoryMaterial] {
        let source = try read(store)
        return materials(plan: source.plan, workshop: source.workshop, episode: episode)
    }

    /// What the timeline holds for one episode, with the text the 资料 page shows
    /// for typed cards. nil when no episode has a card.
    static func episodePlan(store: LockedBundleStore, episode: Int) throws -> CreativeEpisodePlan? {
        let source = try read(store)
        let merged = source.workshop.map { source.plan.mergingWorkshop($0) } ?? source.plan
        return merged.episodePlan(episode)
    }

    private static func read(_ store: LockedBundleStore) throws -> (plan: ScreenplayStoryPlan, workshop: StoryWorkshop?) {
        do {
            let workshop = try WorkshopStore.existing(store)
            return (try SeriesStoryPlanStore.read(store: store) ?? ScreenplayStoryPlan(), workshop)
        } catch {
            throw WorkbenchError.message("资料页读取失败，无法确认锁定的设定，这一笔没有发送。可以先在资料页检查后重试，正文照常可写。（\(error.localizedDescription)）")
        }
    }

    static func materials(plan: ScreenplayStoryPlan, workshop: StoryWorkshop?,
                          episode: Int? = nil) -> [CreativeStoryMaterial] {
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
                                             episode: entryEpisode)
            }
            // An untyped card is a beat-board idea, not 资料. It reaches a request
            // only through an episode's timeline.
            guard let area = beat.templateArea else { return nil }
            let text = beat.body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty || !text.isEmpty else { return nil }
            return CreativeStoryMaterial(id: beat.id, group: area.materialGroup, kind: area.title,
                                         title: title, status: .current, text: text)
        }
    }
}
