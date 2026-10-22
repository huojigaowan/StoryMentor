import AppKit
import Foundation
import NaturalLanguage
import SwiftData
import UniformTypeIdentifiers

/// What an export takes: chosen sheets, or a group's manuscript (its
/// sheets and its groups' sheets in reading order, material left out), or
/// the sheets a filter lists.
enum LibraryExportTarget: Identifiable, Hashable {
    case sheets([UUID])
    case group(UUID)

    var id: String {
        switch self {
        case .sheets(let ids): "sheets:" + ids.map(\.uuidString).joined(separator: ",")
        case .group(let id): "group:\(id.uuidString)"
        }
    }
}

/// The formats of 导出, as Ulysses lists them: 文本 (纯文本, 富文本,
/// Markdown), HTML, ePub, PDF and DOCX.
nonisolated enum LibraryExportFormat: String, CaseIterable, Identifiable, Sendable {
    case plainText, richText, markdown, markdownFolder, html, epub, pdf, docx

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plainText: "纯文本"
        case .richText: "富文本"
        case .markdown: "Markdown"
        case .markdownFolder: "Markdown 文件夹（含附件）"
        case .html: "HTML"
        case .epub: "ePub"
        case .pdf: "PDF"
        case .docx: "DOCX"
        }
    }

    /// 纯文本, 富文本 and Markdown sit under 文本.
    var isText: Bool { self == .plainText || self == .richText || self == .markdown || self == .markdownFolder }

    /// The section of the style library this format takes its style from.
    var styleKind: LibraryExportStyle.Kind? {
        switch self {
        case .pdf, .docx, .richText: .pages
        case .html: .html
        case .epub: .epub
        case .plainText, .markdown, .markdownFolder: nil
        }
    }

    /// 纸张尺寸 matters.
    var hasPaper: Bool { self == .pdf || self == .docx }

    /// 富文本 with pictures is an RTFD package.
    func contentType(hasImages: Bool) -> UTType {
        switch self {
        case .plainText: .plainText
        case .richText: hasImages ? .rtfd : .rtf
        case .markdown: UTType(filenameExtension: "md") ?? .plainText
        case .markdownFolder: .folder
        case .html: .html
        case .epub: .epub
        case .pdf: .pdf
        case .docx: UTType(filenameExtension: "docx") ?? .data
        }
    }
}

/// What a preview shows; built away from the main thread.
nonisolated enum LibraryExportPreview: Sendable {
    /// Pages, `isComplete` false when only the first ones were set.
    case pages(Data, isComplete: Bool)
    case web(String, isComplete: Bool)
    case text(String)
    case rich(LibrarySendableText)
}

/// Set text handed from a background task to the main thread; nothing
/// changes it after it is made.
nonisolated struct LibrarySendableText: @unchecked Sendable {
    let text: NSAttributedString
}

/// Turns sheets' Markdown into files. Comments (`++ ++`, `%%`) and marks
/// stay out; what a reader sees goes in. Everything but finding the sheets
/// runs away from the main thread, so long books do not stop the app.
nonisolated enum LibraryExport {
    struct Document: Equatable, Sendable {
        let title: String
        let sheets: [String]
        /// The pictures the sheets show, by the address they are written with.
        var images: [String: LibraryRichImage] = [:]
        var portableSources: [LibraryMarkdownPackage.Source] = []
        var portableAttachments: [LibraryMarkdownPackage.Attachment] = []

        init(title: String, sheets: [String], images: [String: LibraryRichImage] = [:],
             portableSources: [LibraryMarkdownPackage.Source] = [],
             portableAttachments: [LibraryMarkdownPackage.Attachment] = []) {
            self.title = title
            self.sheets = sheets
            self.images = images
            self.portableSources = portableSources
            self.portableAttachments = portableAttachments
        }

        var characterCount: Int { sheets.reduce(0) { $0 + ($1 as NSString).length } }

        /// The first sheets up to about `limit` characters, for a preview.
        func prefix(characters limit: Int) -> (Document, isComplete: Bool) {
            var taken: [String] = []
            var total = 0
            for sheet in sheets {
                let length = (sheet as NSString).length
                if total + length <= limit {
                    taken.append(sheet)
                    total += length
                    continue
                }
                let room = max(limit - total, 2_000)
                let string = sheet as NSString
                let cut = string.paragraphRange(for: NSRange(location: min(room, string.length - 1), length: 0))
                taken.append(string.substring(to: NSMaxRange(cut)))
                return (Document(title: title, sheets: taken, images: images), false)
            }
            return (self, true)
        }
    }

    /// How a format is set: the style from its section of the library, the
    /// paper for pages, the title, author and cover of a book.
    struct Options: Equatable, Sendable {
        var style: LibraryExportStyle
        var paper: LibraryPaper = .a4
        var book = LibraryEpub.Book()
    }

    // MARK: Finding the sheets

    @MainActor
    static func document(for target: LibraryExportTarget, in context: ModelContext,
                         includingPortableAttachments: Bool = false) -> Document? {
        let sheets: [LibrarySheet]
        let title: String
        switch target {
        case .sheets(let ids):
            sheets = ids.compactMap { LibraryStore.sheet($0, in: context) }
            guard let first = sheets.first else { return nil }
            let name = sheets.count == 1 ? first.title : "\(first.title) 等 \(sheets.count) 篇"
            title = name.isEmpty ? "未命名文稿" : name
        case .group(let id):
            guard let group = LibraryStore.group(id, in: context) else { return nil }
            sheets = group.kind == .filter ? LibraryStore.sheets(matching: group, in: context) : group.manuscriptSheets
            title = group.title.isEmpty ? "未命名" : group.title
        }
        let texts = sheets.map(\.text)
        var images: [String: LibraryRichImage] = [:]
        for address in imageAddresses(in: texts) where images[address] == nil {
            if let image = LibraryStore.richImage(at: address, in: context) { images[address] = image }
        }
        let sources = sheets.map { sheet in
            LibraryMarkdownPackage.Source(id: sheet.id, title: sheet.title, text: sheet.text,
                projectID: sheet.group?.root.id, aliases: sheet.linkAliases,
                path: UnifiedDocumentCatalog.groupPath(sheet.group), ordinal: sheet.ordinal)
        }
        var attachments: [UUID: LibraryMarkdownPackage.Attachment] = [:]
        if includingPortableAttachments {
            for sheet in sheets {
                for item in sheet.attachments {
                    attachments[item.id] = LibraryMarkdownPackage.Attachment(id: item.id, fileName: item.fileName, data: item.data)
                }
                for id in LibraryMarkdownPackage.attachmentIDs(in: sheet.text) where attachments[id] == nil {
                    if let item = LibraryStore.attachment(at: LibraryAttachment.scheme + id.uuidString, in: context) {
                        attachments[id] = LibraryMarkdownPackage.Attachment(id: item.id, fileName: item.fileName, data: item.data)
                    }
                }
            }
        }
        return Document(title: title, sheets: texts, images: images, portableSources: sources,
                        portableAttachments: attachments.values.sorted { $0.id.uuidString < $1.id.uuidString })
    }

    /// The addresses images are written with, looking only at lines that hold one.
    static func imageAddresses(in sheets: [String]) -> [String] {
        var addresses: [String] = []
        var seen = Set<String>()
        for sheet in sheets {
            let text = sheet as NSString
            for block in MarkdownXL.blocks(in: text) where block.kind.hasInlineMarks {
                guard text.range(of: "![", range: block.contentRange).location != NSNotFound else { continue }
                for span in MarkdownXL.inlineSpans(of: block, in: text) where span.kind == .image {
                    if let address = span.target, !address.isEmpty, seen.insert(address).inserted {
                        addresses.append(address)
                    }
                }
            }
        }
        return addresses
    }

    // MARK: Files

    /// The bytes of a one-file export (all but 富文本 with pictures, which
    /// `fileWrapper` writes as RTFD).
    static func data(_ document: Document, format: LibraryExportFormat, options: Options) throws -> Data {
        switch format {
        case .plainText: return Data(plainText(document).utf8)
        case .markdown: return Data(markdown(document).utf8)
        case .markdownFolder: throw WorkbenchError.message("Markdown 文件夹需要以目录导出。")
        case .html: return Data(html(document, style: options.style).utf8)
        case .epub: return LibraryEpub.data(document, style: options.style, book: options.book)
        case .pdf: return pdf(document, style: options.style, paper: options.paper).data
        case .docx: return docx(document, style: options.style, paper: options.paper)
        case .richText:
            let text = richText(document, style: options.style)
            return try text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: rtfAttributes(document, options: options, type: .rtf))
        }
    }

    static func fileWrapper(_ document: Document, format: LibraryExportFormat, options: Options) throws -> FileWrapper {
        if format == .markdownFolder { return try LibraryMarkdownPackage.wrapper(document) }
        if format == .richText, !document.images.isEmpty {
            let text = richText(document, style: options.style)
            return try text.fileWrapper(from: NSRange(location: 0, length: text.length),
                                        documentAttributes: rtfAttributes(document, options: options, type: .rtfd))
        }
        return FileWrapper(regularFileWithContents: try data(document, format: format, options: options))
    }

    /// Writes the export at `url`, replacing what is there.
    static func write(_ document: Document, format: LibraryExportFormat, options: Options, to url: URL) throws {
        let wrapper = try fileWrapper(document, format: format, options: options)
        try wrapper.write(to: url, options: [.atomic], originalContentsURL: nil)
    }

    private static func rtfAttributes(_ document: Document, options: Options,
                                      type: NSAttributedString.DocumentType) -> [NSAttributedString.DocumentAttributeKey: Any] {
        let style = options.style
        return [
            .documentType: type,
            .title: document.title,
            .paperSize: NSValue(size: options.paper.size),
            .topMargin: style.marginTop, .bottomMargin: style.marginBottom,
            .leftMargin: style.marginLeft, .rightMargin: style.marginRight,
        ]
    }

    // MARK: Text formats

    static func markdown(_ document: Document) -> String {
        document.sheets.map { $0.trimmingCharacters(in: .newlines) }.joined(separator: "\n\n") + "\n"
    }

    static func plainText(_ document: Document) -> String {
        var lines: [String] = []
        for (index, sheet) in document.sheets.enumerated() {
            if index > 0 { lines.append("") }
            let text = sheet as NSString
            // A line that held only a comment goes with the blank line after it.
            var droppedComment = false
            for block in MarkdownXL.blocks(in: text) {
                if block.kind == .blank, droppedComment {
                    droppedComment = false
                    continue
                }
                droppedComment = false
                switch block.kind {
                case .codeFence: continue
                case .tableRow where block.table?.role == .delimiter: continue
                case .commentBlock:
                    droppedComment = lines.last?.isEmpty ?? true
                case .divider: lines.append("* * *")
                case .blank: lines.append("")
                case .unorderedList(let level), .task(let level, _):
                    lines.append(String(repeating: "  ", count: level) + "• " + MarkdownXL.plainContent(of: block, in: text))
                case .orderedList(let level):
                    let number = text.substring(with: block.markerRange).trimmingCharacters(in: .whitespaces)
                    lines.append(String(repeating: "  ", count: level) + number + " " + MarkdownXL.plainContent(of: block, in: text))
                default:
                    let line = MarkdownXL.plainContent(of: block, in: text)
                    if line.isEmpty, block.kind == .paragraph {
                        droppedComment = lines.last?.isEmpty ?? true
                    } else {
                        lines.append(line)
                    }
                }
            }
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A web page in an HTML style; pictures travel inside it.
    static func html(_ document: Document, style: LibraryExportStyle = .georgia, dark: Bool = false) -> String {
        let writer = LibraryHTML.Writer(flavor: .web) { address in
            document.images[address].map(dataAddress)
        }
        var body = ""
        for sheet in document.sheets { body += writer.sheet(sheet) }
        var css = LibraryHTML.css(style, flavor: .web)
        if dark { css += LibraryHTML.darkPreviewCSS }
        return LibraryHTML.page(title: document.title, language: language(of: document), css: css, body: body)
    }

    /// A picture as a `data:` address.
    static func dataAddress(_ image: LibraryRichImage) -> String {
        let type = UTType(filenameExtension: (image.fileName as NSString).pathExtension)?.preferredMIMEType ?? "image/png"
        return "data:\(type);base64," + image.data.base64EncodedString()
    }

    /// The language a document is written in, as a book declares it.
    static func language(of document: Document) -> String {
        let recognizer = NLLanguageRecognizer()
        var sample = ""
        for sheet in document.sheets {
            sample += String(sheet.prefix(4_000 - sample.count))
            if sample.count >= 4_000 { break }
        }
        recognizer.processString(sample)
        guard let language = recognizer.dominantLanguage, language != .undetermined else { return "zh-Hans" }
        return language.rawValue
    }

    // MARK: Pages

    /// The sheets set in a PDF/DOCX style for its paper.
    static func pageText(_ document: Document, style: LibraryExportStyle, paper: LibraryPaper) -> NSAttributedString {
        let layout = LibraryPDF.Layout(style: style, paper: paper)
        return setText(document, style: style, width: layout.columnWidth, maxImageHeight: layout.columnHeight * 0.9)
    }

    /// 富文本: the sheets in a PDF/DOCX style, without pages.
    static func richText(_ document: Document, style: LibraryExportStyle) -> NSAttributedString {
        setText(document, style: style, width: 450, maxImageHeight: 560)
    }

    private static func setText(_ document: Document, style: LibraryExportStyle, width: CGFloat,
                                maxImageHeight: CGFloat) -> NSAttributedString {
        let rich = style.richTextStyle(textWidth: width, maxImageHeight: maxImageHeight)
        let text = NSMutableAttributedString(attributedString: LibraryRichText.render(
            document.sheets, style: rich, image: { document.images[$0] }))
        LibraryExportFonts.applyCompanions(to: text, body: style.cjkFamily, heading: style.headingCJKFamily)
        return text
    }

    /// Pages laid out by Core Text, numbered as the style asks.
    static func pdf(_ document: Document, style: LibraryExportStyle, paper: LibraryPaper,
                    author: String = "", pageLimit: Int? = nil) -> LibraryPDF.Result {
        LibraryPDF.data(pageText(document, style: style, paper: paper), layout: LibraryPDF.Layout(style: style, paper: paper),
                        title: document.title, author: author, pageLimit: pageLimit)
    }

    static func docx(_ document: Document, style: LibraryExportStyle, paper: LibraryPaper, author: String = "") -> Data {
        LibraryDocx.data(pageText(document, style: style, paper: paper),
                         setup: LibraryDocx.Setup(paper: paper, style: style, title: document.title, author: author))
    }

    // MARK: Preview

    /// Pages a preview sets at most; the export sets them all.
    static let previewPages = 40
    /// Characters a web or book preview shows at most.
    static let previewCharacters = 250_000

    static func preview(_ document: Document, format: LibraryExportFormat, options: Options,
                        dark: Bool) -> LibraryExportPreview {
        switch format {
        case .pdf, .docx:
            let result = pdf(document, style: options.style, paper: options.paper, pageLimit: previewPages)
            return .pages(result.data, isComplete: result.isComplete)
        case .html:
            let (shown, complete) = document.prefix(characters: previewCharacters)
            return .web(html(shown, style: options.style, dark: dark), isComplete: complete)
        case .epub:
            let (shown, complete) = document.prefix(characters: previewCharacters)
            return .web(LibraryEpub.previewHTML(shown, style: options.style, book: options.book, dark: dark),
                        isComplete: complete)
        case .plainText:
            return .text(plainText(document))
        case .markdown:
            return .text(markdown(document))
        case .markdownFolder:
            return .text("每篇文稿导出为独立 Markdown 文件，附件保留原始文件，链接转换为相对路径。\n\n"
                         + document.portableSources.enumerated().map { "Documents/\(LibraryMarkdownPackage.fileName(for: $0.element, index: $0.offset))" }.joined(separator: "\n")
                         + "\n\nAttachments/（\(document.portableAttachments.count) 个附件）\nmanifest.json（文稿身份与原始目录）")
        case .richText:
            return .rich(LibrarySendableText(text: richText(document, style: options.style)))
        }
    }

    // MARK: Thumbnails

    /// A style's card in 设置 › 样式: its name and a line of text, set in it.
    static func thumbnail(for style: LibraryExportStyle, scale: CGFloat) -> CGImage? {
        var sample = style
        if style.kind != .pages { sample.fontSize = 11 }
        sample.pageNumbers = .none
        sample.marginTop = 16
        sample.marginBottom = 8
        sample.marginLeft = 18
        sample.marginRight = 18
        sample.columnGap = 10
        sample.headingsStartPage = false
        let title = style.titleFlourish == .ornament ? style.name + " ❧" : style.name
        let body = style.kind == .epub
            ? "by Lorem Ipsum"
            : "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et "
                + "dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip."
        let paper = LibraryPaper(id: "thumbnail", name: "", width: 240, height: 140)
        let document = Document(title: style.name, sheets: ["# \(title)\n\n\(body)"])
        return LibraryPDF.firstPage(pageText(document, style: sample, paper: paper),
                                    layout: LibraryPDF.Layout(style: sample, paper: paper), scale: scale)
    }

    /// A file name from a title: no path separators, never empty.
    static func fileName(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>"))
            .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "未命名" : String(cleaned.prefix(80))
    }
}
