import AppKit
import SwiftUI

/// View and edit commands for the screenplay page and the asset catalog.
struct WorkspaceCommands: Commands {
    @FocusedValue(\.screenplayViewActions) private var script
    @FocusedValue(\.screenplayPlanningActions) private var planning
    @FocusedValue(\.screenplayBoardController) private var board

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button(board == nil ? "撤销" : "撤销节拍操作") {
                if let board { board.undo() } else { performEdit("undo:") }
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(board.map { !$0.canUndo } ?? false)
            Button(board == nil ? "重做" : "重做节拍操作") {
                if let board { board.redo() } else { performEdit("redo:") }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(board.map { !$0.canRedo } ?? false)
        }
        if script != nil || planning != nil { screenplayViewMenu }
        CommandGroup(replacing: .pasteboard) {
            Button("剪切") {
                if let board = boardTakingPasteboard, let id = boardCardID(board) { board.cutBeat(id) }
                else { performEdit("cut:") }
            }
            .keyboardShortcut("x", modifiers: .command)
            Button("复制") {
                if let board = boardTakingPasteboard, let id = boardCardID(board, includingMaterials: true) { board.copyBeat(id) }
                else { performEdit("copy:") }
            }
            .keyboardShortcut("c", modifiers: .command)
            Button("粘贴") {
                if let board = boardTakingPasteboard, board.canPasteBeat { board.pasteBeat() }
                else { performEdit("paste:") }
            }
            .keyboardShortcut("v", modifiers: .command)
            Button("全选") { performEdit("selectAll:") }
                .keyboardShortcut("a", modifiers: .command)
        }
    }

    @CommandsBuilder
    private var screenplayViewMenu: some Commands {
        CommandGroup(before: .toolbar) {
            ForEach(Array(ScreenplayPlanningMode.allCases.enumerated()), id: \.element.id) { index, mode in
                Button(mode.displayTitle + "视图") { planning?.setMode(mode) }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command, .option])
                    .disabled(planning == nil)
            }
            Menu("分屏") {
                ForEach(ScreenplaySplitAxis.allCases) { axis in
                    Button(axis.title) { planning?.setSplitAxis(axis) }
                }
            }
            .disabled(planning?.mode != .script)
            Button(planning?.overview == .scenes ? "关闭场景视图" : "场景视图") {
                planning?.setOverview(planning?.overview == .scenes ? .off : .scenes)
            }
            .disabled(planning?.mode != .script)
            Button(planning?.overview == .cards ? "关闭索引卡视图" : "索引卡视图") {
                planning?.setOverview(planning?.overview == .cards ? .off : .cards)
            }
            .disabled(planning?.mode != .script)
            Menu("打字机") {
                Toggle("启用", isOn: Binding(
                    get: { script?.typewriterEnabled ?? false },
                    set: { script?.setTypewriterEnabled($0) }
                ))
                Divider()
                ForEach(ScreenplayTypewriterMark.allCases) { mark in
                    Toggle(mark.title, isOn: Binding(
                        get: { script?.typewriterMark == mark },
                        set: { if $0 { script?.setTypewriterMark(mark) } }
                    ))
                }
                .disabled(script?.typewriterEnabled != true)
            }
            .disabled(script == nil)
            Toggle("结构线", isOn: Binding(
                get: { script?.structureLines ?? false },
                set: { script?.setStructureLines($0) }
            ))
            .disabled(script == nil)
            Toggle("专注模式", isOn: Binding(
                get: { script?.focusMode ?? false },
                set: { script?.setFocusMode($0) }
            ))
            .disabled(script == nil)
            Divider()
            Button("新建节拍…") { planning?.newBeat() }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(planning == nil)
            Button("删除节拍") {
                if let id = board?.selectedBeatID { board?.deleteBeat(id) }
            }
            .keyboardShortcut(.delete, modifiers: [])
            .disabled(board?.selectedBeatID == nil)
            Button(planning?.outlineHidden == true ? "显示大纲编辑器" : "隐藏大纲编辑器") {
                planning?.setOutlineHidden(planning?.outlineHidden != true)
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(planning?.mode != .plan)
            Divider()
            Button(script?.showsRuler == true ? "隐藏标尺" : "显示标尺") {
                script?.setShowsRuler(script?.showsRuler != true)
            }
            .disabled(script == nil)
            Toggle("显示不可见字符", isOn: Binding(
                get: { script?.showsInvisibles ?? false },
                set: { script?.setShowsInvisibles($0) }
            ))
            .keyboardShortcut("j", modifiers: .command)
            .disabled(script == nil)
        }
    }

    /// On the 节拍板 with no words being edited, cut, copy and paste act on
    /// cards, as on Final Draft's board.
    private var boardTakingPasteboard: ScreenplayPlanningController? {
        guard let board, planning?.mode == .plan else { return nil }
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView, !(text is ScreenplayPaperTextView) { return nil }
        return board
    }

    /// The picked card. A 资料 card is copied but never cut: pasted, it
    /// comes back as a plain card, and the entry would be gone.
    private func boardCardID(_ board: ScreenplayPlanningController, includingMaterials: Bool = false) -> UUID? {
        guard let id = board.selectedBeatID,
              board.plan.beats.contains(where: { $0.id == id && (includingMaterials || $0.templateArea == nil) }) else { return nil }
        return id
    }

    private func performEdit(_ selector: String) {
        WorkspaceEditCommandRouter.perform(
            selector: NSSelectorFromString(selector),
            firstResponder: NSApp.keyWindow?.firstResponder
        )
    }
}

/// Routes standard edit commands to the focused text view.
enum WorkspaceEditCommandRouter {
    static func perform(selector: Selector, firstResponder: NSResponder?) {
        if let textView = textView(in: firstResponder) {
            // The screenplay supplies its own undo manager through NSTextViewDelegate.
            // Undo actions are not NSTextView editing selectors; address that manager directly.
            if selector == NSSelectorFromString("undo:") {
                if let undo = textView.undoManager, undo.canUndo { undo.undo() }
                return
            }
            if selector == NSSelectorFromString("redo:") {
                if let undo = textView.undoManager, undo.canRedo { undo.redo() }
                return
            }
            _ = textView.tryToPerform(selector, with: nil)
            return
        }
        NSApp.sendAction(selector, to: nil, from: nil)
    }

    private static func textView(in responder: NSResponder?) -> NSTextView? {
        var current = responder
        while let value = current {
            if let textView = value as? NSTextView { return textView }
            current = value.nextResponder
        }
        return nil
    }
}
