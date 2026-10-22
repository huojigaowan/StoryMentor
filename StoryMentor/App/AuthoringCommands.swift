import SwiftUI

/// The keyboard's actions of the focused screenplay window. ⌘↩ means
/// 试一笔 / 发送 / 留下这份试稿; ⌘. 收起或暂放试稿; ⌥⌘I 打开或关闭依据与讨论/看一眼面板。
struct AuthoringActions {
    /// 看一眼 can be sent from here.
    var canGlance: Bool = false
    /// 试一笔 can be opened from here.
    var canStroke: Bool = false
    /// Stroke composer bar is active on the paper.
    var isComposing: Bool = false
    /// A trial is on the paper.
    let isPreviewing: Bool
    let canKeep: Bool
    let canKeepOnlyHere: Bool
    /// A look being sent, composer open, or a trial on the paper, for ⌘. to put away.
    let canDismiss: Bool
    /// Keeps the trial on the paper, sends stroke if composing, or opens 试一笔.
    let primary: () -> Void
    let keepOnlyHere: () -> Void
    let dismiss: () -> Void
    let togglePanel: () -> Void
}

private struct AuthoringActionsKey: FocusedValueKey {
    typealias Value = AuthoringActions
}

/// The same actions for the 资料 entry in front. When present they win: the
/// hidden 正文 keeps publishing its own while a 资料 entry is open beside the
/// 节拍板, and a 资料 paper beside 正文 publishes only while it holds the keyboard.
private struct MaterialActionsKey: FocusedValueKey {
    typealias Value = AuthoringActions
}

extension FocusedValues {
    var authoringActions: AuthoringActions? {
        get { self[AuthoringActionsKey.self] }
        set { self[AuthoringActionsKey.self] = newValue }
    }

    var materialActions: AuthoringActions? {
        get { self[MaterialActionsKey.self] }
        set { self[MaterialActionsKey.self] = newValue }
    }
}

// The page's toolbar and the 看一眼 panel own the visible actions.
// WritingKeyboardShortcuts keeps their keyboard equivalents without adding
// a second set of buttons to the macOS menu bar.
