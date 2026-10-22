import AppKit
import SwiftUI

extension NSAttributedString.Key {
    /// A colour drawn behind the whole line, edge to edge: the 突出显示颜色 a
    /// theme gives a block (Freestraction's quotes).
    static let libraryLineBand = NSAttributedString.Key("StoryMentorLibraryLineBand")
    /// The line between two sheets edited together; drawn as a rule.
    static let librarySheetBreak = NSAttributedString.Key("StoryMentorLibrarySheetBreak")
    /// On a line with images: their addresses, one per line. The line keeps
    /// room below it, where the previews are drawn.
    nonisolated static let libraryImage = NSAttributedString.Key("StoryMentorLibraryImage")
    /// On a mark or a hidden address: what typing beside it takes instead.
    static let libraryMarkTyping = NSAttributedString.Key("StoryMentorLibraryMarkTyping")
    /// A divider (---): its line draws a rule across the column.
    nonisolated static let libraryDivider = NSAttributedString.Key("StoryMentorLibraryDivider")
}

/// The font and colour of the words a mark stands beside, so what the
/// input method composes next to a mark is not drawn as one.
final class LibraryMarkTyping: NSObject {
    let font: NSFont
    let color: NSColor

    init(font: NSFont, color: NSColor) {
        self.font = font
        self.color = color
    }
}

/// How the 文库 editor sets its text: the theme's colours for the window's
/// appearance, and the author's font, line height, spacing and line width.
struct LibraryTextStyle: Equatable {
    var theme: EditorTheme
    var isDark: Bool
    var fontName: String
    var fontSize: CGFloat
    var lineHeight: CGFloat
    /// Space after a paragraph, in lines of the text font.
    var paragraphSpacing: CGFloat
    /// The first line of a paragraph, in characters.
    var firstLineIndent: CGFloat
    /// The text column, in characters (the width of “n”).
    var lineWidth: CGFloat
    /// The tags being read; a change restyles the open sheets.
    var markup = LibraryMarkupSet.markdownXL
    /// 插入点: the text colour, or the system accent.
    var caretUsesTextColor = false
    /// 图片预览: the lines an image preview takes below its line; 0 shows none.
    var imagePreviewLines = 4

    var palette: EditorTheme.Palette { theme.palette(dark: isDark) }

    var font: NSFont { EditorPreferences.font(named: fontName, size: Double(fontSize)) }

    /// Room left of the column for hanging heading marks; the same on the
    /// right keeps the column centred.
    var gutter: CGFloat { (fontSize * 3).rounded() }

    var columnWidth: CGFloat {
        let n = ("n" as NSString).size(withAttributes: [.font: font]).width
        return (lineWidth * n).rounded()
    }

    /// An image preview's height: so many lines of text.
    var imagePreviewHeight: CGFloat {
        (CGFloat(imagePreviewLines) * fontSize * lineHeight).rounded()
    }

    /// Room above and below a preview.
    var imageGap: CGFloat { (fontSize * 0.6).rounded() }
}

/// Gives the editor's Markdown its attributes, a line at a time. The text
/// itself never changes here. As in Ulysses, marks stay in the text, small
/// and faint in the theme's colour, and a link shows only its words: its
/// address is kept out of sight (and shown as the words' tooltip).
@MainActor
final class LibraryTextStyler {
    let style: LibraryTextStyle
    let palette: EditorTheme.Palette
    let bodyFont: NSFont
    let boldFont: NSFont
    let monoFont: NSFont
    let quoteFont: NSFont
    private let headingFonts: [NSFont]
    private let definitions: [ThemeDefinition: ResolvedThemeStyle]
    /// The theme sets some lines on a band, which the editor draws behind them.
    let hasBands: Bool
    private var paragraphStyles: [ParagraphKey: NSParagraphStyle] = [:]
    private var markFonts: [String: NSFont] = [:]

    /// Longer lines keep their addresses in sight: finding the one beside
    /// the caret would read the whole line on every move.
    static let revealLimit = 20_000
    private static let hiddenFont = NSFont.systemFont(ofSize: 0.01)

    /// The line being set: its words' font and colour, and whether it hides
    /// addresses.
    private var lineFont: NSFont
    private var lineColor: NSColor
    private var lineTyping: LibraryMarkTyping?
    private var lineHidesAddresses = true

    private struct ParagraphKey: Hashable {
        let firstLine: CGFloat
        let head: CGFloat
        let lineHeight: CGFloat
        let spacing: CGFloat
        let extra: CGFloat
    }

    init(style: LibraryTextStyle) {
        self.style = style
        let palette = style.palette
        self.palette = palette
        var definitions: [ThemeDefinition: ResolvedThemeStyle] = [:]
        for definition in ThemeDefinition.allCases { definitions[definition] = palette.resolved(definition) }
        self.definitions = definitions
        hasBands = definitions.values.contains { $0.highlight != nil }
        bodyFont = style.font
        boldFont = Self.bold(bodyFont)
        monoFont = .monospacedSystemFont(ofSize: (style.fontSize * 0.92).rounded(), weight: .regular)
        headingFonts = (1...6).map { level in
            let heading = palette.resolved(.heading(level))
            let scaled = Self.resized(style.font, to: style.fontSize * heading.scale)
            return heading.bold ? Self.bold(scaled) : scaled
        }
        let quote = palette.resolved(.quote)
        let quoteSized = Self.resized(style.font, to: style.fontSize * quote.scale)
        quoteFont = quote.bold ? Self.bold(quoteSized) : quoteSized
        lineFont = bodyFont
        lineColor = palette.text
    }

    static func bold(_ font: NSFont) -> NSFont {
        let converted = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        if converted.fontDescriptor.symbolicTraits.contains(.bold) { return converted }
        return .systemFont(ofSize: font.pointSize, weight: .bold)
    }

    static func resized(_ font: NSFont, to size: CGFloat) -> NSFont {
        guard abs(font.pointSize - size) > 0.01 else { return font }
        return NSFont(descriptor: font.fontDescriptor, size: size) ?? .systemFont(ofSize: size)
    }

    func headingFont(_ level: Int) -> NSFont {
        headingFonts[min(max(level, 1), 6) - 1]
    }

    /// A mark beside words set in `font`: Ulysses draws its tags small.
    func markFont(_ font: NSFont) -> NSFont {
        let key = "\(font.fontName) \(font.pointSize)"
        if let cached = markFonts[key] { return cached }
        let small = Self.resized(font, to: max(7, (font.pointSize * 0.62).rounded()))
        markFonts[key] = small
        return small
    }

    /// How the theme sets `definition`, for this window's appearance.
    func definition(_ definition: ThemeDefinition) -> ResolvedThemeStyle {
        definitions[definition] ?? palette.resolved(definition)
    }

    /// What typing on an empty line gets.
    var typingAttributes: [NSAttributedString.Key: Any] {
        [.font: bodyFont, .foregroundColor: palette.text,
         .paragraphStyle: paragraph(firstLine: style.gutter, head: style.gutter)]
    }

    /// `extra` is room kept below the line (image previews).
    private func paragraph(firstLine: CGFloat, head: CGFloat, lineHeight: CGFloat? = nil,
                           extra: CGFloat = 0) -> NSParagraphStyle {
        let key = ParagraphKey(firstLine: firstLine.rounded(), head: head.rounded(),
                               lineHeight: lineHeight ?? style.lineHeight,
                               spacing: style.paragraphSpacing, extra: extra)
        if let cached = paragraphStyles[key] { return cached }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = key.lineHeight
        paragraph.paragraphSpacing = (style.paragraphSpacing * style.fontSize * style.lineHeight).rounded() + extra
        paragraph.firstLineHeadIndent = key.firstLine
        paragraph.headIndent = key.head
        paragraph.tailIndent = -style.gutter
        paragraph.lineBreakStrategy = .standard
        paragraphStyles[key] = paragraph
        return paragraph
    }

    private func width(of string: String, font: NSFont) -> CGFloat {
        (string as NSString).size(withAttributes: [.font: font]).width
    }

    // MARK: Styling

    /// Restyles the lines touching `range`, or the whole text when nil.
    /// `blocks`, when given, reads the lines' blocks (the editor keeps a map
    /// of them); otherwise they are read here, in their context. Returns the
    /// range that was styled.
    @discardableResult
    func restyle(_ storage: NSTextStorage, around range: NSRange?,
                 blocks: ((NSRange) -> [MarkdownXL.Block])? = nil) -> NSRange {
        // The storage's own string: bridging `storage.string` copies a long text each time.
        let text: NSString = storage.mutableString
        let length = text.length
        guard length > 0 else { return NSRange(location: 0, length: 0) }
        let target: NSRange
        if let range {
            let start = min(max(0, range.location), length)
            let end = min(max(start, NSMaxRange(range)), length)
            target = text.lineRange(for: NSRange(location: start, length: end - start))
        } else {
            target = NSRange(location: 0, length: length)
        }
        let read = blocks?(target)
            ?? (range == nil ? MarkdownXL.blocks(in: text) : MarkdownXL.blocks(in: text, around: target))
        storage.beginEditing()
        for block in read { apply(block, to: storage, text: text) }
        storage.endEditing()
        return target
    }

    private func apply(_ block: MarkdownXL.Block, to storage: NSTextStorage, text: NSString) {
        let line = text.lineRange(for: NSRange(location: block.range.location, length: 0))
        guard line.length > 0 else { return }
        let gutter = style.gutter
        if block.range.length == 1, text.character(at: block.range.location) == 0x2063 {
            // Between two sheets: an empty line the editor draws a rule across.
            storage.setAttributes([.font: bodyFont, .foregroundColor: palette.marker, .librarySheetBreak: true,
                                   .paragraphStyle: paragraph(firstLine: gutter, head: gutter)], range: line)
            return
        }
        let marker = block.markerRange.length > 0 ? text.substring(with: block.markerRange) : ""
        let spans = block.kind.hasInlineMarks && block.contentRange.length > 0
            ? MarkdownXL.inlineSpans(of: block, in: text) : []
        // Images now occupy their own attachment in the display paragraph.
        let extra: CGFloat = 0
        var base: [NSAttributedString.Key: Any]
        var markerAttributes: [NSAttributedString.Key: Any]?
        /// The definition whose italic, underline and strike the words take.
        var lineDefinition: ResolvedThemeStyle?

        switch block.kind {
        case .paragraph, .tableRow:
            let indent = block.kind == .paragraph ? style.firstLineIndent * style.fontSize : 0
            base = [.font: bodyFont, .foregroundColor: palette.text,
                    .paragraphStyle: paragraph(firstLine: gutter + indent, head: gutter, extra: extra)]
        case .blank:
            base = typingAttributes
        case .heading(let level):
            let heading = definition(.heading(level))
            let font = headingFont(level)
            // The mark hangs left of the column, as Ulysses sets it: in the
            // text's own size, small beside a large heading.
            let markFont = heading.scale > 1.05 ? self.markFont(boldFont) : font
            let hang = width(of: marker, font: markFont)
            base = [.font: font, .foregroundColor: heading.text ?? palette.text,
                    .paragraphStyle: paragraph(firstLine: max(0, gutter - hang), head: gutter,
                                               lineHeight: heading.scale > 1.3 ? 1.15 : nil, extra: extra)]
            band(heading, into: &base)
            markerAttributes = [.font: markFont, .foregroundColor: heading.mark ?? palette.marker]
            lineDefinition = heading
        case .unorderedList, .orderedList, .task:
            let list = definition(listDefinition(block.kind))
            let start = gutter + (style.fontSize * 1.5).rounded()
            base = [.font: bodyFont, .foregroundColor: list.text ?? palette.text,
                    .paragraphStyle: paragraph(firstLine: start, head: start + width(of: marker, font: bodyFont),
                                               extra: extra)]
            band(list, into: &base)
            markerAttributes = [.foregroundColor: list.mark ?? palette.marker]
            if case .task(_, true) = block.kind {
                base[.foregroundColor] = palette.comment
                base[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
        case .quote:
            let quote = definition(.quote)
            let markFont = quote.scale > 1.05 ? self.markFont(bodyFont) : bodyFont
            base = [.font: quoteFont, .foregroundColor: quote.text ?? palette.text,
                    .paragraphStyle: paragraph(firstLine: gutter, head: gutter + width(of: marker, font: markFont),
                                               lineHeight: quote.scale > 1.2 ? 1.3 : nil, extra: extra)]
            band(quote, into: &base)
            markerAttributes = [.font: markFont, .foregroundColor: quote.mark ?? palette.marker]
            lineDefinition = quote
        case .commentBlock:
            let comment = definition(.commentBlock)
            base = [.font: bodyFont, .foregroundColor: comment.text ?? comment.mark ?? palette.comment,
                    .paragraphStyle: paragraph(firstLine: gutter, head: gutter)]
            band(comment, into: &base)
        case .codeFence:
            let mark = definition(.codeBlock)
            base = [.font: monoFont, .foregroundColor: mark.mark ?? palette.marker,
                    .paragraphStyle: paragraph(firstLine: gutter, head: gutter)]
            band(mark, into: &base)
        case .divider:
            // The marks hang small left of the column, as a heading's do; the
            // editor draws the rule across the column.
            let mark = definition(.divider)
            let markFont = self.markFont(bodyFont)
            let hang = width(of: marker, font: markFont) + (style.fontSize * 0.4).rounded()
            base = [.font: bodyFont, .foregroundColor: mark.mark ?? palette.marker, .libraryDivider: true,
                    .paragraphStyle: paragraph(firstLine: max(0, gutter - hang), head: gutter)]
            band(mark, into: &base)
            markerAttributes = [.font: markFont, .foregroundColor: mark.mark ?? palette.marker]
        case .code:
            let code = definition(.codeBlock)
            base = [.font: monoFont, .foregroundColor: code.text ?? palette.text,
                    .paragraphStyle: paragraph(firstLine: gutter, head: gutter)]
            band(code, into: &base)
            markerAttributes = [.foregroundColor: code.mark ?? palette.marker]
        }
        storage.setAttributes(base, range: line)
        lineFont = base[.font] as? NSFont ?? bodyFont
        lineColor = base[.foregroundColor] as? NSColor ?? palette.text
        lineTyping = nil
        lineHidesAddresses = line.length <= Self.revealLimit
        if var markerAttributes, block.markerRange.length > 0 || block.closingRange.length > 0 {
            markerAttributes[.libraryMarkTyping] = typingBesideMarks
            if block.markerRange.length > 0 { storage.addAttributes(markerAttributes, range: block.markerRange) }
            // A heading's closing #s are marks as well.
            if block.closingRange.length > 0 { storage.addAttributes(markerAttributes, range: block.closingRange) }
        }
        if let lineDefinition, block.contentRange.length > 0 {
            var words: [NSAttributedString.Key: Any] = [:]
            if lineDefinition.italic { words[.obliqueness] = 0.16 }
            if lineDefinition.underline { words[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if lineDefinition.strikethrough { words[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if !words.isEmpty { storage.addAttributes(words, range: block.contentRange) }
        }
        if let row = block.table {
            switch row.role {
            case .delimiter:
                storage.addAttribute(.foregroundColor, value: palette.marker, range: block.contentRange)
            case .header:
                for cell in row.cells where cell.length > 0 { storage.addAttribute(.font, value: boldFont, range: cell) }
                dimPipes(in: block.contentRange, cells: row.cells + row.extra, storage: storage, text: text)
            case .body:
                dimPipes(in: block.contentRange, cells: row.cells + row.extra, storage: storage, text: text)
            }
        }
        let font = base[.font] as? NSFont ?? bodyFont
        for span in spans { apply(span, baseFont: font, to: storage) }
    }

    private func listDefinition(_ kind: MarkdownXL.BlockKind) -> ThemeDefinition {
        switch kind {
        case .orderedList: .orderedList
        case .task: .task
        default: .unorderedList
        }
    }

    /// A block's 突出显示颜色 runs behind its whole line.
    private func band(_ definition: ResolvedThemeStyle, into attributes: inout [NSAttributedString.Key: Any]) {
        if let highlight = definition.highlight { attributes[.libraryLineBand] = highlight }
    }

    /// The pipes between a row's cells; one written in a cell (`\|`) is text.
    private func dimPipes(in range: NSRange, cells: [NSRange], storage: NSTextStorage, text: NSString) {
        for offset in range.location..<NSMaxRange(range) where text.character(at: offset) == 0x7C
            && !cells.contains(where: { NSLocationInRange(offset, $0) }) {
            storage.addAttribute(.foregroundColor, value: palette.marker, range: NSRange(location: offset, length: 1))
        }
    }

    private func apply(_ span: MarkdownXL.InlineSpan, baseFont: NSFont, to storage: NSTextStorage) {
        switch span.kind {
        case .strong:
            setInline(.strong, words: span.contentRange, marks: span.markupRanges, baseFont: baseFont, in: storage)
        case .emphasis:
            setInline(.emphasis, words: span.contentRange, marks: span.markupRanges, baseFont: baseFont, in: storage)
        case .highlight:
            setInline(.highlight, words: span.contentRange, marks: span.markupRanges, baseFont: baseFont, in: storage)
        case .delete:
            setInline(.delete, words: span.contentRange, marks: span.markupRanges, baseFont: baseFont, in: storage)
        case .comment:
            // A comment is read as one piece, its marks inside the band.
            setInline(.comment, words: span.range, marks: span.markupRanges, baseFont: baseFont, in: storage)
        case .code:
            let mono = NSFont.monospacedSystemFont(ofSize: (baseFont.pointSize * 0.92).rounded(), weight: .regular)
            storage.addAttribute(.font, value: mono, range: span.contentRange)
            setInline(.code, words: span.contentRange, marks: span.markupRanges, baseFont: mono, in: storage)
        case .link, .wikiLink, .image:
            let name: ThemeDefinition = span.kind == .image ? .image : .link
            let markColor = definition(name).mark ?? palette.marker
            let parts = Self.addressParts(of: span)
            if span.kind == .image { storage.addAttribute(.foregroundColor, value: markColor, range: span.range) }
            setInline(name, words: span.contentRange, marks: parts.marks, baseFont: baseFont, in: storage)
            if let address = parts.address {
                if lineHidesAddresses {
                    hide(address, in: storage)
                    // The address out of sight is still read where the words are.
                    if span.contentRange.length > 0 {
                        let written = storage.mutableString.substring(with: address)
                        storage.addAttribute(.toolTip, value: written.trimmingCharacters(in: Self.addressTrim),
                                             range: span.contentRange)
                    }
                } else {
                    setMarks([address], color: markColor, font: baseFont, in: storage)
                }
            }
        case .footnote:
            // [^脚注]: the brackets small, the name in the 脚注 colour.
            let color = definition(.footnote).mark ?? palette.marker
            storage.addAttribute(.foregroundColor, value: color, range: span.range)
            if span.range.length > 3 {
                setMarks([NSRange(location: span.range.location, length: 2),
                          NSRange(location: NSMaxRange(span.range) - 1, length: 1)],
                         color: color, font: baseFont, in: storage)
            }
        case .tag:
            // “#” takes the tag's colour unless the theme dims it; a tag is
            // read whole, so it keeps the words' size.
            let tag = definition(.tag)
            setInline(.tag, words: span.range, marks: tag.mark == nil ? [] : span.markupRanges,
                      smallMarks: false, baseFont: baseFont, in: storage)
        }
    }

    /// A link's or image's marks, and its address: “(地址)”, or a 双链's
    /// “标题|”. Nil when there is none to hide.
    static func addressParts(of span: MarkdownXL.InlineSpan) -> (marks: [NSRange], address: NSRange?) {
        switch span.kind {
        case .link, .image:
            // The second mark is “](地址)”.
            guard span.markupRanges.count == 2, span.markupRanges[1].length > 1 else { return (span.markupRanges, nil) }
            let close = span.markupRanges[1]
            return ([span.markupRanges[0], NSRange(location: close.location, length: 1)],
                    NSRange(location: close.location + 1, length: close.length - 1))
        case .wikiLink where span.markupRanges.count > 2:
            return (Array(span.markupRanges.prefix(2)), span.markupRanges[2])
        default:
            return (span.markupRanges, nil)
        }
    }

    /// Around an address as written: “(” “)” “|”.
    private static let addressTrim = CharacterSet(charactersIn: "()|").union(.whitespaces)

    /// What typing beside this line's marks takes: its words' font and colour.
    private var typingBesideMarks: LibraryMarkTyping {
        if let lineTyping { return lineTyping }
        let typing = LibraryMarkTyping(font: lineFont, color: lineColor)
        lineTyping = typing
        return typing
    }

    /// Marks beside words set in `font`: small, in `color`.
    private func setMarks(_ ranges: [NSRange], color: NSColor, font: NSFont, in storage: NSTextStorage) {
        let attributes: [NSAttributedString.Key: Any] = [.font: markFont(font), .foregroundColor: color,
                                                         .libraryMarkTyping: typingBesideMarks]
        for range in ranges where range.length > 0 { storage.addAttributes(attributes, range: range) }
    }

    /// An address the caret is away from: kept in the text, drawn as nothing.
    private func hide(_ range: NSRange, in storage: NSTextStorage) {
        guard range.length > 0 else { return }
        storage.addAttributes([.font: Self.hiddenFont, .foregroundColor: NSColor.clear,
                               .libraryMarkTyping: typingBesideMarks], range: range)
    }

    /// Sets the words between the marks as the theme says, and the marks in
    /// their own colour, small unless `smallMarks` is false.
    private func setInline(_ name: ThemeDefinition, words: NSRange, marks: [NSRange], smallMarks: Bool = true,
                           baseFont: NSFont, in storage: NSTextStorage) {
        let style = definition(name)
        var attributes: [NSAttributedString.Key: Any] = [:]
        if style.bold { attributes[.font] = Self.bold(baseFont) }
        // CJK faces have no italics; a slant reads the same in both.
        if style.italic { attributes[.obliqueness] = 0.16 }
        if let text = style.text { attributes[.foregroundColor] = text }
        if let highlight = style.highlight { attributes[.backgroundColor] = highlight }
        if style.underline {
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            if name == .link { attributes[.underlineColor] = (style.text ?? palette.text).withAlphaComponent(0.35) }
        }
        if style.strikethrough { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if !attributes.isEmpty, words.length > 0 { storage.addAttributes(attributes, range: words) }
        let markColor = style.mark ?? palette.marker
        if smallMarks {
            setMarks(marks, color: markColor, font: baseFont, in: storage)
        } else {
            for range in marks where range.length > 0 {
                storage.addAttribute(.foregroundColor, value: markColor, range: range)
            }
        }
    }
}
