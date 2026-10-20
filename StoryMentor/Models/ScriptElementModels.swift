import Foundation

public struct ScriptElementItem: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(type.rawValue)-\(index)-\(text.prefix(20))" }
    public var index: Int
    public var type: ScriptStandardElementType
    public var text: String

    public init(index: Int = 0, type: ScriptStandardElementType, text: String) {
        self.index = index
        self.type = type
        self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case type
        case text
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let typeString = try container.decode(String.self, forKey: .type)
        self.type = ScriptStandardElementType(string: typeString)
        self.text = try container.decode(String.self, forKey: .text)
        self.index = 0
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(type.rawValue, forKey: .type)
        try container.encode(text, forKey: .text)
    }
}

public enum ScriptStandardElementType: String, Codable, CaseIterable, Sendable {
    case sceneHeading = "scene_heading"
    case action = "action"
    case character = "character"
    case parenthetical = "parenthetical"
    case dialogue = "dialogue"
    case transition = "transition"

    public init(string: String) {
        let normalized = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "scene_heading", "sceneheading", "scene", "heading", "场景标题":
            self = .sceneHeading
        case "action", "动作", "描述":
            self = .action
        case "character", "人物", "角色":
            self = .character
        case "parenthetical", "括号", "括号提示":
            self = .parenthetical
        case "dialogue", "对白", "台词":
            self = .dialogue
        case "transition", "转场":
            self = .transition
        default:
            self = .action
        }
    }

    public var displayName: String {
        switch self {
        case .sceneHeading: "场景标题"
        case .action: "动作"
        case .character: "人物"
        case .parenthetical: "括号提示"
        case .dialogue: "对白"
        case .transition: "转场"
        }
    }

    var fountainType: FountainElementType {
        switch self {
        case .sceneHeading: .sceneHeading
        case .action: .action
        case .character: .character
        case .parenthetical: .parenthetical
        case .dialogue: .dialogue
        case .transition: .transition
        }
    }

    var elementStyleID: String {
        switch self {
        case .sceneHeading: ScreenplayElementStyleID.sceneHeading
        case .action: ScreenplayElementStyleID.action
        case .character: ScreenplayElementStyleID.character
        case .parenthetical: ScreenplayElementStyleID.parenthetical
        case .dialogue: ScreenplayElementStyleID.dialogue
        case .transition: ScreenplayElementStyleID.transition
        }
    }
}

public struct ScriptConversionWarning: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(index)-\(message)" }
    public var index: Int
    public var message: String

    public init(index: Int = 0, message: String) {
        self.index = index
        self.message = message
    }
}

public struct ScriptClassificationResult: Codable, Hashable, Sendable {
    public var elements: [ScriptElementItem]
    public var warnings: [ScriptConversionWarning]

    public init(elements: [ScriptElementItem] = [], warnings: [ScriptConversionWarning] = []) {
        self.elements = elements
        self.warnings = warnings
    }
}
