import Foundation

nonisolated enum CreativeStoryNoteKind: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case planned
    case question

    var id: Self { self }
    var title: String {
        switch self {
        case .planned: "未来计划"
        case .question: "尚未决定"
        }
    }
}

nonisolated enum CreativeStoryNoteScope: Codable, Hashable, Sendable {
    case project(UUID)
    case document(UUID)
}

/// Only the author creates or changes these notes. Neither kind is an event that already happened.
nonisolated struct CreativeStoryNote: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let projectID: UUID
    let scope: CreativeStoryNoteScope
    let kind: CreativeStoryNoteKind
    let text: String
    let createdAt: Date
    let updatedAt: Date

    init(id: UUID = UUID(), projectID: UUID, scope: CreativeStoryNoteScope,
         kind: CreativeStoryNoteKind, text: String, createdAt: Date = .now,
         updatedAt: Date? = nil) {
        self.id = id
        self.projectID = projectID
        self.scope = scope
        self.kind = kind
        self.text = text
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    func applies(projectID: UUID, documentID: UUID) -> Bool {
        guard self.projectID == projectID else { return false }
        switch scope {
        case .project(let id): return id == projectID
        case .document(let id): return id == documentID
        }
    }
}

/// Version zero represents a project that has never saved a memory note.
nonisolated struct CreativeStoryMemorySnapshot: Codable, Equatable, Sendable {
    let projectID: UUID
    var revision: Int
    var notes: [CreativeStoryNote]

    init(projectID: UUID, revision: Int = 0, notes: [CreativeStoryNote] = []) {
        self.projectID = projectID
        self.revision = revision
        self.notes = notes
    }
}

/// A disposable index into current screenplay text, not a stored AI summary or a canonical fact.
nonisolated struct CreativeStorySceneReference: Equatable, Identifiable, Sendable {
    var id: String { "\(documentID.uuidString):\(sourceHash):\(range.location):\(range.length)" }
    let documentID: UUID
    let documentTitle: String
    let heading: String
    let range: CreativeTextRange
    let sourceHash: String
    let preview: String
}
