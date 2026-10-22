import AppKit
import Testing
@testable import StoryMentor

@MainActor
struct LibraryObjectCommitRegressionTests {
    @Test func unchangedNewFootnoteStillWrapsASelectionContainingOneExistingLink() throws {
        let source = "说明 [已有链接](https://example.com)"
        let editor = CommitEditorHarness(source)
        defer { editor.close() }
        editor.view.setSelectedRange(NSRange(location: 0, length: (source as NSString).length))
        editor.session.requestObject(.footnote)
        let request = try #require(editor.session.objectRequest)
        #expect(request.object.kind == .footnote)
        #expect(request.object.label == source)
        editor.perform { #expect(editor.session.completeObject(request, draft: request.object)) }
        let objects = LibraryTextObject.objects(in: editor.view.string)
        #expect(objects.count == 1)
        #expect(objects.first?.kind == .footnote)
        #expect(objects.first?.label == source)
        #expect(editor.view.string != source)
        editor.undo.undo()
        #expect(editor.view.string == source)
    }

    @Test(arguments: ["[[人物]]", "[^不是脚注]", "名字😀 [括号] \\路径"])
    func removingALinkKeepsLiteralLabelSyntaxAsText(label: String) throws {
        let source = LibraryTextObject(kind: .link, label: label, destination: "https://example.com").markdown
        let editor = CommitEditorHarness(source)
        defer { editor.close() }
        let original = try #require(LibraryTextObject.objects(in: source).first)
        editor.session.editObject(original)
        let request = try #require(editor.session.objectRequest)
        editor.perform { #expect(editor.session.completeObject(request, draft: nil, keepingLabel: true)) }
        #expect(MarkdownXL.plainInline(editor.view.string) == label)
        #expect(LibraryTextObject.objects(in: editor.view.string).isEmpty)
        editor.undo.undo()
        #expect(editor.view.string == source)
    }

    @Test func cancelledObjectRequestCannotCommitItsOldDraft() throws {
        let source = "[原链接](https://example.com)"
        let editor = CommitEditorHarness(source)
        defer { editor.close() }
        let object = try #require(LibraryTextObject.objects(in: source).first)
        editor.session.editObject(object)
        let request = try #require(editor.session.objectRequest)
        var draft = request.object
        draft.label = "迟到的修改"
        editor.session.objectRequest = nil
        #expect(!editor.session.completeObject(request, draft: draft))
        #expect(editor.view.string == source)
        #expect(!editor.undo.canUndo)
    }

    @Test func imagePickerRestoresTheDraftAndImportsOnlyOnCompletion() throws {
        let source = "![原说明](attachment:old)"
        let editor = CommitEditorHarness(source)
        defer { editor.close() }
        var imports = 0
        editor.view.onImport = { _, _ in imports += 1; return "![](attachment:new)" }
        editor.session.editObject(try #require(LibraryTextObject.objects(in: source).first))
        let request = try #require(editor.session.objectRequest)
        var draft = request.object
        draft.label = "选择文件前的中文修改"
        editor.session.objectRequest = nil // The native panel dismisses the popover.
        editor.session.resumeObjectImageSelection(request, draft: draft, url: URL(fileURLWithPath: "/tmp/测试.png"))
        let resumed = try #require(editor.session.objectRequest)
        #expect(resumed.object.label == draft.label)
        #expect(imports == 0)
        #expect(editor.view.string == source)
        editor.perform { #expect(editor.session.completeObject(resumed, draft: resumed.object)) }
        #expect(imports == 1)
        #expect(editor.view.string == "![选择文件前的中文修改](attachment:new)")
        editor.undo.undo()
        #expect(editor.view.string == source)
    }

    @Test func cancellingImagePickerKeepsUnsavedFieldsWithoutImporting() throws {
        let source = "![原说明](attachment:old)"
        let editor = CommitEditorHarness(source)
        defer { editor.close() }
        editor.view.onImport = { _, _ in Issue.record("Cancelling must not import an attachment"); return nil }
        editor.session.editObject(try #require(LibraryTextObject.objects(in: source).first))
        let request = try #require(editor.session.objectRequest)
        var draft = request.object
        draft.label = "取消选图前改过的说明"
        editor.session.objectRequest = nil
        editor.session.resumeObjectImageSelection(request, draft: draft, url: nil)
        let resumed = try #require(editor.session.objectRequest)
        #expect(resumed.object.label == draft.label)
        #expect(resumed.object.destination == "attachment:old")
        #expect(editor.view.string == source)
        editor.perform { #expect(editor.session.completeObject(resumed, draft: resumed.object)) }
        #expect(editor.view.string == "![取消选图前改过的说明](attachment:old)")
    }

    @Test func imagePickerCannotRestoreARequestAfterTheDocumentChanged() throws {
        let editor = CommitEditorHarness("![图](attachment:old)")
        defer { editor.close() }
        editor.session.editObject(try #require(LibraryTextObject.objects(in: editor.view.string).first))
        let request = try #require(editor.session.objectRequest)
        editor.session.objectRequest = nil
        editor.view.string = "其他文稿内容"
        editor.session.resumeObjectImageSelection(request, draft: request.object, url: URL(fileURLWithPath: "/tmp/图.png"))
        #expect(editor.session.objectRequest == nil)
        #expect(editor.session.pendingObjectImageURL == nil)
        #expect(editor.view.string == "其他文稿内容")
    }

    @Test(arguments: ["(fn)", "(img)", "(tbl)", "[中文链接]"])
    func typedObjectShortcutsOpenDraftsButPastedCodeDoesNot(shortcut: String) throws {
        let editor = CommitEditorHarness("")
        defer { editor.close() }
        editor.perform {
            for character in shortcut { editor.view.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0)) }
        }
        #expect(editor.session.objectRequest != nil)
        #expect(editor.view.string == shortcut)
        editor.session.objectRequest = nil
        let code = CommitEditorHarness("```\n")
        defer { code.close() }
        code.view.setSelectedRange(NSRange(location: 4, length: 0))
        code.perform {
            for character in shortcut { code.view.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0)) }
        }
        #expect(code.session.objectRequest == nil)
    }
}

@MainActor
private final class CommitEditorHarness {
    let view: LibraryTextView
    let coordinator: LibraryTextEditor.Coordinator
    let session: LibraryEditorSession
    let undo: UndoManager

    init(_ text: String) {
        session = LibraryEditorSession()
        let style = LibraryTextStyle(theme: .d26, isDark: false, fontName: "", fontSize: 15,
                                     lineHeight: 1.5, paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 70)
        let editor = LibraryTextEditor(segments: [.init(sheetID: UUID(), text: text)], style: style, isEditable: true,
                                      session: session, sync: LibraryEditorSync(), linkTitles: { _ in [] },
                                      onPublish: { _, _, _ in }, onFocus: {}, onOpenLink: { _ in })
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
