import AppKit
import Foundation
import PDFKit
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct LibraryEditorExportTests {
    /// A text view whose edits land on an undo manager the test can read.
    private final class UndoHost: NSObject, NSTextViewDelegate {
        let undo = UndoManager()
        func undoManager(for view: NSTextView) -> UndoManager? { undo }
    }

    private func editor(_ text: String, selecting selection: NSRange) -> (NSTextView, UndoHost) {
        let host = UndoHost()
        host.undo.groupsByEvent = false
        let textView = LibraryTextView.make()
        textView.allowsUndo = true
        textView.delegate = host
        textView.string = text
        textView.setSelectedRange(selection)
        return (textView, host)
    }

    /// Applies `markup` as one undo group, as one menu command would.
    private func apply(_ markup: LibraryMarkup, to textView: NSTextView, host: UndoHost) {
        host.undo.beginUndoGrouping()
        LibraryMarkupEditor(textView: textView).apply(markup)
        host.undo.endUndoGrouping()
    }

    @Test func inlineMarksWrapUnwrapAndUndoInOneStep() {
        let (textView, host) = editor("她推开门", selecting: NSRange(location: 1, length: 2))
        apply(.strong, to: textView, host: host)
        #expect(textView.string == "她**推开**门")
        #expect(textView.selectedRange() == NSRange(location: 3, length: 2))
        #expect(host.undo.undoActionName == "粗体")

        apply(.strong, to: textView, host: host)
        #expect(textView.string == "她推开门")
        #expect(textView.selectedRange() == NSRange(location: 1, length: 2))

        host.undo.undo()
        #expect(textView.string == "她**推开**门")
        host.undo.undo()
        #expect(textView.string == "她推开门")

        textView.setSelectedRange(NSRange(location: 4, length: 0))
        apply(.comment, to: textView, host: host)
        #expect(textView.string == "她推开门++++")
        #expect(textView.selectedRange() == NSRange(location: 6, length: 0))
    }

    @Test func lineMarksReplaceEachOtherAndToggleOff() {
        let (textView, host) = editor("第一行\n第二行\n", selecting: NSRange(location: 0, length: 7))
        apply(.unorderedList, to: textView, host: host)
        #expect(textView.string == "- 第一行\n- 第二行\n")
        apply(.unorderedList, to: textView, host: host)
        #expect(textView.string == "第一行\n第二行\n")

        textView.string = "- 列表项"
        textView.setSelectedRange(NSRange(location: 3, length: 0))
        apply(.heading(2), to: textView, host: host)
        #expect(textView.string == "## 列表项")
        #expect(textView.selectedRange() == NSRange(location: 4, length: 0))
        apply(.raiseHeading, to: textView, host: host)
        #expect(textView.string == "# 列表项")
        apply(.lowerHeading, to: textView, host: host)
        apply(.lowerHeading, to: textView, host: host)
        #expect(textView.string == "### 列表项")

        textView.string = "正文"
        textView.setSelectedRange(NSRange(location: 2, length: 0))
        apply(.divider, to: textView, host: host)
        #expect(textView.string == "正文\n---\n")
    }

    @Test func clearingMarksKeepsWhatAReaderSees() {
        let (textView, host) = editor("## **粗**和::亮::", selecting: NSRange(location: 0, length: 14))
        apply(.clear, to: textView, host: host)
        #expect(textView.string == "粗和亮")
        #expect(host.undo.undoActionName == "清除标记")
    }

    @Test func leavingInTheMiddleOfAPinyinCompositionWritesWhatIsCommitted() {
        var published: [String] = []
        let style = LibraryTextStyle(theme: EditorTheme.d26, isDark: false, fontName: "", fontSize: 15,
                                     lineHeight: 1.5, paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 70)
        let editor = LibraryTextEditor(
            segments: [LibraryTextEditor.Segment(sheetID: UUID(), text: "雨夜")], style: style, isEditable: true,
            session: LibraryEditorSession(), sync: LibraryEditorSync(),
            linkTitles: { _ in [] }, onPublish: { _, text, _ in published.append(text) }, onFocus: {},
            onOpenLink: { _ in })
        let coordinator = LibraryTextEditor.Coordinator(editor)
        let textView = LibraryTextView.make()
        coordinator.attach(textView)
        textView.string = "雨夜来了"
        textView.setSelectedRange(NSRange(location: 4, length: 0))
        textView.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(textView.hasMarkedText())

        coordinator.publishNow()
        #expect(published.isEmpty)
        coordinator.publishNow(force: true)
        #expect(published == ["雨夜来了"])
        #expect(textView.hasMarkedText())
    }

    /// Typing beside a mark stays full sized. A link stays its words: moving
    /// across it leaves its address in the source, hidden, never expanded.
    @Test func objectsKeepAddressesOutOfTheTextAndTypingBesideAMarkIsPlain() async throws {
        let style = LibraryTextStyle(theme: EditorTheme.d26, isDark: false, fontName: "", fontSize: 15,
                                     lineHeight: 1.5, paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 70)
        let text = "雨 ==夜== 见\n[信](https://example.com)"
        let editor = LibraryTextEditor(
            segments: [LibraryTextEditor.Segment(sheetID: UUID(), text: text)], style: style, isEditable: true,
            session: LibraryEditorSession(), sync: LibraryEditorSync(),
            linkTitles: { _ in [] }, onPublish: { _, _, _ in }, onFocus: {}, onOpenLink: { _ in })
        let coordinator = LibraryTextEditor.Coordinator(editor)
        let textView = LibraryTextView.make()
        textView.string = text
        coordinator.attach(textView)
        let storage = try #require(textView.textStorage)
        let string = text as NSString
        func size(_ location: Int) -> CGFloat {
            (storage.attribute(.font, at: location, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
        }

        textView.setSelectedRange(NSRange(location: NSMaxRange(string.range(of: "夜==")), length: 0))
        #expect((textView.typingAttributes[.font] as? NSFont)?.pointSize == 15)
        #expect(textView.typingAttributes[.libraryMarkTyping] == nil)

        let address = string.range(of: "(https://example.com)")
        #expect(size(address.location) < 0.1)
        textView.setSelectedRange(NSRange(location: string.range(of: "信").location, length: 0))
        try await Task.sleep(for: .milliseconds(100))
        #expect(size(address.location) < 0.1)
        let line = string.lineRange(for: address)
        #expect(textView.objectRenderer?.projectedParagraph(in: storage, range: line) == nil)
        #expect(storage.attribute(.foregroundColor, at: address.location, effectiveRange: nil) as? NSColor == .clear)
        #expect(storage.string == text)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(100))
        #expect(size(address.location) < 0.1)
        withExtendedLifetime(coordinator) {}
    }

    /// Closing a pane's last tab takes the pane away whole: a pane is never
    /// left empty, even for the moment its view may still be drawn.
    @Test func closingAPanesLastTabTakesThePaneAwayWhole() throws {
        let layout = LibraryPaneLayout(content: .sheets([UUID()]))
        let second = layout.split(layout.activeGroup, axis: .horizontal)
        let pane = try #require(layout.group(of: second))
        #expect(layout.groups.count == 2)
        layout.close(second)
        #expect(layout.groups.count == 1)
        #expect(pane.tabs.count == 1)
        #expect(pane.selected.id == second.id)

        // The last pane's last tab: an empty tab takes its place.
        let only = layout.activeTab
        layout.close(only)
        #expect(layout.groups.count == 1)
        #expect(layout.activeGroup.tabs.count == 1)
        #expect(layout.activeTab.id != only.id && layout.activeTab.content == .empty)

        // A pane's only tab dragged onto another pane: that pane goes too.
        let third = layout.split(layout.activeGroup, axis: .vertical, content: .sheets([UUID()]))
        let source = try #require(layout.group(of: third))
        layout.move(third, to: layout.groups[0])
        #expect(layout.groups.count == 1)
        #expect(layout.groups[0].tabs.contains { $0.id == third.id })
        #expect(source.tabs.count == 1)
    }

    @Test func counterLabelsReadAsUlyssesShowsThem() {
        let whole = TextStatistics(markdown: LibraryTextTests.ulyssesSample)
        let part = TextStatistics(markdown: "她推开书店的门")
        #expect(LibraryEditorPane.label(nil, total: whole, unit: .words) == "118 字")
        #expect(LibraryEditorPane.label(part, total: whole, unit: .words) == "7 / 118 字")
        #expect(LibraryEditorPane.label(nil, total: whole, unit: .averageReading) == "29 秒")
    }

    private static let chapter = """
    # 第一章 雨夜

    她推开**书店**的门。++这里以后再改。++

    %% 整段提纲，不进成稿

    - 场景：街角书店
    1. 第一步
    > “你终于来了。”

    ---

    见 [官网](https://example.com) 与 [[林舟|那个人]]。#线索
    """

    @Test func textExportsLeaveCommentsOutAndKeepWhatAReaderSees() {
        let document = LibraryExport.Document(title: "雨夜", sheets: [Self.chapter, "# 第二章\n\n雨停了。\n"])
        let plain = LibraryExport.plainText(document)
        #expect(plain == """
        第一章 雨夜

        她推开书店的门。

        • 场景：街角书店
        1. 第一步
        “你终于来了。”

        * * *

        见 官网 与 那个人。#线索

        第二章

        雨停了。

        """)
        let markdown = LibraryExport.markdown(document)
        #expect(markdown.hasPrefix("# 第一章 雨夜"))
        // Markdown keeps the sheets as written, Markdown XL comments included.
        #expect(markdown.contains("++这里以后再改。++"))
        #expect(markdown.hasSuffix("雨停了。\n"))

        let html = LibraryExport.html(document)
        #expect(html.contains("<h1>第一章 雨夜</h1>"))
        #expect(html.contains("<p>她推开<strong>书店</strong>的门。</p>"))
        #expect(html.contains("<ul>\n<li>场景：街角书店</li>\n</ul>\n<ol>\n<li>第一步</li>\n</ol>"))
        #expect(html.contains("<blockquote><p>“你终于来了。”</p></blockquote>"))
        #expect(html.contains("<a href=\"https://example.com\">官网</a>"))
        #expect(!html.contains("以后再改"))
        #expect(!html.contains("整段提纲"))
        #expect(LibraryExport.fileName("雨夜/第一章: 草稿") == "雨夜-第一章- 草稿")
    }

    @Test func pagesAreRealPDFAndWord() throws {
        let document = LibraryExport.Document(title: "雨夜", sheets: [Self.chapter, "# 第二章\n\n雨停了。"])
        var style = LibraryExportStyle.swissKnife
        style.sheetBreak = .page
        let pdfData = try LibraryExport.data(document, format: .pdf, options: .init(style: style, paper: .a4))
        let pdf = try #require(PDFDocument(data: pdfData))
        #expect(pdf.pageCount == 2)
        let firstPage = pdf.page(at: 0)?.string ?? ""
        #expect(firstPage.contains("书店"))
        #expect(!firstPage.contains("**"))
        #expect(!firstPage.contains("以后再改"))
        // Searching and copying read Chinese as written, not as radicals (⾬).
        #expect(pdf.page(at: 1)?.string?.contains("雨停了") == true)
        let bounds = try #require(pdf.page(at: 0)?.bounds(for: .mediaBox))
        #expect(abs(bounds.width - LibraryPaper.a4.width) < 1)

        style.sheetBreak = .space
        #expect(PDFDocument(data: LibraryExport.pdf(document, style: style, paper: .a4).data)?.pageCount == 1)

        let docx = try LibraryExport.data(document, format: .docx, options: .init(style: style, paper: .a4))
        #expect(docx.starts(with: Data("PK".utf8)))
        let reread = try NSAttributedString(data: docx, options: [.documentType: NSAttributedString.DocumentType.officeOpenXML],
                                            documentAttributes: nil)
        #expect(reread.string.contains("她推开书店的门。"))
        #expect(!reread.string.contains("以后再改"))
    }

    @Test func sheetListShowsGroupsAndFilters() throws {
        let container = try LibraryStore.makeContainer(inMemory: true)
        let context = container.mainContext
        let novel = LibraryStore.createProject(title: "雨夜", in: context)
        let partOne = LibraryStore.createGroup(title: "第一部", in: novel, in: context)
        let partTwo = LibraryStore.createGroup(title: "第二部", in: novel, in: context)
        LibraryStore.createSheet(in: novel, text: "# 序章", in: context)
        LibraryStore.createSheet(in: partOne, text: "# 第一章\n\n雨落在招牌上。", in: context)
        let tagged = LibraryStore.createSheet(in: partTwo, text: "# 第二章\n\n来信 #线索", in: context)
        tagged.isFavorite = true
        let groups = LibraryStore.groups(in: context)
        let sheets = LibraryStore.sheets(in: context)

        let whole = LibraryListContent(selection: .group(novel.id), groups: groups, sheets: sheets, query: "",
                                       scope: .anywhere, keywords: [], in: context)
        #expect(whole.title == "2 个组")
        #expect(whole.sections.map(\.title) == ["雨夜", "第一部", "第二部"])
        #expect(whole.sheetCount == 3)
        #expect(whole.canReorder)

        let found = LibraryListContent(selection: .group(novel.id), groups: groups, sheets: sheets, query: "招牌",
                                       scope: .anywhere, keywords: [], in: context)
        #expect(found.sections.flatMap(\.sheets).map(\.title) == ["第一章"])
        #expect(!found.canReorder)
        let byTitle = LibraryListContent(selection: .group(novel.id), groups: groups, sheets: sheets, query: "招牌",
                                         scope: .title, keywords: [], in: context)
        #expect(byTitle.isEmpty)
        let byKeyword = LibraryListContent(selection: .group(novel.id), groups: groups, sheets: sheets, query: "",
                                           scope: .anywhere, keywords: ["线索"], in: context)
        #expect(byKeyword.sections.flatMap(\.sheets).map(\.id) == [tagged.id])

        let favorites = LibraryListContent(selection: .favorites, groups: groups, sheets: sheets, query: "",
                                           scope: .anywhere, keywords: [], in: context)
        #expect(favorites.sections.flatMap(\.sheets).map(\.id) == [tagged.id])
        let keyword = LibraryListContent(selection: .keyword("线索"), groups: groups, sheets: sheets, query: "",
                                         scope: .anywhere, keywords: [], in: context)
        #expect(keyword.title == "#线索")
        #expect(keyword.sheetCount == 1)
    }
}
