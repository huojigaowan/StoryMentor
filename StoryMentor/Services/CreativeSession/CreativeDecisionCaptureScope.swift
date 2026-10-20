import Foundation

nonisolated enum CreativeDecisionCaptureScope: String, CaseIterable, Identifiable, Sendable {
    case round
    case document
    case project

    var id: Self { self }
    var title: String {
        switch self {
        case .round: "本轮"
        case .document: "本集"
        case .project: "全剧"
        }
    }
}
