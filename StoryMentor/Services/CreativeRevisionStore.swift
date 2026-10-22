import Foundation

private nonisolated struct CreativeRevisionEnvelope: Codable {
    let schemaVersion: Int
    let contentHash: String
    let branch: CreativeRevisionBranch
}

/// Serializes in-process writers and persists only candidate/history JSON in the existing project vault.
/// SwiftData and the live editor remain authoritative for screenplay text.
@MainActor
enum CreativeRevisionStore {
    static func load(id: UUID, projectID: UUID, documentID: UUID,
                     store: LockedBundleStore) throws -> CreativeRevisionBranch? {
        let url = try store.url(path(id: id, documentID: documentID))
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let envelope = try JSONDecoder().decode(CreativeRevisionEnvelope.self, from: Data(contentsOf: url))
        guard envelope.schemaVersion == 1,
              envelope.branch.id == id, envelope.branch.projectID == projectID,
              envelope.branch.documentID == documentID,
              envelope.contentHash == LockedBundleStore.hash(try canonical(envelope.branch)) else {
            throw WorkbenchError.message("创作候选文件的身份或校验值不符，未覆盖正文；请保留该文件。")
        }
        try CreativeRevisionPolicy.validate(envelope.branch)
        return envelope.branch
    }

    static func list(projectID: UUID, documentID: UUID,
                     store: LockedBundleStore) throws -> [CreativeRevisionBranch] {
        let url = try store.url(directory(documentID: documentID))
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        var branches: [CreativeRevisionBranch] = []
        for file in files {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  let branch = try load(id: id, projectID: projectID, documentID: documentID, store: store) else {
                throw WorkbenchError.message("创作历史目录中有无法识别的候选文件，请保留文件后检查。")
            }
            branches.append(branch)
        }
        return branches.sorted {
            $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt > $1.createdAt
        }
    }

    /// expectedRevision is nil only for a new branch. Always retain the returned revision for the next write.
    @discardableResult
    static func save(_ branch: CreativeRevisionBranch, store: LockedBundleStore,
                     expectedRevision: Int?) throws -> CreativeRevisionBranch {
        let previous = try load(id: branch.id, projectID: branch.projectID,
            documentID: branch.documentID, store: store)
        guard previous?.revision == expectedRevision, branch.revision == (expectedRevision ?? 0) else {
            throw WorkbenchError.message("另一处已保存新的创作状态，请重新载入；旧请求没有覆盖新候选。")
        }
        var next = branch
        guard (expectedRevision ?? -1) < Int.max else { throw WorkbenchError.message("候选版本号已超出可保存范围。") }
        next.revision = (expectedRevision ?? -1) + 1
        try CreativeRevisionPolicy.validate(next)
        if let previous { try CreativeRevisionPolicy.validateTransition(from: previous, to: next) }
        let envelope = CreativeRevisionEnvelope(schemaVersion: 1,
            contentHash: LockedBundleStore.hash(try canonical(next)), branch: next)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(envelope), as: UTF8.self),
            to: path(id: next.id, documentID: next.documentID))
        return next
    }

    static func path(id: UUID, documentID: UUID) -> String {
        "\(directory(documentID: documentID))/\(id.uuidString).json"
    }

    private static func directory(documentID: UUID) -> String {
        "creative-revisions/\(documentID.uuidString)"
    }

    private static func canonical(_ branch: CreativeRevisionBranch) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(branch), as: UTF8.self)
    }
}

private nonisolated struct CreativeDecisionLedger: Codable {
    var schemaVersion = 1
    let projectID: UUID
    var revision = 0
    var decisions: [CreativeAuthorDecision] = []
    var events: [CreativeDecisionEvent] = []
}

private nonisolated struct CreativeDecisionEnvelope: Codable {
    let schemaVersion: Int
    let contentHash: String
    let ledger: CreativeDecisionLedger
}

/// Only explicit author actions write this store. Model extraction must never call save.
/// An edit/removal affects subsequent requests and does not rewrite immutable branch intents.
@MainActor
enum CreativeAuthorDecisionStore {
    static let path = "creative-revisions/author-decisions.json"

    static func load(projectID: UUID, scope: CreativeDecisionScope? = nil,
                     store: LockedBundleStore) throws -> [CreativeAuthorDecision] {
        let decisions = try readLedger(projectID: projectID, store: store).decisions
        return decisions.filter { scope == nil || $0.scope == scope }
            .sorted { $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt < $1.createdAt }
    }

    static func applicable(projectID: UUID, documentID: UUID, intentID: UUID? = nil,
                           store: LockedBundleStore) throws -> [CreativeAuthorDecision] {
        try load(projectID: projectID, store: store).filter {
            switch $0.scope {
            case .project(let id): id == projectID
            case .document(let id): id == documentID
            case .intent(let id): id == intentID
            }
        }
    }

    @discardableResult
    static func save(_ decision: CreativeAuthorDecision, projectID: UUID,
                     store: LockedBundleStore) throws -> CreativeAuthorDecision {
        try validateDecision(decision, projectID: projectID)
        var ledger = try readLedger(projectID: projectID, store: store)
        if let existing = ledger.decisions.first(where: { $0.id == decision.id }),
           LockedBundleStore.hash(try canonical(existing)) == LockedBundleStore.hash(try canonical(decision)) {
            return decision
        }
        ledger.decisions.removeAll { $0.id == decision.id }
        ledger.decisions.append(decision)
        ledger.events.append(.init(id: UUID(), decisionID: decision.id, kind: .saved,
            decision: decision, createdAt: .now))
        ledger.revision = ledger.events.count
        try writeLedger(ledger, store: store)
        return decision
    }

    static func remove(id: UUID, projectID: UUID, scope: CreativeDecisionScope? = nil,
                       store: LockedBundleStore) throws {
        var ledger = try readLedger(projectID: projectID, store: store)
        guard let existing = ledger.decisions.first(where: { $0.id == id }) else { return }
        guard scope == nil || existing.scope == scope else {
            throw WorkbenchError.message("作者决定的作用范围已变化，未撤销其他范围的决定。")
        }
        ledger.decisions.removeAll { $0.id == id }
        ledger.events.append(.init(id: UUID(), decisionID: id, kind: .removed, decision: nil, createdAt: .now))
        ledger.revision = ledger.events.count
        try writeLedger(ledger, store: store)
    }

    @discardableResult
    static func restore(id: UUID, projectID: UUID,
                        store: LockedBundleStore) throws -> CreativeAuthorDecision {
        let ledger = try readLedger(projectID: projectID, store: store)
        guard let decision = ledger.events.last(where: { $0.decisionID == id && $0.kind == .saved })?.decision else {
            throw WorkbenchError.message("没有可恢复的作者决定。")
        }
        return try save(decision, projectID: projectID, store: store)
    }

    static func history(projectID: UUID, store: LockedBundleStore) throws -> [CreativeDecisionEvent] {
        try readLedger(projectID: projectID, store: store).events
    }

    private static func readLedger(projectID: UUID, store: LockedBundleStore) throws -> CreativeDecisionLedger {
        let url = try store.url(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return CreativeDecisionLedger(projectID: projectID) }
        let envelope = try JSONDecoder().decode(CreativeDecisionEnvelope.self, from: Data(contentsOf: url))
        guard envelope.schemaVersion == 1, envelope.ledger.projectID == projectID,
              envelope.contentHash == LockedBundleStore.hash(try canonical(envelope.ledger)) else {
            throw WorkbenchError.message("作者决定文件的项目或校验值不符，请保留文件。")
        }
        try validateLedger(envelope.ledger)
        return envelope.ledger
    }

    private static func writeLedger(_ ledger: CreativeDecisionLedger, store: LockedBundleStore) throws {
        try validateLedger(ledger)
        let envelope = CreativeDecisionEnvelope(schemaVersion: 1,
            contentHash: LockedBundleStore.hash(try canonical(ledger)), ledger: ledger)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(envelope), as: UTF8.self), to: path)
        CreativeReferenceChanges.post(store: store)
    }

    private static func validateLedger(_ ledger: CreativeDecisionLedger) throws {
        guard ledger.schemaVersion == 1, ledger.revision == ledger.events.count,
              Set(ledger.decisions.map(\.id)).count == ledger.decisions.count,
              Set(ledger.events.map(\.id)).count == ledger.events.count else {
            throw WorkbenchError.message("作者决定历史结构无效。")
        }
        var current: [UUID: CreativeAuthorDecision] = [:]
        for event in ledger.events {
            switch event.kind {
            case .saved:
                guard let decision = event.decision, decision.id == event.decisionID else {
                    throw WorkbenchError.message("作者决定历史缺少原始内容。")
                }
                try validateDecision(decision, projectID: ledger.projectID)
                current[event.decisionID] = decision
            case .removed:
                guard event.decision == nil, current.removeValue(forKey: event.decisionID) != nil else {
                    throw WorkbenchError.message("作者决定撤销记录没有对应内容。")
                }
            }
        }
        guard current.count == ledger.decisions.count,
              try ledger.decisions.allSatisfy({ decision in
                  guard let reconstructed = current[decision.id] else { return false }
                  return LockedBundleStore.hash(try canonical(reconstructed)) == LockedBundleStore.hash(try canonical(decision))
              }) else {
            throw WorkbenchError.message("生效的作者决定与历史不一致。")
        }
    }

    private static func validateDecision(_ decision: CreativeAuthorDecision, projectID: UUID) throws {
        guard decision.projectID == projectID, !decision.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("作者决定的项目或文字无效。")
        }
        if case .project(let id) = decision.scope, id != projectID {
            throw WorkbenchError.message("项目决定不能作用于其他项目。")
        }
    }

    private static func canonical<Value: Encodable>(_ value: Value) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
