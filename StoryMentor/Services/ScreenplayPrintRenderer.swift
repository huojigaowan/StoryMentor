import AppKit
import CoreText
import Foundation
import PDFKit

/// 剧本打印版：按元素样式排版，自动分页，段落被页切开时加 (MORE) 和 (CONT'D)，
/// 并输出标题页、页眉页脚、水印和修订符号。版式来自作者自己的元素样式与文档选项，
/// 不是屏幕纸面的截图。
enum ScreenplayPrintRenderer {
    struct Settings: Equatable {
        enum Scope: Equatable {
            case all
            /// 输出页的页码，从标题页之后的第 1 页起算的 1 开始计数，闭区间。
            case pages(ClosedRange<Int>)
            /// 场号，从 1 开始。
            case scenes(Set<Int>)
        }

        enum Revisions: Equatable {
            /// 不标修订。
            case hidden
            /// 所有修订集的段落都在页边标修订符号。
            case marked
            /// 只标生效修订集的段落。
            case activeOnly
        }

        var scope: Scope = .all
        var revisions: Revisions = .hidden
    }

    /// 排版专用的属性键，只存在于打印用的临时字符串里，不进入正文。
    private static let typeKey = NSAttributedString.Key("sm.print.type")
    private static let cueKey = NSAttributedString.Key("sm.print.cue")
    private static let revisionKey = NSAttributedString.Key("sm.print.revision")

    private static let dialogueFamily: Set<String> = [
        FountainElementType.dialogue.rawValue,
        FountainElementType.dualDialogue.rawValue,
        FountainElementType.parenthetical.rawValue
    ]

    private struct Block {
        let type: FountainElementType
        let text: String
        let style: ScreenplayElementStyleDefinition
        let cue: String
        let revision: String
        /// 文字颜色标记，范围相对于 `text`。打印只使用文字颜色；高亮底色 PDF 文本不支持。
        var colors: [(range: NSRange, hex: String)] = []
    }

    private struct PageSpec {
        let range: CFRange
        let rect: CGRect
        let more: Bool
    }

    private struct Split {
        let cue: String
        let midParagraph: Bool
    }

    private struct Page {
        /// nil 表示标题页。
        let spec: PageSpec?
        let work: NSAttributedString
        let number: Int
    }

    static func render(
        text: String,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition],
        document: ScreenplayDocumentOptions,
        production: ScreenplayProductionOptions,
        settings: Settings
    ) -> Data? {
        let defaults = ScreenplayElementStyleDefinition.defaultStyles(for: document.projectFormat ?? .standard)
        let resolvedStyles = styles.isEmpty ? defaults : styles
        guard let fallback = resolvedStyles.first ?? defaults.first else { return nil }
        var paragraphs = ScreenplayElementResolver.paragraphs(in: text, assignments: assignments, styles: resolvedStyles)
        if case .scenes(let numbers) = settings.scope {
            paragraphs = ScreenplayScenes.split(paragraphs)
                .filter { numbers.contains($0.number) }
                .flatMap(\.paragraphs)
        }
        let styleByType = styleTable(resolvedStyles)
        let styleByID = Dictionary(resolvedStyles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let source = text as NSString
        let markSets = Dictionary(production.revisionSets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let styleFallback = { (paragraph: ScreenplayResolvedParagraph) -> ScreenplayElementStyleDefinition in
            if let id = paragraph.styleID, let style = styleByID[id] { return style }
            return styleByType[paragraph.type.rawValue] ?? styleByType[FountainElementType.action.rawValue] ?? fallback
        }

        func revisionMark(for paragraph: ScreenplayResolvedParagraph) -> String {
            guard settings.revisions != .hidden, !paragraph.text.isEmpty else { return "" }
            let hits = production.revisionMarks.filter {
                NSIntersectionRange($0.range.nsRange, paragraph.range).length > 0
            }
            let relevant = settings.revisions == .activeOnly
                ? hits.filter { $0.revisionSetID == production.activeRevisionSetID }
                : hits
            guard let first = relevant.first else { return "" }
            return markSets[first.revisionSetID]?.mark ?? "*"
        }

        var sections: [[Block]] = [[]]
        var cue = ""
        for paragraph in paragraphs {
            if paragraph.type == .pageBreak {
                sections.append([])
                cue = ""
                continue
            }
            guard !paragraph.text.isEmpty else { continue }
            let style = styleFallback(paragraph)
            switch paragraph.type {
            case .character:
                cue = ScreenplayCueName.name(from: paragraph.text)
            case .dialogue, .dualDialogue, .parenthetical:
                break
            default:
                cue = ""
            }
            let blockCue = dialogueFamily.contains(paragraph.type.rawValue) || paragraph.type == .character ? cue : ""
            let displayText = style.isUppercase ? paragraph.text.uppercased() : paragraph.text
            // 段落文字去掉了前导空白，颜色范围要减去这一段。
            let raw = source.substring(with: paragraph.range) as NSString
            let leading = raw.length - (raw as String).drop(while: { $0.isWhitespace || $0.isNewline }).utf16.count
            let base = paragraph.range.location + leading
            var colors: [(range: NSRange, hex: String)] = []
            for mark in production.colorMarks {
                guard let hex = mark.textColorHex else { continue }
                let overlap = NSIntersectionRange(mark.range.nsRange, paragraph.range)
                guard overlap.length > 0 else { continue }
                let local = NSRange(location: overlap.location - base, length: overlap.length)
                guard local.location >= 0, NSMaxRange(local) <= (displayText as NSString).length else { continue }
                colors.append((local, hex))
            }
            sections[sections.count - 1].append(Block(
                type: paragraph.type,
                text: displayText,
                style: style,
                cue: blockCue,
                revision: revisionMark(for: paragraph),
                colors: colors
            ))
        }

        let pageWidth = CGFloat(document.pageWidth)
        let pageHeight = CGFloat(document.pageHeight)
        let fullRect = CGRect(
            x: CGFloat(document.marginLeft),
            y: CGFloat(document.marginBottom),
            width: pageWidth - CGFloat(document.marginLeft + document.marginRight),
            height: pageHeight - CGFloat(document.marginTop + document.marginBottom)
        )
        let moreHeight: CGFloat = 16
        var contentPages: [Page] = []
        var pageNumber = document.firstPageNumber
        for section in sections where !section.isEmpty {
            let work = NSMutableAttributedString()
            for block in section {
                work.append(attributed(block, frame: fullRect, styleByType: styleByType))
            }
            let specs = paginate(
                work,
                fullRect: fullRect,
                moreHeight: moreHeight,
                automaticMores: document.automaticMores,
                automaticContinueds: document.automaticContinueds,
                cueAttributes: { name in
                    attributed(Block(
                        type: .character,
                        text: name + " " + document.continuedText,
                        style: styleByType[FountainElementType.character.rawValue] ?? section[0].style,
                        cue: name,
                        revision: ""
                    ), frame: fullRect, styleByType: styleByType)
                }
            )
            for spec in specs {
                contentPages.append(Page(spec: spec, work: work, number: pageNumber))
                pageNumber += 1
            }
        }
        // 页范围按输出的内容页计算，标题页只在整份或按场打印时出现。
        if case .pages(let range) = settings.scope {
            contentPages = contentPages.enumerated().filter { range.contains($0.offset + 1) }.map(\.element)
        }
        var pages: [Page] = []
        if document.titlePageEnabled, !isPageScope(settings.scope) {
            pages.append(Page(spec: nil, work: NSAttributedString(), number: 0))
        }
        pages += contentPages
        if pages.isEmpty {
            pages.append(Page(spec: nil, work: NSAttributedString(), number: 0))
        }
        return draw(
            pages,
            document: document,
            pageSize: CGSize(width: pageWidth, height: pageHeight),
            styleByType: styleByType
        )
    }

    /// 只读参考用的排版：和打印用同一套元素样式，但不分页、不加页码。
    static func previewText(
        text: String,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition],
        width: CGFloat
    ) -> NSAttributedString {
        let defaults = ScreenplayElementStyleDefinition.defaultStyles(for: .standard)
        let resolved = styles.isEmpty ? defaults : styles
        guard let fallback = resolved.first ?? defaults.first else { return NSAttributedString() }
        let styleByType = styleTable(resolved)
        let styleByID = Dictionary(resolved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let frame = CGRect(x: 0, y: 0, width: width, height: 0)
        let result = NSMutableAttributedString()
        for paragraph in ScreenplayElementResolver.paragraphs(in: text, assignments: assignments, styles: resolved) where !paragraph.text.isEmpty {
            let style: ScreenplayElementStyleDefinition
            if let id = paragraph.styleID, let found = styleByID[id] {
                style = found
            } else {
                style = styleByType[paragraph.type.rawValue] ?? styleByType[FountainElementType.action.rawValue] ?? fallback
            }
            let display = style.isUppercase ? paragraph.text.uppercased() : paragraph.text
            result.append(attributed(
                Block(type: paragraph.type, text: display, style: style, cue: "", revision: ""),
                frame: frame,
                styleByType: styleByType
            ))
        }
        return result
    }

    private static func isPageScope(_ scope: Settings.Scope) -> Bool {
        if case .pages = scope { return true }
        return false
    }

    // MARK: - 样式

    private static func styleTable(_ styles: [ScreenplayElementStyleDefinition]) -> [String: ScreenplayElementStyleDefinition] {
        var table: [String: ScreenplayElementStyleDefinition] = [:]
        for style in styles {
            let key = style.baseType.rawValue
            if table[key] == nil || style.isBuiltIn { table[key] = style }
        }
        return table
    }

    private static func font(for style: ScreenplayElementStyleDefinition) -> NSFont {
        let size = CGFloat(style.fontSize)
        var font = NSFont(name: style.fontName, size: size)
            ?? NSFont(name: "Courier", size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        var traits: NSFontDescriptor.SymbolicTraits = []
        if style.isBold { traits.insert(.bold) }
        if style.isItalic { traits.insert(.italic) }
        if !traits.isEmpty {
            let descriptor = font.fontDescriptor.withSymbolicTraits(traits)
            font = NSFont(descriptor: descriptor, size: size) ?? font
        }
        return font
    }

    /// 一段排版好的文字，末尾带换行。缩进相对于正文框：框的左边是页面左边距，右边是页面右边距。
    private static func attributed(_ block: Block, frame: CGRect, styleByType: [String: ScreenplayElementStyleDefinition]) -> NSAttributedString {
        let style = block.style
        let paragraph = NSMutableParagraphStyle()
        switch style.alignment {
        case .left: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        }
        let left = CGFloat(style.leftIndentInches * 72)
        let right = min(CGFloat(style.rightBoundaryInches * 72), frame.maxX)
        paragraph.firstLineHeadIndent = left - frame.minX
        paragraph.headIndent = left - frame.minX
        paragraph.tailIndent = right - frame.maxX
        paragraph.paragraphSpacingBefore = CGFloat(style.spacingBefore)
        paragraph.paragraphSpacing = CGFloat(style.spacingAfter)
        paragraph.lineBreakMode = .byWordWrapping
        let result = NSMutableAttributedString(string: block.text + "\n", attributes: [
            .font: font(for: style),
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraph,
            typeKey: block.type.rawValue,
            cueKey: block.cue,
            revisionKey: block.revision
        ])
        for color in block.colors {
            guard let value = NSColor(studioHex: color.hex) else { continue }
            result.addAttribute(.foregroundColor, value: value, range: color.range)
        }
        return result
    }

    // MARK: - 分页

    /// 逐页切分一段正文。返回的 `work` 可能插入了续接的人物行，页的范围都基于最终的 `work`。
    private static func paginate(
        _ work: NSMutableAttributedString,
        fullRect: CGRect,
        moreHeight: CGFloat,
        automaticMores: Bool,
        automaticContinueds: Bool,
        cueAttributes: (String) -> NSAttributedString
    ) -> [PageSpec] {
        var pages: [PageSpec] = []
        var location = 0
        var guardCount = 0
        while location < work.length, guardCount < 20_000 {
            guardCount += 1
            var rect = fullRect
            var result = breakPoint(in: work, from: location, rect: rect)
            if result.split != nil, automaticMores {
                // (MORE) 占用页底一行，正文框从下边让出这一行。
                rect.origin.y += moreHeight
                rect.size.height -= moreHeight
                result = breakPoint(in: work, from: location, rect: rect)
            }
            var end = result.end
            if end <= location { end = min(work.length, location + 1) }
            let more = result.split != nil && automaticMores
            if let split = result.split, automaticContinueds, !split.cue.isEmpty, end < work.length {
                let insertion = NSMutableAttributedString()
                if split.midParagraph {
                    insertion.append(NSAttributedString(string: "\n", attributes: cueAttributes(split.cue).attributes(at: 0, effectiveRange: nil)))
                }
                insertion.append(cueAttributes(split.cue))
                work.insert(insertion, at: end)
                if split.midParagraph { end += 1 }
            }
            pages.append(PageSpec(range: CFRange(location: location, length: end - location), rect: rect, more: more))
            location = end
        }
        return pages
    }

    /// 从 `location` 开始、在 `rect` 里能放下的结束位置；若结束处正好把一段对白切开，返回切分信息。
    private static func breakPoint(
        in work: NSMutableAttributedString,
        from location: Int,
        rect: CGRect
    ) -> (end: Int, split: Split?) {
        let setter = CTFramesetterCreateWithAttributedString(work)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: location, length: 0), CGPath(rect: rect, transform: nil), nil)
        let visible = CTFrameGetVisibleStringRange(frame)
        var end = visible.location + visible.length
        if end >= work.length { return (work.length, nil) }
        guard end > location else { return (location, nil) }
        let text = work.string as NSString
        // 人物行和场景标题不留在页底：整段移到下一页。
        let last = text.paragraphRange(for: NSRange(location: end - 1, length: 0))
        if last.location > location, NSMaxRange(last) == end {
            let type = attributeString(typeKey, at: last.location, in: work)
            if type == FountainElementType.character.rawValue || type == FountainElementType.sceneHeading.rawValue {
                end = last.location
            }
        }
        return (end, split(in: work, at: end))
    }

    private static func split(in work: NSMutableAttributedString, at end: Int) -> Split? {
        guard end > 0, end < work.length else { return nil }
        let text = work.string as NSString
        let current = text.paragraphRange(for: NSRange(location: end, length: 0))
        let currentType = attributeString(typeKey, at: current.location, in: work)
        let currentCue = attributeString(cueKey, at: current.location, in: work)
        if current.location < end {
            guard dialogueFamily.contains(currentType), !currentCue.isEmpty else { return nil }
            return Split(cue: currentCue, midParagraph: true)
        }
        guard current.location > 0 else { return nil }
        let previous = text.paragraphRange(for: NSRange(location: current.location - 1, length: 0))
        let previousType = attributeString(typeKey, at: previous.location, in: work)
        let previousCue = attributeString(cueKey, at: previous.location, in: work)
        guard dialogueFamily.contains(previousType), !previousCue.isEmpty,
              dialogueFamily.contains(currentType), currentCue == previousCue else { return nil }
        return Split(cue: previousCue, midParagraph: false)
    }

    private static func attributeString(_ key: NSAttributedString.Key, at location: Int, in work: NSAttributedString) -> String {
        guard location >= 0, location < work.length else { return "" }
        return work.attribute(key, at: location, effectiveRange: nil) as? String ?? ""
    }

    // MARK: - 绘制

    private static func draw(
        _ pages: [Page],
        document: ScreenplayDocumentOptions,
        pageSize: CGSize,
        styleByType: [String: ScreenplayElementStyleDefinition]
    ) -> Data? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return nil }
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }
        for (index, page) in pages.enumerated() {
            context.beginPDFPage(nil)
            if let spec = page.spec {
                drawFurniture(document: document, pageNumber: page.number, pageSize: pageSize, isFirst: index == 0 || pages[index - 1].spec == nil, in: context)
                drawContent(page.work, spec: spec, styleByType: styleByType, moreText: document.moreText, in: context)
            } else {
                drawTitlePage(document.titlePageText, pageSize: pageSize, in: context)
            }
            drawWatermark(document, pageSize: pageSize, in: context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private static func drawContent(
        _ work: NSAttributedString,
        spec: PageSpec,
        styleByType: [String: ScreenplayElementStyleDefinition],
        moreText: String,
        in context: CGContext
    ) {
        let setter = CTFramesetterCreateWithAttributedString(work)
        let frame = CTFramesetterCreateFrame(setter, spec.range, CGPath(rect: spec.rect, transform: nil), nil)
        context.saveGState()
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()

        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        for (index, line) in lines.enumerated() {
            let range = CTLineGetStringRange(line)
            let mark = attributeString(revisionKey, at: range.location, in: work)
            guard !mark.isEmpty, range.length > 0 else { continue }
            let markLine = CTLineCreateWithAttributedString(NSAttributedString(string: mark, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.black]))
            context.saveGState()
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: spec.rect.minX - 16, y: spec.rect.minY + origins[index].y)
            CTLineDraw(markLine, context)
            context.restoreGState()
        }

        if spec.more, !moreText.isEmpty {
            let dialogue = styleByType[FountainElementType.dialogue.rawValue]
            let x = CGFloat((dialogue?.leftIndentInches ?? 2.5) * 72)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: moreText, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: CGFloat(dialogue?.fontSize ?? 12), weight: .regular),
                .foregroundColor: NSColor.black
            ]))
            context.saveGState()
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: x, y: spec.rect.minY - 16 + 4)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    private static func drawFurniture(
        document: ScreenplayDocumentOptions,
        pageNumber: Int,
        pageSize: CGSize,
        isFirst: Bool,
        in context: CGContext
    ) {
        let showHeader = document.showHeader && (!isFirst || document.showHeaderOnFirstPage)
        let showFooter = document.showFooter && (!isFirst || document.showFooterOnFirstPage)
        if showHeader {
            drawRow(
                left: document.headerLeft,
                center: document.headerCenter.isEmpty ? document.documentLabel : document.headerCenter,
                right: document.headerRight,
                pageNumber: pageNumber, y: pageSize.height - CGFloat(document.headerDistance),
                fontName: document.headerFontName, fontSize: CGFloat(document.headerFontSize),
                pageWidth: pageSize.width, margin: CGFloat(document.marginLeft), in: context
            )
        }
        if showFooter {
            drawRow(
                left: document.footerLeft, center: document.footerCenter, right: document.footerRight,
                pageNumber: pageNumber, y: CGFloat(document.footerDistance),
                fontName: document.headerFontName, fontSize: CGFloat(document.headerFontSize),
                pageWidth: pageSize.width, margin: CGFloat(document.marginLeft), in: context
            )
        }
    }

    private static func drawRow(
        left: String, center: String, right: String, pageNumber: Int, y: CGFloat,
        fontName: String, fontSize: CGFloat, pageWidth: CGFloat, margin: CGFloat, in context: CGContext
    ) {
        let font = NSFont(name: fontName, size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        func text(_ value: String) -> CTLine? {
            let resolved = value.replacingOccurrences(of: "{page}", with: "\(pageNumber)")
            guard !resolved.isEmpty else { return nil }
            return CTLineCreateWithAttributedString(NSAttributedString(string: resolved, attributes: attributes))
        }
        func width(_ line: CTLine) -> CGFloat { CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) }
        context.saveGState()
        context.textMatrix = .identity
        if let line = text(left) {
            context.textPosition = CGPoint(x: margin, y: y)
            CTLineDraw(line, context)
        }
        if let line = text(center) {
            context.textPosition = CGPoint(x: (pageWidth - width(line)) / 2, y: y)
            CTLineDraw(line, context)
        }
        if let line = text(right) {
            context.textPosition = CGPoint(x: pageWidth - margin - width(line), y: y)
            CTLineDraw(line, context)
        }
        context.restoreGState()
    }

    private static func drawTitlePage(_ value: String, pageSize: CGSize, in context: CGContext) {
        let lines = value.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let font = NSFont.systemFont(ofSize: 14)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let lineHeight: CGFloat = 26
        let top = pageSize.height / 2 + CGFloat(lines.count) * lineHeight / 2
        context.saveGState()
        context.textMatrix = .identity
        for (index, value) in lines.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: attributes))
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            context.textPosition = CGPoint(x: (pageSize.width - width) / 2, y: top - CGFloat(index + 1) * lineHeight)
            CTLineDraw(line, context)
        }
        context.restoreGState()
    }

    private static func drawWatermark(_ document: ScreenplayDocumentOptions, pageSize: CGSize, in context: CGContext) {
        let text = document.watermarkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let font = NSFont.systemFont(ofSize: CGFloat(document.watermarkSize), weight: .semibold)
        let color = NSColor.black.withAlphaComponent(CGFloat(document.watermarkOpacity))
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        context.saveGState()
        context.translateBy(x: pageSize.width / 2, y: pageSize.height / 2)
        context.rotate(by: CGFloat(document.watermarkAngle) * .pi / 180)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: -width / 2, y: 0)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
