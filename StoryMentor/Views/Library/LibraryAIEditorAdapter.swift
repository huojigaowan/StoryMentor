import AppKit

/// A transient capture from the live Markdown storage. It is never an editor
/// projection and is deliberately not persisted as part of a candidate.
nonisolated struct LibraryAIEditorSnapshot: Equatable, Sendable {
    let sheetID: UUID
    let text: String
    let contentHash: String
    let selection: CreativeTextRange

    init(sheetID: UUID, text: String, selection: CreativeTextRange) {
        self.sheetID = sheetID
        self.text = text
        self.contentHash = LockedBundleStore.hash(text)
        self.selection = selection
    }
}

/// The caller owns persistence of the LibrarySheet and its rollback. This
/// closure is synchronous; no intermediate editor text is published to peers.
@MainActor
struct LibraryAIEditorCommit {
    let snapshot: LibraryAIEditorSnapshot
    let range: CreativeTextRange
    let replacement: String
    let persist: (UUID, String) throws -> Void
}

extension LibraryEditorSession {
    func captureAIContext() throws -> LibraryAIEditorSnapshot {
        guard let aiCaptureHandler else {
            throw WorkbenchError.message("请先打开并选中一篇可编辑的文稿。")
        }
        return try aiCaptureHandler()
    }

    @discardableResult
    func applyAIReplacement(snapshot: LibraryAIEditorSnapshot, range: CreativeTextRange,
                            replacement: String,
                            persist: @escaping (UUID, String) throws -> Void) throws -> String {
        guard let aiCommitHandler else {
            throw WorkbenchError.message("原来的编辑器已关闭，请重新打开文稿后再核对试稿。")
        }
        return try aiCommitHandler(LibraryAIEditorCommit(snapshot: snapshot, range: range,
                                                        replacement: replacement, persist: persist))
    }
}

/// The model and the author may revise prose, but these actions do not edit
/// link targets, attachment addresses, footnotes or table structure.
nonisolated enum LibraryAIObjectPolicy {
    static func objects(text: String, range: CreativeTextRange) throws -> [LibraryTextObject] {
        let source = text as NSString
        try validateRange(range.nsRange, in: source)
        let found = LibraryTextObject.objects(in: source, range: range.nsRange)
        for object in found {
            if range.length == 0 {
                guard range.location <= object.range.location || range.location >= NSMaxRange(object.range) else {
                    throw WorkbenchError.message("光标在链接、图片、脚注或表格内，请把光标移到对象外再续写。")
                }
            } else if NSIntersectionRange(range.nsRange, object.range) != object.range {
                throw WorkbenchError.message("选区切开了链接、图片、脚注或表格，请选中完整对象或只选普通正文。")
            }
        }
        return range.length == 0 ? [] : found
    }

    static func validate(text: String, range: CreativeTextRange, replacement: String) throws {
        let source = text as NSString
        _ = try objects(text: text, range: range)
        guard !replacement.contains(MarkdownXL.sheetBreak) else {
            throw WorkbenchError.message("试稿不能加入文稿分隔符，正文没有改动。")
        }
        func fences(_ value: String) -> [String] {
            value.components(separatedBy: .newlines).filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        }

        // Include both neighboring lines. This also catches a generated '['
        // or backtick that would turn an unchanged neighboring object into text.
        var window = source.lineRange(for: range.nsRange)
        if window.location > 0 {
            window = NSUnionRange(window, source.lineRange(for: NSRange(location: window.location - 1, length: 0)))
        }
        if NSMaxRange(window) < source.length {
            window = NSUnionRange(window, source.lineRange(for: NSRange(location: NSMaxRange(window), length: 0)))
        }
        let before = LibraryTextObject.objects(in: source, range: window)
        let changed = source.replacingCharacters(in: range.nsRange, with: replacement) as NSString
        let changedWindow = NSRange(location: window.location,
            length: window.length - range.length + replacement.utf16.count)
        // Compare complete lines, not the selection alone: replacing X in
        // ``X with ` would otherwise open a fence and hide distant objects.
        guard fences(source.substring(with: window)) == fences(changed.substring(with: changedWindow)) else {
            throw WorkbenchError.message("试稿改变了代码块的边界，请保留原有标记后再采用。")
        }
        let after = LibraryTextObject.objects(in: changed, range: changedWindow)
        guard before.count == after.count,
              zip(before, after).allSatisfy({ pair in
                  pair.0.kind == pair.1.kind && pair.0.source.utf16.elementsEqual(pair.1.source.utf16)
              }) else {
            throw WorkbenchError.message("试稿改变或遗漏了链接、双链、图片、脚注或表格。请原样保留这些对象后再采用。")
        }
    }

    static func validateRange(_ range: NSRange, in text: NSString) throws {
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= text.length, range.length <= text.length - range.location else {
            throw WorkbenchError.message("试稿范围不在这篇文稿里，请重新选取正文。")
        }
        if range.length > 0 {
            guard text.rangeOfComposedCharacterSequences(for: range) == range else {
                throw WorkbenchError.message("选区切开了一个字符，请重新选择完整文字。")
            }
        } else if range.location < text.length {
            guard text.rangeOfComposedCharacterSequence(at: range.location).location == range.location else {
                throw WorkbenchError.message("光标切开了一个字符，请重新定位后再试。")
            }
        }
    }
}
