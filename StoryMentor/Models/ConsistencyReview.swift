import Foundation

nonisolated struct ConsistencyCheck: Codable, Sendable {
    let dimension: String
    let status: String
    let reason: String
}
nonisolated struct ConsistencyFinding: Codable, Sendable, Identifiable {
    var id: String { characterID + ruleID + candidateQuote }
    let severity: String
    let characterID: String
    let ruleID: String
    let candidateQuote: String
    let canonQuote: String
    let reason: String
}
nonisolated struct ConsistencyReview: Codable, Sendable {
    let verdict: String
    let reviewedCharacterIDs: [String]
    let checks: [ConsistencyCheck]
    let findings: [ConsistencyFinding]
    var passed: Bool {
        verdict == "pass" && checks.allSatisfy { $0.status == "pass" }
            && findings.isEmpty
    }
    var report: String {
        "审核结论：\(passed ? "通过" : "待修正／待确认")\n\n"
        + checks.map { "\($0.dimension)：\($0.status) — \($0.reason)" }.joined(separator: "\n")
        + "\n\n" + findings.map { "[\($0.severity)] \($0.candidateQuote)\n依据：\($0.canonQuote)\n\($0.reason)\n角色：\($0.characterID) · 规则：\($0.ruleID)" }.joined(separator: "\n\n")
    }
}
nonisolated struct ConsistencyApproval: Codable, Sendable {
    let candidateID: UUID
    let candidateHash: String
    let contextHash: String
    let lockHash: String
    let registryHash: String
    let review: ConsistencyReview
    let createdAt: Date
}

nonisolated struct EpisodeTextSelection: Codable, Sendable {
    let episodeID: UUID
    let baselineHash: String
    let location: Int
    let length: Int
    let text: String
    func replacing(in baseline: String, with replacement: String) throws -> String {
        let ns = baseline as NSString
        guard LockedBundleStore.hash(baseline) == baselineHash, location >= 0, length > 0,
              location <= ns.length, length <= ns.length - location,
              ns.substring(with: NSRange(location: location, length: length)) == text else {
            throw WorkbenchError.message("所选范围已变化，请返回正文重新选择。")
        }
        return ns.replacingCharacters(in: NSRange(location: location, length: length), with: replacement)
    }
}
