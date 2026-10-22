import AppKit
import UniformTypeIdentifiers

extension LibraryEditorSession {
    func editObject(_ object: LibraryTextObject) {
        guard let textView, textView.isEditable, !textView.hasMarkedText() else { return }
        pendingObjectImageURL = nil
        objectRequest = ObjectRequest(object: object, document: textView.string,
                                      anchor: anchorRect(for: object.range, in: textView), editorID: ObjectIdentifier(textView))
    }

    func requestObject(_ kind: LibraryTextObject.Kind) {
        guard let textView, !textView.hasMarkedText() else { return }
        let selection = textView.selectedRange()
        if let existing = textView.textObject(at: selection.location, includingEnd: true),
           existing.kind == kind || (kind == .link && existing.kind == .wikiLink) {
            editObject(existing)
            return
        }
        let source = (textView.string as NSString).substring(with: selection)
        let object = LibraryTextObject(kind: kind, range: selection, source: source,
                                      label: kind == .table ? "" : source,
                                      rows: kind == .table ? [["", "", ""], ["", "", ""]] : [])
        editObject(object)
    }

    /// A popover never applies its old offset to text changed by another pane.
    /// Cancellation is simply dismissal; it has no document transaction.
    @discardableResult
    func completeObject(_ request: ObjectRequest, draft: LibraryTextObject?, keepingLabel: Bool = false) -> Bool {
        guard objectRequest?.id == request.id else { return false }
        adoptNow()
        guard let textView, textView.isEditable, !textView.hasMarkedText() else { return false }
        guard ObjectIdentifier(textView) == request.editorID, textView.string == request.document else {
            objectRequest = nil
            objectEditError = "这篇文稿已在其他位置修改。请重新打开对象后再编辑。"
            return false
        }
        let range = request.object.range
        guard range.location != NSNotFound, NSMaxRange(range) <= (request.document as NSString).length else { return false }
        var draft = draft
        if draft?.kind == .image, let url = pendingObjectImageURL, draft?.destination == url.absoluteString {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            board.writeObjects([url as NSURL])
            guard let markdown = textView.onImport?(board, range),
                  let imported = LibraryTextObject.objects(in: markdown as NSString).first(where: { $0.kind == .image }) else {
                objectEditError = "这张图片没有导入。请重新选择图片后再试。"
                return false
            }
            draft?.destination = imported.destination
        }
        var replacement = draft?.markdown ?? ""
        if keepingLabel {
            // Keep the label's source escapes and inline formatting. Writing
            // its decoded text could turn a literal [[name]] into a new link.
            let source = request.object.source as NSString
            let span = MarkdownXL.inlineSpans(in: source, range: NSRange(location: 0, length: source.length))
                .first { $0.kind == .link || $0.kind == .wikiLink }
            replacement = span.map { source.substring(with: $0.contentRange) }
                ?? LibraryTextObject.escapeInlineText(request.object.label)
        }
        // Unchanged objects retain their exact original spelling.
        let originalObjects = LibraryTextObject.objects(in: request.object.source as NSString)
        if let draft, let original = originalObjects.first, originalObjects.count == 1,
           draft.kind == original.kind, draft.label == original.label,
           draft.destination == original.destination, draft.rows == original.rows,
           draft.alignments == original.alignments,
           original.range == NSRange(location: 0, length: (request.object.source as NSString).length) {
            replacement = request.object.source
        }
        if draft?.kind == .table {
            let text = request.document as NSString
            func isNewline(_ unit: unichar) -> Bool { [0x0A, 0x0D, 0x2028, 0x2029].contains(unit) }
            if range.location > 0, !isNewline(text.character(at: range.location - 1)) {
                replacement = "\n" + replacement
            }
            if NSMaxRange(range) < text.length, !isNewline(text.character(at: NSMaxRange(range))) {
                replacement += "\n"
            }
        }
        if replacement != (request.document as NSString).substring(with: range) {
            textView.replaceObjectCharacters(in: range, with: replacement,
                                             action: keepingLabel ? "取消链接" : (draft == nil ? "删除对象" : "编辑\(request.object.kind.editorTitle)"))
        }
        objectRequest = nil
        pendingObjectImageURL = nil
        focus()
        return true
    }

    func chooseObjectImage(_ request: ObjectRequest, draft: LibraryTextObject) {
        guard let textView, textView.onImport != nil else { return }
        // A system file panel dismisses a transient SwiftUI popover. Keep its
        // draft explicitly, and reopen it after either Open or Cancel.
        objectRequest = nil
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { [weak self] result in
            let url = result == .OK ? panel.url : nil
            // Let AppKit tear down its modal window before asking SwiftUI to
            // present a popover again.
            DispatchQueue.main.async {
                self?.resumeObjectImageSelection(request, draft: draft, url: url)
            }
        }
    }

    func resumeObjectImageSelection(_ request: ObjectRequest, draft: LibraryTextObject, url: URL?) {
        guard textView.map(ObjectIdentifier.init) == request.editorID,
              textView?.string == request.document, objectRequest == nil else { return }
        var resumed = request
        resumed.object = draft
        if let url {
            pendingObjectImageURL = url
            resumed.object.destination = url.absoluteString
            if resumed.object.label.isEmpty { resumed.object.label = url.deletingPathExtension().lastPathComponent }
        }
        objectRequest = resumed
    }

    /// Only a typed closing character triggers a form. Pasting existing Markdown
    /// immediately projects objects without presenting a stack of popovers.
    func recognizeObjectInput(_ inserted: String) {
        guard inserted == ")" || inserted == "]", let textView, textView.isEditable,
              !textView.hasMarkedText(), objectRequest == nil else { return }
        let caret = textView.selectedRange()
        guard caret.length == 0 else { return }
        if caret.location > 0, textView.textObject(at: caret.location - 1) != nil { return }
        let text = textView.string as NSString
        let line = text.lineRange(for: caret)
        guard let block = textView.block(at: line.location), block.kind.hasInlineMarks else { return }
        let prefixRange = NSRange(location: line.location, length: caret.location - line.location)
        let prefix = text.substring(with: prefixRange)
        // An open inline code span owns its punctuation until it closes.
        if prefix.filter({ $0 == "`" }).count % 2 != 0 { return }
        if let comment = LibraryMarkupStore.shared.active.primary(.comment),
           (prefix.components(separatedBy: comment).count - 1) % 2 != 0 { return }
        if inserted == ")" {
            for (tag, kind) in [("(fn)", LibraryTextObject.Kind.footnote), ("(img)", .image), ("(tbl)", .table)]
            where prefix.hasSuffix(tag) {
                let range = NSRange(location: caret.location - tag.utf16.count, length: tag.utf16.count)
                guard range.location == 0 || text.character(at: range.location - 1) != 0x5C else { return }
                editObject(LibraryTextObject(kind: kind, range: range, source: tag,
                                             rows: kind == .table ? [["", "", ""], ["", "", ""]] : []))
                return
            }
        } else if let expression = try? NSRegularExpression(pattern: #"(?<![!\[\\])\[([^\[\]\n]+)\]$"#),
                  let match = expression.firstMatch(in: prefix, range: NSRange(location: 0, length: (prefix as NSString).length)) {
            let label = (prefix as NSString).substring(with: match.range(at: 1))
            guard !label.hasPrefix("^"), !label.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            if block.kind.isList && ["x", "X", " "].contains(label) { return }
            let range = NSRange(location: line.location + match.range.location, length: match.range.length)
            let spans = MarkdownXL.inlineSpans(in: text, range: prefixRange)
            guard !spans.contains(where: { ($0.kind == .code || $0.kind == .comment) && NSIntersectionRange($0.range, range).length > 0 }) else { return }
            editObject(LibraryTextObject(kind: .link, range: range, source: text.substring(with: range), label: label))
        }
    }
}
