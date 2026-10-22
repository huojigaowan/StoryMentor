import Foundation

/// A trial retains only the bounded request and its alternatives. The full
/// manuscript stays in the editor/SwiftData, even for million-word sheets.
nonisolated struct LibraryAITrial: Codable, Equatable, Identifiable, Sendable {
    enum Phase: String, Codable, Sendable {
        case generating, ready, feedback, interrupted, applying, applied, reverted
    }

    struct Result: Codable, Equatable, Identifiable, Sendable {
        let id: UUID
        let createdAt: Date
        let reply: String
        let proposal: String?
        let provider: String
        let model: String
        var evidence: [LibraryAIEvidence]? = nil
    }

    struct Receipt: Codable, Equatable, Sendable {
        let beforeHash: String
        let afterHash: String
        let preparedAt: Date
        var completedAt: Date?
    }

    let id: UUID
    let sheetID: UUID
    let createdAt: Date
    var updatedAt: Date
    var revision: Int = 0
    let request: LibraryAIRequest
    var results: [Result] = []
    var activeResultID: UUID?
    var candidateDraft = ""
    var editedCandidates: [String: String]? = nil
    var phase: Phase = .generating
    var receipt: Receipt?
    var message = ""

    var activeResult: Result? { results.first { $0.id == activeResultID } }

    init(request: LibraryAIRequest) {
        id = UUID()
        sheetID = request.sheetID
        createdAt = .now
        updatedAt = createdAt
        self.request = request
    }
}

nonisolated struct LibraryAIComposerDraft: Codable, Equatable, Sendable {
    var action: LibraryAIAction = .rewrite
    var instruction = ""
    var style = ""
    var form: WritingForm? = nil
    var usesProjectContext: Bool? = nil
    var pinnedReferenceIDs: [String]? = nil
}
