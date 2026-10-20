import SwiftUI

/// The writing-and-trying actions of the focused screenplay window. One key,
/// ⌘↩, always means the next natural step: open a stroke, send it, or keep
/// the trial on the page.
struct AuthoringActions {
    let canStroke: Bool
    let isComposing: Bool
    let isPreviewing: Bool
    let canKeep: Bool
    let canKeepOnlyHere: Bool
    let canTryAnother: Bool
    let primary: () -> Void
    let keepOnlyHere: () -> Void
    let tryAnother: () -> Void
    let dismiss: () -> Void
    let discuss: () -> Void
    let memory: () -> Void
}

private struct AuthoringActionsKey: FocusedValueKey {
    typealias Value = AuthoringActions
}

/// The same actions for the 资料 entry in front. When present they win: the
/// hidden 正文 keeps publishing its own while the 资料 page is up, and in 并排
/// the 资料 page publishes only while it holds the keyboard.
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

struct AuthoringCommands: Commands {
    @FocusedValue(\.authoringActions) private var paperActions
    @FocusedValue(\.materialActions) private var materialActions

    private var actions: AuthoringActions? { materialActions ?? paperActions }

    var body: some Commands {
        CommandMenu("创作") {
            Button(primaryTitle) { actions?.primary() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(actions.map { $0.isPreviewing ? !$0.canKeep : !$0.canStroke } ?? true)
            Button("只留光标处这一处") { actions?.keepOnlyHere() }
                .keyboardShortcut(.return, modifiers: [.command, .option])
                .disabled(actions?.canKeepOnlyHere != true)
            Button("再试一版") { actions?.tryAnother() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(actions?.canTryAnother != true)
            Button(actions?.isPreviewing == true ? "暂放试稿，回到正文" : "收起试一笔") { actions?.dismiss() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(actions.map { !$0.isPreviewing && !$0.isComposing } ?? true)
            Divider()
            Button("依据与讨论…") { actions?.discuss() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(actions == nil)
            Button("故事记忆…") { paperActions?.memory() }
                .disabled(paperActions == nil)
        }
    }

    private var primaryTitle: String {
        guard let actions else { return "试一笔…" }
        if actions.isPreviewing { return "留下这份试稿" }
        if actions.isComposing { return "发送这一笔" }
        return "试一笔…"
    }
}
