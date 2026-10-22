import AppKit
import Testing
@testable import StoryMentor

@MainActor
struct LibraryObjectExportTests {
    @Test func footnoteExportsKeepChineseNewlinesAndLiteralMarkdownText() {
        let note = LibraryTextObject(kind: .footnote, label: "第一行 [方括号] \\路径\n第二行😀：<br>")
        let source = "正文" + note.markdown
        let html = LibraryHTML.Writer(flavor: .web, imageSource: { _ in nil }).sheet(source)
        #expect(html.contains("第一行 [方括号] \\路径<br/>第二行😀：&lt;br&gt;"))
        #expect(!html.contains("\\[方括号\\]"))
        let rich = LibraryRichText.render([source], style: .init(font: .systemFont(ofSize: 14)))
        #expect(rich.string.contains("第一行 [方括号] \\路径\n第二行😀：<br>"))
    }

    @Test func tableExportsKeepEscapedPipesWithinTheirCellAndDecodeBreaksOnce() {
        let table = LibraryTextObject(kind: .table, rows: [["姓名", "备注"], ["林舟", "门|窗\n字面<br>\\folder"]])
        let html = LibraryHTML.Writer(flavor: .web, imageSource: { _ in nil }).sheet(table.markdown)
        #expect(html.contains("<tr><th>姓名</th><th>备注</th></tr>"))
        #expect(html.contains("<tr><td>林舟</td><td>门|窗<br/>字面&lt;br&gt;\\folder</td></tr>"))
        let rich = LibraryRichText.render([table.markdown], style: .init(font: .systemFont(ofSize: 14)))
        #expect(rich.string.contains("林舟\t门|窗\n字面<br>\\folder"))
        #expect(!rich.string.contains("门\t窗"))
    }

    @Test func exportedLinksAndImagesUseDecodedDestinations() {
        let link = LibraryTextObject(kind: .link, label: "[链接]😀", destination: "https://example.com/a_(b)/[c]")
        let image = LibraryTextObject(kind: .image, label: "说明 [一]", destination: "attachment:图片(一)")
        var imageAddresses: [String] = []
        let writer = LibraryHTML.Writer(flavor: .web) { address in
            imageAddresses.append(address)
            return "image.png"
        }
        let html = writer.sheet(link.markdown + "\n\n" + image.markdown)
        #expect(html.contains("href=\"https://example.com/a_(b)/[c]\""))
        #expect(html.contains(">[链接]😀</a>"))
        #expect(html.contains("alt=\"说明 [一]\""))
        #expect(imageAddresses == [image.destination])

        let rich = LibraryRichText.render([link.markdown], style: .init(font: .systemFont(ofSize: 14)))
        #expect(rich.string == link.label + "\n")
        let destination = rich.attribute(.link, at: 0, effectiveRange: nil) as? URL
        #expect(destination?.absoluteString == URL(string: link.destination)?.absoluteString)
    }

    @Test func codeExportsNeverDecodeObjectBreakNotationOrBackslashes() {
        let source = #"`<br>\*字面\*`"#
        let html = LibraryHTML.Writer(flavor: .book, imageSource: { _ in nil }).sheet(source)
        #expect(html.contains(#"<code>&lt;br&gt;\*字面\*</code>"#))
        let rich = LibraryRichText.render([source], style: .init(font: .systemFont(ofSize: 14)))
        #expect(rich.string == #"<br>\*字面\*"# + "\n")
    }
}
