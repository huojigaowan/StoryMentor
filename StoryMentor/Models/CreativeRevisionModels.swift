import Foundation

/// Offsets always refer to one immutable source snapshot. Models never calculate them.
nonisolated struct CreativeTextRange: Codable, Hashable, Sendable {
    let location: Int
    let length: Int

    init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }

    init(_ range: NSRange) {
        self.init(location: range.location, length: range.length)
    }

    var nsRange: NSRange { NSRange(location: location, length: length) }
}

nonisolated struct CreativeDocumentSnapshot: Codable, Equatable, Sendable {
    let documentID: UUID
    let title: String
    let text: String
    let contentHash: String

    init(documentID: UUID, title: String = "", text: String) {
        self.documentID = documentID
        self.title = title
        self.text = text
        self.contentHash = LockedBundleStore.hash(text)
    }
}

nonisolated struct CreativeWriteScope: Codable, Hashable, Sendable {
    let documentID: UUID
    let range: CreativeTextRange
}

nonisolated struct CreativeProtectedSpan: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let documentID: UUID
    let range: CreativeTextRange
    let contentHash: String

    init(id: UUID = UUID(), documentID: UUID, range: CreativeTextRange, contentHash: String) {
        self.id = id
        self.documentID = documentID
        self.range = range
        self.contentHash = contentHash
    }
}

nonisolated enum CreativeRevisionMode: String, Codable, CaseIterable, Hashable, Sendable {
    case refine
    case restructure

    var title: String {
        switch self {
        case .refine: "局部打磨"
        case .restructure: "大胆试写"
        }
    }
}

/// A new-writing request inserts at one captured point: the document's end for
/// beginning/continuation, or a paragraph boundary for an in-place stroke. The
/// stopping event is an author goal; it is not a machine-verified story outcome.
nonisolated struct CreativeWritingGoal: Codable, Equatable, Sendable {
    nonisolated enum Kind: String, Codable, Sendable {
        case beginning
        case continuation
        case insertion

        var title: String {
            switch self {
            case .beginning: "从想法起戏"
            case .continuation: "接着写"
            case .insertion: "在这里试一笔"
            }
        }
    }

    let kind: Kind
    let stopAt: String?

    init(kind: Kind, stopAt: String? = nil) {
        self.kind = kind
        let value = stopAt?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.stopAt = value?.isEmpty == false ? value : nil
    }
}

nonisolated enum CreativeDecisionScope: Codable, Hashable, Sendable {
    case intent(UUID)
    case document(UUID)
    case project(UUID)
}

/// Explicit author decisions only. Extracted model hypotheses must not be saved as these.
nonisolated struct CreativeAuthorDecision: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let projectID: UUID
    let scope: CreativeDecisionScope
    let text: String
    let createdAt: Date
    let sourceRevisionID: UUID?

    init(id: UUID = UUID(), projectID: UUID, scope: CreativeDecisionScope, text: String,
         createdAt: Date = .now, sourceRevisionID: UUID? = nil) {
        self.id = id
        self.projectID = projectID
        self.scope = scope
        self.text = text
        self.createdAt = createdAt
        self.sourceRevisionID = sourceRevisionID
    }
}

nonisolated enum CreativeDecisionEventKind: String, Codable, Hashable, Sendable {
    case saved
    case removed
}

/// Revocation changes future requests; the old decision text stays available in this history.
nonisolated struct CreativeDecisionEvent: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let decisionID: UUID
    let kind: CreativeDecisionEventKind
    let decision: CreativeAuthorDecision?
    let createdAt: Date
}

nonisolated struct CreativeIntent: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let projectID: UUID
    let instruction: String
    let mode: CreativeRevisionMode
    let scope: [CreativeWriteScope]
    /// Semantic requirements remain author requirements, not a mechanical "passed" verdict.
    let preservations: [String]
    let protectedSpans: [CreativeProtectedSpan]
    let decisions: [CreativeAuthorDecision]
    /// Optional fields keep old revision files and their canonical hashes intact.
    let writingGoal: CreativeWritingGoal?
    let storyNotes: [CreativeStoryNote]?
    /// The 资料 page as it stood for this request. Locked entries bind the model.
    let storyMaterials: [CreativeStoryMaterial]?
    /// This episode's timeline as it stood for this request.
    let episodePlan: CreativeEpisodePlan?

    init(id: UUID = UUID(), projectID: UUID, instruction: String,
         mode: CreativeRevisionMode = .refine, scope: [CreativeWriteScope],
         preservations: [String] = [], protectedSpans: [CreativeProtectedSpan] = [],
         decisions: [CreativeAuthorDecision] = [], writingGoal: CreativeWritingGoal? = nil,
         storyNotes: [CreativeStoryNote]? = nil, storyMaterials: [CreativeStoryMaterial]? = nil,
         episodePlan: CreativeEpisodePlan? = nil) {
        self.id = id
        self.projectID = projectID
        self.instruction = instruction
        self.mode = mode
        self.scope = scope
        self.preservations = preservations
        self.protectedSpans = protectedSpans
        self.decisions = decisions
        self.writingGoal = writingGoal
        self.storyNotes = storyNotes
        self.storyMaterials = storyMaterials
        self.episodePlan = episodePlan
    }
}

nonisolated struct CreativeReadSetEntry: Codable, Hashable, Sendable {
    let documentID: UUID
    let contentHash: String
}

nonisolated enum CreativePatchKind: String, Codable, Hashable, Sendable {
    case insert
    case replace
    case delete
}

/// This object has no metadata/setting mutation channel. Its only writable field is body text.
/// Empty output is a deletion only when kind is explicitly .delete.
nonisolated struct CreativePatchOperation: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let documentID: UUID
    let kind: CreativePatchKind
    let range: CreativeTextRange
    let expectedTextHash: String
    let replacement: String
    /// All listed operations must be adopted together. Cycles form one atomic group.
    let requires: [UUID]

    init(id: UUID = UUID(), documentID: UUID, kind: CreativePatchKind,
         range: CreativeTextRange, expectedTextHash: String, replacement: String,
         requires: [UUID] = []) {
        self.id = id
        self.documentID = documentID
        self.kind = kind
        self.range = range
        self.expectedTextHash = expectedTextHash
        self.replacement = replacement
        self.requires = requires
    }
}

nonisolated struct CreativeChangeSet: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let intentID: UUID
    let scope: [CreativeWriteScope]
    let readSet: [CreativeReadSetEntry]
    let readSetHash: String
    let operations: [CreativePatchOperation]

    init(id: UUID = UUID(), intentID: UUID, scope: [CreativeWriteScope],
         readSet: [CreativeReadSetEntry], operations: [CreativePatchOperation]) {
        self.id = id
        self.intentID = intentID
        self.scope = scope
        self.readSet = readSet
        self.readSetHash = Self.hashReadSet(readSet)
        self.operations = operations
    }

    static func hashReadSet(_ entries: [CreativeReadSetEntry]) -> String {
        let rows = entries.sorted { $0.documentID.uuidString < $1.documentID.uuidString }
            .map { "\($0.documentID.uuidString)|\($0.contentHash)" }
        return LockedBundleStore.hash("creative-readset-v1\n" + rows.joined(separator: "\n"))
    }
}

nonisolated enum CreativeCandidateSource: String, Codable, Hashable, Sendable {
    case ai
    case author
}

nonisolated struct CreativeCandidateRevision: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let number: Int
    let parentRevisionID: UUID?
    let createdAt: Date
    let source: CreativeCandidateSource
    let requestText: String
    let reply: String
    let provider: String?
    let model: String?
    let changeSet: CreativeChangeSet

    /// The initial inspector edits a single replacement. Multi-patch revisions need their own view.
    var candidateText: String? {
        changeSet.operations.count == 1 ? changeSet.operations[0].replacement : nil
    }
}

nonisolated enum CreativeMessageRole: String, Codable, Hashable, Sendable {
    case author
    case assistant
}

nonisolated struct CreativeRevisionMessage: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let role: CreativeMessageRole
    let text: String
    let createdAt: Date

    init(id: UUID = UUID(), role: CreativeMessageRole, text: String, createdAt: Date = .now) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
    }
}

nonisolated enum CreativeBranchStatus: String, Codable, Hashable, Sendable {
    case draft, generating, ready, interrupted, cancelled
    case applying, applied, reverting, reverted, conflicted
}

nonisolated struct CreativeAdoptionReceipt: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let candidateRevisionID: UUID
    let changeSetID: UUID
    let before: [CreativeReadSetEntry]
    let after: [CreativeReadSetEntry]
    let preparedAt: Date
    var appliedAt: Date?
    var revertedAt: Date?
}

/// A durable candidate history, never a second source of truth for the editor's live body text.
nonisolated struct CreativeRevisionBranch: Codable, Equatable, Identifiable, Sendable {
    var schemaVersion = 1
    let id: UUID
    let projectID: UUID
    let documentID: UUID
    let createdAt: Date
    let sourceDocuments: [CreativeDocumentSnapshot]
    let intent: CreativeIntent
    var revision = 0
    var revisions: [CreativeCandidateRevision] = []
    var activeRevisionID: UUID?
    var messages: [CreativeRevisionMessage] = []
    var status: CreativeBranchStatus = .draft
    var requestID: UUID?
    var pendingInstruction: String?
    var adoptionReceipt: CreativeAdoptionReceipt?
    var errorMessage: String?

    init(id: UUID = UUID(), projectID: UUID, documentID: UUID,
         sourceDocuments: [CreativeDocumentSnapshot], intent: CreativeIntent) {
        self.id = id
        self.projectID = projectID
        self.documentID = documentID
        self.createdAt = .now
        self.sourceDocuments = sourceDocuments
        self.intent = intent
    }

    var activeRevision: CreativeCandidateRevision? {
        revisions.first { $0.id == activeRevisionID }
    }
}

/// Persist branch first, apply these operations through the editor/repository, then finish the receipt.
/// Creating this value does not write any screenplay text.
nonisolated struct CreativePreparedChange: Sendable {
    let branch: CreativeRevisionBranch
    let changeSet: CreativeChangeSet
    let intent: CreativeIntent
    let resultTexts: [UUID: String]
}
