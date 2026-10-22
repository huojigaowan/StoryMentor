import Foundation

nonisolated enum LibraryBrainstormTopic: String, Codable, CaseIterable, Identifiable, Sendable {
    case plot, character, conflict, twist, world, custom
    var id: Self { self }
    var title: String {
        switch self {
        case .plot: "情节方向"
        case .character: "人物与欲望"
        case .conflict: "阻碍与冲突"
        case .twist: "反转与悬念"
        case .world: "世界与规则"
        case .custom: "自由发散"
        }
    }
    var seedPlaceholder: String {
        switch self {
        case .plot: "一个开头、一个处境，或下一步想探索什么……"
        case .character: "这个人想得到什么，又不愿付出什么？"
        case .conflict: "人物正在做什么，怎样让阻力更具体？"
        case .twist: "希望读者先相信什么，之后又发现什么？"
        case .world: "一条规则、一个地方，或一个奇怪的日常……"
        case .custom: "写下你想一起探索的想法或问题……"
        }
    }
    var defaultSeed: String {
        switch self {
        case .plot: "给出几个彼此不同、可以继续写成故事的情节起点。"
        case .character: "探索几个人物欲望、矛盾与选择的组合，不只替换职业或名字。"
        case .conflict: "探索几种不同的具体阻力，说明人物能怎样回应以及要付什么代价。"
        case .twist: "探索几种有铺垫可能的反转或悬念，不靠临时加入万能设定。"
        case .world: "探索几种会影响人物选择的世界规则或社会情境。"
        case .custom: "从不同角度探索几个有发展空间的故事想法。"
        }
    }
}

/// A possibility, not a canon entry or an edit to the manuscript.
nonisolated struct LibraryBrainstormIdea: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let title: String
    let direction: String
    let conflict: String
    let consequence: String
    let tradeoff: String
    let openQuestion: String

    init(id: UUID = UUID(), title: String, direction: String, conflict: String,
         consequence: String, tradeoff: String, openQuestion: String) {
        self.id = id; self.title = title; self.direction = direction; self.conflict = conflict
        self.consequence = consequence; self.tradeoff = tradeoff; self.openQuestion = openQuestion
    }

    /// An explicit transfer fills a writing instruction, never the manuscript.
    var writingInstruction: String {
        "探索这个尚未定案的方向：\(title)\n\(direction)\n阻力：\(conflict)\n可能后果：\(consequence)\n取舍：\(tradeoff)\n仍需决定：\(openQuestion)\n只在当前选定范围内试写；重要新设定仍由作者决定。"
    }
}

nonisolated struct LibraryBrainstormRequest: Codable, Equatable, Identifiable, Sendable {
    var schemaVersion = 1
    let id: UUID
    let topic: LibraryBrainstormTopic
    let seed: String
    let context: LibraryAIRequest?
    let keptIdeas: [LibraryBrainstormIdea]
    let rejectedDirections: [String]
    let focusIdea: LibraryBrainstormIdea?

    init(id: UUID = UUID(), topic: LibraryBrainstormTopic, seed: String,
         context: LibraryAIRequest? = nil, keptIdeas: [LibraryBrainstormIdea] = [],
         rejectedDirections: [String] = [], focusIdea: LibraryBrainstormIdea? = nil) {
        self.id = id; self.topic = topic; self.seed = seed; self.context = context
        self.keptIdeas = keptIdeas; self.rejectedDirections = rejectedDirections; self.focusIdea = focusIdea
    }
}

nonisolated struct LibraryBrainstormReply: Codable, Equatable, Sendable {
    let request: LibraryBrainstormRequest
    let ideas: [LibraryBrainstormIdea]
}
