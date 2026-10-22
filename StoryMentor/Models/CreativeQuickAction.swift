import Foundation

/// Small, editable directions for the existing stroke composer. These never
/// submit a request, expand its range, or change the author's preserve rules.
nonisolated enum CreativeQuickAction: String, CaseIterable, Identifiable, Sendable {
    case subtext, compress, reaction, obstacle, alternative

    var id: Self { self }

    var title: String {
        switch self {
        case .subtext: "对白更有潜台词"
        case .compress: "压缩说明"
        case .reaction: "补足动作与反应"
        case .obstacle: "加强阻碍"
        case .alternative: "换一种走向"
        }
    }

    var symbol: String {
        switch self {
        case .subtext: "text.bubble"
        case .compress: "arrow.down.right.and.arrow.up.left"
        case .reaction: "figure.walk"
        case .obstacle: "bolt"
        case .alternative: "arrow.triangle.branch"
        }
    }

    var instruction: String {
        switch self {
        case .subtext:
            "让对白更有潜台词：用回避、试探和可见动作传达人物目的，少把关系和感受说破。保留说话人、关键事实和事件走向，只处理本次范围。"
        case .compress:
            "压缩本次范围内重复的说明和解释性对白，留下推动行动、人物选择与因果所必需的信息。保留说话人、关键事实和事件顺序，不改范围外的正文。"
        case .reaction:
            "补足本次范围内的动作与反应：以可见动作、可听声音和人物回应展开当前情境。保持人物在场、道具来源与因果，不堆心理解释，不越过指定的停止位置。"
        case .obstacle:
            "加强人物眼前的阻碍，让行动遇到具体的反抗或代价，再呈现人物的应对。沿用已有的人物目的、关系和世界规则，不凭空增加背景事实，只处理本次范围。"
        case .alternative:
            "在本次范围内试一个不同的走向：让人物换一种行动或回应，产生不同的即时后果。遵守已有资料、必须保留的内容和停止位置，不改范围外正文；需要新设定时先说明待决定项。"
        }
    }

    /// A blank page has nothing to sharpen: its first line is the author's.
    func supports(_ scope: CreativeCaptureScope) -> Bool {
        guard scope != .beginning else { return false }
        return self != .compress || scope.writingKind == nil
    }

    static func available(in scope: CreativeCaptureScope) -> [Self] {
        allCases.filter { $0.supports(scope) }
    }
}
