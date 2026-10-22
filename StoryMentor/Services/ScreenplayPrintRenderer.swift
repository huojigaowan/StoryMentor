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

    /// 打印版的分页结果。报告里的场长和页数、“跳转到”的页、目标长度都读它，
    /// 和导出、打印的 PDF 是同一次分页。
    struct Pagination {
        struct Page {
            /// 印在页上的页码。
            let number: Int
            /// 这一页在正文里的范围（UTF-16），到下一页的开头为止。
            let range: NSRange
        }

        let pages: [Page]
        /// 每一场在打印版上占几个八分之一页，键是 `ScreenplayScenes.split` 的场号。
        let sceneEighths: [Int: Int]

        static let empty = Pagination(pages: [], sceneEighths: [:])

        /// “1 3/8 页”“3/8 页”“2 页”。
        static func pageLength(eighths: Int) -> String {
            let whole = eighths / 8, part = eighths % 8
            if part == 0 { return "\(whole) 页" }
            let fraction = "\(part)/8"
            return whole == 0 ? "\(fraction) 页" : "\(whole) \(fraction) 页"
        }
    }

    /// 排版专用的属性键，只存在于打印用的临时字符串里，不进入正文。
    private static let typeKey = NSAttributedString.Key("sm.print.type")
    private static let cueKey = NSAttributedString.Key("sm.print.cue")
    private static let revisionKey = NSAttributedString.Key("sm.print.revision")
    private static let dualKey = NSAttributedString.Key("sm.print.dual")

    private final class DualDialogueRun: NSObject {
        let left: NSAttributedString
        let right: NSAttributedString
        let leftSpec: PageSpec?
        let rightSpec: PageSpec?
        let columnWidth: CGFloat
        let gap: CGFloat
        let height: CGFloat

        init(left: NSAttributedString, right: NSAttributedString, leftSpec: PageSpec?, rightSpec: PageSpec?,
             columnWidth: CGFloat, gap: CGFloat, height: CGFloat) {
            self.left = left; self.right = right
            self.leftSpec = leftSpec; self.rightSpec = rightSpec
            self.columnWidth = columnWidth; self.gap = gap; self.height = height
        }
    }

    private static let dialogueFamily: Set<String> = [
        FountainElementType.dialogue.rawValue,
        FountainElementType.dualDialogue.rawValue,
        FountainElementType.parenthetical.rawValue
    ]

    private struct Block {
        let type: FountainElementType
        var text: String
        var style: ScreenplayElementStyleDefinition
        var cue: String
        var revision: String
        /// 文字颜色标记，范围相对于 `text`。打印只使用文字颜色；高亮底色 PDF 文本不支持。
        var colors: [(range: NSRange, hex: String)] = []
        /// 这段文字在正文里的起点和长度（UTF-16）。续接的人物行不来自正文，为 nil。
        var source: NSRange?
        /// 双语版里的译文部分，用次要墨色。
        var secondary: [NSRange] = []
        /// 译文版里还没有译文、显示原文的段落。只在屏幕上变淡，打印不变。
        var untranslated = false
        /// 译文纸面上这一段可以改的译文。
        var segment: TranslationSegment?
    }

    /// 译文版与双语版：正文不变，按段落换成或加上译文。
    struct TranslationLayout {
        enum Mode: Equatable {
            /// 只排译文；没有译文的段落排原文。
            case translated
            /// 原文下面紧跟译文；人物名排在同一行。
            case bilingual
        }

        var mode: Mode
        var translation: ScreenplayTranslation
        /// 屏幕上把范围内还没有译文的段落变淡。
        var parts: Set<ScreenplayTranslationPart> = []
    }

    /// 译文纸面上一段里可以改的那部分：去掉前面的 `prefix` 和后面的 `suffix`（UTF-16）就是译文。
    struct TranslationSegment: Equatable {
        let key: String
        let prefix: Int
        let suffix: Int
    }

    /// 排版字符串里的位置对应回正文。分页时插进去的续接人物行不在正文里，
    /// 落在它上面的位置算作它后面那段正文的开头。
    private struct SourceMap {
        /// 每个块在插入续接人物行之前的排版字符串里的起点，从小到大。
        var starts: [Int] = []
        var sources: [NSRange] = []
        /// 分页插入的文字，位置是最终排版字符串里的位置，从小到大。
        var insertions: [(location: Int, length: Int)] = []

        func source(at location: Int) -> Int? {
            var shift = 0
            var position = location
            for insertion in insertions {
                if location >= insertion.location + insertion.length {
                    shift += insertion.length
                    continue
                }
                if location >= insertion.location { position = insertion.location }
                break
            }
            let original = position - shift
            guard !starts.isEmpty else { return nil }
            var low = 0, high = starts.count - 1
            while low < high {
                let middle = (low + high + 1) / 2
                if starts[middle] <= original { low = middle } else { high = middle - 1 }
            }
            let source = sources[low]
            return source.location + min(max(0, original - starts[low]), source.length)
        }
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
        /// 属于第几段排版字符串（分页符分开的一段），标题页为 -1。
        var section: Int = -1
    }

    /// 排好的内容页，不含标题页。
    private struct Layout {
        var pages: [Page]
        var maps: [SourceMap]
        var paragraphs: [ScreenplayResolvedParagraph]
        var fullRect: CGRect
        var pageSize: CGSize
        var styleByType: [String: ScreenplayElementStyleDefinition]
    }

    static func render(
        text: String,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition],
        document: ScreenplayDocumentOptions,
        production: ScreenplayProductionOptions,
        settings: Settings,
        translation: TranslationLayout? = nil
    ) -> Data? {
        guard let layout = layout(text: text, assignments: assignments, styles: styles,
                                  document: document, production: production, settings: settings,
                                  translation: translation) else { return nil }
        var contentPages = layout.pages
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
            pageSize: layout.pageSize,
            styleByType: layout.styleByType
        )
    }

    /// 整份打印稿的分页，不画 PDF。标题页不算在内；第 1 页的范围从正文开头算起。
    static func pagination(
        text: String,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition],
        document: ScreenplayDocumentOptions,
        production: ScreenplayProductionOptions
    ) -> Pagination {
        guard let layout = layout(text: text, assignments: assignments, styles: styles,
                                  document: document, production: production, settings: Settings()),
              !layout.pages.isEmpty else { return .empty }
        let length = (text as NSString).length
        var starts: [Int] = []
        for page in layout.pages {
            let start = page.spec.flatMap { layout.maps[page.section].source(at: $0.range.location) } ?? 0
            starts.append(max(starts.last ?? 0, min(start, length)))
        }
        starts[0] = 0
        let pages = layout.pages.enumerated().map { index, page in
            let end = index + 1 < starts.count ? starts[index + 1] : length
            return Pagination.Page(number: page.number,
                                   range: NSRange(location: starts[index], length: max(0, end - starts[index])))
        }
        return Pagination(pages: pages, sceneEighths: sceneEighths(layout))
    }

    private static func layout(
        text: String,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition],
        document: ScreenplayDocumentOptions,
        production: ScreenplayProductionOptions,
        settings: Settings,
        translation: TranslationLayout? = nil
    ) -> Layout? {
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
        let sections = blockSections(paragraphs: paragraphs, text: text, styles: resolvedStyles, fallback: fallback,
                                     production: production, settings: settings, translation: translation)
        return paginatedLayout(sections: sections, paragraphs: paragraphs, styleByType: styleByType, document: document)
    }

    /// 段落排成块，强制分页和“新起一页”的元素把块分成几段。
    private static func blockSections(
        paragraphs: [ScreenplayResolvedParagraph],
        text: String,
        styles resolvedStyles: [ScreenplayElementStyleDefinition],
        fallback: ScreenplayElementStyleDefinition,
        production: ScreenplayProductionOptions,
        settings: Settings,
        translation: TranslationLayout?
    ) -> [[Block]] {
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
        for (index, paragraph) in paragraphs.enumerated() {
            if paragraph.type == .pageBreak {
                sections.append([])
                cue = ""
                continue
            }
            guard !paragraph.text.isEmpty else { continue }
            var style = styleFallback(paragraph)
            // A source newline within an action/dialogue does not add element spacing.
            if paragraph.type == .action || paragraph.type == .dialogue {
                if index > 0, !paragraph.text.hasPrefix("!") {
                    let previous = paragraphs[index - 1]
                    if !previous.text.isEmpty, styleFallback(previous).id == style.id {
                        style.spacingBefore = 0
                    }
                }
                if index + 1 < paragraphs.count {
                    let next = paragraphs[index + 1]
                    if !next.text.isEmpty, !next.text.hasPrefix("!"), styleFallback(next).id == style.id {
                        style.spacingAfter = 0
                    }
                }
            }
            if style.startsNewPage, sections.last?.isEmpty == false {
                sections.append([])
            }
            switch paragraph.type {
            case .character, .dualDialogue:
                cue = ScreenplayCueName.name(from: paragraph.text)
                if let translation, let name = translatedCueName(paragraph, translation) {
                    cue = translation.mode == .translated ? name : cue + "  " + name
                }
            case .dialogue, .parenthetical:
                break
            default:
                cue = ""
            }
            let blockCue = dialogueFamily.contains(paragraph.type.rawValue) || paragraph.type == .character ? cue : ""
            let rawDisplay = paragraph.type == .dualDialogue
                ? paragraph.text.trimmingCharacters(in: CharacterSet(charactersIn: "@^ ")) : paragraph.text
            let displayText = style.isUppercase ? rawDisplay.uppercased() : rawDisplay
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
            let block = Block(
                type: paragraph.type,
                text: displayText,
                style: style,
                cue: blockCue,
                revision: revisionMark(for: paragraph),
                colors: colors,
                source: NSRange(location: base, length: (paragraph.text as NSString).length)
            )
            if let translation {
                sections[sections.count - 1] += translatedBlocks(block, paragraph: paragraph, layout: translation)
            } else {
                sections[sections.count - 1].append(block)
            }
        }
        return sections
    }

    private static func paginatedLayout(
        sections: [[Block]],
        paragraphs: [ScreenplayResolvedParagraph],
        styleByType: [String: ScreenplayElementStyleDefinition],
        document: ScreenplayDocumentOptions
    ) -> Layout? {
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
        var maps: [SourceMap] = []
        var pageNumber = document.firstPageNumber
        for section in sections where !section.isEmpty {
            let work = NSMutableAttributedString()
            var map = SourceMap()
            let pairs = dualPairs(in: section)
            var index = 0
            while index < section.count {
                if let pair = pairs[index] {
                    appendDual(Array(section[index..<pair.right]), Array(section[pair.right..<pair.end]),
                               to: work, map: &map, document: document, fullRect: fullRect)
                    index = pair.end
                    continue
                }
                let block = section[index]
                if let source = block.source {
                    map.starts.append(work.length)
                    map.sources.append(source)
                }
                work.append(attributed(block, document: document))
                index += 1
            }
            let specs = paginate(
                work,
                fullRect: fullRect,
                moreHeight: moreHeight,
                automaticMores: document.automaticMores,
                automaticContinueds: document.automaticContinueds,
                insertions: &map.insertions,
                cueAttributes: { name in
                    attributed(Block(
                        type: .character,
                        text: name + " " + document.continuedText,
                        style: styleByType[FountainElementType.character.rawValue] ?? section[0].style,
                        cue: name,
                        revision: ""
                    ), document: document)
                }
            )
            for spec in specs {
                contentPages.append(Page(spec: spec, work: work, number: pageNumber, section: maps.count))
                pageNumber += 1
            }
            maps.append(map)
        }
        return Layout(
            pages: contentPages,
            maps: maps,
            paragraphs: paragraphs,
            fullRect: fullRect,
            pageSize: CGSize(width: pageWidth, height: pageHeight),
            styleByType: styleByType
        )
    }

    private static func dualPairs(in blocks: [Block]) -> [Int: (right: Int, end: Int)] {
        var result: [Int: (right: Int, end: Int)] = [:]
        for right in blocks.indices where blocks[right].type == .dualDialogue {
            var left = right - 1
            while left >= 0, [.dialogue, .parenthetical].contains(blocks[left].type) { left -= 1 }
            guard left >= 0, blocks[left].type == .character else { continue }
            var end = right + 1
            while end < blocks.count, [.dialogue, .parenthetical].contains(blocks[end].type) { end += 1 }
            result[left] = (right, end)
        }
        return result
    }

    /// Paired dialogue is an indivisible layout run. Long pairs are first split
    /// into bounded column pages so neither speaker can run off the paper.
    private static func appendDual(_ leftBlocks: [Block], _ rightBlocks: [Block],
                                   to work: NSMutableAttributedString, map: inout SourceMap,
                                   document: ScreenplayDocumentOptions, fullRect: CGRect) {
        let gap: CGFloat = 24
        let width = max(36, (fullRect.width - gap) / 2)
        var columnDocument = document
        columnDocument.marginLeft = 0; columnDocument.marginRight = 0
        columnDocument.pageWidth = Double(width)
        let columnRect = CGRect(x: 0, y: 0, width: width, height: max(36, fullRect.height - 24))
        func build(_ blocks: [Block]) -> (NSMutableAttributedString, SourceMap, [PageSpec]) {
            let text = NSMutableAttributedString()
            var mapping = SourceMap()
            func columnBlock(_ original: Block) -> Block {
                var style = original.style
                style.leftIndentInches = original.type == .parenthetical ? 0.15 : 0
                style.rightBoundaryInches = Double(width / 72)
                if original.type == .character || original.type == .dualDialogue { style.alignment = .center }
                return Block(type: original.type == .dualDialogue ? .character : original.type,
                             text: original.text, style: style, cue: original.cue,
                             revision: original.revision, colors: original.colors, source: original.source)
            }
            for block in blocks {
                if let source = block.source { mapping.starts.append(text.length); mapping.sources.append(source) }
                text.append(attributed(columnBlock(block), document: columnDocument))
            }
            let first = columnBlock(blocks[0])
            let specs = paginate(text, fullRect: columnRect, moreHeight: 16,
                                 automaticMores: document.automaticMores,
                                 automaticContinueds: document.automaticContinueds,
                                 insertions: &mapping.insertions, cueAttributes: { name in
                attributed(Block(type: .character, text: name + " " + document.continuedText,
                                 style: first.style, cue: name, revision: ""), document: columnDocument)
            })
            return (text, mapping, specs)
        }
        let left = build(leftBlocks), right = build(rightBlocks)
        func height(_ text: NSAttributedString, _ spec: PageSpec?) -> CGFloat {
            guard let spec else { return 0 }
            let setter = CTFramesetterCreateWithAttributedString(text)
            let measured = CTFramesetterSuggestFrameSizeWithConstraints(setter, spec.range, nil,
                CGSize(width: width, height: .greatestFiniteMagnitude), nil).height
            return ceil(measured) + 2 + (spec.more ? 16 : 0)
        }
        for page in 0..<max(left.2.count, right.2.count) {
            let l = left.2.indices.contains(page) ? left.2[page] : nil
            let r = right.2.indices.contains(page) ? right.2[page] : nil
            let runHeight = min(fullRect.height - 8, max(height(left.0, l), height(right.0, r)))
            let run = DualDialogueRun(left: left.0, right: right.0, leftSpec: l, rightSpec: r,
                                      columnWidth: width, gap: gap, height: runHeight)
            let starts = [l.flatMap { left.1.source(at: $0.range.location) },
                          r.flatMap { right.1.source(at: $0.range.location) }].compactMap { $0 }
            if let start = starts.min() {
                map.starts.append(work.length)
                map.sources.append(NSRange(location: start, length: 1))
            }
            let metrics = UnsafeMutablePointer<CGSize>.allocate(capacity: 1)
            metrics.initialize(to: CGSize(width: fullRect.width, height: runHeight))
            var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1, dealloc: { pointer in
                pointer.assumingMemoryBound(to: CGSize.self).deinitialize(count: 1)
                pointer.deallocate()
            }, getAscent: { $0.assumingMemoryBound(to: CGSize.self).pointee.height },
               getDescent: { _ in 0 }, getWidth: { $0.assumingMemoryBound(to: CGSize.self).pointee.width })
            guard let delegate = CTRunDelegateCreate(&callbacks, metrics) else {
                metrics.deinitialize(count: 1); metrics.deallocate()
                continue
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = 6
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 1), .paragraphStyle: paragraph,
                dualKey: run, NSAttributedString.Key(kCTRunDelegateAttributeName as String): delegate
            ]
            work.append(NSAttributedString(string: "\u{FFFC}", attributes: attributes))
            work.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 1), .paragraphStyle: paragraph]))
        }
    }

    /// 每一场在各页上占的高度，按页的正文框高度折成八分之一页。一页上从某场第一行的顶端
    /// 到下一场第一行的顶端都算这一场；页上最后一场一直算到页底，所以每页合起来是 8/8。
    private static func sceneEighths(_ layout: Layout) -> [Int: Int] {
        let scenes = ScreenplayScenes.split(layout.paragraphs)
        let starts: [(number: Int, location: Int)] = scenes.compactMap { scene in
            scene.paragraphs.first.map { (scene.number, $0.range.location) }
        }
        guard !starts.isEmpty else { return [:] }
        func scene(at location: Int) -> Int {
            starts.last { $0.location <= location }?.number ?? starts[0].number
        }
        let height = layout.fullRect.height
        guard height > 0 else { return [:] }
        var setters: [Int: CTFramesetter] = [:]
        var totals: [Int: Double] = [:]
        for page in layout.pages {
            guard let spec = page.spec, layout.maps.indices.contains(page.section) else { continue }
            let setter = setters[page.section] ?? CTFramesetterCreateWithAttributedString(page.work)
            setters[page.section] = setter
            let frame = CTFramesetterCreateFrame(setter, spec.range, CGPath(rect: spec.rect, transform: nil), nil)
            let lines = CTFrameGetLines(frame) as! [CTLine]
            guard !lines.isEmpty else { continue }
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            // 每段场次在这页上开始的位置（离正文框顶端的距离）。
            var segments: [(scene: Int, top: Double)] = []
            for (index, line) in lines.enumerated() {
                let range = CTLineGetStringRange(line)
                guard let location = layout.maps[page.section].source(at: range.location) else { continue }
                let number = scene(at: location)
                guard segments.last?.scene != number else { continue }
                var ascent: CGFloat = 0
                CTLineGetTypographicBounds(line, &ascent, nil, nil)
                // 行的坐标相对这一页正文框的左下角。让出 (MORE) 一行时正文框底边上移、顶边不变，
                // 所以离顶端的距离按这一页的正文框算。
                let top = segments.isEmpty ? 0 : max(0, Double(spec.rect.height - (origins[index].y + ascent)))
                segments.append((number, top))
            }
            for (index, segment) in segments.enumerated() {
                let bottom = index + 1 < segments.count ? segments[index + 1].top : Double(height)
                totals[segment.scene, default: 0] += max(0, bottom - segment.top) / Double(height) * 8
            }
        }
        return totals.mapValues { max(1, Int($0.rounded())) }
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

    /// 打印版里译文的墨色。
    private static let printSecondaryInk = NSColor(white: 0.36, alpha: 1)

    /// Typography is shared with the live editor, with no screen zoom or theme colors.
    private static func attributed(_ block: Block, document: ScreenplayDocumentOptions,
                                   ink: NSColor = .black, secondaryInk: NSColor = printSecondaryInk,
                                   dimInk: NSColor? = nil, scale: CGFloat = 1) -> NSAttributedString {
        var attributes = ScreenplayElementTypography.attributes(for: block.style, document: document, scale: scale)
        attributes[.foregroundColor] = block.untranslated ? (dimInk ?? ink) : ink
        attributes[typeKey] = block.type.rawValue
        attributes[cueKey] = block.cue
        attributes[revisionKey] = block.revision
        let result = NSMutableAttributedString(string: block.text + "\n", attributes: attributes)
        for color in block.colors {
            guard let value = NSColor(studioHex: color.hex) else { continue }
            result.addAttribute(.foregroundColor, value: value, range: color.range)
        }
        for range in block.secondary where NSMaxRange(range) <= result.length {
            result.addAttribute(.foregroundColor, value: secondaryInk, range: range)
        }
        return result
    }

    // MARK: - 译文

    /// 人物提示的译名，带着译好的扩展，如 “SHEN QINGYAN (V.O.)”。没有译名时为 nil。
    private static func translatedCueName(_ paragraph: ScreenplayResolvedParagraph,
                                          _ layout: TranslationLayout) -> String? {
        guard let key = ScreenplayTranslationKey.key(for: paragraph.type, text: paragraph.text),
              let name = layout.translation.entries[key], !name.isEmpty else { return nil }
        let language = layout.translation.language
        return language.usesScreenplayCapitals ? name.uppercased() : name
    }

    /// 一段正文在译文版或双语版里排成的块。
    private static func translatedBlocks(_ block: Block, paragraph: ScreenplayResolvedParagraph,
                                         layout: TranslationLayout) -> [Block] {
        let language = layout.translation.language
        guard let key = ScreenplayTranslationKey.key(for: paragraph.type, text: paragraph.text) else { return [block] }
        guard let value = layout.translation.entries[key], !value.isEmpty else {
            var original = block
            if layout.mode == .translated {
                // 没有译文的段落（比如只译人物名时的动作）里的人物名也换成译名。
                let named = ScreenplayTranslationKey.substitutingNames(
                    in: block.text, names: ScreenplayTranslationKey.names(in: layout.translation), language: language)
                if named != block.text {
                    original.text = named
                    original.colors = []
                }
                if let part = ScreenplayTranslationPart.of(paragraph.type), layout.parts.contains(part) {
                    original.untranslated = true
                }
            }
            return [original]
        }
        let isCue = paragraph.type == .character || paragraph.type == .dualDialogue
        let capitals = block.style.isUppercase || (language.usesScreenplayCapitals
            && (isCue || paragraph.type == .sceneHeading || paragraph.type == .transition))
        var suffix = ""
        if isCue {
            let original = ScreenplayTranslationKey.cue(paragraph.text).suffix
            let translated = ScreenplayTranslationKey.cueSuffix(original, language: language)
            if !translated.isEmpty { suffix = " " + (capitals ? translated.uppercased() : translated) }
        }
        let shown = (capitals ? value.uppercased() : value) + suffix
        let shownLength = (shown as NSString).length
        let suffixLength = (suffix as NSString).length
        switch layout.mode {
        case .translated:
            var copy = block
            copy.text = shown
            copy.colors = []
            copy.segment = TranslationSegment(key: key, prefix: 0, suffix: suffixLength)
            return [copy]
        case .bilingual:
            if isCue {
                // 人物名和译名排在同一行：沈清晏  SHEN QINGYAN
                var copy = block
                let prefix = (block.text as NSString).length + 2
                copy.text = block.text + "  " + shown
                copy.secondary = [NSRange(location: prefix, length: shownLength)]
                copy.segment = TranslationSegment(key: key, prefix: prefix, suffix: suffixLength)
                return [copy]
            }
            // 译文紧跟原文，同一种缩进，字小一号、颜色淡一些；一对之后才空行。
            var original = block
            original.style.spacingAfter = 0
            var second = block
            second.text = shown
            second.colors = []
            second.revision = ""
            second.source = nil
            second.style.spacingBefore = 1
            second.style.fontSize = max(8, block.style.fontSize - 1)
            second.secondary = [NSRange(location: 0, length: shownLength)]
            second.segment = TranslationSegment(key: key, prefix: 0, suffix: suffixLength)
            return [original, second]
        }
    }

    /// 译文纸面：和打印版同一套块，不分页。返回的段落与 `segments` 一一对应，
    /// 每一段是一行（一个换行符结尾），不能改的段落为 nil。
    static func translationPreview(
        text: String,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition],
        document: ScreenplayDocumentOptions,
        layout: TranslationLayout,
        ink: NSColor,
        scale: CGFloat = 1
    ) -> (text: NSAttributedString, segments: [TranslationSegment?]) {
        let defaults = ScreenplayElementStyleDefinition.defaultStyles(for: document.projectFormat ?? .standard)
        let resolved = styles.isEmpty ? defaults : styles
        guard let fallback = resolved.first ?? defaults.first else { return (NSAttributedString(), []) }
        let paragraphs = ScreenplayElementResolver.paragraphs(in: text, assignments: assignments, styles: resolved)
        let sections = blockSections(paragraphs: paragraphs, text: text, styles: resolved, fallback: fallback,
                                     production: .standard, settings: Settings(), translation: layout)
        let result = NSMutableAttributedString()
        var segments: [TranslationSegment?] = []
        for (index, section) in sections.enumerated() {
            for (offset, var block) in section.enumerated() {
                // 分页处在屏幕上留出一段空白。
                if index > 0, offset == 0 { block.style.spacingBefore = max(block.style.spacingBefore, 36) }
                result.append(attributed(block, document: document, ink: ink,
                                         secondaryInk: ink.withAlphaComponent(0.62),
                                         dimInk: ink.withAlphaComponent(0.34), scale: scale))
                segments.append(block.segment)
            }
        }
        return (result, segments)
    }

    // MARK: - 征稿版

    /// 一段要排的正文：元素，显示的文字（已按样式大写，去掉了双人对白的标记），
    /// 样式（同类段落之间已去掉段距）。
    struct ExportParagraph {
        let type: FountainElementType
        let text: String
        let style: ScreenplayElementStyleDefinition
    }

    /// 打印版排进页面之前的段落，强制分页和“新起一页”的元素把它们分成几段。征稿用的
    /// Word 版和 PDF 按它排，和打印版是同一次决定。
    static func exportSections(
        text: String,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition],
        document: ScreenplayDocumentOptions,
        production: ScreenplayProductionOptions
    ) -> [[ExportParagraph]] {
        let defaults = ScreenplayElementStyleDefinition.defaultStyles(for: document.projectFormat ?? .standard)
        let resolved = styles.isEmpty ? defaults : styles
        guard let fallback = resolved.first ?? defaults.first else { return [] }
        let paragraphs = ScreenplayElementResolver.paragraphs(in: text, assignments: assignments, styles: resolved)
        return blockSections(paragraphs: paragraphs, text: text, styles: resolved, fallback: fallback,
                             production: production, settings: Settings(), translation: nil)
            .filter { !$0.isEmpty }
            .map { $0.map { ExportParagraph(type: $0.type, text: $0.text, style: $0.style) } }
    }

    // MARK: - 分页

    /// 逐页切分一段正文。返回的 `work` 可能插入了续接的人物行，页的范围都基于最终的 `work`。
    private static func paginate(
        _ work: NSMutableAttributedString,
        fullRect: CGRect,
        moreHeight: CGFloat,
        automaticMores: Bool,
        automaticContinueds: Bool,
        insertions: inout [(location: Int, length: Int)],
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
                insertions.append((end, insertion.length))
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
            if let run = work.attribute(dualKey, at: range.location, effectiveRange: nil) as? DualDialogueRun {
                let bottom = spec.rect.minY + origins[index].y
                func drawColumn(_ text: NSAttributedString, _ column: PageSpec?, x: CGFloat) {
                    guard let column else { return }
                    let more = column.more ? CGFloat(16) : 0
                    let rect = CGRect(x: x, y: bottom + more, width: run.columnWidth, height: run.height - more)
                    drawContent(text, spec: PageSpec(range: column.range, rect: rect, more: column.more),
                                styleByType: styleByType, moreText: moreText, in: context)
                }
                drawColumn(run.left, run.leftSpec, x: spec.rect.minX)
                drawColumn(run.right, run.rightSpec, x: spec.rect.minX + run.columnWidth + run.gap)
            }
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
            let x = max(spec.rect.minX, min(spec.rect.maxX - 40, CGFloat((dialogue?.leftIndentInches ?? 2.5) * 72)))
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
