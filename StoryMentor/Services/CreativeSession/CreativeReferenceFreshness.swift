import Foundation

/// The author's settings, not the model's interpretation of them. Comparing
/// these snapshots never changes a saved request or a candidate's source text.
nonisolated struct CreativeReferenceSnapshot: Codable, Equatable, Sendable {
    let materials: [CreativeStoryMaterial]
    let decisions: [CreativeAuthorDecision]
    let notes: [CreativeStoryNote]
    let plan: CreativeEpisodePlan?

    init(intent: CreativeIntent) {
        materials = intent.storyMaterials ?? []
        decisions = intent.decisions
        notes = intent.storyNotes ?? []
        plan = intent.episodePlan
    }

    @MainActor
    init(projectID: UUID, documentID: UUID, intentID: UUID, episode: Int?, store: LockedBundleStore) throws {
        materials = try StoryMaterialCatalog.current(store: store, episode: episode)
        decisions = try CreativeAuthorDecisionStore.applicable(projectID: projectID,
            documentID: documentID, intentID: intentID, store: store)
        notes = try CreativeStoryMemoryStore.applicable(projectID: projectID, documentID: documentID, store: store)
        plan = try episode.flatMap { try StoryMaterialCatalog.episodePlan(store: store, episode: $0) }
    }

    func changes(since previous: Self) -> [String] {
        var changes: [String] = []
        if materials != previous.materials {
            let altered = materials.filter { !previous.materials.contains($0) }
                + previous.materials.filter { !materials.contains($0) }
            var names: [String] = []
            for item in altered {
                let name = item.title.isEmpty ? item.kind : item.title
                if !names.contains(name) { names.append(name) }
            }
            let titles = names.prefix(4).map { "「\($0)」" }.joined(separator: "、")
            changes.append(titles.isEmpty ? "资料的顺序已调整。"
                           : "资料有新增、删除或修改：\(titles)\(names.count > 4 ? "等" : "")。")
        }
        if decisions != previous.decisions { changes.append("生效的作者决定已变化。") }
        if notes != previous.notes { changes.append("故事记忆中的计划或未决问题已变化。") }
        if plan != previous.plan { changes.append("本集大纲、卡片内容或前后集的安排已变化。") }
        return changes
    }

    func fingerprint(basis: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return LockedBundleStore.hash(basis + "\n" + String(decoding: try encoder.encode(self), as: UTF8.self))
    }
}

/// Only published writes send this event. Views coalesce it on the main run
/// loop; adoption still checks synchronously, even if no view saw the event.
nonisolated enum CreativeReferenceChanges {
    static let notification = Notification.Name("storymentor.creative-references-changed")

    static func post(store: LockedBundleStore) {
        NotificationCenter.default.post(name: notification, object: store.root.standardizedFileURL.path)
    }
}
