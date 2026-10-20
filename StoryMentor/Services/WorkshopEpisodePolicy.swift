import Foundation

@MainActor
enum WorkshopEpisodePolicy {
    private static var activeProjects: Set<UUID> = []
    static func begin(_ projectID: UUID) -> Bool { activeProjects.insert(projectID).inserted }
    static func finish(_ projectID: UUID) { activeProjects.remove(projectID) }
    struct Basis {
        let sourceIDs: [UUID]
        let outline: String
    }
    static func basis(for ordinal: Int, document: StoryWorkshop, store: LockedBundleStore) throws -> Basis {
        try requireRefinementReviewed(document)
        guard (1...document.spec.episodeCount).contains(ordinal) else { throw WorkbenchError.message("集号超出项目规格。") }
        let elements = document.cards.filter { !$0.archived && $0.area != .manuscript }
        let stale = elements.filter { $0.lock != nil && WorkshopPolicy.state(of: $0, in: document) == .needsReview }
        guard stale.isEmpty else { throw WorkbenchError.message("生成前请复核已锁元素：" + stale.map(\.title).joined(separator: "、")) }
        let confirmed = elements.filter { WorkshopPolicy.state(of: $0, in: document) == .locked }
        let legacy = try store.injection().bundle
        let hasPremise = confirmed.contains { $0.area == .premise || $0.area == .conflict }
            || legacy.artifacts.contains { $0.kind == .opening && $0.locked }
        guard hasPremise else { throw WorkbenchError.message("请先锁定故事前提／核心冲突，或确认已有开局。") }
        let direct = confirmed.filter { $0.area == .outline && $0.episodeOrdinal == ordinal }
        guard direct.count <= 1 else { throw WorkbenchError.message("第\(ordinal)集有多份已锁方案，请先保留一个确定方案。") }
        var chosenID: UUID?
        let outline: String
        if let item = direct.first {
            chosenID = item.id
            outline = (try? SeriesPlanPolicy.episodeSection(item.draft, ordinal: ordinal)) ?? item.draft
        } else {
            let sections = confirmed.filter { $0.area == .outline }.compactMap { card -> (UUID, String)? in
                guard let section = try? SeriesPlanPolicy.episodeSection(card.draft, ordinal: ordinal) else { return nil }
                return (card.id, section)
            }
            guard sections.count <= 1 else { throw WorkbenchError.message("第\(ordinal)集的大纲来源不唯一，请先整理锁定方案。") }
            if let section = sections.first {
                chosenID = section.0; outline = section.1
            } else if legacy.artifacts.contains(where: { $0.kind == .outline && $0.locked }) {
                outline = try SeriesPlanPolicy.episodeSection(store.read(LockKind.outline.path), ordinal: ordinal)
            } else { throw WorkbenchError.message("请先锁定第\(ordinal)集大纲，或包含这一集的全剧大纲。") }
        }
        let ids = confirmed.filter {
            if $0.area == .outline { return $0.id == chosenID }
            if $0.area == .scenes { return $0.episodeOrdinal == ordinal }
            return true
        }.map(\.id)
        return Basis(sourceIDs: ids, outline: outline)
    }
    static func snapshot(_ document: StoryWorkshop) -> String {
        LockedBundleStore.hash(document.legacyFingerprint + WorkshopPolicy.lockedContext(document)
            + "|\(document.spec.episodeCount)|\(document.spec.targetDurationSeconds)|\(document.spec.targetBodyCharacters)")
    }

    nonisolated static func requireRefinementReviewed(_ document: StoryWorkshop) throws {
        guard let refinement = document.refinement else { return }
        guard refinement.isComplete ?? true else {
            throw WorkbenchError.message("导入稿分析尚未完成，当前已保存卡片只能继续审核，不能进入分集生成。")
        }
        let pending = refinement.cardIDs.filter { id in
            guard let card = document.cards.first(where: { $0.id == id }), !card.archived else { return true }
            return WorkshopPolicy.state(of: card, in: document) != .locked
        }
        guard pending.isEmpty else {
            throw WorkbenchError.message("导入稿还有 \(pending.count) 张拆解卡片尚未审核锁定。请在节拍板逐项确认后，再重新生成分集；原文未交代的项目也请明确确认或补充。")
        }
    }
}
