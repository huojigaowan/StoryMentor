import Foundation

/// Codable production metadata kept beside the editable Fountain text.
/// Ranges are UTF-16 offsets so they match NSTextView and Final Draft's
/// paragraph coordinates.
struct ProductionTextRange: Codable, Hashable {
    var location: Int
    var length: Int
    var nsRange: NSRange { NSRange(location: location, length: length) }
    init(_ range: NSRange) { location = range.location; length = range.length }
}

enum ProductionNumberingScheme: String, Codable, CaseIterable, Identifiable {
    case numberThenLetter = "1A"
    case letterThenNumber = "A1"
    var id: String { rawValue }
}

struct ProductionSceneNumberingOptions: Codable, Hashable {
    var element = "场景标题"
    var startingNumber = 1
    var numberFromCurrentScene = false
    var keepExistingNumbers = true
    var scheme: ProductionNumberingScheme = .numberThenLetter
    var restartNumberingEvery: String?
    var drawOnLeft = true
    var drawOnRight = true
    var leftLocation = 0.750
    var rightLocation = 7.375
    var fontName = "Courier Final Draft"
    var fontSize = 12.0
}

struct ProductionRevisionSet: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var dateText: String = ""
    var textColorHex: String = "#000000"
    var pageColorHex: String = ""
    var mark: String = "*"
    var bold = false
    var underline = false
    var strikeThrough = false
    var isFullDraft = false
}

enum ProductionRevisionDisplay: String, Codable, CaseIterable, Identifiable {
    case activeOnly = "active"
    case collated = "collated"
    case all = "all"
    case afterLatestFullDraft = "afterLatestFullDraft"
    case none = "none"
    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .activeOnly: "仅生效修订集"
        case .collated: "按序合并显示"
        case .all: "全部修订"
        case .afterLatestFullDraft: "最新全稿之后"
        case .none: "隐藏修订"
        }
    }
}

struct ProductionRevisionMark: Codable, Hashable {
    var range: ProductionTextRange
    var revisionSetID: UUID
}

/// 文字颜色与高亮色：按文字范围记录，编辑时随正文偏移。
struct ProductionColorMark: Codable, Hashable, Identifiable {
    var id = UUID()
    var range: ProductionTextRange
    var textColorHex: String?
    var highlightHex: String?
}

struct ProductionOmittedScene: Codable, Hashable {
    var sceneID: UUID?
    var headingFingerprint: String
    var originalText: String
    var sceneNumber: String?
    var omittedAt: Date = .now
}

struct ProductionLockedPage: Codable, Hashable, Identifiable {
    var id = UUID()
    var pageNumber: String
    var baselinePageIndex: Int
    var anchorFingerprint: String
    var anchorOffset: Int
    var endOffset: Int
    var lockLevel: Int = 0
}

enum ProductionTagKind: String, Codable, CaseIterable, Identifiable {
    case castMember = "Cast Members"
    case prop = "Props"
    case wardrobe = "Wardrobe"
    case vehicle = "Vehicles"
    case location = "Locations"
    case equipment = "Special Equipment"
    case custom = "Custom"
    var id: String { rawValue }
}

struct ProductionTagCategory: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var colorHex: String = "#8A6D3B"
}

struct ProductionTag: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var categoryID: UUID
    var range: ProductionTextRange?
    var sceneID: UUID?
    var linkedCharacter: String?
}

struct ScreenplayProductionOptions: Codable, Hashable {
    var schemaVersion = 1
    var numbering = ProductionSceneNumberingOptions()
    var sceneNumbers: [String: String] = [:]
    /// Numbers for non-scene elements (shots, dialogue, etc.), keyed by
    /// element plus a stable text/index fingerprint.
    var numberedElements: [String: String] = [:]
    var omittedScenes: [ProductionOmittedScene] = []
    var revisionSets: [ProductionRevisionSet] = [
        ProductionRevisionSet(name: "Production White"),
        ProductionRevisionSet(name: "Blue", textColorHex: "#0000FF", pageColorHex: "#9CC5FF")
    ]
    var activeRevisionSetID: UUID?
    var revisionMode = false
    var revisionDisplay: ProductionRevisionDisplay = .activeOnly
    var showPageColors = true
    var revisionMarks: [ProductionRevisionMark] = []
    var lockedPages: [ProductionLockedPage] = []
    var colorMarks: [ProductionColorMark] = []
    var tagsMode = false
    var tagCategories: [ProductionTagCategory] = ProductionTagKind.allCases.map {
        ProductionTagCategory(name: $0.rawValue)
    }
    var tags: [ProductionTag] = []

    init() { activeRevisionSetID = revisionSets.first?.id }

    /// What a document with no saved production options has. The default carries
    /// freshly minted ids, so two `ScreenplayProductionOptions()` are never equal.
    /// Anything that asks "did the options change?" between two reads (the paper
    /// does, on every SwiftUI update) must get this one shared value instead, or
    /// it reports a change every time.
    static let standard = ScreenplayProductionOptions()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, numbering, sceneNumbers, numberedElements, omittedScenes, revisionSets,
             activeRevisionSetID, revisionMode, revisionDisplay, showPageColors,
             revisionMarks, lockedPages, colorMarks, tagsMode, tagCategories, tags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        numbering = try c.decodeIfPresent(ProductionSceneNumberingOptions.self, forKey: .numbering) ?? ProductionSceneNumberingOptions()
        sceneNumbers = try c.decodeIfPresent([String: String].self, forKey: .sceneNumbers) ?? [:]
        numberedElements = try c.decodeIfPresent([String: String].self, forKey: .numberedElements) ?? [:]
        omittedScenes = try c.decodeIfPresent([ProductionOmittedScene].self, forKey: .omittedScenes) ?? []
        revisionSets = try c.decodeIfPresent([ProductionRevisionSet].self, forKey: .revisionSets) ?? [ProductionRevisionSet(name: "Production White")]
        activeRevisionSetID = try c.decodeIfPresent(UUID.self, forKey: .activeRevisionSetID) ?? revisionSets.first?.id
        revisionMode = try c.decodeIfPresent(Bool.self, forKey: .revisionMode) ?? false
        revisionDisplay = try c.decodeIfPresent(ProductionRevisionDisplay.self, forKey: .revisionDisplay) ?? .activeOnly
        showPageColors = try c.decodeIfPresent(Bool.self, forKey: .showPageColors) ?? true
        revisionMarks = try c.decodeIfPresent([ProductionRevisionMark].self, forKey: .revisionMarks) ?? []
        lockedPages = try c.decodeIfPresent([ProductionLockedPage].self, forKey: .lockedPages) ?? []
        colorMarks = try c.decodeIfPresent([ProductionColorMark].self, forKey: .colorMarks) ?? []
        tagsMode = try c.decodeIfPresent(Bool.self, forKey: .tagsMode) ?? false
        tagCategories = try c.decodeIfPresent([ProductionTagCategory].self, forKey: .tagCategories) ?? ProductionTagKind.allCases.map { ProductionTagCategory(name: $0.rawValue) }
        tags = try c.decodeIfPresent([ProductionTag].self, forKey: .tags) ?? []
    }
}
