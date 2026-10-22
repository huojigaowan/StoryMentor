import AppKit
import CoreText

/// 征稿版剧本的 PDF：和 Word 版同一份段落、同样的版式，用这台 Mac 上对应的字体排
/// （仿宋是华文仿宋，宋体是宋体-简；没装方正小标宋时用宋体的粗体）。分页照 Word：
/// 页首不留段前空白；场景标题、人物名、括注不留在页底；一段不在页底只留一行，也不
/// 在下一页只剩一行。页码在右上角，第一页不印。
enum ScreenplaySubmissionPDF {
    static func data(_ layout: ScreenplaySubmission.Layout) -> Data {
        var composer = Composer(layout: layout)
        composer.compose()
        return composer.render()
    }

    private struct Placement {
        enum Content {
            case text(CTFramesetter, CFRange)
            case columns(CTFramesetter, CFRange, CTFramesetter, CFRange)
        }

        let content: Content
        /// 离正文框顶边的距离和高度。
        let top: CGFloat
        let height: CGFloat
    }

    private struct Composer {
        typealias Paragraph = ScreenplaySubmission.Paragraph

        let layout: ScreenplaySubmission.Layout
        private var pages: [[Placement]] = [[]]
        /// 当前页已经排到离正文框顶边多远。
        private var used: CGFloat = 0
        private var setters: [Int: CTFramesetter] = [:]

        init(layout: ScreenplaySubmission.Layout) {
            self.layout = layout
        }

        private var width: CGFloat { layout.columnWidth }
        private var contentHeight: CGFloat { layout.pageSize.height - layout.marginTop - layout.marginBottom }
        private var pageIsEmpty: Bool { pages[pages.count - 1].isEmpty }

        // MARK: Composing

        mutating func compose() {
            let items = layout.items
            for index in items.indices {
                switch items[index] {
                case .paragraph(let paragraph):
                    if paragraph.startsPage, !pageIsEmpty { newPage() }
                    if paragraph.keepsWithNext, !pageIsEmpty {
                        let group = keptHeight(from: index)
                        if group > contentHeight - used, group <= contentHeight { newPage() }
                    }
                    place(paragraph, setter: setter(index, paragraph))
                case .dual(let left, let right, let startsPage):
                    if startsPage, !pageIsEmpty { newPage() }
                    placeColumns(left, right)
                }
            }
        }

        private mutating func newPage() {
            pages.append([])
            used = 0
        }

        private mutating func setter(_ index: Int, _ paragraph: Paragraph) -> CTFramesetter {
            if let setter = setters[index] { return setter }
            let setter = CTFramesetterCreateWithAttributedString(attributed(paragraph))
            setters[index] = setter
            return setter
        }

        /// 一段排进当前页，排不下的部分接着排到下一页。
        private mutating func place(_ paragraph: Paragraph, setter: CTFramesetter) {
            let length = (paragraph.text as NSString).length
            guard length > 0 else { return }
            var location = 0
            var first = true
            repeat {
                let before = pageIsEmpty || !first ? 0 : paragraph.spacingBefore
                let available = contentHeight - used - before
                var lines = Self.lines(setter, from: location, width: width, height: max(0, available))
                if lines.isEmpty {
                    if pageIsEmpty {
                        // Taller than a page even for one line: drawn anyway.
                        lines = Self.lines(setter, from: location, width: width, height: .greatestFiniteMagnitude)
                        lines = Array(lines.prefix(1))
                    } else {
                        newPage()
                        continue
                    }
                }
                if (lines.last?.end ?? location) < length {
                    // No single line left at the foot of a page, nor at the head of the next.
                    if lines.count == 1, !pageIsEmpty { newPage(); continue }
                    let total = Self.lines(setter, from: location, width: width, height: .greatestFiniteMagnitude).count
                    if total - lines.count == 1, lines.count > 2 { lines.removeLast() }
                }
                let end = lines.last.map { $0.end } ?? location
                let height = lines.last.map { $0.bottom } ?? 0
                pages[pages.count - 1].append(Placement(
                    content: .text(setter, CFRange(location: location, length: end - location)),
                    top: used + before, height: height))
                used += before + height
                location = end
                first = false
                if location < length { newPage() }
            } while location < length
            used = min(contentHeight, used + paragraph.spacingAfter)
        }

        /// 双人对白两栏并排，当前页排不下就整块挪到下一页；比一页还长时从当前页起，两栏一起
        /// 接着排到下一页。
        private mutating func placeColumns(_ left: [Paragraph], _ right: [Paragraph]) {
            let columnWidth = (width - ScreenplaySubmission.Layout.dualGap) / 2
            let leftText = column(left), rightText = column(right)
            let leftSetter = CTFramesetterCreateWithAttributedString(leftText)
            let rightSetter = CTFramesetterCreateWithAttributedString(rightText)
            let height = max(Self.fullHeight(leftSetter, width: columnWidth), Self.fullHeight(rightSetter, width: columnWidth))
            let before = pageIsEmpty ? 0 : (left.first?.spacingBefore ?? 0)
            if before + height > contentHeight - used, before + height <= contentHeight, !pageIsEmpty { newPage() }
            var top = used + (pageIsEmpty ? 0 : before)
            let whole = CFRange(location: 0, length: 0)
            if top + height <= contentHeight {
                pages[pages.count - 1].append(Placement(content: .columns(leftSetter, whole, rightSetter, whole),
                                                        top: top, height: height))
                used = min(contentHeight, top + height + (left.last?.spacingAfter ?? 0))
                return
            }
            var leftAt = 0, rightAt = 0
            while leftAt < leftText.length || rightAt < rightText.length {
                let room = contentHeight - top
                let leftLines = leftAt < leftText.length ? Self.lines(leftSetter, from: leftAt, width: columnWidth, height: room) : []
                let rightLines = rightAt < rightText.length ? Self.lines(rightSetter, from: rightAt, width: columnWidth, height: room) : []
                if leftLines.isEmpty, rightLines.isEmpty {
                    // Not even one line fits on an empty page: the rest is left out rather than looping.
                    if pageIsEmpty { break }
                    newPage()
                    top = 0
                    continue
                }
                let leftEnd = leftLines.last?.end ?? leftAt, rightEnd = rightLines.last?.end ?? rightAt
                let part = max(leftLines.last?.bottom ?? 0, rightLines.last?.bottom ?? 0)
                pages[pages.count - 1].append(Placement(
                    content: .columns(leftSetter, CFRange(location: leftAt, length: leftEnd - leftAt),
                                      rightSetter, CFRange(location: rightAt, length: rightEnd - rightAt)),
                    top: top, height: part))
                used = top + part
                leftAt = leftEnd
                rightAt = rightEnd
                if leftAt < leftText.length || rightAt < rightText.length {
                    newPage()
                    top = 0
                }
            }
            used = min(contentHeight, used + (left.last?.spacingAfter ?? 0))
        }

        /// 从 `index` 起和下一段排在同一页的几段，加上下一段的前两行，一共多高。
        private mutating func keptHeight(from index: Int) -> CGFloat {
            var total: CGFloat = 0
            var current = index
            let items = layout.items
            while current < items.count {
                switch items[current] {
                case .paragraph(let paragraph):
                    let setter = setter(current, paragraph)
                    let lines = Self.lines(setter, from: 0, width: width, height: .greatestFiniteMagnitude)
                    total += (current == index ? 0 : paragraph.spacingBefore)
                    if paragraph.keepsWithNext, current + 1 < items.count {
                        total += (lines.last?.bottom ?? 0) + paragraph.spacingAfter
                        current += 1
                        continue
                    }
                    let kept = lines.count > 2 ? lines[1] : lines.last
                    return total + (kept?.bottom ?? 0)
                case .dual(let left, let right, _):
                    let columnWidth = (width - ScreenplaySubmission.Layout.dualGap) / 2
                    let height = max(Self.fullHeight(CTFramesetterCreateWithAttributedString(column(left)), width: columnWidth),
                                     Self.fullHeight(CTFramesetterCreateWithAttributedString(column(right)), width: columnWidth))
                    return total + height
                }
            }
            return total
        }

        // MARK: Lines

        private struct Line {
            /// 这一行之后的位置。
            let end: Int
            /// 这一行的底边离框顶边多远。
            let bottom: CGFloat
        }

        /// 从 `location` 起，`height` 高的框里放得下的行。
        private static func lines(_ setter: CTFramesetter, from location: Int, width: CGFloat, height: CGFloat) -> [Line] {
            let frameHeight = min(height, 200_000)
            guard frameHeight > 0 else { return [] }
            let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: frameHeight), transform: nil)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: location, length: 0), path, nil)
            let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
            guard !lines.isEmpty else { return [] }
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
            return lines.enumerated().map { index, line in
                var descent: CGFloat = 0
                CTLineGetTypographicBounds(line, nil, &descent, nil)
                let range = CTLineGetStringRange(line)
                return Line(end: range.location + range.length, bottom: ceil(frameHeight - (origins[index].y - descent)))
            }
        }

        private static func fullHeight(_ setter: CTFramesetter, width: CGFloat) -> CGFloat {
            let size = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil,
                                                                    CGSize(width: width, height: .greatestFiniteMagnitude), nil)
            return ceil(size.height) + 1
        }

        // MARK: Text

        private func attributed(_ paragraph: Paragraph, inColumn: Bool = false) -> NSAttributedString {
            let face = Self.font(for: paragraph)
            let style = NSMutableParagraphStyle()
            style.alignment = paragraph.alignment
            style.firstLineHeadIndent = paragraph.leftIndent
            style.headIndent = paragraph.leftIndent
            style.tailIndent = -paragraph.rightIndent
            style.lineHeightMultiple = CGFloat(layout.format.lineSpacing)
            style.lineBreakMode = .byWordWrapping
            if inColumn {
                style.paragraphSpacingBefore = paragraph.spacingBefore
                style.paragraphSpacing = paragraph.spacingAfter
            }
            var attributes: [NSAttributedString.Key: Any] = [
                .font: face.font, .paragraphStyle: style, .foregroundColor: NSColor.black,
            ]
            if face.syntheticBold { attributes[.strokeWidth] = -2.4 }
            return NSAttributedString(string: paragraph.text, attributes: attributes)
        }

        private func column(_ paragraphs: [Paragraph]) -> NSAttributedString {
            let result = NSMutableAttributedString()
            for (index, paragraph) in paragraphs.enumerated() {
                var shown = paragraph
                if index == 0 { shown.spacingBefore = 0 }
                // Each paragraph ends with its own break, in its own style.
                if index + 1 < paragraphs.count { shown.text += "\n" }
                result.append(attributed(shown, inColumn: true))
            }
            return result
        }

        /// 段落的字体：征稿字体在这台 Mac 上的对应字体，粗体没有真字重时描边加粗。
        static func font(for paragraph: Paragraph) -> ScreenplayElementFontFace.Resolved {
            let name = paragraph.face.macFontNames.first { NSFont(name: $0, size: 12) != nil } ?? "STSongti-SC-Regular"
            let style = ScreenplayElementStyleDefinition(
                id: "submission", name: "", baseTypeRawValue: FountainElementType.action.rawValue,
                fontName: name, fontSize: paragraph.size, isBold: paragraph.isBold, isItalic: paragraph.isItalic,
                nextStyleID: "", isBuiltIn: false)
            return ScreenplayElementFontFace.resolve(style, size: CGFloat(paragraph.size))
        }

        // MARK: Drawing

        func render() -> Data {
            var media = CGRect(origin: .zero, size: layout.pageSize)
            let data = NSMutableData()
            var info: [CFString: Any] = [kCGPDFContextTitle: layout.title, kCGPDFContextCreator: ProductIdentity.displayName]
            let author = layout.format.author.trimmingCharacters(in: .whitespacesAndNewlines)
            if !layout.format.anonymous, !author.isEmpty { info[kCGPDFContextAuthor] = author }
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let context = CGContext(consumer: consumer, mediaBox: &media, info as CFDictionary) else { return Data() }
            let top = layout.pageSize.height - layout.marginTop
            for (index, page) in pages.enumerated() {
                context.beginPDFPage(nil)
                context.textMatrix = .identity
                for placement in page {
                    let y = top - placement.top - placement.height
                    switch placement.content {
                    case .text(let setter, let range):
                        let rect = CGRect(x: layout.marginLeft, y: y, width: width, height: placement.height + 1)
                        CTFrameDraw(CTFramesetterCreateFrame(setter, range, CGPath(rect: rect, transform: nil), nil), context)
                    case .columns(let left, let leftRange, let right, let rightRange):
                        let columnWidth = (width - ScreenplaySubmission.Layout.dualGap) / 2
                        for (offset, (setter, range)) in [(left, leftRange), (right, rightRange)].enumerated() {
                            let x = layout.marginLeft + CGFloat(offset) * (columnWidth + ScreenplaySubmission.Layout.dualGap)
                            let rect = CGRect(x: x, y: y, width: columnWidth, height: placement.height + 1)
                            CTFrameDraw(CTFramesetterCreateFrame(setter, range, CGPath(rect: rect, transform: nil), nil), context)
                        }
                    }
                }
                if index > 0 { drawPageNumber(index + 1, in: context) }
                context.endPDFPage()
            }
            context.closePDF()
            return data as Data
        }

        private func drawPageNumber(_ number: Int, in context: CGContext) {
            let face = Self.font(for: Paragraph(text: "", role: .byline, face: layout.format.bodyFace,
                                                size: layout.format.bodySize.rawValue))
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: "\(number)", attributes: [.font: face.font, .foregroundColor: NSColor.black]))
            var ascent: CGFloat = 0
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, nil, nil))
            context.textPosition = CGPoint(x: layout.pageSize.width - layout.marginRight - lineWidth,
                                           y: layout.pageSize.height - layout.headerDistance - ascent)
            CTLineDraw(line, context)
        }
    }
}
