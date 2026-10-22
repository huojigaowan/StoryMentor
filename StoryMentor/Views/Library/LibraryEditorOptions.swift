import AppKit

/// 视图 › 固定滚动: where the line being written stays while typing.
enum LibraryFixedScrolling: String, CaseIterable, Identifiable {
    case off, top, middle, bottom, variable

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "关"
        case .top: "顶部"
        case .middle: "中间"
        case .bottom: "底部"
        case .variable: "可变"
        }
    }

    /// How far down the editor the line sits; 可变 keeps where it was
    /// when typing began.
    var fraction: CGFloat? {
        switch self {
        case .top: 0.25
        case .middle: 0.5
        case .bottom: 0.75
        case .off, .variable: nil
        }
    }

    var isOn: Bool { self != .off }
}

/// 视图 › 突出显示: the line behind the caret gets a band; the sentence or
/// the paragraph being written stays clear while the rest fades.
enum LibraryFocusHighlight: String, CaseIterable, Identifiable {
    case none, line, sentence, paragraph

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "无"
        case .line: "行"
        case .sentence: "句"
        case .paragraph: "段落"
        }
    }
}

/// How the editor shows the text without changing how it is set: none of
/// these lays the text out again.
struct LibraryEditorOptions: Equatable {
    var scrolling: LibraryFixedScrolling = .off
    var focus: LibraryFocusHighlight = .none
    /// 显示段落号: each paragraph's number in the margin, from 1 in each sheet.
    var paragraphNumbers = false
    /// 显示页面背景: the column on a page, the room around it a shade darker.
    var pageBackground = false
    /// 图片预览 › 全色; otherwise previews are grey, as Ulysses shows them.
    var imagesInFullColor = false
}
