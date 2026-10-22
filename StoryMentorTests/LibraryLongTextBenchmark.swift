import AppKit
import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// 几百万字: what opening, typing and browsing a very long sheet costs.
/// Prints timings; runs only with `TEST_RUNNER_STORYMENTOR_BENCHMARK=1`
/// passed to xcodebuild.
@MainActor
struct LibraryLongTextBenchmark {
    nonisolated static let enabled = ProcessInfo.processInfo.environment["STORYMENTOR_BENCHMARK"] == "1"

    /// About `characters` of a novel: chapters of paragraphs with a few marks.
    static func novel(characters: Int, fence: Bool = false) -> String {
        let paragraph = String(repeating: "雨落在书店的招牌上，她推开门，听见风铃响了一声。", count: 8)
        let marked = "她把**那封信**放回抽屉。++这里以后再改++ 见 [[林舟]] #线索\n\n"
        var chapterBody = ""
        for index in 0..<30 { chapterBody += (index % 7 == 3 ? marked : "") + paragraph + "\n\n" }
        var parts: [String] = []
        var total = 0
        var chapter = 0
        while total < characters {
            chapter += 1
            var piece = "# 第\(chapter)章\n\n" + chapterBody
            if fence, chapter == 2 { piece += "```\nlet rain = true\n```\n\n" }
            parts.append(piece)
            total += (piece as NSString).length
        }
        return parts.joined()
    }

    private func time(_ label: String, _ body: () -> Void) {
        let elapsed = ContinuousClock().measure(body)
        let milliseconds = Double(elapsed.components.seconds) * 1_000 + Double(elapsed.components.attoseconds) / 1e15
        print("BENCH \(label): \(String(format: "%.1f", milliseconds)) ms")
    }

    @Test(.enabled(if: enabled)) func readingTheText() {
        let text = Self.novel(characters: 3_000_000)
        print("BENCH length: \((text as NSString).length)")
        time("statistics") { _ = TextStatistics(markdown: text) }
        time("blocks") { _ = MarkdownXL.blocks(in: text as NSString) }
        time("outline") { _ = MarkdownXL.outline(of: text) }
        time("title") { _ = MarkdownXL.title(of: text) }
        time("list excerpt") { _ = MarkdownXL.excerpt(of: text, limit: 180) }
        time("inline spans") { _ = MarkdownXL.inlineSpans(in: text) }
        time("search") { _ = text.localizedStandardContains("风铃响了两声") }
        time("digest") { _ = LibrarySheetDigest(markdown: text) }
        let memo = TextStatisticsMemo()
        time("statistics memo, first") { _ = memo.statistics(of: text) }
        let edited = (text as NSString).replacingCharacters(in: NSRange(location: 2_000_000, length: 0), with: "字")
        time("statistics memo, after an edit") { _ = memo.statistics(of: edited) }
        #expect(memo.statistics(of: edited) == TextStatistics(markdown: edited))
        let style = LibraryExportStyle.swissKnife.richTextStyle(textWidth: 600, maxImageHeight: 400)
        time("reading view") { _ = LibraryRichText.render([text], style: style) }
    }

    @Test(.enabled(if: enabled)) func writingTheSheet() throws {
        // The context does not keep its container alive.
        let container = try LibraryStore.makeContainer(inMemory: true)
        defer { withExtendedLifetime(container) {} }
        let context = container.mainContext
        let text = Self.novel(characters: 3_000_000)
        let sheet = LibraryStore.createSheet(in: LibraryStore.inbox(in: context), text: text, in: context)
        let edited = (text as NSString).replacingCharacters(in: NSRange(location: 2_000_000, length: 0), with: "字")
        time("model: compare") { _ = sheet.text == edited }
        time("model: write") { sheet.setText(edited, statistics: TextStatistics()) }
        time("model: save") { try? context.save() }
        time("digest, long sheet (asks the background)") { _ = LibrarySheetDigests.shared.digest(for: sheet) }
    }

    @Test(.enabled(if: enabled), arguments: [false, true]) func editingTheText(fence: Bool) {
        print("BENCH --- editor, code fence: \(fence)")
        let text = Self.novel(characters: 3_000_000, fence: fence)
        let style = LibraryTextStyle(theme: EditorTheme.d26, isDark: false, fontName: "", fontSize: 15,
                                     lineHeight: 1.5, paragraphSpacing: 0, firstLineIndent: 0, lineWidth: 70)
        var coordinator: LibraryTextEditor.Coordinator?
        time("open: coordinator") {
            let editor = LibraryTextEditor(
                segments: [LibraryTextEditor.Segment(sheetID: UUID(), text: text)], style: style, isEditable: true,
                session: LibraryEditorSession(), sync: LibraryEditorSync(),
                linkTitles: { _ in [] }, onPublish: { _, _, _ in }, onFocus: {}, onOpenLink: { _ in })
            coordinator = LibraryTextEditor.Coordinator(editor)
        }
        let textView = LibraryTextView.make()
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        scrollView.documentView = textView
        time("open: text") { textView.string = text }
        time("open: attach and style") { coordinator?.attach(textView) }
        let near = (text as NSString).length - 200
        textView.setSelectedRange(NSRange(location: near, length: 0))
        time("type a character") { textView.insertText("字", replacementRange: textView.selectedRange()) }
        time("type another") { textView.insertText("句", replacementRange: textView.selectedRange()) }
        time("publish") { coordinator?.publishNow() }
        guard let storage = textView.textStorage else { return }
        let styler = LibraryTextStyler(style: style)
        time("probe: copy the text") { _ = storage.string }
        time("probe: blocks around the caret") { _ = MarkdownXL.blocks(in: storage.mutableString, around: NSRange(location: near, length: 0)) }
        time("probe: blocks from the editor's map") { _ = textView.blocks(in: NSRange(location: near, length: 0)) }
        time("probe: restyle one line") { _ = styler.restyle(storage, around: NSRange(location: near, length: 1)) }
        textView.delegate = nil
        time("probe: type without the editor") { textView.insertText("字", replacementRange: textView.selectedRange()) }
    }
}
