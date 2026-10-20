import Foundation

enum StoryGenre: String, CaseIterable, Codable, Identifiable {
    case unselected = "尚未选择"
    case drama = "剧情"
    case crime = "犯罪"
    case thriller = "惊悚"
    case mystery = "悬疑"
    case romance = "爱情"
    case comedy = "喜剧"
    case scienceFiction = "科幻"
    case fantasy = "奇幻"
    case action = "动作"
    case shortDrama = "短剧"

    var id: String { rawValue }
}

