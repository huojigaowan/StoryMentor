import AppKit
import Testing
@testable import StoryMentor

/// These use the editor's real TextKit 2 view, coordinator, source storage,
/// input-client methods and undo manager. Marked text simulates the native
/// input protocol; it does not claim to drive a particular installed IME.
@MainActor
@Suite(.serialized)
struct LibraryObjectEditingTests {
    @Test func displayProjectionKeepsChineseEmojiAndAllSourceOffsetsIntact() throws {
        let source = "中文😀 [官网😀](https://example.com) [^中文脚注😀] ![雨夜](attachment:sample) [[人物|林舟]]\n"
            + "| 人物 | 地点 |\n| --- | :---: |\n| 林舟😀 | 旧站 |\n结尾"
        let host = ObjectEditorHarness(source)
        defer { host.close() }
        let storage = try #require(host.view.textStorage)
        let renderer = try #require(host.view.objectRenderer)
        var cursor = 0
        var attachmentCount = 0
        var projectedCount = 0
        var gridRows = 0
        while cursor < storage.length {
            let range = storage.mutableString.paragraphRange(for: NSRange(location: cursor, length: 0))
            if let projected = renderer.projectedParagraph(in: storage, range: range) {
                #expect(projected.length == range.length)
                // Only the footnote and the image are chips; the rest stays text.
                #expect(!projected.string.contains("中文脚注"))
                #expect(!projected.string.contains("attachment:sample"))
                projected.enumerateAttribute(.attachment, in: NSRange(location: 0, length: projected.length)) { value, range, _ in
                    guard let attachment = value as? NSTextAttachment else { return }
                    attachmentCount += 1
                    #expect(range.length == 1)
                    #expect(attachment.image != nil)
                    #expect(attachment.bounds.width > 0)
                    #expect(attachment.bounds.height > 0)
                    #expect(projected.attribute(.libraryObjectRange, at: range.location, effectiveRange: nil) is NSValue)
                }
                if projected.attribute(.libraryTableGrid, at: 0, effectiveRange: nil) != nil { gridRows += 1 }
                projectedCount += 1
            }
            cursor = NSMaxRange(range)
        }
        #expect(attachmentCount == 2) // The footnote and the image.
        #expect(projectedCount == 4) // The first line and the table's three rows.
        #expect(gridRows == 2) // The delimiter row folds away.
        #expect(storage.string == source)
        #expect(!storage.string.contains("\u{FFFC}"))
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            #expect(value == nil)
        }

        let manager = try #require(host.view.textLayoutManager)
        let content = try #require(manager.textContentManager)
        manager.ensureLayout(for: content.documentRange)
        var fragments = 0
        manager.enumerateTextLayoutFragments(from: content.documentRange.location, options: [.ensuresLayout]) { fragment in
            #expect(fragment.layoutFragmentFrame.height.isFinite)
            fragments += 1
            return true
        }
        #expect(fragments >= 5)
        #expect(host.view.string == source)
        #expect(!host.undo.canUndo)
    }

    @Test func imagePreviewIsAnAttachmentWithoutChangingItsStoredAddress() throws {
        let image = NSImage(size: NSSize(width: 8, height: 4))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 4).fill()
        image.unlockFocus()
        let data = try #require(image.tiffRepresentation)
        let attachments = LibraryAttachmentSource(imageData: { $0 == "attachment:preview" ? data : nil },
                                                   importItems: { _, _ in nil }, linkToSheet: { _ in nil })
        let source = "![中文说明](attachment:preview)"
        let host = ObjectEditorHarness(source, attachments: attachments)
        defer { host.close() }
        let storage = try #require(host.view.textStorage)
        let projected = try #require(host.view.objectRenderer?.projectedParagraph(in: storage,
                                    range: NSRange(location: 0, length: storage.length)))
        let attachment = try #require(projected.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
        #expect(attachment.bounds.width > attachment.bounds.height)
        #expect(attachment.bounds.height >= 30)
        #expect(storage.string == source)
    }

    @Test(arguments: ["![照片](attachment:sample)", "[^第一行中文<br>第二行😀]"])
    func partialSelectionExpandsToWholeObjectAndReplacementUndoes(markdown: String) throws {
        let source = "前\n" + markdown + "\n后"
        let host = ObjectEditorHarness(source)
        defer { host.close() }
        let object = try #require(LibraryTextObject.objects(in: source).first)
        host.view.setSelectedRange(NSRange(location: object.range.location + 2, length: 1))
        #expect(host.view.selectedRange() == object.range)
        host.perform { host.view.insertText("新中文😀", replacementRange: host.view.selectedRange()) }
        #expect(host.view.string == "前\n新中文😀\n后")
        host.undo.undo()
        #expect(host.view.string == source)
        host.undo.redo()
        #expect(host.view.string == "前\n新中文😀\n后")
    }

    @Test(arguments: [true, false])
    func backspaceAndForwardDeleteRemoveWholeObjectsWithUndoRedo(backward: Bool) throws {
        let source = "前[^完整中文脚注😀]后"
        let host = ObjectEditorHarness(source)
        defer { host.close() }
        let object = try #require(LibraryTextObject.objects(in: source).first)
        host.view.setSelectedRange(NSRange(location: backward ? NSMaxRange(object.range) : object.range.location, length: 0))
        host.perform {
            if backward { host.view.deleteBackward(nil) }
            else { host.view.deleteForward(nil) }
        }
        #expect(host.view.string == "前后")
        #expect(host.undo.undoActionName == "删除对象")
        host.undo.undo()
        #expect(host.view.string == source)
        host.undo.redo()
        #expect(host.view.string == "前后")
    }

    @Test func markedTextStaysVisibleUntilChineseCommitAndDoesNotOpenAnObject() throws {
        let host = ObjectEditorHarness("起 ")
        defer { host.close() }
        host.view.setSelectedRange(NSRange(location: 2, length: 0))
        host.perform {
            let candidate = "[^拼音候选😀]"
            host.view.setMarkedText(candidate, selectedRange: NSRange(location: (candidate as NSString).length, length: 0),
                                    replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(host.view.hasMarkedText())
            #expect(host.view.string == "起 " + candidate)
            let storage = host.view.textStorage!
            let projected = host.view.objectRenderer?.projectedParagraph(in: storage,
                                                range: NSRange(location: 0, length: storage.length))
            #expect(projected == nil)
            host.session.recognizeObjectInput("]")
            #expect(host.session.objectRequest == nil)
            host.view.insertText("中文😀", replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        #expect(!host.view.hasMarkedText())
        #expect(host.view.string == "起 中文😀")
        #expect(host.session.objectRequest == nil)
        host.undo.undo()
        #expect(host.view.string == "起 ")
        host.undo.redo()
        #expect(host.view.string == "起 中文😀")
    }

    @Test func chineseCompositionBesideAnObjectPreservesTheObjectAndTypingSize() throws {
        let source = "[官网](https://example.com)"
        let host = ObjectEditorHarness(source)
        defer { host.close() }
        host.view.setSelectedRange(NSRange(location: (source as NSString).length, length: 0))
        host.perform {
            host.view.setMarkedText("zhongwen", selectedRange: NSRange(location: 8, length: 0),
                                    replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(host.view.hasMarkedText())
            host.view.insertText("中文", replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        #expect(host.view.string == source + "中文")
        #expect(LibraryTextObject.objects(in: host.view.string).map(\.source) == [source])
        #expect((host.view.typingAttributes[.font] as? NSFont)?.pointSize == 15)
        #expect(host.view.typingAttributes[.attachment] == nil)
    }

    @Test func copyingOffersReadableTextAndPastingInsideTheEditorPreservesObjects() throws {
        let source = "[官网😀](https://example.com) [^中文脚注] ![雨夜](attachment:sample) [[人物|林舟]]\n"
            + "| 人物 | 地点 |\n| --- | --- |\n| 林舟 | 旧站 |"
        let origin = ObjectEditorHarness(source)
        let destination = ObjectEditorHarness("")
        defer { origin.close(); destination.close() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        origin.view.setSelectedRange(NSRange(location: 0, length: (source as NSString).length))
        #expect(origin.view.copyTextObjects(to: board))
        #expect(board.string(forType: .string) == "官网😀 〔脚注：中文脚注〕 〔图片：雨夜〕 林舟\n人物\t地点\n林舟\t旧站")
        #expect(board.data(forType: LibraryTextView.objectPasteboardType) != nil)
        destination.perform {
            #expect(destination.view.readSelection(from: board, type: LibraryTextView.objectPasteboardType))
        }
        #expect(destination.view.string == source)
        #expect(LibraryTextObject.objects(in: destination.view.string).count == 5)
        destination.undo.undo()
        #expect(destination.view.string.isEmpty)
        destination.undo.redo()
        #expect(destination.view.string == source)
    }

    /// What Gemini's page puts on the pasteboard: HTML beside Markdown whose
    /// rows are broken. A plain ⌘V must still give whole table rows.
    @Test func pastingABrokenChatTableMendsItsRows() {
        let host = ObjectEditorHarness("")
        defer { host.close() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.declareTypes([.html, .string], owner: nil)
        board.setString("<table><tr><th>维度</th><th>要点</th></tr><tr><td>专注</td><td>集中。</td></tr></table>", forType: .html)
        board.setString("| 维度 | 要点 |\n| --- | --- |\n| 专注 | 集中。\n\n |\n|  | 放松。\n\n |\n", forType: .string)
        host.perform { #expect(host.view.readSelection(from: board)) }
        #expect(host.view.string == "| 维度 | 要点 |\n| --- | --- |\n| 专注 | 集中。 |\n|  | 放松。 |\n")
        host.undo.undo()
        #expect(host.view.string.isEmpty)
    }

    @Test func copyWithNoSelectionAtAnObjectLeavesThePasteboardUntouched() {
        let host = ObjectEditorHarness("[官网](https://example.com)")
        defer { host.close() }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("原有剪贴板中文", forType: .string)
        host.view.setSelectedRange(NSRange(location: 0, length: 0))
        // NSTextView.copy invokes this hook even for an empty selection.
        #expect(!host.view.writeSelection(to: board, types: [.string]))
        #expect(board.string(forType: .string) == "原有剪贴板中文")
        #expect(board.data(forType: LibraryTextView.objectPasteboardType) == nil)
    }

    @Test(arguments: ["[旧链接](https://old.example)", "![旧图片](attachment:old)", "[^旧脚注]",
                       "| 人物 | 地点 |\n| --- | --- |\n| 林舟 | 旧站 |"])
    func existingObjectPropertiesUpdateInOneUndoTransaction(markdown: String) throws {
        let source = "前\n" + markdown + "\n后"
        let host = ObjectEditorHarness(source)
        defer { host.close() }
        let original = try #require(LibraryTextObject.objects(in: source).first)
        host.session.editObject(original)
        let request = try #require(host.session.objectRequest)
        var draft = request.object
        let expected: String
        switch draft.kind {
        case .link:
            draft.label = "中文链接😀"
            draft.destination = "https://new.example/中文"
            expected = "[中文链接😀](https://new.example/中文)"
        case .image:
            draft.label = "中文图片😀"
            draft.destination = "attachment:new"
            expected = "![中文图片😀](attachment:new)"
        case .footnote:
            draft.label = "中文脚注😀\n第二行"
            expected = "[^中文脚注😀<br>第二行]"
        case .table:
            draft.rows[1][1] = "中文站台😀"
            draft.rows.append(["新人物", "新地点"])
            expected = "| 人物 | 地点 |\n| --- | --- |\n| 林舟 | 中文站台😀 |\n| 新人物 | 新地点 |"
        case .wikiLink:
            Issue.record("Unexpected fixture")
            return
        }
        #expect(host.view.string == source)
        host.perform { #expect(host.session.completeObject(request, draft: draft)) }
        #expect(host.view.string == "前\n" + expected + "\n后")
        #expect(host.session.objectRequest == nil)
        host.undo.undo()
        #expect(host.view.string == source)
        host.undo.redo()
        #expect(host.view.string == "前\n" + expected + "\n后")
    }

    @Test func unchangedPropertiesDoNotNormalizeSourceOrCreateUndoWork() throws {
        let source = "前 [文字](  https://example.com  ) 后"
        let host = ObjectEditorHarness(source)
        defer { host.close() }
        let object = try #require(LibraryTextObject.objects(in: source).first)
        host.session.editObject(object)
        let request = try #require(host.session.objectRequest)
        #expect(host.session.completeObject(request, draft: request.object))
        #expect(host.view.string == source)
        #expect(!host.undo.canUndo)
    }

    @Test func staleObjectDraftCannotOverwriteNewerDocumentChanges() throws {
        let source = "前 [文字](https://example.com) 后"
        let host = ObjectEditorHarness(source)
        defer { host.close() }
        let object = try #require(LibraryTextObject.objects(in: source).first)
        host.session.editObject(object)
        let request = try #require(host.session.objectRequest)
        var draft = request.object
        draft.label = "过期修改"
        host.perform {
            host.view.insertText("新内容", replacementRange: NSRange(location: (source as NSString).length, length: 0))
        }
        #expect(!host.session.completeObject(request, draft: draft))
        #expect(host.view.string == source + "新内容")
        #expect(host.session.objectRequest == nil)
        #expect(host.session.objectEditError != nil)
        host.undo.undo()
        #expect(host.view.string == source)
    }

    @Test func finishingAnObjectFirstAdoptsPendingChangesFromAnotherPane() throws {
        let source = "前 [文字](https://example.com) 后"
        let sync = LibraryEditorSync()
        let sheetID = UUID()
        let origin = ObjectEditorHarness(source, sheetID: sheetID, sync: sync)
        let otherPane = ObjectEditorHarness(source, sheetID: sheetID, sync: sync)
        defer { origin.close(); otherPane.close() }
        let object = try #require(LibraryTextObject.objects(in: source).first)
        origin.session.editObject(object)
        let request = try #require(origin.session.objectRequest)
        var draft = request.object
        draft.label = "旧窗格的修改"
        otherPane.perform {
            otherPane.view.insertText("另一窗格的新内容", replacementRange: NSRange(location: (source as NSString).length, length: 0))
        }
        otherPane.coordinator.publishNow(force: true)
        // No SwiftUI update has yet delivered the new sync serial to origin.
        #expect(origin.view.string == source)
        #expect(!origin.session.completeObject(request, draft: draft))
        #expect(origin.view.string == source + "另一窗格的新内容")
        #expect(otherPane.view.string == source + "另一窗格的新内容")
        #expect(origin.session.objectEditError != nil)
    }

    @Test func switchingToADifferentEditorWithIdenticalTextRejectsTheOldDraft() throws {
        let source = "[重复文稿的链接](https://example.com)"
        let session = LibraryEditorSession()
        let origin = ObjectEditorHarness(source, session: session)
        let object = try #require(LibraryTextObject.objects(in: source).first)
        session.editObject(object)
        let request = try #require(session.objectRequest)
        // A tab reuses its session when it opens another sheet.
        let destination = ObjectEditorHarness(source, session: session)
        defer { origin.close(); destination.close() }
        var draft = request.object
        draft.label = "只属于原文稿的修改"
        #expect(!session.completeObject(request, draft: draft))
        #expect(origin.view.string == source)
        #expect(destination.view.string == source)
        #expect(!destination.undo.canUndo)
    }

    @Test func insertingATableBetweenEmojiKeepsBothSurrogatePairsIntact() throws {
        let host = ObjectEditorHarness("😀😃")
        defer { host.close() }
        host.view.setSelectedRange(NSRange(location: 2, length: 0))
        host.session.requestObject(.table)
        let request = try #require(host.session.objectRequest)
        var draft = request.object
        draft.rows = [["人物", "地点"], ["林舟", "旧站"]]
        host.perform { #expect(host.session.completeObject(request, draft: draft)) }
        #expect(host.view.string == "😀\n| 人物 | 地点 |\n| --- | --- |\n| 林舟 | 旧站 |\n😃")
        host.undo.undo()
        #expect(host.view.string == "😀😃")
    }
}

@MainActor
private final class ObjectEditorHarness {
    let view: LibraryTextView
    let coordinator: LibraryTextEditor.Coordinator
    let session: LibraryEditorSession
    let undo: UndoManager

    init(_ text: String, attachments: LibraryAttachmentSource = .none,
         sheetID: UUID = UUID(), sync: LibraryEditorSync = LibraryEditorSync(),
         session: LibraryEditorSession = LibraryEditorSession()) {
        self.session = session
        session.sheetIDs = [sheetID]
        let style = LibraryTextStyle(theme: .d26, isDark: false, fontName: "", fontSize: 15,
                                     lineHeight: 1.5, paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 70)
        let editor = LibraryTextEditor(segments: [.init(sheetID: sheetID, text: text)], style: style, isEditable: true,
                                      session: session, sync: sync, attachments: attachments,
                                      linkTitles: { _ in [] }, onPublish: { _, _, _ in }, onFocus: {}, onOpenLink: { _ in })
        coordinator = LibraryTextEditor.Coordinator(editor)
        view = LibraryTextView.make()
        view.isRichText = false
        view.isEditable = true
        view.isSelectable = true
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.string = text
        coordinator.attach(view)
        undo = coordinator.undoManager(for: view)!
        undo.groupsByEvent = false
        undo.removeAllActions()
    }

    func perform(_ action: () -> Void) {
        undo.beginUndoGrouping()
        action()
        undo.endUndoGrouping()
    }

    func close() { coordinator.close() }
}
