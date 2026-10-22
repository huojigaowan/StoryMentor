import AppKit

extension NSAttributedString.Key {
    /// Display-only metadata. Neither this nor the projected attachment is
    /// written to the source storage, copied to Markdown, or persisted.
    static let libraryObjectRange = NSAttributedString.Key("StoryMentorLibraryObjectRange")
}

/// TextKit 2 asks this delegate for the paragraph to lay out. The paragraph
/// retains the source's UTF-16 length, so every TextKit location still maps
/// directly to the Markdown in NSTextStorage. As in Ulysses the marks stay in
/// the text (the styler sets them small and faint); only an image or a
/// footnote becomes one attachment followed by zero-width characters, and a
/// table row is set as a row of a grid: its words stay text the caret moves
/// through, its pipes become tabs to the columns.
///
/// NSTextContentStorageDelegate explicitly permits a custom paragraph with
/// the same length. Editing, undo, and the pasteboard continue to use source
/// ranges; only the layout paragraph contains replacement characters.
@MainActor
final class LibraryObjectRenderer: NSObject, @MainActor NSTextContentStorageDelegate {
    weak var textView: LibraryTextView?
    var style: LibraryTextStyle {
        didSet {
            if oldValue != style {
                markup = LibraryMarkupRegistry.Compiled(style.markup)
                invalidate()
            }
        }
    }
    var imageData: (String) -> Data? = { _ in nil }
    var imagesInFullColor = true {
        didSet { if oldValue != imagesInFullColor { invalidate() } }
    }
    /// The room a table has: the text column, or less in a narrow pane.
    var tableWidth: CGFloat = 0

    private var markup: LibraryMarkupRegistry.Compiled
    private let previewCache = NSCache<NSString, NSImage>()
    private let layoutCache = NSCache<NSString, LibraryTableLayout>()
    private var missingPreviews = Set<String>()
    private static let hiddenFont = NSFont.systemFont(ofSize: 0.01)

    init(style: LibraryTextStyle) {
        self.style = style
        self.markup = LibraryMarkupRegistry.Compiled(style.markup)
        super.init()
        previewCache.countLimit = 80
        layoutCache.countLimit = 64
    }

    /// Call when the attachment source changes, then invalidate the content
    /// manager's elements so it requests new projected paragraphs.
    func invalidate() {
        previewCache.removeAllObjects()
        layoutCache.removeAllObjects()
        missingPreviews.removeAll()
    }

    func textContentStorage(_ textContentStorage: NSTextContentStorage,
                            textParagraphWith range: NSRange) -> NSTextParagraph? {
        guard let storage = textContentStorage.textStorage else { return nil }
        return paragraph(storage: storage, range: range)
    }

    func paragraph(storage: NSTextStorage, range: NSRange) -> NSTextParagraph? {
        projectedParagraph(in: storage, range: range).map(NSTextParagraph.init(attributedString:))
    }

    /// A testable projection that never mutates the original attributed
    /// string. nil leaves the paragraph to ordinary TextKit layout.
    func projectedParagraph(in storage: NSTextStorage, range: NSRange) -> NSAttributedString? {
        guard range.location != NSNotFound, range.length > 0,
              range.location >= 0, NSMaxRange(range) <= storage.length else { return nil }
        let text = storage.mutableString
        // The lines as the sheet's parse reads them, with the rest of a table
        // a line is in: its other rows set the columns.
        let blocks = textView.flatMap { $0.textStorage === storage ? $0.blocks(in: range, wholeTables: true) : nil }
            ?? MarkdownXL.blocks(in: text, around: range, wholeTables: true, markup: markup)
        let projected = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        var changed = false
        if let index = blocks.firstIndex(where: { $0.range.location == range.location }), blocks[index].table != nil {
            changed = projectTableRow(at: index, of: blocks, text: text, into: projected, paragraphRange: range)
        } else {
            let marked = textView?.hasMarkedText() == true ? textView?.markedRange() : nil
            for object in LibraryTextObject.objects(in: text, range: range, markup: markup, reading: { _ in blocks })
            where object.kind.isAtomic {
                // Composing text stays entirely in the native input method's
                // ownership until commit, even if it resembles Markdown.
                if let marked, marked.location != NSNotFound,
                   NSIntersectionRange(marked, object.range).length > 0 { continue }
                guard object.range.location >= range.location, NSMaxRange(object.range) <= NSMaxRange(range),
                      object.range.length > 0 else { continue }
                let local = NSRange(location: object.range.location - range.location, length: object.range.length)
                let image = object.kind == .footnote ? chip("＊", kind: .footnote)
                    : preview(for: object.destination) ?? chip(object.label.isEmpty ? "IMG" : "IMG · " + object.label,
                                                                kind: .image)
                replace(local, in: projected, sourceRange: object.range, image: image,
                        tooltip: object.kind == .footnote ? object.label : object.destination)
                changed = true
            }
        }
        guard changed, projected.length == range.length else { return nil }
        // Legacy image previews belong to the source styler. The attachment
        // supplies its own layout height, so it must not be drawn twice.
        projected.removeAttribute(.libraryImage, range: NSRange(location: 0, length: projected.length))
        return projected
    }

    private func replace(_ range: NSRange, in paragraph: NSMutableAttributedString,
                         sourceRange: NSRange, image: NSImage, tooltip: String = "") {
        guard range.length > 0 else { return }
        let paragraphStyle = paragraph.attribute(.paragraphStyle, at: range.location, effectiveRange: nil)
        paragraph.replaceCharacters(in: range, with: "\u{FFFC}" + String(repeating: "\u{200B}", count: range.length - 1))
        var attributes: [NSAttributedString.Key: Any] = [
            .font: Self.hiddenFont, .foregroundColor: NSColor.clear,
            .libraryObjectRange: NSValue(range: sourceRange),
        ]
        if let paragraphStyle { attributes[.paragraphStyle] = paragraphStyle }
        paragraph.setAttributes(attributes, range: range)
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: 0, y: style.font.descender, width: image.size.width, height: image.size.height)
        var visible: [NSAttributedString.Key: Any] = [.attachment: attachment, .font: style.font]
        if !tooltip.isEmpty { visible[.toolTip] = tooltip }
        paragraph.addAttributes(visible, range: NSRange(location: range.location, length: 1))
    }

    // MARK: Tables

    /// The rows of the table the block at `index` is in.
    static func tableRows(around index: Int, in blocks: [MarkdownXL.Block]) -> ArraySlice<MarkdownXL.Block> {
        var first = index
        while first > 0, blocks[first].table?.role != .header, blocks[first - 1].table != nil { first -= 1 }
        var last = index
        while last + 1 < blocks.count, let role = blocks[last + 1].table?.role, role != .header { last += 1 }
        return blocks[first...last]
    }

    /// How the table of `rows` is set: a grid whose columns fit their
    /// longest cell, the table filling the column; when that is too wide,
    /// the last column wraps; when even the others do not fit, as written.
    func tableLayout(_ rows: ArraySlice<MarkdownXL.Block>, in text: NSString) -> LibraryTableLayout {
        let padding = max(5, (style.fontSize * 0.5).rounded())
        let written = LibraryTableLayout(widths: [], left: style.gutter, padding: padding)
        guard let first = rows.first, let last = rows.last, NSMaxRange(last.range) <= text.length else { return written }
        let width = max(80, tableWidth > 0 ? min(tableWidth, style.columnWidth) : style.columnWidth)
        let range = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
        // Each row asks for the layout: a long table is known by where it is
        // and how long, rather than read whole for every row.
        let source = range.length <= 8_000 ? text.substring(with: range)
            : "\(range.location) \(range.length) \(rows.count) \(text.length)"
        let key = "\(width) \(style.fontSize) \(style.fontName) \(source)" as NSString
        if let cached = layoutCache.object(forKey: key) { return cached }
        let read = rows.compactMap { LibraryTableRowCells.read($0, in: text) }.filter { $0.role != .delimiter }
        let count = read.map(\.cells.count).max() ?? 0
        guard count > 0 else { return written }
        let bold = LibraryTextStyler.bold(style.font)
        var natural = Array(repeating: (style.fontSize * 2 + padding * 2).rounded(), count: count)
        for row in read {
            let font = row.role == .header ? bold : style.font
            for (column, cell) in row.cells.enumerated() where cell.content.length > 0 {
                natural[column] = max(natural[column], ceil(measure(cell.content, in: text, font: font)) + padding * 2)
            }
        }
        let total = natural.reduce(0, +)
        var widths: [CGFloat] = []
        if total <= width {
            widths = natural.map { $0 + (width - total) / CGFloat(count) }
        } else {
            let fixed = natural.dropLast().reduce(0, +)
            let lastMinimum = min(natural[count - 1], max(style.fontSize * 6 + padding * 2, width * 0.25))
            if fixed + lastMinimum <= width { widths = Array(natural.dropLast()) + [width - fixed] }
        }
        let layout = LibraryTableLayout(widths: widths, left: style.gutter, padding: padding)
        layoutCache.setObject(layout, forKey: key)
        return layout
    }

    /// A cell's words as the page shows them: a link's hidden address left out.
    private func measure(_ range: NSRange, in text: NSString, font: NSFont) -> CGFloat {
        var hidden = IndexSet()
        for span in MarkdownXL.inlineSpans(in: text, range: range, markup: markup)
        where span.kind == .link || span.kind == .wikiLink || span.kind == .image {
            if let address = LibraryTextStyler.addressParts(of: span).address, address.length > 0 {
                hidden.insert(integersIn: address.location..<NSMaxRange(address))
            }
        }
        let shown = NSMutableString(string: text.substring(with: range))
        for run in hidden.rangeView.reversed() where run.lowerBound >= range.location {
            shown.deleteCharacters(in: NSRange(location: run.lowerBound - range.location, length: run.count))
        }
        return (shown as NSString).size(withAttributes: [.font: font]).width
    }

    /// One row of a grid table: its words where they are, each pipe that
    /// begins a cell a tab to the cell's column, the rest hidden. The
    /// delimiter row folds away under the header.
    private func projectTableRow(at index: Int, of blocks: [MarkdownXL.Block], text: NSString,
                                 into paragraph: NSMutableAttributedString, paragraphRange: NSRange) -> Bool {
        let rows = Self.tableRows(around: index, in: blocks)
        let layout = tableLayout(rows, in: text)
        guard layout.isGrid, let cells = LibraryTableRowCells.read(blocks[index], in: text),
              cells.line.location >= paragraphRange.location,
              NSMaxRange(cells.line) <= NSMaxRange(paragraphRange) else { return false }
        let origin = paragraphRange.location
        let whole = NSRange(location: 0, length: paragraph.length)
        let edges = layout.edges
        let hide: [NSAttributedString.Key: Any] = [.font: Self.hiddenFont, .foregroundColor: NSColor.clear]
        let layoutStyle = NSMutableParagraphStyle()
        layoutStyle.firstLineHeadIndent = edges[0]
        layoutStyle.headIndent = edges[0]
        if cells.role == .delimiter {
            paragraph.addAttributes(hide, range: whole)
            layoutStyle.minimumLineHeight = 0.01
            layoutStyle.maximumLineHeight = 0.01
            paragraph.addAttribute(.paragraphStyle, value: layoutStyle, range: whole)
            return true
        }
        var hidden = IndexSet(integersIn: cells.line.location..<NSMaxRange(cells.line))
        for cell in cells.cells where cell.content.length > 0 {
            hidden.remove(integersIn: cell.content.location..<NSMaxRange(cell.content))
        }
        for run in hidden.rangeView {
            let local = NSRange(location: run.lowerBound - origin, length: run.count)
            for key in [NSAttributedString.Key.backgroundColor, .underlineStyle, .strikethroughStyle, .obliqueness] {
                paragraph.removeAttribute(key, range: local)
            }
            paragraph.addAttributes(hide, range: local)
        }
        for pipe in [cells.leadingPipe].compactMap({ $0 }) + cells.innerPipes {
            let local = NSRange(location: pipe - origin, length: 1)
            paragraph.replaceCharacters(in: local, with: "\t")
            paragraph.addAttributes([.font: style.font, .foregroundColor: NSColor.clear], range: local)
        }
        let alignments = rows.first?.table?.alignments ?? []
        var tabs: [NSTextTab] = []
        for column in layout.widths.indices where column > 0 || cells.leadingPipe != nil {
            let start = edges[column], end = edges[column + 1]
            switch column < alignments.count ? alignments[column] : .unspecified {
            case .center: tabs.append(NSTextTab(textAlignment: .center, location: (start + end) / 2))
            case .right: tabs.append(NSTextTab(textAlignment: .right, location: end - layout.padding))
            default: tabs.append(NSTextTab(textAlignment: .natural, location: start + layout.padding))
            }
        }
        layoutStyle.tabStops = tabs
        layoutStyle.defaultTabInterval = layout.padding * 4
        if cells.leadingPipe == nil { layoutStyle.firstLineHeadIndent = edges[0] + layout.padding }
        // A cell too long for the line wraps under its own column: only the
        // last column is ever given less room than its words.
        let lastColumn = min(max(0, cells.cells.count - 1), layout.widths.count - 1)
        layoutStyle.headIndent = edges[lastColumn] + layout.padding
        layoutStyle.tailIndent = -(style.gutter + layout.padding)
        layoutStyle.lineHeightMultiple = min(style.lineHeight, 1.3)
        let room = (style.fontSize * 0.35).rounded()
        layoutStyle.paragraphSpacingBefore = room
        layoutStyle.paragraphSpacing = room
        layoutStyle.lineBreakStrategy = .standard
        paragraph.addAttribute(.paragraphStyle, value: layoutStyle, range: whole)
        let isLast = rows.last { $0.table?.role != .delimiter }.map { $0.range.location == cells.line.location } ?? true
        paragraph.addAttribute(.libraryTableGrid, value: LibraryTableRowGrid(edges: edges, isHeader: cells.role == .header,
                                                                             isLast: isLast), range: whole)
        return true
    }

    // MARK: Chips

    private func chip(_ text: String, kind: LibraryTextObject.Kind) -> NSImage {
        let title = text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let font = kind == .footnote ? NSFont.systemFont(ofSize: style.fontSize * 0.85, weight: .semibold) : style.font
        let color = style.palette.secondaryText
        let padding: CGFloat = kind == .footnote ? 4 : 7
        let measured = (title as NSString).size(withAttributes: [.font: font])
        let width = min(max(24, measured.width + padding * 2), max(48, style.columnWidth))
        let height = ceil(max(style.font.ascender - style.font.descender, measured.height) + 4)
        return drawing(size: NSSize(width: ceil(width), height: height)) { rect in
            color.withAlphaComponent(0.08).setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4).fill()
            color.withAlphaComponent(0.2).setStroke()
            let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            border.lineWidth = 0.75
            border.stroke()
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            paragraph.alignment = .center
            (title as NSString).draw(in: NSRect(x: padding, y: (height - measured.height) / 2,
                                               width: width - padding * 2, height: measured.height),
                                    withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
        }
    }

    private func preview(for address: String) -> NSImage? {
        guard style.imagePreviewLines > 0, !address.isEmpty else { return nil }
        if let cached = previewCache.object(forKey: address as NSString) { return cached }
        guard !missingPreviews.contains(address) else { return nil }
        let height = max(style.fontSize * 2, style.imagePreviewHeight)
        let scale = textView?.window?.backingScaleFactor ?? 2
        guard let data = imageData(address),
              let cgImage = LibraryImagePreview.make(from: data, height: height, scale: scale,
                                                      fullColor: imagesInFullColor) else {
            missingPreviews.insert(address)
            return nil
        }
        let aspect = CGFloat(cgImage.width) / CGFloat(max(1, cgImage.height))
        let width = min(style.columnWidth, height * aspect)
        let size = NSSize(width: max(1, width), height: max(1, width / aspect))
        let image = NSImage(cgImage: cgImage, size: size)
        previewCache.setObject(image, forKey: address as NSString)
        return image
    }

    private func drawing(size: NSSize, draw: (NSRect) -> Void) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocusFlipped(true)
        draw(NSRect(origin: .zero, size: size))
        image.unlockFocus()
        return image
    }
}
