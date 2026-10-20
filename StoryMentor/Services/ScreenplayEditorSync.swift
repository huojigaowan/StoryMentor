import Foundation

/// Synchronous, project-scoped handoff before an outline action reads or
/// appends to the NSTextView buffer (whose normal publication is debounced).
@MainActor
enum ScreenplayEditorSync {
    static let flushRequested = Notification.Name("StoryMentor.FlushScreenplayEditor")
    static let episodeSplitApplied = Notification.Name("StoryMentor.EpisodeSplitApplied")
    static let scriptDidFocus = Notification.Name("StoryMentor.ScreenplayScriptDidFocus")
    /// The series plan file was rewritten outside the planning page (episodes were renumbered).
    static let seriesPlanChanged = Notification.Name("StoryMentor.SeriesPlanChanged")
    /// Board-only mode keeps the mounted script editor from taking Delete and ⌘Z.
    static var scriptYieldsKeyFocus = false

    static func flush(projectID: UUID) {
        NotificationCenter.default.post(name: flushRequested, object: projectID)
    }

    static func notePlanChanged(projectID: UUID) {
        NotificationCenter.default.post(name: seriesPlanChanged, object: projectID)
    }

    /// The paper must show episode 1 before the next editor flush reads the old whole script.
    static func noteEpisodeSplit(projectID: UUID, text: String, resetAssignments: Bool = true) {
        NotificationCenter.default.post(
            name: episodeSplitApplied,
            object: projectID,
            userInfo: ["text": text, "resetAssignments": resetAssignments]
        )
    }
}
