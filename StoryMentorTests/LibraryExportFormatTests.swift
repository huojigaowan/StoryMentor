import AppKit
import Foundation
import PDFKit
import Testing
@testable import StoryMentor

/// 导出: the files each format writes, read back the way other apps read
/// them, and the style library behind them.
@MainActor
struct LibraryExportFormatTests {
    /// A small picture to put in sheets and on covers.
    private static let picture: Data = {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 6, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        return bitmap?.representation(using: .png, properties: [:]) ?? Data()
    }()

    private static let rain = LibraryRichImage(data: picture, fileName: "rain.png")

    /// Every XML part parses, as a reader's strict parser would.
    private func expectWellFormed(_ reader: LibraryZipReader, suffixes: [String]) {
        for path in reader.paths where suffixes.contains(where: path.hasSuffix) {
            let parsed = reader.contents(of: path).flatMap { try? XMLDocument(data: $0, options: []) }
            #expect(parsed != nil, "\(path)")
        }
    }

    // MARK: ZIP

    @Test func zipFilesReadBackAsTheyWereWritten() throws {
        var writer = LibraryZipWriter()
        let long = String(repeating: "雨落在招牌上。", count: 400)
        writer.add("mimetype", Data("application/epub+zip".utf8), compressed: false)
        writer.add("text/雨夜.txt", text: long)
        writer.add("empty.txt", Data())
        let data = writer.finish()

        let reader = try #require(LibraryZipReader(data))
        #expect(reader.paths == ["mimetype", "text/雨夜.txt", "empty.txt"])
        #expect(reader.entries[0].method == 0)
        #expect(reader.entries[1].method == 8)
        #expect(reader.entries[1].compressedSize < reader.entries[1].size)
        #expect(reader.text(of: "mimetype") == "application/epub+zip")
        #expect(reader.text(of: "TEXT/雨夜.txt") == long)
        #expect(reader.contents(of: "empty.txt") == Data())
        #expect(reader.contents(of: "missing.txt") == nil)
        // The first file's name sits right after its 30-byte header, as ePub readers look for it.
        #expect(data.subdata(in: 30..<38) == Data("mimetype".utf8))
        #expect(LibraryZipReader(Data("not a zip".utf8)) == nil)
        #expect(LibraryZipWriter.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
    }

    // MARK: ePub

    @Test func epubIsABookThatReadersOpen() throws {
        let document = LibraryExport.Document(
            title: "雨夜",
            sheets: ["# 第一章 雨夜\n\n她推开书店的门[^门是旧的]。++以后再改++\n\n![招牌](rain.png)\n\n## 街角\n\n雨落在招牌上。\n",
                     "# 第二章\n\n雨停了。\n"],
            images: ["rain.png": Self.rain])
        let book = LibraryEpub.Book(author: "林舟", cover: LibraryRichImage(data: Self.picture, fileName: "cover.png"))
        let reader = try #require(LibraryZipReader(LibraryEpub.data(document, style: .epubDefault, book: book)))

        // Readers learn what the file is from its first entry, stored as is.
        #expect(reader.paths.first == "mimetype")
        #expect(reader.entries.first?.method == 0)
        #expect(reader.text(of: "mimetype") == "application/epub+zip")
        #expect(reader.text(of: "META-INF/container.xml")?.contains("OEBPS/content.opf") == true)

        let package = try #require(reader.text(of: "OEBPS/content.opf"))
        #expect(package.contains("<dc:title>雨夜</dc:title>"))
        #expect(package.contains("<dc:creator>林舟</dc:creator>"))
        #expect(package.contains("<dc:language>zh"))
        #expect(package.contains("properties=\"cover-image\""))
        #expect(package.contains("properties=\"nav\""))
        let spine = package.matches(of: #/idref="([^"]+)"/#).map { String($0.output.1) }
        #expect(spine == ["cover", "title-page", "part-001", "part-002"])

        let chapter = try #require(reader.text(of: "OEBPS/text/part-001.xhtml"))
        #expect(chapter.contains("<h1 id=\"h-1\">第一章 雨夜</h1>"))
        #expect(chapter.contains("epub:type=\"noteref\""))
        #expect(chapter.contains("<aside epub:type=\"footnote\" id=\"fn-1\""))
        #expect(chapter.contains("门是旧的"))
        #expect(!chapter.contains("以后再改"))
        #expect(chapter.contains("<figure><img src=\"../images/image-001.png\" alt=\"招牌\"/><figcaption>招牌</figcaption></figure>"))
        #expect(reader.contents(of: "OEBPS/images/image-001.png") == Self.picture)
        #expect(reader.contents(of: "OEBPS/images/cover.png") == Self.picture)

        let contents = try #require(reader.text(of: "OEBPS/nav.xhtml"))
        #expect(contents.contains("<a href=\"text/part-001.xhtml#h-1\">第一章 雨夜</a>"))
        #expect(contents.contains("<a href=\"text/part-001.xhtml#h-2\">街角</a>"))
        #expect(contents.contains("<a href=\"text/part-002.xhtml#h-3\">第二章</a>"))
        expectWellFormed(reader, suffixes: [".xhtml", ".opf", ".xml"])

        // The same book keeps its identifier, so Apple Books replaces it instead of adding a second copy.
        let identifier = try #require(package.firstMatch(of: #/urn:uuid:([0-9a-f-]{36})/#)?.output.1)
        let again = LibraryZipReader(LibraryEpub.data(document, style: .epubDefault, book: book))
        #expect(again?.text(of: "OEBPS/content.opf")?.contains("urn:uuid:\(identifier)") == true)
    }

    @Test func longSheetsBecomeSeveralChapterFiles() {
        let paragraph = String(repeating: "雨落在招牌上，", count: 40) + "\n\n"
        let sheet = "# 第一章\n\n" + String(repeating: paragraph, count: 900) + "# 第二章\n\n短短一段。\n"
        let pieces = LibraryEpub.pieces(of: sheet)
        #expect(pieces.joined() == sheet)
        #expect(pieces.count == 4)
        #expect(pieces.dropLast().allSatisfy { ($0 as NSString).length <= LibraryEpub.partLength + 600 })
        // Cut at blank lines, so every file begins with a whole paragraph.
        #expect(pieces[1].hasPrefix("雨落在招牌上"))
        #expect(pieces.last?.hasPrefix("# 第二章") == true)
    }

    // MARK: Word

    @Test func wordFilesCarryHeadingsBreaksColumnsAndPictures() throws {
        var style = LibraryExportStyle.columns
        style.sheetBreak = .page
        style.pageNumbers = .bottomCenter
        let document = LibraryExport.Document(
            title: "雨夜",
            sheets: ["# 第一章\n\n她推开[书店](https://example.com)的门。\n\n![招牌](rain.png)\n", "## 第二节\n\n雨停了。"],
            images: ["rain.png": Self.rain])
        let reader = try #require(LibraryZipReader(LibraryExport.docx(document, style: style, paper: .letter,
                                                                      author: "林舟")))
        let body = try #require(reader.text(of: "word/document.xml"))
        #expect(body.contains("<w:pStyle w:val=\"Heading1\"/><w:keepNext/>"))
        // The second sheet starts a page, as 文稿之间 › 新的一页 asks.
        #expect(body.contains("<w:pStyle w:val=\"Heading2\"/><w:keepNext/><w:pageBreakBefore/>"))
        #expect(body.contains("<w:cols w:num=\"2\""))
        #expect(body.contains("<w:pgSz w:w=\"12240\""))
        #expect(body.contains("<w:footerReference"))
        #expect(body.contains("<wp:inline"))
        #expect(body.contains("<w:hyperlink"))
        // Word gets the picture re-encoded by the text attachment, so only its presence is checked.
        #expect(reader.paths.contains("word/media/image1.png"))
        #expect(reader.text(of: "word/_rels/document.xml.rels")?.contains("https://example.com") == true)
        #expect(reader.text(of: "word/footer1.xml")?.contains(" PAGE ") == true)
        #expect(reader.text(of: "docProps/core.xml")?.contains("林舟") == true)
        expectWellFormed(reader, suffixes: [".xml", ".rels"])
    }

    // MARK: HTML

    @Test func webPagesNumberFootnotesAndShowPicturesAsFigures() {
        let document = LibraryExport.Document(
            title: "雨夜",
            sheets: ["她推开门[^门是旧的]。\n\n![招牌](rain.png)\n\n- 一\n  - 一之一\n- 二\n", "雨停了[^第二条]。"],
            images: ["rain.png": Self.rain])
        let html = LibraryExport.html(document)
        #expect(html.contains("<sup class=\"noteref\"><a id=\"fnref-1\" href=\"#fn-1\">1</a></sup>"))
        #expect(html.contains("<li id=\"fn-1\">门是旧的 <a href=\"#fnref-1\">↩</a></li>"))
        // Footnotes number on through the sheets.
        #expect(html.contains("<ol start=\"2\">"))
        #expect(html.contains("<figure><img src=\"data:image/png;base64,"))
        #expect(html.contains("<figcaption>招牌</figcaption></figure>"))
        #expect(html.contains("<ul>\n<li>一\n<ul>\n<li>一之一</li>\n</ul>\n</li>\n<li>二</li>\n</ul>"))
    }

    // MARK: PDF

    @Test func headingsNeverEndAPage() throws {
        var style = LibraryExportStyle.swissKnife
        style.pageNumbers = .none
        let paper = LibraryPaper(id: "small", name: "", width: 240, height: 240)
        // However many paragraphs come first, the heading lands on the page its text starts on.
        for count in 1...16 {
            let opening = (1...count).map { "第\($0)段。" }.joined(separator: "\n\n")
            let document = LibraryExport.Document(title: "雨夜", sheets: [opening + "\n\n## 街角\n\n雨落在招牌上。"])
            let pdf = try #require(PDFDocument(data: LibraryExport.pdf(document, style: style, paper: paper).data))
            let pages = (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }
            let headingPage = try #require(pages.firstIndex { $0.contains("街角") }, "\(count) 段")
            #expect(pages[headingPage].contains("雨落在招牌上"), "\(count) 段")
        }
    }

    @Test func columnsFillLeftThenRightAndPreviewsStopEarly() throws {
        var style = LibraryExportStyle.columns
        style.pageNumbers = .none
        let document = LibraryExport.Document(
            title: "雨夜", sheets: [(1...160).map { "第\($0)段。" }.joined(separator: "\n\n")])
        let result = LibraryExport.pdf(document, style: style, paper: .a4)
        #expect(result.isComplete)
        let pdf = try #require(PDFDocument(data: result.data))
        let page = try #require(pdf.page(at: 0))
        let middle = page.bounds(for: .mediaBox).midX
        let starts = (1...160).compactMap { number -> CGFloat? in
            guard let found = pdf.findString("第\(number)段", withOptions: []).first,
                  found.pages.first == page else { return nil }
            return found.bounds(for: page).minX
        }
        #expect(starts.contains { $0 < middle })
        #expect(starts.contains { $0 > middle })

        let limited = LibraryExport.pdf(document, style: style, paper: .a4, pageLimit: 1)
        #expect(limited.pageCount == 1)
        #expect(!limited.isComplete)
        #expect(PDFDocument(data: limited.data)?.pageCount == 1)

        let paragraph = String(repeating: "雨", count: 999) + "\n"
        let long = LibraryExport.Document(title: "雨夜", sheets: Array(repeating: String(repeating: paragraph, count: 100),
                                                                      count: 4))
        let shown = long.prefix(characters: LibraryExport.previewCharacters)
        #expect(!shown.isComplete)
        #expect(shown.0.characterCount <= LibraryExport.previewCharacters + 1_000)
        #expect(long.prefix(characters: 1_000_000).isComplete)
    }

    @Test func everyStyleDrawsItsCard() {
        for style in LibraryExportStyle.builtIn {
            let card = LibraryExport.thumbnail(for: style, scale: 2)
            #expect(card?.width == 480, "\(style.name)")
            #expect(card?.height == 280, "\(style.name)")
        }
    }

    // MARK: The style library

    @Test func storedStylesFillInWhatTheyLack() throws {
        let older = Data(#"{"id":"custom-1","name":"我的稿纸","kind":"pages","fontSize":13,"columns":2}"#.utf8)
        let style = try JSONDecoder().decode(LibraryExportStyle.self, from: older)
        #expect(style.name == "我的稿纸")
        #expect(style.fontSize == 13)
        #expect(style.columns == 2)
        #expect(style.lineHeight == 1.5)
        #expect(style.pageNumbers == .bottomRight)
        #expect(!style.isBuiltIn)
        // A value from a newer version keeps the default instead of losing the style.
        let newer = Data(#"{"id":"custom-2","name":"新","kind":"epub","pageNumbers":"inTheMargin"}"#.utf8)
        #expect(try JSONDecoder().decode(LibraryExportStyle.self, from: newer).pageNumbers == .bottomRight)

        var changed = LibraryExportStyle.manuscript.copy(named: "稿纸")
        changed.titleFlourish = .rule
        changed.marginLeft = 90
        #expect(try JSONDecoder().decode(LibraryExportStyle.self, from: JSONEncoder().encode(changed)) == changed)
    }

    @Test func theLibraryCopiesChangesAndForgetsStyles() {
        let defaults = EditorPreferences.defaults
        let key = LibraryExportStyleStore.customKey
        let saved = defaults.object(forKey: key)
        defer {
            if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) }
            LibraryExportStyleStore.shared.reload()
        }
        let store = LibraryExportStyleStore.shared
        let base = LibraryExportStyle.manuscript
        let first = store.addCopy(of: base)
        let second = store.addCopy(of: base)
        #expect(first.name == base.name + " 副本")
        #expect(second.name == base.name + " 副本 2")
        #expect(store.styles(.pages).contains(first))
        #expect(!store.styles(.epub).contains(first))

        var changed = first
        changed.fontSize = 14
        store.update(changed)
        store.reload()
        #expect(store.style(first.id, kind: .pages).fontSize == 14)

        // Built-in styles stay as they are.
        var builtIn = base
        builtIn.fontSize = 30
        store.update(builtIn)
        #expect(store.style(base.id, kind: .pages).fontSize == base.fontSize)

        store.delete(first.id)
        store.delete(second.id)
        #expect(store.style(first.id, kind: .pages) == .defaultStyle(for: .pages))
        // A style asked for in another section falls back to that section's own.
        #expect(store.style(LibraryExportStyle.georgia.id, kind: .epub) == .defaultStyle(for: .epub))
    }
}
