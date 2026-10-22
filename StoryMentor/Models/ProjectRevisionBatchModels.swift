import Foundation

/// A checklist and bounded before/after receipts. Manuscript text remains in
/// its existing document store and can only be changed by an open editor.
nonisolated struct ProjectRevisionBatch: Codable, Equatable, Sendable {
    var schemaVersion = 1
    let projectID: UUID
    var revision = 0
    var updatedAt: Date = .now
    var items: [ProjectRevisionItem] = []
}

nonisolated struct ProjectRevisionItem: Codable, Equatable, Identifiable, Sendable {
    enum Phase: String, Codable, Sendable {
        case queued, prepared, generating, ready, applying, applied, reverting, reverted, skipped, resolved, conflict

        var title: String {
            switch self {
            case .queued: "待处理"
            case .prepared: "已带入要求"
            case .generating: "试写中"
            case .ready: "待审阅试稿"
            case .applying: "待确认采用结果"
            case .applied: "已采用"
            case .reverting: "待确认撤回结果"
            case .reverted: "已撤回"
            case .skipped: "已跳过"
            case .resolved: "已手动处理"
            case .conflict: "需要核对"
            }
        }
    }

    struct Receipt: Codable, Equatable, Sendable {
        let trialID: UUID
        let beforeHash: String
        let afterHash: String
        let range: CreativeTextRange
        let original: String
        let replacement: String
        let preparedAt: Date
        var completedAt: Date?
    }

    let id: UUID
    let sourceKey: String
    let reportID: String
    let reference: UnifiedDocumentReference
    /// The review checklist may belong to a project linked to this document's
    /// owner. The reference retains its actual navigation owner.
    var reviewProjectID: UUID? = nil
    let title: String
    let sourceHash: String
    let sourceExcerpt: String
    let quote: String
    var instruction: String
    var form: WritingForm
    let createdAt: Date
    var updatedAt: Date
    var phase: Phase = .queued
    var preparedAt: Date?
    var preparedSourceHash: String?
    var trialID: UUID?
    var receipt: Receipt?
    var message = ""

    var allowsPreparation: Bool {
        receipt == nil && ![.applying, .applied, .reverting, .reverted, .skipped, .resolved].contains(phase)
    }
}
