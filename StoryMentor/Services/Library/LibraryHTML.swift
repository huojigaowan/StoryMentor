import AppKit
import Foundation

/// Sheets' Markdown as HTML: a web page, or the chapters of a book. Marks
/// become elements, comments stay out, images and footnotes come along.
nonisolated enum LibraryHTML {
    enum Flavor {
        /// A web page (HTML export).
        case web
        /// XHTML for an ePub: headings get ids for the contents, footnotes
        /// pop up in Apple Books.
        case book
    }

    struct Heading: Sendable {
        let level: Int
        let id: String
        let text: String
    }

    /// Writes sheet after sheet; numbers footnotes and headings on through
    /// all of them.
    final class Writer {
        let flavor: Flavor
        /// An image address's `src`, or nil to leave the image out.
        let imageSource: (String) -> String?
        private(set) var headings: [Heading] = []
        private var footnoteNumber = 0
        private var headingNumber = 0

        init(flavor: Flavor, imageSource: @escaping (String) -> String?) {
            self.flavor = flavor
            self.imageSource = imageSource
        }

        /// One sheet in a `section`, its footnotes at the end.
        func sheet(_ markdown: String) -> String {
            var notes: [(number: Int, html: String)] = []
            let body = blocks(markdown, notes: &notes)
            var html = "<section class=\"sheet\">\n" + body
            if !notes.isEmpty {
                switch flavor {
                case .web:
                    html += "<section class=\"footnotes\">\n<ol start=\"\(notes[0].number)\">\n"
                    for note in notes {
                        html += "<li id=\"fn-\(note.number)\">\(note.html) <a href=\"#fnref-\(note.number)\">↩</a></li>\n"
                    }
                    html += "</ol>\n</section>\n"
                case .book:
                    for note in notes {
                        html += "<aside epub:type=\"footnote\" id=\"fn-\(note.number)\" class=\"footnote\">"
                            + "<p><a href=\"#fnref-\(note.number)\">\(note.number)</a> \(note.html)</p></aside>\n"
                    }
                }
            }
            return html + "</section>\n"
        }

        // MARK: Blocks

        private func blocks(_ markdown: String, notes: inout [(number: Int, html: String)]) -> String {
            let text = markdown as NSString
            var html = ""
            /// Open lists, outermost first: the tag and its level.
            var lists: [(tag: String, level: Int)] = []
            var code: [String] = []
            var inFence = false
            var table: [[String]] = []

            func closeLists(above level: Int = -1) {
                while let last = lists.last, last.level > level {
                    html += "</li>\n</\(last.tag)>\n"
                    lists.removeLast()
                }
            }
            func closeTable() {
                guard !table.isEmpty else { return }
                html += "<table>\n"
                let width = table.map(\.count).max() ?? 0
                for (index, row) in table.enumerated() {
                    let cell = index == 0 && table.count > 1 ? "th" : "td"
                    let cells = row + Array(repeating: "", count: width - row.count)
                    html += "<tr>" + cells.map { "<\(cell)>\($0)</\(cell)>" }.joined() + "</tr>\n"
                }
                html += "</table>\n"
                table = []
            }

            for block in MarkdownXL.blocks(in: text) {
                if block.kind != .tableRow { closeTable() }
                switch block.kind {
                case .codeFence:
                    if inFence {
                        html += "<pre><code>" + code.map(LibraryHTML.escape).joined(separator: "\n") + "</code></pre>\n"
                        code = []
                    }
                    inFence.toggle()
                    closeLists()
                    continue
                case .code:
                    if inFence {
                        code.append(text.substring(with: block.contentRange))
                    } else {
                        closeLists()
                        html += "<pre><code>" + LibraryHTML.escape(text.substring(with: block.contentRange)) + "</code></pre>\n"
                    }
                    continue
                case .unorderedList(let level), .task(let level, _), .orderedList(let level):
                    let tag: String
                    if case .orderedList = block.kind { tag = "ol" } else { tag = "ul" }
                    closeLists(above: level)
                    if let last = lists.last, last.level == level {
                        if last.tag == tag {
                            html += "</li>\n"
                        } else {
                            html += "</li>\n</\(last.tag)>\n<\(tag)>\n"
                            lists[lists.count - 1].tag = tag
                        }
                    } else {
                        html += lists.isEmpty ? "<\(tag)>\n" : "\n<\(tag)>\n"
                        lists.append((tag, level))
                    }
                    var item = inline(text, range: block.contentRange, notes: &notes)
                    if case .task(_, let done) = block.kind { item = (done ? "☑︎ " : "☐ ") + item }
                    html += "<li>\(item)"
                    continue
                case .blank:
                    continue
                default:
                    closeLists()
                }
                switch block.kind {
                case .heading(let level):
                    let content = inline(text, range: block.contentRange, notes: &notes)
                    if flavor == .book {
                        headingNumber += 1
                        let id = "h-\(headingNumber)"
                        headings.append(Heading(level: level, id: id,
                                                text: MarkdownXL.plainContent(of: block, in: text)))
                        html += "<h\(level) id=\"\(id)\">\(content)</h\(level)>\n"
                    } else {
                        html += "<h\(level)>\(content)</h\(level)>\n"
                    }
                case .quote:
                    html += "<blockquote><p>\(inline(text, range: block.contentRange, notes: &notes))</p></blockquote>\n"
                case .divider:
                    html += "<hr/>\n"
                case .paragraph:
                    if let figure = figure(block, in: text) {
                        html += figure
                    } else {
                        let content = inline(text, range: block.contentRange, notes: &notes)
                        if !content.isEmpty { html += "<p>\(content)</p>\n" }
                    }
                case .tableRow:
                    // The cells as GFM reads them; those past the table's
                    // columns are kept, as the editor shows them.
                    if let row = block.table, row.role != .delimiter {
                        if row.role == .header { closeTable() }
                        table.append((row.cells + row.extra).map { inline(text, range: $0, notes: &notes) })
                    }
                default:
                    break
                }
            }
            closeLists()
            closeTable()
            if inFence, !code.isEmpty {
                html += "<pre><code>" + code.map(LibraryHTML.escape).joined(separator: "\n") + "</code></pre>\n"
            }
            return html
        }

        /// A paragraph that is one image: a figure, its label the caption.
        private func figure(_ block: MarkdownXL.Block, in text: NSString) -> String? {
            let content = text.substring(with: block.contentRange).trimmingCharacters(in: .whitespaces)
            guard content.hasPrefix("!["), content.hasSuffix(")") else { return nil }
            let spans = MarkdownXL.inlineSpans(in: text, range: block.contentRange)
            guard let span = spans.first(where: { $0.kind == .image }),
                  text.substring(with: span.range) == content else { return nil }
            let caption = MarkdownXL.plainInline(text.substring(with: span.contentRange))
            guard let address = span.target, let source = imageSource(address) else {
                return caption.isEmpty ? "" : "<p class=\"caption\">\(LibraryHTML.escape(caption))</p>\n"
            }
            var html = "<figure><img src=\"\(LibraryHTML.escape(source))\" alt=\"\(LibraryHTML.escape(caption))\"/>"
            if !caption.isEmpty { html += "<figcaption>\(LibraryHTML.escape(caption))</figcaption>" }
            return html + "</figure>\n"
        }

        // MARK: Inline marks

        /// One block's text with its marks as elements.
        func inline(_ text: NSString, range: NSRange, notes: inout [(number: Int, html: String)],
                    allowsFootnotes: Bool = true) -> String {
            var opens: [Int: [String]] = [:], closes: [Int: [String]] = [:], inserts: [Int: String] = [:]
            var hidden = IndexSet()
            var literal = IndexSet()
            for span in MarkdownXL.inlineSpans(in: text, range: range) {
                var tags: (String, String)?
                switch span.kind {
                case .strong: tags = ("<strong>", "</strong>")
                case .emphasis: tags = ("<em>", "</em>")
                case .highlight: tags = ("<mark>", "</mark>")
                case .delete: tags = ("<del>", "</del>")
                case .code:
                    tags = ("<code>", "</code>")
                    literal.insert(integersIn: span.contentRange.location..<NSMaxRange(span.contentRange))
                case .link:
                    if let address = span.target, LibraryHTML.isWebAddress(address) {
                        tags = ("<a href=\"\(LibraryHTML.escape(address))\">", "</a>")
                    }
                case .comment:
                    hidden.insert(integersIn: span.range.location..<NSMaxRange(span.range))
                case .image:
                    hidden.insert(integersIn: span.range.location..<NSMaxRange(span.range))
                    if let address = span.target, let source = imageSource(address) {
                        let label = MarkdownXL.plainInline(text.substring(with: span.contentRange))
                        inserts[span.range.location, default: ""] +=
                            "<img src=\"\(LibraryHTML.escape(source))\" alt=\"\(LibraryHTML.escape(label))\"/>"
                    }
                case .footnote:
                    hidden.insert(integersIn: span.range.location..<NSMaxRange(span.range))
                    if allowsFootnotes, let note = span.target, !note.isEmpty {
                        footnoteNumber += 1
                        let number = footnoteNumber
                        let string = MarkdownXL.footnoteSource(span, in: text) as NSString
                        var nested: [(number: Int, html: String)] = []
                        let content = inline(string, range: NSRange(location: 0, length: string.length), notes: &nested,
                                             allowsFootnotes: false)
                        notes.append((number, content))
                        let kind = flavor == .book ? " epub:type=\"noteref\"" : ""
                        inserts[span.range.location, default: ""] +=
                            "<sup class=\"noteref\"><a id=\"fnref-\(number)\" href=\"#fn-\(number)\"\(kind)>\(number)</a></sup>"
                    }
                case .wikiLink, .tag:
                    break
                }
                if span.kind != .tag, span.kind != .comment, span.kind != .image, span.kind != .footnote {
                    for markup in span.markupRanges { hidden.insert(integersIn: markup.location..<NSMaxRange(markup)) }
                }
                if let tags, span.contentRange.length > 0 {
                    opens[span.contentRange.location, default: []].append(tags.0)
                    closes[NSMaxRange(span.contentRange), default: []].insert(tags.1, at: 0)
                }
            }
            var result = ""
            var index = range.location
            let end = NSMaxRange(range)
            while index < end {
                result += (closes[index] ?? []).joined()
                if let insert = inserts[index] { result += insert }
                result += (opens[index] ?? []).joined()
                if !hidden.contains(index) {
                    let unit = text.character(at: index)
                    if unit == 0x5C, !literal.contains(index), index + 1 < end, !hidden.contains(index + 1),
                       LibraryTextObject.isEscapable(text.character(at: index + 1)) {
                        index += 1
                    } else if unit == 0x3C, !literal.contains(index),
                              let length = LibraryTextObject.lineBreakLength(in: text, at: index, end: end) {
                        result += "<br/>"
                        index += length
                        continue
                    }
                    let composed = text.rangeOfComposedCharacterSequence(at: index)
                    result += LibraryHTML.escape(text.substring(with: composed))
                    index = NSMaxRange(composed)
                } else {
                    index += 1
                }
            }
            result += (closes[end] ?? []).joined()
            return result
        }
    }

    // MARK: Pages

    /// A web page.
    static func page(title: String, language: String, css: String, body: String) -> String {
        """
        <!DOCTYPE html>
        <html lang="\(escape(language))">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(title))</title>
        <style>
        \(css)</style>
        </head>
        <body>
        \(body)</body>
        </html>
        """
    }

    /// A book's XHTML file.
    static func xhtml(title: String, language: String, stylesheet: String, body: String, bodyClass: String? = nil) -> String {
        let classAttribute = bodyClass.map { " class=\"\($0)\"" } ?? ""
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" \
        xml:lang="\(escape(language))" lang="\(escape(language))">
        <head>
        <meta charset="utf-8"/>
        <title>\(escape(title))</title>
        <link rel="stylesheet" type="text/css" href="\(stylesheet)"/>
        </head>
        <body\(classAttribute)>
        \(body)</body>
        </html>
        """
    }

    /// A book's title page.
    static func titlePage(title: String, author: String) -> String {
        var html = "<section class=\"title-page\" epub:type=\"titlepage\">\n"
        html += "<h1 class=\"title\">\(escape(title))</h1>\n"
        if !author.isEmpty { html += "<p class=\"author\">\(escape(author))</p>\n" }
        return html + "</section>\n"
    }

    // MARK: Style sheets

    static func css(_ style: LibraryExportStyle, flavor: Flavor) -> String {
        let text = fontStack(style.textFont(size: 12), companion: style.cjkFamily)
        let heading = fontStack(style.headingFont(size: 12), companion: style.headingCJKFamily)
        let spacing = number(style.paragraphSpacing)
        let indent = number(style.firstLineIndent)
        var css = ""
        switch flavor {
        case .web:
            css += "body { font-family: \(text); font-size: \(number(style.fontSize))px; line-height: \(number(style.lineHeight)); "
                + "color: #1d1d1f; background: #ffffff; max-width: 38em; margin: 3em auto; padding: 0 1.5em; }\n"
        case .book:
            css += "body { font-family: \(text); line-height: \(number(style.lineHeight)); margin: 0 3%; }\n"
        }
        css += "p { margin: 0 0 \(spacing)em; text-indent: \(indent)em; text-align: \(style.justified ? "justify" : "start"); }\n"
        if style.firstLineIndent > 0 {
            css += "h1 + p, h2 + p, h3 + p, h4 + p, h5 + p, h6 + p, hr + p, ul + p, ol + p, blockquote + p, "
                + "figure + p, pre + p, table + p, section > p:first-child { text-indent: 0; }\n"
        }
        css += "h1, h2, h3, h4, h5, h6 { font-family: \(heading); font-weight: \(style.boldHeadings ? "bold" : "normal"); "
            + "line-height: 1.25; margin: 1.6em 0 0.6em; text-align: \(style.centeredHeadings ? "center" : "start"); "
            + "page-break-after: avoid; break-after: avoid; }\n"
        for (index, scale) in style.headingScales.enumerated() {
            css += "h\(index + 1) { font-size: \(number(Double(scale)))em; }\n"
        }
        var title = "h1, .title { "
        if style.titleColor.uppercased() != "000000" { title += "color: #\(style.titleColor); " }
        if style.uppercaseTitles { title += "text-transform: uppercase; " }
        css += title + "}\n"
        switch style.titleFlourish {
        case .none: break
        case .ornament: css += "h1::after, .title::after { content: \"\\00A0\\2767\"; }\n"
        case .rule: css += "h1, .title { border-bottom: 1px solid currentColor; padding-bottom: 0.3em; }\n"
        }
        if style.headingsStartPage { css += "h1 { page-break-before: always; break-before: page; }\n" }
        css += "a { color: #\(style.linkColor); text-decoration: none; }\n"
        css += """
        blockquote { margin: 1em 0; padding-left: 1em; border-left: 3px solid #d2d2d7; color: #48484a; }
        blockquote p { text-indent: 0; }
        code, pre { font-family: ui-monospace, Menlo, monospace; font-size: 0.9em; }
        pre { white-space: pre-wrap; background: #f5f5f7; padding: 0.8em 1em; border-radius: 6px; }
        mark { background: #fff2a8; color: inherit; }
        ul, ol { margin: 0 0 \(spacing)em; padding-left: 1.6em; }
        li { margin: 0.2em 0; }
        table { border-collapse: collapse; margin: 1em 0; }
        td, th { border: 1px solid #d2d2d7; padding: 0.3em 0.6em; text-align: start; }
        hr { border: 0; border-top: 1px solid #d2d2d7; height: 0; margin: 1.5em 0; }
        figure { margin: 1.2em 0; text-align: center; }
        img { max-width: 100%; height: auto; }
        figcaption, .caption { font-size: 0.85em; color: #6e6e73; text-align: center; text-indent: 0; }
        sup.noteref { line-height: 0; }
        sup.noteref a { text-decoration: none; }
        .footnotes { font-size: 0.85em; border-top: 1px solid #d2d2d7; margin-top: 2em; padding-top: 0.5em; }
        .footnote p { font-size: 0.85em; text-indent: 0; }
        .title-page { text-align: center; margin-top: 30%; }
        .title-page .title { font-size: 2.2em; margin-bottom: 0.8em; }
        .author { text-indent: 0; text-align: center; font-style: italic; }
        body.cover { margin: 0; padding: 0; text-align: center; }
        .cover img { max-width: 100%; max-height: 100%; }

        """
        switch style.sheetBreak {
        case .space: css += ".sheet + .sheet { margin-top: 2.5em; }\n"
        case .divider: css += ".sheet + .sheet::before { content: \"\"; display: block; border-top: 1px solid #d2d2d7; margin: 1.5em 0; }\n"
        case .page: css += ".sheet + .sheet { page-break-before: always; break-before: page; }\n"
        }
        return css
    }

    /// The colours a dark reading mode shows; for the preview only.
    static let darkPreviewCSS = """
    html, body { background: #1e1e1e !important; color: #e3e3e3 !important; }
    h1, h2, h3, h4, h5, h6, .title, .author, p, li, td, th { color: #e3e3e3 !important; }
    a { color: #6cb4ff !important; }
    blockquote { color: #b8b8b8 !important; border-color: #4a4a4a !important; }
    hr, .sheet + .sheet::before { border-color: #4a4a4a !important; }
    pre, code { background: #2a2a2a !important; }
    mark { background: #6b5d1a !important; color: #f0f0f0 !important; }

    """

    /// A CSS font list: the face, its companion for Chinese, a generic family.
    static func fontStack(_ font: NSFont, companion: String) -> String {
        let generic: String
        if font.fontDescriptor.symbolicTraits.contains(.monoSpace) {
            generic = "monospace"
        } else {
            generic = companion == "Songti SC" ? "serif" : "sans-serif"
        }
        guard let family = font.familyName, !family.hasPrefix(".") else {
            return "-apple-system, \"\(companion)\", \(generic)"
        }
        return "\"\(family)\", \"\(companion)\", \(generic)"
    }

    private static func number(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    static func isWebAddress(_ address: String) -> Bool {
        guard let scheme = URL(string: address)?.scheme?.lowercased() else { return false }
        return ["http", "https", "mailto", "tel", "ftp"].contains(scheme)
    }

    static func escape(_ string: String) -> String {
        LibraryDocx.escape(string)
    }
}
