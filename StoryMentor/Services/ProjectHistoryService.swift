import Foundation
import SwiftData

struct ProjectEpisodeSnapshot: Codable {
    let id: UUID
    let ordinal: Int
    let title: String
    let text: String
    let targetPages: Double
    let metadata: ScreenplayVersionMetadata
}
struct ProjectSnapshot: Codable {
    var schemaVersion = 1
    let projectID: UUID
    let title: String
    let format: String
    let activeEpisodeID: UUID
    let episodes: [ProjectEpisodeSnapshot]
}

@MainActor
enum ProjectHistoryService {
    static func workspace(_ id: UUID, context: ModelContext) throws -> ScreenplayWorkspaceState {
        let query = FetchDescriptor<ScreenplayWorkspaceState>(predicate: #Predicate { $0.projectID == id })
        if let found = try context.fetch(query).first { return found }
        let state = ScreenplayWorkspaceState(projectID: id); context.insert(state); return state
    }
    static func capture(project: StoryProject, context: ModelContext, store: LockedBundleStore) throws {
        ScreenplayEditorSync.flush(projectID: project.id)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        StoryEpisodeStore.captureCurrent(project: project)
        let episodes = try project.episodes.sorted { $0.ordinal < $1.ordinal }.map { episode in
            let state = try workspace(episode.id, context: context)
            let metadata = ScreenplayVersionMetadata(assignments: state.documentElementAssignments,
                styles: state.elementStyles, document: state.documentOptionsData, production: state.productionOptionsData,
                outline: "", templateID: nil, generationTemplateData: nil, sceneRecords: state.sceneRecordsData)
            try store.write(episode.bodyText, to: "episodes/\(episode.id.uuidString).fountain")
            try store.write(episode.bodyText, to: "episodes/\(episode.id.uuidString).md")
            return ProjectEpisodeSnapshot(id: episode.id, ordinal: episode.ordinal, title: episode.title,
                text: episode.bodyText, targetPages: episode.targetPages, metadata: metadata)
        }
        let snapshot = ProjectSnapshot(projectID: project.id, title: project.title, format: project.projectFormat.rawValue,
            activeEpisodeID: project.currentEpisode?.id ?? project.id, episodes: episodes)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(snapshot), as: UTF8.self), to: "project/episodes.json")
        try ProjectPersistenceStore.savePendingChanges(in: context)
    }
    /// Saves the project as files and an in-app screenplay version.
    static func checkpoint(title: String, project: StoryProject, context: ModelContext, store: LockedBundleStore) throws {
        try capture(project: project, context: context, store: store)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        _ = try ScreenplayVersionStore.checkpoint(project: project, workspace: state,
            text: project.screenplayText, title: title, source: "project-snapshot")
        try ProjectPersistenceStore.savePendingChanges(in: context)
    }
}
