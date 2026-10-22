import SwiftUI

/// Formatting and view actions exposed only while the screenplay editor owns
/// keyboard focus. File actions remain available through the scene-scoped
/// screenplay actions value.
private struct ScreenplayEditorActionsKey: FocusedValueKey {
    typealias Value = ScreenplayFocusedActions
}

private struct ScreenplayViewActionsKey: FocusedValueKey {
    typealias Value = ScreenplayViewActions
}

extension FocusedValues {
    var screenplayEditorActions: ScreenplayFocusedActions? {
        get { self[ScreenplayEditorActionsKey.self] }
        set { self[ScreenplayEditorActionsKey.self] = newValue }
    }

    var screenplayViewActions: ScreenplayViewActions? {
        get { self[ScreenplayViewActionsKey.self] }
        set { self[ScreenplayViewActionsKey.self] = newValue }
    }
}

struct ScreenplayViewActions {
    let zoom: Double
    let fitsWidth: Bool
    let showsRuler: Bool
    let showsInvisibles: Bool
    let setZoom: (Double) -> Void
    let setFitsWidth: (Bool) -> Void
    let setShowsRuler: (Bool) -> Void
    let setShowsInvisibles: (Bool) -> Void
    /// 主题: the paper and ink come from the 文库's theme.
    let themeID: String
    let setTheme: (String) -> Void
    let alwaysLightTheme: Bool
    let setAlwaysLightTheme: (Bool) -> Void
    /// 打字机：启用后打字时把打字位置保持在约三分之一处；标记为框、线或无。
    let typewriterEnabled: Bool
    let setTypewriterEnabled: (Bool) -> Void
    let typewriterMark: ScreenplayTypewriterMark
    let setTypewriterMark: (ScreenplayTypewriterMark) -> Void
    /// 结构线：段落标题在页边连成竖线，标出幕或段落的起止。
    let structureLines: Bool
    let setStructureLines: (Bool) -> Void
    /// 专注模式：全屏并收起工具栏、标尺和大纲编辑器，状态栏保留（与 Final Draft 一致）。
    let focusMode: Bool
    let setFocusMode: (Bool) -> Void
}
