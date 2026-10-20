import Foundation

/// Production format is independent of genre: a short drama can be a romance,
/// thriller, comedy, etc. Missing legacy values retain conventional pagination.
nonisolated enum StoryProjectFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case shortDrama
    case standard

    var id: String { rawValue }
    var displayName: String { self == .shortDrama ? "短剧" : "常规剧本" }
    var summary: String {
        self == .shortDrama ? "一集一页 · 每集约 1 分 30 秒" : "按纸张分页 · 自由设置篇幅"
    }
    var targetPages: Double { self == .shortDrama ? 1 : 120 }
}

/// Editorial targets, not a conversion from printed pages to running time.
/// Generation, review and the writing UI share these values.
nonisolated enum ShortDramaSpecification {
    static let targetDurationSeconds = 90
    static let bodyCharacterRange = 500...800
    static let dialogueCharacterRange = 220...320
}
