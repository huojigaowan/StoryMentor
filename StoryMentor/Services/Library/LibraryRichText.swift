import AppKit

/// An image an address points at, for set text.
nonisolated struct LibraryRichImage: Equatable, Sendable {
    let data: Data
    let fileName: String
}

/// Sheets' Markdown set as a reader sees it: the 阅读视图 in the theme's
/// colours, PDF, DOCX and RTF in their export style's. Marks and comments
/// go; images, links and footnotes stay. Exports set text away from the
/// main thread, so nothing here touches the app's state.
nonisolated enum LibraryRichText {
    nonisolated struct Style {
        var font: NSFont
        /// Headings in a face of their own; nil sets them in the body face.
        var headingFont: NSFont?
        var headingScales: [CGFloat] = [1.9, 1.5, 1.25, 1.12, 1.05, 1.0]
        var boldHeadings = true
        var text: NSColor = .black
        var heading: NSColor?
        /// 一级标题 alone, when it differs from the others (an ePub title).
        var titleColor: NSColor?
        /// 一级标题 in capitals (Latin letters).
        var uppercaseTitles = false
        var quote = NSColor(white: 0.3, alpha: 1)
        var secondary = NSColor(white: 0.45, alpha: 1)
        var link = NSColor(red: 0, green: 0.36, blue: 0.75, alpha: 1)
        var highlight = NSColor(red: 1, green: 0.95, blue: 0.66, alpha: 1)
        var codeBackground: NSColor?
        var lineHeight: CGFloat = 1.45
        /// Room after a paragraph, in points.
        var paragraphSpacing: CGFloat = 7
        /// The first line of a paragraph, in points.
        var firstLineIndent: CGFloat = 0
        /// No indent for a paragraph after a heading, a divider or a list,
        /// as books set them.
        var indentsOnlyBetweenParagraphs = true
        var alignment: NSTextAlignment = .natural
        var headingAlignment: NSTextAlignment = .natural
        /// The text column, for tables and images.
        var textWidth: CGFloat = 450
        var maxImageHeight: CGFloat = 560
        var sheetBreak: SheetBreak = .space
        /// 标题 (level 1) begins a new page.
        var headingsStartPage = false
        /// [[双链]], #标签 and addresses without a scheme can be clicked (阅读视图).
        var linksSheets = false
        var showsImages = true
        /// Headings carry `headingLevelKey`, so pages keep them with what
        /// follows and Word knows them as headings.
        var marksHeadings = false

        typealias SheetBreak = LibrarySheetBreak

        init(font: NSFont) { self.font = font }
    }

    /// A heading's level (1–6) on its text and line end.
    static let headingLevelKey = NSAttributedString.Key("StoryMentorHeadingLevel")

    /// `.link` values the 阅读视图 handles itself.
    static let sheetLinkPrefix = "storymentor-sheet:"
    static let tagLinkPrefix = "storymentor-tag:"
    static let addressLinkPrefix = "storymentor-address:"

    /// What a click on a link in set text asks for.
    @MainActor
    static func target(ofLink value: Any) -> LibraryLinkTarget? {
        if let url = value as? URL { return .address(url.absoluteString) }
        guard let string = value as? String else { return nil }
        if string.hasPrefix(sheetLinkPrefix) { return .sheet(String(string.dropFirst(sheetLinkPrefix.count))) }
        if string.hasPrefix(tagLinkPrefix) { return .tag(String(string.dropFirst(tagLinkPrefix.count))) }
        if string.hasPrefix(addressLinkPrefix) { return .address(String(string.dropFirst(addressLinkPrefix.count))) }
        return .address(string)
    }

    /// The sheets one after another in `style`.
    static func render(_ sheets: [String], style: Style,
                       image: @escaping (String) -> LibraryRichImage? = { _ in nil }) -> NSAttributedString {
        let renderer = Renderer(style: style, image: image)
        for (index, sheet) in sheets.enumerated() {
            if index > 0 { renderer.breakSheet() }
            renderer.sheet(sheet)
        }
        return renderer.result
    }

    static func bold(_ font: NSFont) -> NSFont {
        let traits = font.fontDescriptor.symbolicTraits
        if traits.contains(.bold) { return font }
        if let converted = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits.union(.bold)),
                                  size: font.pointSize),
           converted.fontDescriptor.symbolicTraits.contains(.bold) {
            return converted
        }
        return .systemFont(ofSize: font.pointSize, weight: .bold)
    }

    static func italic(_ font: NSFont) -> NSFont? {
        let traits = font.fontDescriptor.symbolicTraits
        if traits.contains(.italic) { return font }
        guard let converted = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits.union(.italic)),
                                     size: font.pointSize) else { return nil }
        return converted.fontDescriptor.symbolicTraits.contains(.italic) ? converted : nil
    }

    static func resized(_ font: NSFont, by scale: CGFloat) -> NSFont {
        resized(font, to: (font.pointSize * scale).rounded())
    }

    static func resized(_ font: NSFont, to size: CGFloat) -> NSFont {
        guard abs(font.pointSize - size) > 0.01 else { return font }
        return NSFont(descriptor: font.fontDescriptor, size: size) ?? .systemFont(ofSize: size)
    }

    /// An image scaled into the column, kept with its bytes so RTF and
    /// DOCX carry it.
    static func attachment(_ image: LibraryRichImage, width: CGFloat, maxHeight: CGFloat) -> NSTextAttachment? {
        guard let picture = NSImage(data: image.data), picture.size.width > 0, picture.size.height > 0 else { return nil }
        let wrapper = FileWrapper(regularFileWithContents: image.data)
        wrapper.preferredFilename = image.fileName
        let attachment = NSTextAttachment(fileWrapper: wrapper)
        attachment.image = picture
        let scale = min(1, width / picture.size.width, maxHeight / picture.size.height)
        attachment.bounds = CGRect(x: 0, y: 0, width: (picture.size.width * scale).rounded(),
                                   height: (picture.size.height * scale).rounded())
        return attachment
    }

    nonisolated private final class Renderer {
        let style: Style
        let image: (String) -> LibraryRichImage?
        let result = NSMutableAttributedString()
        private var paragraphStyles: [String: NSParagraphStyle] = [:]
        /// The next paragraph's first line is indented.
        private var indentsNext = false
        /// Room the next paragraph keeps above it (after a list or code).
        private var roomBefore: CGFloat = 0
        private var footnotes: [String] = []
        private var footnoteNumber = 0
        private var tableRows = 0
        /// Nothing set since the last page break.
        private var atPageTop = false

        init(style: Style, image: @escaping (String) -> LibraryRichImage?) {
            self.style = style
            self.image = image
        }

        private var body: [NSAttributedString.Key: Any] {
            [.font: style.font, .foregroundColor: style.text, .paragraphStyle: paragraph()]
        }

        func paragraph(head: CGFloat = 0, first: CGFloat? = nil, before: CGFloat = 0, after: CGFloat? = nil,
                       alignment: NSTextAlignment? = nil, lineHeight: CGFloat? = nil,
                       tabs: [CGFloat] = []) -> NSParagraphStyle {
            let spacing = after ?? style.paragraphSpacing
            let key = "\(head)|\(first ?? head)|\(before)|\(spacing)|\((alignment ?? style.alignment).rawValue)|\(lineHeight ?? style.lineHeight)|\(tabs)"
            if let cached = paragraphStyles[key] { return cached }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineHeightMultiple = lineHeight ?? style.lineHeight
            paragraph.headIndent = head
            paragraph.firstLineHeadIndent = first ?? head
            paragraph.paragraphSpacingBefore = before
            paragraph.paragraphSpacing = spacing
            paragraph.alignment = alignment ?? style.alignment
            if !tabs.isEmpty {
                paragraph.tabStops = tabs.map { NSTextTab(textAlignment: .natural, location: $0) }
                paragraph.defaultTabInterval = tabs.last ?? 28
            }
            paragraphStyles[key] = paragraph
            return paragraph
        }

        private func takeRoomBefore() -> CGFloat {
            defer { roomBefore = 0 }
            return roomBefore
        }

        func breakSheet() {
            flushFootnotes()
            switch style.sheetBreak {
            case .space:
                roomBefore = max(roomBefore, style.font.pointSize * style.lineHeight * 1.5)
            case .divider:
                appendDivider()
            case .page:
                pageBreak()
            }
            indentsNext = false
        }

        private func pageBreak() {
            guard result.length > 0, !atPageTop else { return }
            result.append(NSAttributedString(string: "\u{000C}", attributes: body))
            atPageTop = true
        }

        /// A thin rule across the column: one tab to its far side, struck
        /// through, which every format here draws (RTF and Word as well).
        private func appendDivider() {
            var attributes = body
            attributes[.foregroundColor] = style.secondary
            attributes[.paragraphStyle] = paragraph(before: style.paragraphSpacing + takeRoomBefore(),
                                                    after: style.paragraphSpacing * 2, alignment: .natural,
                                                    lineHeight: 1, tabs: [max(1, style.textWidth - 1)])
            var rule = attributes
            rule[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            rule[.strikethroughColor] = style.secondary.withAlphaComponent(0.6)
            result.append(NSAttributedString(string: "\t", attributes: rule))
            result.append(NSAttributedString(string: "\n", attributes: attributes))
            atPageTop = false
            indentsNext = false
        }

        func sheet(_ markdown: String) {
            let text = markdown as NSString
            indentsNext = false
            tableRows = 0
            var previousWasList = false
            var previousWasCode = false
            for block in MarkdownXL.blocks(in: text) {
                if block.kind != .tableRow { tableRows = 0 }
                let isList = block.kind.isList
                if previousWasList, !isList, block.kind != .blank { roomBefore = max(roomBefore, style.paragraphSpacing) }
                if previousWasCode, block.kind != .code, block.kind != .codeFence, block.kind != .blank {
                    roomBefore = max(roomBefore, style.paragraphSpacing)
                }
                if block.kind != .blank {
                    previousWasList = isList
                    previousWasCode = block.kind == .code
                }
                switch block.kind {
                case .blank, .codeFence, .commentBlock:
                    continue
                case .heading(let level):
                    if style.headingsStartPage, level == 1 { pageBreak() }
                    let scale = style.headingScales[min(max(level, 1), 6) - 1]
                    var font = LibraryRichText.resized(style.headingFont ?? style.font,
                                                       to: (style.font.pointSize * scale).rounded())
                    if style.boldHeadings { font = LibraryRichText.bold(font) }
                    let before = (level <= 2 ? style.font.pointSize * 1.6 : style.font.pointSize) + takeRoomBefore()
                    let color = level == 1 ? (style.titleColor ?? style.heading ?? style.text) : (style.heading ?? style.text)
                    var attributes: [NSAttributedString.Key: Any] = [
                        .font: font, .foregroundColor: color,
                        .paragraphStyle: paragraph(before: result.length == 0 || atPageTop ? 0 : before,
                                                   after: style.font.pointSize * 0.7 + style.paragraphSpacing * 0.3,
                                                   alignment: style.headingAlignment, lineHeight: min(style.lineHeight, 1.25)),
                    ]
                    if style.marksHeadings { attributes[LibraryRichText.headingLevelKey] = level }
                    let line = NSMutableAttributedString(attributedString: inline(text, range: block.contentRange,
                                                                                  base: attributes))
                    if style.uppercaseTitles, level == 1 {
                        // Run by run, so bold and links keep their places.
                        line.enumerateAttributes(in: NSRange(location: 0, length: line.length)) { _, range, _ in
                            let upper = (line.string as NSString).substring(with: range).uppercased()
                            if (upper as NSString).length == range.length { line.replaceCharacters(in: range, with: upper) }
                        }
                    }
                    appendLine(line, attributes: attributes)
                    indentsNext = false
                case .unorderedList(let level), .task(let level, _), .orderedList(let level):
                    let size = style.font.pointSize
                    let indent = size * 1.7 * CGFloat(level + 1)
                    let marker: String
                    switch block.kind {
                    case .task(_, let done): marker = done ? "☑︎" : "☐"
                    case .orderedList: marker = text.substring(with: block.markerRange).trimmingCharacters(in: .whitespaces)
                    default: marker = "•"
                    }
                    var attributes = body
                    attributes[.paragraphStyle] = paragraph(head: indent, first: indent - size * 1.4,
                                                            before: takeRoomBefore(), after: size * 0.3,
                                                            alignment: .natural, tabs: [indent])
                    let line = NSMutableAttributedString(string: marker + "\t", attributes: attributes)
                    line.append(inline(text, range: block.contentRange, base: attributes))
                    if case .task(_, true) = block.kind {
                        line.addAttribute(.foregroundColor, value: style.secondary, range: NSRange(location: 0, length: line.length))
                    }
                    appendLine(line, attributes: attributes)
                    indentsNext = false
                case .quote:
                    var attributes = body
                    attributes[.foregroundColor] = style.quote
                    let size = style.font.pointSize
                    attributes[.paragraphStyle] = paragraph(head: size * 1.8, before: takeRoomBefore())
                    appendLine(inline(text, range: block.contentRange, base: attributes), attributes: attributes)
                    indentsNext = false
                case .code:
                    var attributes = body
                    attributes[.font] = NSFont.monospacedSystemFont(ofSize: (style.font.pointSize * 0.88).rounded(),
                                                                     weight: .regular)
                    attributes[.paragraphStyle] = paragraph(head: style.font.pointSize, before: takeRoomBefore(),
                                                            after: 0, alignment: .natural, lineHeight: 1.25)
                    if let background = style.codeBackground { attributes[.backgroundColor] = background }
                    let code = text.substring(with: block.contentRange)
                    appendLine(NSAttributedString(string: code.isEmpty ? " " : code, attributes: attributes),
                               attributes: attributes)
                    indentsNext = false
                case .divider:
                    appendDivider()
                case .tableRow:
                    table(block, in: text)
                    indentsNext = false
                case .paragraph:
                    if let picture = soleImage(in: block, of: text) {
                        appendImage(picture.image, caption: picture.caption)
                        continue
                    }
                    var attributes = body
                    let indent = indentsNext || !style.indentsOnlyBetweenParagraphs ? style.firstLineIndent : 0
                    attributes[.paragraphStyle] = paragraph(first: indent, before: takeRoomBefore())
                    let line = inline(text, range: block.contentRange, base: attributes)
                    guard line.length > 0 else { continue }
                    appendLine(line, attributes: attributes)
                    indentsNext = true
                }
            }
            flushFootnotes()
        }

        private func appendLine(_ line: NSAttributedString, attributes: [NSAttributedString.Key: Any]) {
            result.append(line)
            result.append(NSAttributedString(string: "\n", attributes: attributes))
            atPageTop = false
        }

        // MARK: Tables

        /// A row of a table, its cells as GFM reads them, side by side on tabs.
        private func table(_ block: MarkdownXL.Block, in text: NSString) {
            guard let row = block.table, row.role != .delimiter else { return }
            // Cells past the table's columns are shown, as the editor shows them.
            let cells = row.cells + row.extra
            tableRows += 1
            let width = style.textWidth / CGFloat(max(cells.count, 1))
            let tabs = (1..<max(cells.count, 2)).map { CGFloat($0) * width }
            var attributes = body
            if row.role == .header { attributes[.font] = LibraryRichText.bold(style.font) }
            attributes[.paragraphStyle] = paragraph(before: takeRoomBefore(), after: style.font.pointSize * 0.35,
                                                    alignment: .natural, tabs: tabs)
            let line = NSMutableAttributedString()
            for (index, cell) in cells.enumerated() {
                if index > 0 { line.append(NSAttributedString(string: "\t", attributes: attributes)) }
                line.append(inline(text, range: cell, base: attributes))
            }
            appendLine(line, attributes: attributes)
        }

        // MARK: Images

        private func soleImage(in block: MarkdownXL.Block, of text: NSString) -> (image: LibraryRichImage?, caption: String)? {
            guard style.showsImages else { return nil }
            let content = text.substring(with: block.contentRange)
            let trimmed = content.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("!["), trimmed.hasSuffix(")") else { return nil }
            let spans = MarkdownXL.inlineSpans(in: text, range: block.contentRange)
            guard let span = spans.first(where: { $0.kind == .image }),
                  (text.substring(with: span.range) as String) == trimmed else { return nil }
            return (span.target.flatMap(image), text.substring(with: span.contentRange))
        }

        private func appendImage(_ picture: LibraryRichImage?, caption: String) {
            let before = style.paragraphSpacing + takeRoomBefore()
            if let picture,
               let attachment = LibraryRichText.attachment(picture, width: style.textWidth, maxHeight: style.maxImageHeight) {
                var attributes = body
                attributes[.paragraphStyle] = paragraph(before: before, after: caption.isEmpty ? style.paragraphSpacing * 2 : 4,
                                                        alignment: .center, lineHeight: 1)
                let line = NSMutableAttributedString(attachment: attachment)
                line.addAttributes(attributes, range: NSRange(location: 0, length: line.length))
                appendLine(line, attributes: attributes)
            }
            if !caption.isEmpty {
                var attributes = body
                attributes[.font] = LibraryRichText.resized(style.font, by: 0.85)
                attributes[.foregroundColor] = style.secondary
                attributes[.paragraphStyle] = paragraph(before: picture == nil ? before : 0, after: style.paragraphSpacing * 2,
                                                        alignment: .center)
                appendLine(NSAttributedString(string: MarkdownXL.plainInline(caption), attributes: attributes),
                           attributes: attributes)
            }
            indentsNext = false
        }

        // MARK: Footnotes

        /// The sheet's footnotes below it, numbered on through the document.
        private func flushFootnotes() {
            guard !footnotes.isEmpty else { return }
            var rule = body
            rule[.foregroundColor] = style.secondary
            rule[.paragraphStyle] = paragraph(before: style.paragraphSpacing * 2, after: style.paragraphSpacing * 0.5,
                                              alignment: .natural)
            result.append(NSAttributedString(string: "——\n", attributes: rule))
            atPageTop = false
            let first = footnoteNumber - footnotes.count + 1
            for (offset, note) in footnotes.enumerated() {
                var attributes = body
                attributes[.font] = LibraryRichText.resized(style.font, by: 0.85)
                attributes[.paragraphStyle] = paragraph(after: style.paragraphSpacing * 0.4, alignment: .natural)
                let line = NSMutableAttributedString(string: "\(first + offset)\u{2002}", attributes: attributes)
                let string = note as NSString
                line.append(inline(string, range: NSRange(location: 0, length: string.length), base: attributes,
                                   allowsFootnotes: false))
                appendLine(line, attributes: attributes)
            }
            footnotes.removeAll()
        }

        // MARK: Inline marks

        func inline(_ text: NSString, range: NSRange, base: [NSAttributedString.Key: Any],
                    allowsFootnotes: Bool = true) -> NSAttributedString {
            let content = NSMutableAttributedString(string: text.substring(with: range), attributes: base)
            let baseFont = base[.font] as? NSFont ?? style.font
            var hidden = IndexSet()
            var replaced = IndexSet()
            var literal = IndexSet()
            var replacements: [(range: NSRange, with: NSAttributedString)] = []
            func local(_ span: NSRange) -> NSRange {
                NSRange(location: span.location - range.location, length: span.length)
            }
            func changeFonts(in span: NSRange, _ change: (NSFont) -> NSFont) {
                guard span.length > 0 else { return }
                content.enumerateAttribute(.font, in: span) { value, part, _ in
                    content.addAttribute(.font, value: change(value as? NSFont ?? baseFont), range: part)
                }
            }
            for span in MarkdownXL.inlineSpans(in: text, range: range) {
                let inside = local(span.contentRange)
                switch span.kind {
                case .strong:
                    changeFonts(in: inside) { LibraryRichText.bold($0) }
                case .emphasis:
                    var oblique: [NSRange] = []
                    content.enumerateAttribute(.font, in: inside) { value, part, _ in
                        let font = value as? NSFont ?? baseFont
                        if let italic = LibraryRichText.italic(font) {
                            content.addAttribute(.font, value: italic, range: part)
                        } else {
                            oblique.append(part)
                        }
                    }
                    for part in oblique { content.addAttribute(.obliqueness, value: 0.16, range: part) }
                case .highlight:
                    content.addAttribute(.backgroundColor, value: style.highlight, range: inside)
                case .delete:
                    content.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: inside)
                case .code:
                    literal.insert(integersIn: span.contentRange.location..<NSMaxRange(span.contentRange))
                    changeFonts(in: inside) {
                        NSFont.monospacedSystemFont(ofSize: ($0.pointSize * 0.9).rounded(), weight: .regular)
                    }
                    if let background = style.codeBackground {
                        content.addAttribute(.backgroundColor, value: background, range: inside)
                    }
                case .link:
                    content.addAttribute(.foregroundColor, value: style.link, range: inside)
                    if let address = span.target, !address.isEmpty {
                        if let url = URL(string: address), url.scheme != nil {
                            content.addAttribute(.link, value: url, range: inside)
                        } else if style.linksSheets {
                            content.addAttribute(.link, value: LibraryRichText.addressLinkPrefix + address, range: inside)
                        }
                    }
                case .wikiLink:
                    if style.linksSheets, let target = span.target, !target.isEmpty || span.fragment != nil {
                        content.addAttribute(.foregroundColor, value: style.link, range: inside)
                        content.addAttribute(.link, value: LibraryRichText.sheetLinkPrefix + target
                                             + (span.fragment.map { "#" + $0 } ?? ""), range: inside)
                    }
                case .tag:
                    if style.linksSheets, let name = span.target {
                        content.addAttribute(.foregroundColor, value: style.link, range: local(span.range))
                        content.addAttribute(.link, value: LibraryRichText.tagLinkPrefix + name, range: local(span.range))
                    }
                case .comment:
                    hidden.insert(integersIn: span.range.location..<NSMaxRange(span.range))
                case .image:
                    replaced.insert(integersIn: span.range.location..<NSMaxRange(span.range))
                    var picture: NSAttributedString?
                    if style.showsImages, let address = span.target, let found = image(address),
                       let attachment = LibraryRichText.attachment(found, width: style.textWidth,
                                                                   maxHeight: style.maxImageHeight) {
                        let string = NSMutableAttributedString(attachment: attachment)
                        string.addAttributes(base, range: NSRange(location: 0, length: string.length))
                        picture = string
                    }
                    replacements.append((span.range, picture ?? NSAttributedString()))
                case .footnote:
                    replaced.insert(integersIn: span.range.location..<NSMaxRange(span.range))
                    guard allowsFootnotes, let note = span.target, !note.isEmpty else {
                        replacements.append((span.range, NSAttributedString()))
                        continue
                    }
                    footnotes.append(MarkdownXL.footnoteSource(span, in: text))
                    footnoteNumber += 1
                    var attributes = base
                    attributes[.font] = LibraryRichText.resized(baseFont, by: 0.65)
                    attributes[.baselineOffset] = (baseFont.pointSize * 0.38).rounded()
                    replacements.append((span.range, NSAttributedString(string: "\(footnoteNumber)", attributes: attributes)))
                }
                if span.kind != .tag, span.kind != .image, span.kind != .footnote {
                    for markup in span.markupRanges { hidden.insert(integersIn: markup.location..<NSMaxRange(markup)) }
                }
            }
            // Escapes: “\*” is a plain star.
            var offset = range.location
            while offset < NSMaxRange(range) {
                if text.character(at: offset) == 0x5C, !hidden.contains(offset), !replaced.contains(offset),
                   !literal.contains(offset), offset + 1 < NSMaxRange(range),
                   LibraryTextObject.isEscapable(text.character(at: offset + 1)) {
                    hidden.insert(offset)
                    offset += 2
                } else if text.character(at: offset) == 0x3C, !hidden.contains(offset), !replaced.contains(offset),
                          !literal.contains(offset),
                          let length = LibraryTextObject.lineBreakLength(in: text, at: offset, end: NSMaxRange(range)) {
                    let token = NSRange(location: offset, length: length)
                    replaced.insert(integersIn: offset..<(offset + length))
                    let attributes = content.attributes(at: offset - range.location, effectiveRange: nil)
                    replacements.append((token, NSAttributedString(string: "\n", attributes: attributes)))
                    offset += length
                } else {
                    offset += 1
                }
            }
            hidden.subtract(replaced)
            var edits = replacements
            for part in hidden.rangeView {
                edits.append((NSRange(location: part.lowerBound, length: part.count), NSAttributedString()))
            }
            for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
                let target = local(edit.range)
                guard target.location >= 0, NSMaxRange(target) <= content.length else { continue }
                content.replaceCharacters(in: target, with: edit.with)
            }
            return content
        }
    }
}
