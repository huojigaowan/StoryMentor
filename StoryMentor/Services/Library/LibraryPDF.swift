import AppKit
import CoreText
import ImageIO

/// Pages from set text. Core Text lays them out and draws them: a PDF drawn
/// by TextKit reads Chinese back as radicals (雨 as ⾬) when it is searched
/// or copied, and one drawn by Core Text reads back as written. Core Text
/// leaves images, highlights and strikethrough alone, so they are drawn here.
nonisolated enum LibraryPDF {
    struct Layout {
        var paper: CGSize
        var marginTop: CGFloat
        var marginBottom: CGFloat
        var marginLeft: CGFloat
        var marginRight: CGFloat
        var columns: Int
        var columnGap: CGFloat
        var pageNumbers: LibraryExportStyle.PageNumbers
        var numberFont: NSFont

        init(style: LibraryExportStyle, paper: LibraryPaper) {
            self.paper = paper.size
            let narrowest = min(paper.width, paper.height)
            // Margins never eat more than half the page.
            let limit = CGFloat(narrowest) / 4
            marginTop = min(CGFloat(style.marginTop), limit)
            marginBottom = min(CGFloat(style.marginBottom), limit)
            marginLeft = min(CGFloat(style.marginLeft), limit)
            marginRight = min(CGFloat(style.marginRight), limit)
            columns = min(max(style.columns, 1), 3)
            columnGap = CGFloat(style.columnGap)
            pageNumbers = style.pageNumbers
            numberFont = style.textFont(size: max(8, (CGFloat(style.fontSize) * 0.85).rounded()))
        }

        var columnWidth: CGFloat {
            let width = paper.width - marginLeft - marginRight - columnGap * CGFloat(columns - 1)
            return max(width / CGFloat(columns), 36)
        }

        var columnHeight: CGFloat { max(paper.height - marginTop - marginBottom, 36) }

        func columnRect(_ column: Int) -> CGRect {
            CGRect(x: marginLeft + CGFloat(column) * (columnWidth + columnGap), y: marginBottom,
                   width: columnWidth, height: columnHeight)
        }
    }

    struct Result: Sendable {
        let data: Data
        let pageCount: Int
        /// False when `pageLimit` cut the pages short (the preview).
        let isComplete: Bool
    }

    /// A PDF of `text`, at most `pageLimit` pages.
    static func data(_ text: NSAttributedString, layout: Layout, title: String, author: String,
                     pageLimit: Int? = nil) -> Result {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: layout.paper)
        var info: [CFString: Any] = [kCGPDFContextTitle: title, kCGPDFContextCreator: "剧本工作室"]
        if !author.isEmpty { info[kCGPDFContextAuthor] = author }
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, info as CFDictionary) else {
            return Result(data: Data(), pageCount: 0, isComplete: false)
        }
        let pages = Pages(text, layout: layout)
        let (count, complete) = pages.draw(in: context, limit: pageLimit,
                                           beginPage: { context.beginPDFPage(nil) },
                                           endPage: { context.endPDFPage() })
        context.closePDF()
        return Result(data: data as Data, pageCount: count, isComplete: complete)
    }

    /// The first page as a picture, `scale` pixels to a point.
    static func firstPage(_ text: NSAttributedString, layout: Layout, scale: CGFloat) -> CGImage? {
        let width = Int((layout.paper.width * scale).rounded())
        let height = Int((layout.paper.height * scale).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        let pages = Pages(text, layout: layout)
        _ = pages.draw(in: context, limit: 1, beginPage: {}, endPage: {})
        return context.makeImage()
    }

    // MARK: Pages

    private static let imageKey = NSAttributedString.Key("StoryMentorPDFImage")

    private final class Pages {
        let text: NSAttributedString
        let string: NSString
        let layout: Layout
        let setter: CTFramesetter

        init(_ source: NSAttributedString, layout: Layout) {
            text = LibraryPDF.prepared(source, layout: layout)
            string = text.string as NSString
            self.layout = layout
            setter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        }

        /// The end of the run of text before the next page break.
        private func segmentEnd(from location: Int) -> Int {
            guard location < string.length else { return string.length }
            let found = string.range(of: "\u{000C}", range: NSRange(location: location, length: string.length - location))
            return found.location == NSNotFound ? string.length : found.location
        }

        func draw(in context: CGContext, limit: Int?, beginPage: () -> Void, endPage: () -> Void) -> (Int, Bool) {
            var location = 0
            var end = segmentEnd(from: 0)
            var pageCount = 0
            while location < string.length || pageCount == 0 {
                if let limit, pageCount >= limit { return (pageCount, false) }
                beginPage()
                pageCount += 1
                var links: [(URL, CGRect)] = []
                var column = 0
                while column < layout.columns, location < end {
                    let rect = layout.columnRect(column)
                    let path = CGPath(rect: rect, transform: nil)
                    var frame = CTFramesetterCreateFrame(setter, CFRange(location: location, length: end - location), path, nil)
                    var shown = CTFrameGetVisibleStringRange(frame).length
                    if shown == 0 {
                        // Nothing fits even an empty column: leave the paragraph out
                        // rather than turning pages for ever.
                        location = NSMaxRange(string.paragraphRange(for: NSRange(location: location, length: 0)))
                        continue
                    }
                    if location + shown < end, let keep = keptHeading(in: frame, from: location), keep > location {
                        frame = CTFramesetterCreateFrame(setter, CFRange(location: location, length: keep - location), path, nil)
                        shown = keep - location
                    }
                    draw(frame, in: rect, context: context, links: &links)
                    location += shown
                    column += 1
                }
                drawPageNumber(pageCount, in: context)
                for (url, rect) in links { context.setURL(url as CFURL, for: rect) }
                endPage()
                if location >= end, end < string.length {
                    location = end + 1
                    end = segmentEnd(from: location)
                }
            }
            return (pageCount, true)
        }

        /// Where headings at the foot of a column begin, so they move to the
        /// next column with the text they head.
        private func keptHeading(in frame: CTFrame, from location: Int) -> Int? {
            guard let lines = CTFrameGetLines(frame) as? [CTLine], let last = lines.last else { return nil }
            let lastStart = CTLineGetStringRange(last).location
            guard lastStart < text.length,
                  text.attribute(LibraryRichText.headingLevelKey, at: lastStart, effectiveRange: nil) != nil else { return nil }
            var start = string.paragraphRange(for: NSRange(location: lastStart, length: 0)).location
            while start > location {
                let previous = string.paragraphRange(for: NSRange(location: start - 1, length: 0))
                guard text.attribute(LibraryRichText.headingLevelKey, at: max(previous.location, location),
                                     effectiveRange: nil) != nil else { break }
                start = previous.location
            }
            return max(start, location)
        }

        private func draw(_ frame: CTFrame, in rect: CGRect, context: CGContext, links: inout [(URL, CGRect)]) {
            guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

            struct Placed {
                let run: CTRun
                let attributes: [NSAttributedString.Key: Any]
                let box: CGRect
                let baseline: CGFloat
            }
            var placed: [Placed] = []
            for (line, origin) in zip(lines, origins) {
                guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
                let baseline = rect.minY + origin.y
                for run in runs {
                    let attributes = (CTRunGetAttributes(run) as NSDictionary) as? [NSAttributedString.Key: Any] ?? [:]
                    guard attributes[.backgroundColor] != nil || attributes[LibraryPDF.imageKey] != nil
                        || attributes[.strikethroughStyle] != nil || attributes[.link] != nil else { continue }
                    var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
                    let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), &ascent, &descent, &leading))
                    var position = CGPoint.zero
                    CTRunGetPositions(run, CFRange(location: 0, length: 1), &position)
                    let box = CGRect(x: rect.minX + origin.x + position.x, y: baseline - descent,
                                     width: width, height: ascent + descent)
                    placed.append(Placed(run: run, attributes: attributes, box: box, baseline: baseline))
                }
            }

            for item in placed {
                guard let color = item.attributes[.backgroundColor] as? NSColor else { continue }
                context.setFillColor(color.cgColor)
                context.fill(item.box.insetBy(dx: -0.5, dy: 0))
            }
            context.saveGState()
            context.textMatrix = .identity
            CTFrameDraw(frame, context)
            context.restoreGState()
            for item in placed {
                if let value = item.attributes[LibraryPDF.imageKey] {
                    let image = value as! CGImage
                    context.draw(image, in: CGRect(x: item.box.minX, y: item.baseline,
                                                   width: item.box.width, height: item.box.height))
                }
                if let style = item.attributes[.strikethroughStyle] as? Int, style != 0,
                   let font = item.attributes[.font] {
                    let ctFont = font as! CTFont
                    let offset = (item.attributes[kCTBaselineOffsetAttributeName as NSAttributedString.Key] as? CGFloat) ?? 0
                    let y = item.baseline + offset + CTFontGetXHeight(ctFont) / 2
                    let color = (item.attributes[.foregroundColor] as? NSColor)?.cgColor ?? CGColor(gray: 0, alpha: 1)
                    context.setStrokeColor(color)
                    context.setLineWidth(max(0.5, CTFontGetSize(ctFont) / 16))
                    context.move(to: CGPoint(x: item.box.minX, y: y))
                    context.addLine(to: CGPoint(x: item.box.maxX, y: y))
                    context.strokePath()
                }
                if let url = LibraryPDF.url(item.attributes[.link]) {
                    links.append((url, item.box))
                }
            }
        }

        private func drawPageNumber(_ number: Int, in context: CGContext) {
            guard layout.pageNumbers != .none else { return }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(number)", attributes: [
                .font: layout.numberFont, .foregroundColor: NSColor.black,
            ]) as CFAttributedString)
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let lift = layout.numberFont.pointSize / 3
            let position: CGPoint
            switch layout.pageNumbers {
            case .none:
                return
            case .bottomCenter:
                position = CGPoint(x: (layout.paper.width - width) / 2, y: layout.marginBottom / 2 - lift)
            case .bottomRight:
                position = CGPoint(x: layout.paper.width - layout.marginRight - width, y: layout.marginBottom / 2 - lift)
            case .topRight:
                position = CGPoint(x: layout.paper.width - layout.marginRight - width,
                                   y: layout.paper.height - layout.marginTop / 2 - lift)
            }
            context.saveGState()
            context.textMatrix = .identity
            context.textPosition = position
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    private static func url(_ value: Any?) -> URL? {
        if let url = value as? URL { return url.scheme == nil ? nil : url }
        if let string = value as? String, let url = URL(string: string), let scheme = url.scheme,
           ["http", "https", "mailto"].contains(scheme.lowercased()) {
            return url
        }
        return nil
    }

    // MARK: Text for Core Text

    /// `source` with what Core Text cannot read turned into what it can:
    /// images take room through run delegates, slanted text gets a slanted
    /// face, raised text a Core Text baseline offset.
    private static func prepared(_ source: NSAttributedString, layout: Layout) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: source)
        let whole = NSRange(location: 0, length: text.length)
        text.enumerateAttribute(.attachment, in: whole) { value, range, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            let size = attachment.bounds.size
            guard size.width > 0, size.height > 0,
                  let data = attachment.fileWrapper?.regularFileContents ?? attachment.contents,
                  let image = picture(data, longestSide: max(size.width, size.height)),
                  let delegate = runDelegate(size) else { return }
            text.addAttribute(kCTRunDelegateAttributeName as NSAttributedString.Key, value: delegate, range: range)
            text.addAttribute(imageKey, value: image, range: range)
        }
        text.enumerateAttribute(.obliqueness, in: whole) { value, range, _ in
            guard let skew = (value as? NSNumber)?.doubleValue, skew != 0 else { return }
            text.enumerateAttribute(.font, in: range) { fontValue, fontRange, _ in
                guard let font = fontValue as? NSFont else { return }
                var matrix = CGAffineTransform(a: 1, b: 0, c: CGFloat(skew), d: 1, tx: 0, ty: 0)
                let slanted = CTFontCreateWithFontDescriptor(font.fontDescriptor as CTFontDescriptor, font.pointSize, &matrix)
                text.addAttribute(.font, value: slanted, range: fontRange)
            }
        }
        text.enumerateAttribute(.baselineOffset, in: whole) { value, range, _ in
            guard let offset = value as? NSNumber, offset.doubleValue != 0 else { return }
            text.addAttribute(kCTBaselineOffsetAttributeName as NSAttributedString.Key, value: offset, range: range)
        }
        return text
    }

    private static func runDelegate(_ size: CGSize) -> CTRunDelegate? {
        var callbacks = CTRunDelegateCallbacks(
            version: kCTRunDelegateVersion1,
            dealloc: { $0.assumingMemoryBound(to: CGSize.self).deallocate() },
            getAscent: { $0.assumingMemoryBound(to: CGSize.self).pointee.height },
            getDescent: { _ in 0 },
            getWidth: { $0.assumingMemoryBound(to: CGSize.self).pointee.width })
        let box = UnsafeMutablePointer<CGSize>.allocate(capacity: 1)
        box.initialize(to: size)
        guard let delegate = CTRunDelegateCreate(&callbacks, box) else {
            box.deallocate()
            return nil
        }
        return delegate
    }

    /// An image decoded for print: turned upright, at most 300 dpi for the
    /// room it takes.
    static func picture(_ data: Data, longestSide points: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let pixels = min(max(Int(points / 72 * 300), 64), 4_000)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
