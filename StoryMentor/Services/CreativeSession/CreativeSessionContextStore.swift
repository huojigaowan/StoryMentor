import Foundation

/// Source coverage belongs to the actual model response, not to a success badge.
nonisolated struct CreativeSessionContextRecord: Codable, Sendable {
    var schemaVersion = 1
    let projectID: UUID
    let documentID: UUID
    let branchID: UUID
    let candidateRevisionID: UUID?
    let requestID: UUID
    let createdAt: Date
    let contextFingerprint: String
    let evidence: [CreativeEvidenceReference]
    let coverage: CreativeContextCoverage
    /// Preserve the decisions actually sent even after the author changes them.
    let requestIntent: CreativeIntent?
    /// Includes earlier discussion dependencies carried into this round's
    /// conversation, even if the current reply contains no replacement.
    let inheritedReadDocumentIDs: [UUID]?
    let kind: CreativeSessionContextKind
    let assistantMessageID: UUID
    let reply: String
    /// Actual per-item coverage; older records leave this unknown.
    var referenceInventory: CreativeReferenceInventory? = nil
}

nonisolated enum CreativeSessionContextKind: String, Codable, Sendable {
    case candidate
    case discussion
}

nonisolated enum CreativeSessionContextStore {
    static func save(_ record: CreativeSessionContextRecord, store: LockedBundleStore) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(record)
        try store.write(String(decoding: data, as: UTF8.self),
                        to: directory(documentID: record.documentID, branchID: record.branchID)
                            + "/\(record.requestID.uuidString).json")
    }

    static func latest(for branch: CreativeRevisionBranch,
                       store: LockedBundleStore) throws -> CreativeSessionContextRecord? {
        let saved = try records(for: branch, store: store)
        var visited = Set<UUID>()
        var cursor = branch.activeRevision
        while let revision = cursor, visited.insert(revision.id).inserted {
            if revision.source == .ai {
                return saved.filter { $0.kind == .candidate && $0.candidateRevisionID == revision.id }
                    .sorted { $0.createdAt > $1.createdAt }.first
            }
            cursor = branch.revisions.first { $0.id == revision.parentRevisionID }
        }
        return nil
    }

    static func latestDiscussion(for branch: CreativeRevisionBranch,
                                 store: LockedBundleStore) throws -> CreativeSessionContextRecord? {
        try records(for: branch, store: store)
            .filter { $0.kind == .discussion && $0.candidateRevisionID == branch.activeRevisionID }
            .sorted { $0.createdAt > $1.createdAt }.first
    }

    static func discussionReadDocumentIDs(for branch: CreativeRevisionBranch,
                                         store: LockedBundleStore) throws -> Set<UUID> {
        let saved = try records(for: branch, store: store)
        let messages = Set(branch.messages.filter { $0.role == .assistant }.map(\.id))
        guard messages.isSubset(of: Set(saved.map(\.assistantMessageID))),
              saved.allSatisfy({ $0.inheritedReadDocumentIDs != nil }) else {
            throw WorkbenchError.message("讨论来源记录不完整。继续本轮时会把保存的全部分集快照作为校验依据；可新开一轮恢复较小范围。")
        }
        return Set(saved.flatMap { $0.inheritedReadDocumentIDs ?? [] })
    }

    private static func records(for branch: CreativeRevisionBranch,
                                store: LockedBundleStore) throws -> [CreativeSessionContextRecord] {
        let url = try store.url(directory(documentID: branch.documentID, branchID: branch.id))
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let urls = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        let records = try urls.map { file in
            let record = try JSONDecoder().decode(CreativeSessionContextRecord.self, from: Data(contentsOf: file))
            guard record.schemaVersion == 1, record.projectID == branch.projectID,
                  record.documentID == branch.documentID, record.branchID == branch.id else {
                throw WorkbenchError.message("本轮来源记录与项目不符，不能显示为当前证据。")
            }
            return record
        }
        let committedMessages = Set(branch.messages.filter { $0.role == .assistant }.map(\.id))
        let committedCandidates = Set(branch.revisions.map(\.id))
        return records.filter { record in
            committedMessages.contains(record.assistantMessageID)
                && (record.kind == .discussion || record.candidateRevisionID.map { committedCandidates.contains($0) } == true)
        }
    }

    private static func directory(documentID: UUID, branchID: UUID) -> String {
        "creative-session/context/\(documentID.uuidString)/\(branchID.uuidString)"
    }
}
