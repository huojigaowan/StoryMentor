import AppKit
import PDFKit
import Testing
@testable import StoryMentor

/// 导出 › Word 征稿版：征稿写明的字体、字号和行距，Final Draft 的元素版式，匿名评审不留作者。
@MainActor
struct ScreenplaySubmissionTests {
    private let first = "内. 账房 - 夜\n\n沈清晏\n（低声）\n回来了。\n\n他把账本推过去。"
    private let second = "外. 码头 - 晨\n\n雾很重。"

    private var episodes: [ScreenplaySubmission.Episode] {
        [.init(heading: ScreenplaySubmission.heading(ordinal: 1, title: "第1集"), text: first, print: .init()),
         .init(heading: ScreenplaySubmission.heading(ordinal: 2, title: "雾港"), text: second, print: .init())]
    }

    /// 好戏青岛：标题方正小标宋小三，正文仿宋小四，1.5 倍行距，匿名。
    private func qingdao(author: String = "林舟") throws -> ScreenplaySubmissionFormat {
        var format = ScreenplaySubmissionFormat()
        try #require(ScreenplaySubmissionFormat.presets.first { $0.id == "qingdao" }).apply(&format)
        format.author = author
        return format
    }

    private func word(_ layout: ScreenplaySubmission.Layout) throws -> LibraryZipReader {
        let reader = try #require(LibraryZipReader(ScreenplaySubmissionDocx.data(layout)))
        // Every part parses, as Word's strict reader would.
        for path in reader.paths where path.hasSuffix(".xml") || path.hasSuffix(".rels") {
            let parsed = reader.contents(of: path).flatMap { try? XMLDocument(data: $0, options: []) }
            #expect(parsed != nil, "\(path)")
        }
        return reader
    }

    /// 一个样式的 XML，从 `w:styleId` 到它的 `</w:style>`。
    private func style(_ id: String, in styles: String) -> String? {
        guard let start = styles.range(of: "w:styleId=\"\(id)\""),
              let end = styles.range(of: "</w:style>", range: start.upperBound..<styles.endIndex) else { return nil }
        return String(styles[start.lowerBound..<end.upperBound])
    }

    /// 每个段落的属性（`<w:pPr>…</w:pPr>`）和文字，按顺序。
    private func paragraphs(in document: String) -> [(properties: String, text: String)] {
        document.components(separatedBy: "<w:p>").dropFirst().map { chunk in
            let paragraph = chunk.components(separatedBy: "</w:p>").first ?? ""
            let properties = paragraph.components(separatedBy: "</w:pPr>").first ?? ""
            let text = paragraph.components(separatedBy: "<w:t xml:space=\"preserve\">").dropFirst()
                .map { $0.components(separatedBy: "</w:t>").first ?? "" }.joined()
            return (properties, text)
        }
    }

    private func pageText(_ pdf: PDFDocument) -> [String] {
        (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }
    }

    // MARK: Word

    @Test func wordFileUsesTheCallsFontsSizesAndSpacing() throws {
        let layout = ScreenplaySubmission.layout(title: "雾港", episodes: episodes, format: try qingdao())
        let reader = try word(layout)
        #expect(Set(reader.paths) == ["[Content_Types].xml", "_rels/.rels", "docProps/core.xml", "word/document.xml",
                                      "word/styles.xml", "word/settings.xml", "word/header1.xml",
                                      "word/_rels/document.xml.rels"])
        let styles = try #require(reader.text(of: "word/styles.xml"))
        let defaults = try #require(styles.components(separatedBy: "</w:docDefaults>").first)
        #expect(defaults.contains("w:eastAsia=\"仿宋\""))
        #expect(defaults.contains("<w:sz w:val=\"24\"/>"))
        #expect(defaults.contains("w:line=\"360\" w:lineRule=\"auto\""))
        #expect(defaults.contains("<w:widowControl/>"))

        let title = try #require(style("Title", in: styles))
        #expect(title.contains("w:eastAsia=\"方正小标宋简体\""))
        #expect(title.contains("<w:sz w:val=\"30\"/>"))
        // 方正小标宋本身就粗，不再加粗。
        #expect(!title.contains("<w:b/>"))
        #expect(title.contains("<w:jc w:val=\"center\"/>"))
        let heading = try #require(style("Heading1", in: styles))
        #expect(heading.contains("<w:outlineLvl w:val=\"0\"/>"))
        #expect(heading.contains("<w:b/>"))
        #expect(heading.contains("<w:keepNext/>"))

        // Each element is a Word style named as in the app, so the author can restyle all its paragraphs at once.
        for name in ["场景标题", "人物", "括注", "对白", "动作"] {
            #expect(styles.contains("<w:name w:val=\"\(name)\"/>"), "\(name)")
        }
        let cue = try #require(styles.components(separatedBy: "<w:style ").first { $0.contains("<w:name w:val=\"人物\"/>") })
        #expect(cue.contains("<w:keepNext/>"))
        #expect(cue.contains("<w:sz w:val=\"24\"/>"))
        #expect(cue.contains("w:eastAsia=\"仿宋\""))
        let dialogue = try #require(styles.components(separatedBy: "<w:style ").first { $0.contains("<w:name w:val=\"对白\"/>") })
        #expect(!dialogue.contains("<w:keepNext/>"))

        let document = try #require(reader.text(of: "word/document.xml"))
        #expect(document.contains("<w:pgSz w:w=\"11906\" w:h=\"16838\"/>"))
        #expect(document.contains("<w:titlePg/>"))
        #expect(document.contains("<w:headerReference w:type=\"default\" r:id=\"rIdHeader\"/>"))
        let written = paragraphs(in: document)
        #expect(written.map(\.text) == ["雾港", "第1集", "内. 账房 - 夜", "沈清晏", "（低声）", "回来了。", "他把账本推过去。",
                                        "第2集\u{3000}雾港", "外. 码头 - 晨", "雾很重。"])
        #expect(written[0].properties.contains("<w:pStyle w:val=\"Title\"/>"))
        let episodes = written.filter { $0.properties.contains("<w:pStyle w:val=\"Heading1\"/>") }
        #expect(episodes.map(\.text) == ["第1集", "第2集\u{3000}雾港"])
        // Each episode after the first starts a page.
        #expect(!episodes[0].properties.contains("<w:pageBreakBefore/>"))
        #expect(episodes[1].properties.contains("<w:pageBreakBefore/>"))
        #expect(written.filter { $0.properties.contains("<w:pageBreakBefore/>") }.count == 1)

        let header = try #require(reader.text(of: "word/header1.xml"))
        #expect(header.contains(" PAGE "))
        #expect(try #require(reader.text(of: "word/settings.xml")).contains("w:name=\"compatibilityMode\""))
    }

    @Test func anonymousReviewLeavesTheAuthorOutOfTheFiles() throws {
        let layout = ScreenplaySubmission.layout(title: "雾港", episodes: episodes, format: try qingdao())
        let reader = try word(layout)
        for path in reader.paths {
            #expect(reader.text(of: path)?.contains("林舟") == false, "\(path)")
        }
        let core = try #require(reader.text(of: "docProps/core.xml"))
        #expect(core.contains("<dc:title>雾港</dc:title>"))
        #expect(!core.contains("dc:creator"))

        let pdf = try #require(PDFDocument(data: ScreenplaySubmissionPDF.data(layout)))
        #expect(pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "雾港")
        #expect(pdf.documentAttributes?[PDFDocumentAttribute.authorAttribute] == nil)
        #expect(!pageText(pdf).joined().contains("林舟"))
    }

    @Test func namedAuthorAndAIStatementAreWrittenUnderTheTitle() throws {
        var format = ScreenplaySubmissionFormat()
        format.anonymous = false
        format.author = "林舟"
        format.aiNote = .notUsed
        let layout = ScreenplaySubmission.layout(title: "雾港", episodes: episodes, format: format)
        let reader = try word(layout)
        let written = paragraphs(in: try #require(reader.text(of: "word/document.xml")))
        #expect(written.prefix(4).map(\.text) == ["雾港", "编剧：林舟", "AI 使用说明：本剧本未使用人工智能（AI）生成技术。", "第1集"])
        #expect(try #require(reader.text(of: "docProps/core.xml")).contains("<dc:creator>林舟</dc:creator>"))
        let pdf = try #require(PDFDocument(data: ScreenplaySubmissionPDF.data(layout)))
        #expect(pdf.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String == "林舟")

        // Saying AI was used needs the author's own account of it; the app cannot know.
        format.aiNote = .used
        #expect(format.aiStatement == nil)
        format.aiDetail = "  AI 只整理了人物小传，剧情和对白是我写的。 "
        #expect(format.aiStatement == "AI 只整理了人物小传，剧情和对白是我写的。")
    }

    // MARK: PDF

    @Test func pdfHasTheSamePagesAndLeavesTheFirstUnnumbered() throws {
        let layout = ScreenplaySubmission.layout(title: "雾港", episodes: episodes, format: try qingdao())
        let data = ScreenplaySubmissionPDF.data(layout)
        let pdf = try #require(PDFDocument(data: data))
        #expect(pdf.pageCount == 2)
        let bounds = try #require(pdf.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(bounds.width - 595.28) < 0.5 && abs(bounds.height - 841.89) < 0.5)
        let pages = pageText(pdf)
        for text in ["雾港", "第1集", "沈清晏", "回来了。", "他把账本推过去。"] { #expect(pages[0].contains(text), "\(text)") }
        // How a reader extracts the ideographic space varies, so the heading's two halves are looked for apart.
        for text in ["第2集", "雾港", "雾很重。"] { #expect(pages[1].contains(text), "\(text)") }
        let lines = pages.map { $0.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) } }
        #expect(!lines[0].contains("1"))
        #expect(lines[1].contains("2"))
        // 仿宋 is set in this Mac's 华文仿宋.
        #expect(String(decoding: data, as: UTF8.self).contains("STFangsong"))

        // The cue keeps its Final Draft column, right of the action.
        let cue = try #require(pdf.findString("沈清晏", withOptions: []).first)
        let action = try #require(pdf.findString("他把账本推过去。", withOptions: []).first)
        let page = try #require(cue.pages.first)
        #expect(cue.bounds(for: page).minX > action.bounds(for: page).minX + 72)
    }

    // MARK: Dual dialogue

    private func dual(left: String, right: String) throws -> ScreenplaySubmission.Episode {
        let xml = "<FinalDraft><Content><Paragraph><DualDialogue><Paragraph Type=\"Character\"><Text>沈清晏</Text></Paragraph>"
            + "<Paragraph Type=\"Dialogue\"><Text>\(left)</Text></Paragraph><Paragraph Type=\"Character\"><Text>林舟</Text></Paragraph>"
            + "<Paragraph Type=\"Dialogue\"><Text>\(right)</Text></Paragraph></DualDialogue></Paragraph></Content></FinalDraft>"
        let imported = try FinalDraftXMLImporter.parse(xml: xml)
        return .init(heading: "第1集", text: imported.fountainText,
                     print: .init(assignments: imported.paragraphAssignments, styles: imported.elementStyles,
                                  document: imported.documentOptions, production: .standard))
    }

    @Test func dualDialogueIsTwoColumnsInBothFiles() throws {
        let layout = ScreenplaySubmission.layout(title: "雾港", episodes: [try dual(left: "回来了。", right: "你去哪了？")],
                                                 format: ScreenplaySubmissionFormat())
        let columns = layout.items.compactMap { item -> (left: [String], right: [String])? in
            guard case .dual(let left, let right, _) = item else { return nil }
            return (left.map(\.text), right.map(\.text))
        }
        #expect(columns.count == 1)
        #expect(columns.first?.left == ["沈清晏", "回来了。"])
        #expect(columns.first?.right == ["林舟", "你去哪了？"])

        let document = try #require(try word(layout).text(of: "word/document.xml"))
        let table = try #require(document.components(separatedBy: "<w:tbl>").dropFirst().first)
        #expect(table.contains("<w:tblBorders><w:top w:val=\"nil\"/>"))
        #expect(table.contains("<w:cantSplit/>"))
        #expect(table.components(separatedBy: "<w:tc>").count == 3)
        #expect(paragraphs(in: table).map(\.text) == ["沈清晏", "回来了。", "林舟", "你去哪了？"])
        // Word wants a paragraph between a closing table and the section's end.
        #expect(document.contains("</w:tbl><w:p/><w:sectPr>"))

        let pdf = try #require(PDFDocument(data: ScreenplaySubmissionPDF.data(layout)))
        let left = try #require(pdf.findString("回来了。", withOptions: []).first)
        let right = try #require(pdf.findString("你去哪了？", withOptions: []).first)
        let page = try #require(left.pages.first)
        #expect(right.pages.first === page)
        #expect(left.bounds(for: page).maxX < right.bounds(for: page).minX)
        #expect(abs(left.bounds(for: page).midY - right.bounds(for: page).midY) < 4)
    }

    @Test func dualDialogueLongerThanAPageGoesOnWithBothColumns() throws {
        let left = String(repeating: "左边的话。", count: 220)
        let right = String(repeating: "右边的话。", count: 300)
        let layout = ScreenplaySubmission.layout(title: "雾港", episodes: [try dual(left: left, right: right)],
                                                 format: ScreenplaySubmissionFormat())
        let pdf = try #require(PDFDocument(data: ScreenplaySubmissionPDF.data(layout)))
        #expect(pdf.pageCount > 1)
        // Nothing is lost or printed twice where the columns break.
        let text = pageText(pdf).joined()
        #expect(text.filter { $0 == "左" }.count == 220)
        #expect(text.filter { $0 == "右" }.count == 300)
    }

    // MARK: Names

    @Test func fileNamesHeadingsAndMissingEpisodesReadAsTheCallsAsk() {
        #expect(ScreenplaySubmission.fileName(parts: ["好戏青岛", "大型", "雾港", "林舟", "13800000000"], fileExtension: "docx")
            == "好戏青岛+大型+雾港+林舟+13800000000.docx")
        #expect(ScreenplaySubmission.fileName(parts: ["", "短剧/网剧", "  雾港 ", "", ""], fileExtension: "pdf") == "短剧 网剧+雾港.pdf")
        #expect(ScreenplaySubmission.fileName(parts: ["", " "], fileExtension: "docx") == ProductIdentity.displayName + ".docx")

        #expect(ScreenplaySubmission.heading(ordinal: 3, title: "") == "第3集")
        #expect(ScreenplaySubmission.heading(ordinal: 3, title: "第 3 集") == "第3集")
        #expect(ScreenplaySubmission.heading(ordinal: 3, title: "雨夜") == "第3集\u{3000}雨夜")
        #expect(ScreenplaySubmission.heading(ordinal: 3, title: "第3集：雨夜") == "第3集：雨夜")

        #expect(ScreenplaySubmissionExportSheet.episodeList([3]) == "第 3 集")
        #expect(ScreenplaySubmissionExportSheet.episodeList([2, 1]) == "第 1、2 集")
        #expect(ScreenplaySubmissionExportSheet.episodeList([40, 5, 7, 9, 10, 11]) == "第 5、7、9–11、40 集")
    }

    @Test func formatIsRememberedAndKnowsWhichCallItFollows() throws {
        var format = ScreenplaySubmissionFormat()
        #expect(format.preset?.id == "general")
        try #require(ScreenplaySubmissionFormat.presets.first { $0.id == "qingdao" }).apply(&format)
        #expect(format.preset?.id == "qingdao")
        format.lineSpacing = 2
        #expect(format.preset == nil)
        let saved = try JSONEncoder().encode(format)
        #expect(try JSONDecoder().decode(ScreenplaySubmissionFormat.self, from: saved) == format)
    }
}
