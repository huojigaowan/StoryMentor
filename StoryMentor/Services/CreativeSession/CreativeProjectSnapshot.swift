import Foundation
import SwiftData

@MainActor
enum CreativeProjectSnapshot {
    /// Includes every current episode, even empty episodes and episodes after 40.
    static func capture(_ project: StoryProject, liveText: String? = nil) -> [CreativeDocumentSnapshot] {
        var snapshots = project.episodes.sorted { $0.ordinal < $1.ordinal }.map { episode in
            let title = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return CreativeDocumentSnapshot(documentID: episode.id,
                title: title.isEmpty ? "第\(episode.ordinal)集" : "第\(episode.ordinal)集 · \(title)",
                text: episode.id == project.currentDocumentID ? (liveText ?? project.screenplayText) : episode.bodyText)
        }
        if !snapshots.contains(where: { $0.documentID == project.currentDocumentID }) {
            snapshots.append(.init(documentID: project.currentDocumentID, title: project.title,
                                   text: liveText ?? project.screenplayText))
        }
        if let context = project.modelContext {
            for index in snapshots.indices {
                if let state = try? ProjectPersistenceStore.existingScreenplayState(documentID: snapshots[index].documentID, in: context) {
                    snapshots[index].sceneHeadingOverrides = ScreenplayScenes.headingOverrides(
                        assignments: state.documentElementAssignments, styles: state.elementStyles)
                }
            }
        }
        return snapshots
    }
}
