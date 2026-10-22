import Foundation

/// Concrete write bounds for new writing. This policy never decides whether a
/// scene is finished or whether the author's stopping event occurred.
nonisolated enum CreativeWritingScopePolicy {
    static let maximumStopAtUTF16 = 2_000

    static func range(for kind: CreativeWritingGoal.Kind, in text: String) throws -> NSRange {
        guard kind != .insertion else {
            throw WorkbenchError.message("在这里试一笔需要正文中的插入位置。")
        }
        let range = CreativeTextRange(location: text.utf16.count, length: 0)
        try validate(goal: .init(kind: kind), range: range, text: text)
        return range.nsRange
    }

    /// An in-place stroke goes after the caret's paragraph, so it never splits
    /// a line the author is still writing. At the document end it becomes an
    /// ordinary insertion point too; the author chose this place, not "the end".
    static func insertionRange(after caret: Int, in text: String) throws -> NSRange {
        let value = text as NSString
        guard caret != NSNotFound, caret >= 0, caret <= value.length else {
            throw WorkbenchError.message("光标位置已变化，请回到正文重新放置光标。")
        }
        let location: Int
        if caret == value.length {
            location = value.length
        } else {
            let line = value.lineRange(for: NSRange(location: caret, length: 0))
            // An empty line is where the author already made room.
            let isBlankLine = value.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            location = isBlankLine ? line.location : NSMaxRange(line)
        }
        let range = CreativeTextRange(location: location, length: 0)
        try validate(goal: .init(kind: .insertion), range: range, text: text)
        return range.nsRange
    }

    static func validate(goal: CreativeWritingGoal, range: CreativeTextRange, text: String) throws {
        let isBlank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        switch goal.kind {
        case .beginning, .continuation:
            guard range.location == text.utf16.count, range.length == 0 else {
                throw WorkbenchError.message("新写只能追加到当前正文末尾；修改原文请另开一轮改稿。")
            }
            if goal.kind == .beginning {
                guard isBlank else {
                    throw WorkbenchError.message("正文已经有内容，请使用接着写；从想法起戏不会覆盖现有正文。")
                }
            } else {
                guard !isBlank else {
                    throw WorkbenchError.message("正文还是空白，请先从一个想法起戏。")
                }
            }
        case .insertion:
            let value = text as NSString
            guard range.length == 0, range.location >= 0, range.location <= value.length,
                  range.location == 0 || range.location == value.length
                    || value.character(at: range.location - 1) == 0x0A else {
                throw WorkbenchError.message("试一笔只能插在两段之间，不会拆开一行正文。")
            }
            guard !isBlank else {
                throw WorkbenchError.message("正文还是空白，请先从一个想法起戏。")
            }
        }
        if goal.reach == .bridge {
            // 首尾帧 joins what the author wrote on both sides of the caret.
            let value = text as NSString
            let after = value.substring(from: min(value.length, range.location))
            guard !after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkbenchError.message("首尾帧要把光标放在你写好的开头和结尾之间；光标后面还没有结尾。")
            }
        }
        guard (goal.stopAt?.utf16.count ?? 0) <= maximumStopAtUTF16 else {
            throw WorkbenchError.message("请用 2,000 字符以内描述这次想写到的事件。")
        }
        _ = try CreativeRevisionPolicy.validatedRange(range, in: text)
    }
}
