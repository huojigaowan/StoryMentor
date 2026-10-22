import CryptoKit
import Foundation
import NaturalLanguage

/// An EPUB 3 book: a cover, a title page, the sheets in chapter files, a
/// contents page from the headings, images, and footnotes that pop up in
/// Apple Books.
nonisolated enum LibraryEpub {
    /// What the ePub popover asks for: 封面, 标题, 作者.
    struct Book: Equatable, Sendable {
        var title = ""
        var author = ""
        var cover: LibraryRichImage?
    }

    /// The longest a chapter file grows before it is cut at a blank line;
    /// readers page through small files smoothly.
    static let partLength = 120_000

    static func data(_ document: LibraryExport.Document, style: LibraryExportStyle, book: Book) -> Data {
        let language = LibraryExport.language(of: document)
        let title = book.title.isEmpty ? document.title : book.title
        var images = ImageFiles(document: document, prefix: "../")
        let writer = LibraryHTML.Writer(flavor: .book) { images.source(for: $0) }

        struct Part {
            let file: String
            let html: String
            let label: String
        }
        var parts: [Part] = []
        var contents: [(file: String, heading: LibraryHTML.Heading)] = []
        for sheet in document.sheets {
            for piece in pieces(of: sheet) {
                let before = writer.headings.count
                let html = writer.sheet(piece)
                let file = String(format: "text/part-%03d.xhtml", parts.count + 1)
                for heading in writer.headings[before...] where heading.level <= 2 {
                    contents.append((file, heading))
                }
                parts.append(Part(file: file, html: html, label: firstLine(of: piece)))
            }
        }
        if parts.isEmpty {
            parts.append(Part(file: "text/part-001.xhtml", html: "<section class=\"sheet\"></section>\n", label: title))
        }

        var zip = LibraryZipWriter()
        zip.add("mimetype", Data("application/epub+zip".utf8), compressed: false)
        zip.add("META-INF/container.xml", text: """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """)
        zip.add("OEBPS/style.css", text: LibraryHTML.css(style, flavor: .book))

        var manifest = """
        <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
        <item id="css" href="style.css" media-type="text/css"/>

        """
        var spine = ""
        var coverMeta = ""
        if let cover = book.cover, let picture = LibraryDocx.wordImage(cover.data) {
            let name = "images/cover.\(picture.1)"
            zip.add("OEBPS/" + name, picture.0, compressed: false)
            manifest += "<item id=\"cover-image\" href=\"\(name)\" media-type=\"\(mediaType(picture.1))\" properties=\"cover-image\"/>\n"
            manifest += "<item id=\"cover\" href=\"cover.xhtml\" media-type=\"application/xhtml+xml\"/>\n"
            spine += "<itemref idref=\"cover\"/>\n"
            coverMeta = "<meta name=\"cover\" content=\"cover-image\"/>\n"
            zip.add("OEBPS/cover.xhtml", text: LibraryHTML.xhtml(
                title: title, language: language, stylesheet: "style.css",
                body: "<div class=\"cover\"><img src=\"\(name)\" alt=\"封面\"/></div>\n", bodyClass: "cover"))
        }
        if !title.isEmpty {
            manifest += "<item id=\"title-page\" href=\"title.xhtml\" media-type=\"application/xhtml+xml\"/>\n"
            spine += "<itemref idref=\"title-page\"/>\n"
            zip.add("OEBPS/title.xhtml", text: LibraryHTML.xhtml(
                title: title, language: language, stylesheet: "style.css",
                body: LibraryHTML.titlePage(title: title, author: book.author)))
        }
        for (index, part) in parts.enumerated() {
            let id = String(format: "part-%03d", index + 1)
            manifest += "<item id=\"\(id)\" href=\"\(part.file)\" media-type=\"application/xhtml+xml\"/>\n"
            spine += "<itemref idref=\"\(id)\"/>\n"
            zip.add("OEBPS/" + part.file, text: LibraryHTML.xhtml(title: title, language: language,
                                                                  stylesheet: "../style.css", body: part.html))
        }
        for file in images.files {
            manifest += "<item id=\"\(file.id)\" href=\"\(file.path)\" media-type=\"\(mediaType(file.fileExtension))\"/>\n"
            zip.add("OEBPS/" + file.path, file.data, compressed: false)
        }

        zip.add("OEBPS/nav.xhtml", text: LibraryHTML.xhtml(
            title: title, language: language, stylesheet: "style.css",
            body: navigation(contents: contents, parts: parts.map { ($0.file, $0.label) }, title: title)))

        let modified = ISO8601DateFormatter().string(from: Date())
        var metadata = "<dc:identifier id=\"book-id\">urn:uuid:\(identifier(title: title, author: book.author))</dc:identifier>\n"
        metadata += "<dc:title>\(LibraryHTML.escape(title.isEmpty ? "未命名" : title))</dc:title>\n"
        if !book.author.isEmpty { metadata += "<dc:creator>\(LibraryHTML.escape(book.author))</dc:creator>\n" }
        metadata += "<dc:language>\(LibraryHTML.escape(language))</dc:language>\n"
        metadata += "<meta property=\"dcterms:modified\">\(modified)</meta>\n" + coverMeta
        zip.add("OEBPS/content.opf", text: """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="book-id" xml:lang="\(language)">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        \(metadata)</metadata>
        <manifest>
        \(manifest)</manifest>
        <spine>
        \(spine)</spine>
        </package>
        """)
        return zip.finish()
    }

    /// The whole book on one page, images inline: what the preview shows.
    static func previewHTML(_ document: LibraryExport.Document, style: LibraryExportStyle, book: Book,
                            dark: Bool) -> String {
        let title = book.title.isEmpty ? document.title : book.title
        let writer = LibraryHTML.Writer(flavor: .web) { address in
            document.images[address].map(LibraryExport.dataAddress)
        }
        var body = ""
        if let cover = book.cover {
            body += "<div class=\"cover preview-cover\"><img src=\"\(LibraryExport.dataAddress(cover))\" alt=\"封面\"/></div>\n"
        }
        if !title.isEmpty { body += LibraryHTML.titlePage(title: title, author: book.author) }
        for sheet in document.sheets { body += writer.sheet(sheet) }
        var css = LibraryHTML.css(style, flavor: .book)
        css += """
        body { max-width: 34em; margin: 2.5em auto; padding: 0 1.5em; font-size: 18px; }
        .title-page { margin: 3em 0 4em; }
        .preview-cover { margin: 0 0 3em; }
        .preview-cover img { max-height: 70vh; box-shadow: 0 4px 18px rgba(0, 0, 0, 0.2); }

        """
        if dark { css += LibraryHTML.darkPreviewCSS }
        return LibraryHTML.page(title: title, language: LibraryExport.language(of: document), css: css, body: body)
    }

    // MARK: Pieces

    /// A sheet cut at each 一级标题, and at blank lines when a piece grows long.
    static func pieces(of markdown: String) -> [String] {
        let text = markdown as NSString
        var cuts: [Int] = []
        var last = 0
        for block in MarkdownXL.blocks(in: text) {
            if case .heading(1) = block.kind, block.range.location > last {
                cuts.append(block.range.location)
                last = block.range.location
            } else if block.kind == .blank, block.range.location - last > partLength {
                // After the blank line's break, so the next file starts with a paragraph.
                let cut = NSMaxRange(text.lineRange(for: block.range))
                if cut < text.length {
                    cuts.append(cut)
                    last = cut
                }
            }
        }
        var pieces: [String] = []
        var start = 0
        for cut in cuts where cut > start {
            pieces.append(text.substring(with: NSRange(location: start, length: cut - start)))
            start = cut
        }
        pieces.append(text.substring(from: start))
        return pieces.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func firstLine(of markdown: String) -> String {
        for block in MarkdownXL.blocks(in: markdown) where block.kind != .blank && block.kind != .commentBlock {
            let line = MarkdownXL.plainContent(of: block, in: markdown as NSString)
            if !line.isEmpty { return String(line.prefix(40)) }
        }
        return ""
    }

    private static func navigation(contents: [(file: String, heading: LibraryHTML.Heading)],
                                   parts: [(file: String, label: String)], title: String) -> String {
        var html = "<nav epub:type=\"toc\" id=\"toc\">\n<h1>目录</h1>\n<ol>\n"
        if contents.isEmpty {
            for (index, part) in parts.enumerated() {
                let label = part.label.isEmpty ? (parts.count == 1 ? title : "第 \(index + 1) 部分") : part.label
                html += "<li><a href=\"\(part.file)\">\(LibraryHTML.escape(label))</a></li>\n"
            }
        } else {
            let top = contents.map(\.heading.level).min() ?? 1
            var openChild = false
            var openItem = false
            for entry in contents {
                let link = "<a href=\"\(entry.file)#\(entry.heading.id)\">\(LibraryHTML.escape(entry.heading.text))</a>"
                if entry.heading.level > top, openItem {
                    if !openChild {
                        html += "\n<ol>\n"
                        openChild = true
                    }
                    html += "<li>\(link)</li>\n"
                } else {
                    if openChild {
                        html += "</ol>\n"
                        openChild = false
                    }
                    if openItem { html += "</li>\n" }
                    html += "<li>\(link)"
                    openItem = true
                }
            }
            if openChild { html += "</ol>\n" }
            if openItem { html += "</li>\n" }
        }
        return html + "</ol>\n</nav>\n"
    }

    // MARK: Images

    private struct ImageFiles {
        struct File {
            let id: String
            let path: String
            let fileExtension: String
            let data: Data
        }

        let document: LibraryExport.Document
        let prefix: String
        private(set) var files: [File] = []
        private var paths: [String: String?] = [:]

        init(document: LibraryExport.Document, prefix: String) {
            self.document = document
            self.prefix = prefix
        }

        mutating func source(for address: String) -> String? {
            if let known = paths[address] { return known.map { prefix + $0 } }
            guard let image = document.images[address], let picture = LibraryDocx.wordImage(image.data) else {
                paths[address] = .some(nil)
                return nil
            }
            let number = files.count + 1
            let path = String(format: "images/image-%03d.%@", number, picture.1)
            files.append(File(id: String(format: "image-%03d", number), path: path,
                              fileExtension: picture.1, data: picture.0))
            paths[address] = path
            return prefix + path
        }
    }

    private static func mediaType(_ fileExtension: String) -> String {
        switch fileExtension {
        case "jpeg", "jpg": "image/jpeg"
        case "gif": "image/gif"
        default: "image/png"
        }
    }

    /// The same book keeps its identifier, so a reader updates it in place.
    private static func identifier(title: String, author: String) -> String {
        var bytes = Array(SHA256.hash(data: Data((title + "\n" + author).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        let uuid = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                               bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
        return uuid.uuidString.lowercased()
    }
}
