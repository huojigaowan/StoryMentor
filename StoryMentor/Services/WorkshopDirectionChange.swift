import Foundation

nonisolated enum WorkshopDirectionDecisionOutcome: String, Codable, Sendable {
    case adopted, keptOriginal
}

nonisolated struct WorkshopDirectionDecision: Codable, Identifiable, Sendable {
    let id: UUID
    let instruction: String
    let sourceIDs: [UUID]
    let outcome: WorkshopDirectionDecisionOutcome
    let createdAt: Date
}

nonisolated enum WorkshopDirectionChange {
    static func decisionContext(document: StoryWorkshop) -> String {
        let decisions = Array((document.directionDecisions ?? []).suffix(8))
        guard !decisions.isEmpty else { return "" }
        return decisions.map { decision in
            let outcome = decision.outcome == .adopted
                ? "已采纳（当前版本已向该方向收敛，但未来仍可因新证据或作者明确重开而修改）"
                : "保留原版（除非作者明确重开或出现新证据，不要反复推荐同一否决方向）"
            return "- \(outcome)：\(decision.instruction) [来源 \(decision.sourceIDs.map(\.uuidString).joined(separator: ", "))]"
        }.joined(separator: "\n")
    }
}
