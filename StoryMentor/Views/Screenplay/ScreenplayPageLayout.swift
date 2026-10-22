import AppKit
import CoreText
import SwiftUI

extension NSAttributedString.Key {
    nonisolated static let screenplayStartsNewPage = NSAttributedString.Key("StoryMentor.StartsNewPage")
    nonisolated static let screenplayHiddenMarkup = NSAttributedString.Key("StoryMentor.HiddenMarkup")
    nonisolated static let screenplayUppercase = NSAttributedString.Key("StoryMentor.Uppercase")
}

nonisolated struct ScreenplayPageGeometry: Equatable {
    /// A4, matching the default document options.
    var width: CGFloat = 595.28
    var height: CGFloat = 841.89
    var top: CGFloat = 72
    var bottom: CGFloat = 72
    var left: CGFloat = 108
    var right: CGFloat = 72
    var gap: CGFloat = 24
    var lineWidth: CGFloat { max(72, width - left - right) }
    var bodyHeight: CGFloat { max(72, height - top - bottom) }
    var stride: CGFloat { height + gap }
    func page(y: CGFloat, scale: CGFloat) -> Int { max(0, Int(floor(y / (stride * scale)))) }
    @MainActor init(options: ScreenplayDocumentOptions) {
        width = max(216, options.pageWidth); height = max(288, options.pageHeight)
        top = min(max(0, options.marginTop), height / 3)
        bottom = min(max(0, options.marginBottom), height / 3)
        left = min(max(0, options.marginLeft), width / 3)
        right = min(max(0, options.marginRight), width / 3)
    }
    init() {}
}

nonisolated final class ScreenplayPageTextContainer: NSTextContainer {
    /// Reading NSTextContainer's legacy manager switches an NSTextView back to
    /// compatibility mode. The owner supplies this weak source reference once.
    weak var screenplayTextStorage: NSTextStorage?
    var scale: CGFloat = 1
    var singleEpisodePage = false
    /// Editing scrolls a continuous column. Real page breaks stay in export.
    var paginatesInEditor = false
    var geometry = ScreenplayPageGeometry()
    var lockedAnchors: [Int] = []
    var sentenceRanges: [NSRange] = []
    override var isSimpleRectangularTextContainer: Bool {
        if !paginatesInEditor { return true }
        return singleEpisodePage && lockedAnchors.isEmpty && sentenceRanges.isEmpty
    }

    override func lineFragmentRect(
        forProposedRect proposedRect: NSRect,
        at characterIndex: Int,
        writingDirection baseWritingDirection: NSWritingDirection,
        remaining remainingRect: UnsafeMutablePointer<NSRect>?
    ) -> NSRect {
        if !paginatesInEditor || singleEpisodePage {
            return super.lineFragmentRect(forProposedRect: proposedRect, at: characterIndex,
                writingDirection: baseWritingDirection, remaining: remainingRect)
        }
        var proposed = proposedRect
        let page = geometry.page(y: proposed.minY, scale: scale)
        let isLockedAnchor = lockedAnchors.contains(characterIndex)
        if let storage = screenplayTextStorage, characterIndex < storage.length,
           isLockedAnchor || storage.attribute(.screenplayStartsNewPage, at: characterIndex, effectiveRange: nil) as? Bool == true {
            let string = storage.string as NSString
            let beginsParagraph = characterIndex == 0 || string.character(at: characterIndex - 1) == 10
            let pageStart = CGFloat(page) * geometry.stride * scale
            if (beginsParagraph || isLockedAnchor) && proposed.minY > pageStart + 0.5 {
                proposed.origin.y = CGFloat(page + 1) * geometry.stride * scale
            }
        }
        // A retained page boundary may sit inside a paragraph. Limit this
        // fragment to that boundary before asking TextKit to resolve words;
        // the next fragment starts on the anchored page without source edits.
        if let storage = screenplayTextStorage,
           let anchor = lockedAnchors.first(where: { $0 > characterIndex && $0 <= storage.length }) {
            let range = NSRange(location: characterIndex, length: anchor - characterIndex)
            let segment = storage.attributedSubstring(from: range)
            if !segment.string.contains("\n") {
                let width = CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(segment), nil, nil, nil))
                let style = storage.attribute(.paragraphStyle, at: characterIndex, effectiveRange: nil) as? NSParagraphStyle
                let allowance = max(0, style?.headIndent ?? 0) - min(0, style?.tailIndent ?? 0)
                if width + allowance < proposed.width { proposed.size.width = max(1, ceil(width + allowance) + 0.25) }
            }
        }
        if let storage = screenplayTextStorage, !sentenceRanges.isEmpty,
           let sentence = sentenceRanges.first(where: { NSLocationInRange(characterIndex, $0) }) {
            let pageStart = CGFloat(geometry.page(y: proposed.minY, scale: scale)) * geometry.stride * scale
            let available = pageStart + geometry.bodyHeight * scale - proposed.minY
            func height(_ range: NSRange) -> CGFloat {
                guard NSMaxRange(range) <= storage.length else { return 0 }
                let setter = CTFramesetterCreateWithAttributedString(storage.attributedSubstring(from: range))
                return ceil(CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: range.length), nil,
                    CGSize(width: proposed.width, height: .greatestFiniteMagnitude), nil).height)
            }
            let required = height(sentence)
            if characterIndex == sentence.location, required > available,
               required <= geometry.bodyHeight * scale, proposed.minY > pageStart + 0.5 {
                proposed.origin.y = pageStart + geometry.stride * scale
            } else if let next = sentenceRanges.first(where: { $0.location >= NSMaxRange(sentence) }),
                      next.location == NSMaxRange(sentence), next.location > characterIndex,
                      height(next) <= geometry.bodyHeight * scale,
                      height(next) + proposed.height > available {
                let tail = NSRange(location: characterIndex, length: next.location - characterIndex)
                let content = storage.attributedSubstring(from: tail)
                if !content.string.contains("\n") {
                    let width = CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(content), nil, nil, nil))
                    let style = storage.attribute(.paragraphStyle, at: characterIndex, effectiveRange: nil) as? NSParagraphStyle
                    let inset = max(0, style?.headIndent ?? 0) - min(0, style?.tailIndent ?? 0)
                    if width + inset < proposed.width { proposed.size.width = max(1, ceil(width + inset) + 0.25) }
                }
            }
        }
        let resolvedPage = geometry.page(y: proposed.minY, scale: scale)
        let end = CGFloat(resolvedPage) * geometry.stride * scale
            + geometry.bodyHeight * scale
        if proposed.maxY > end {
            proposed.origin.y = CGFloat(resolvedPage + 1) * geometry.stride * scale
        }
        return super.lineFragmentRect(forProposedRect: proposed, at: characterIndex,
                                      writingDirection: baseWritingDirection,
                                      remaining: remainingRect)
    }
}

/// Where a proposal buffer differs from the formal excerpt it would replace.
struct ScreenplayProposalMarks: Equatable {
    var window: NSRange
    var changed: [NSRange]
    var deletions: [Int]
}

final class ScreenplayPaperTextView: NSTextView {
    /// 结构线开关，由编辑器同步；画在页边，不影响排版。
    var showsStructureLines = false
    /// 打字机标记（框／线／无），打字机未启用时为无。由编辑器同步。
    var typewriterMarkStyle: ScreenplayTypewriterMark = .none {
        didSet {
            guard oldValue != typewriterMarkStyle else { return }
            needsDisplay = true
        }
    }
    /// Esc 在专注模式下退出专注；返回是否已处理。由编辑器同步。
    var exitFocusHandler: (() -> Bool)?

    // NSTextView's textLayoutManager reference is weak. Retain the content
    // network and its paragraph delegate for the lifetime of this editor.
    private var screenplayContentStorage: NSTextContentStorage?
    private var screenplayContentDelegate: ScreenplayTextContentDelegate?

    /// Apple-supported custom-container TextKit 2 construction. Every live
    /// editor and test harness uses this factory; there is no compatibility
    /// manager in the editor's object graph.
    static func makeTextKit2(frame: NSRect) -> ScreenplayPaperTextView {
        let content = NSTextContentStorage()
        let manager = NSTextLayoutManager()
        let container = ScreenplayPageTextContainer(size: NSSize(width: 468, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.lineFragmentPadding = 0
        manager.textContainer = container
        content.addTextLayoutManager(manager)
        let view = ScreenplayPaperTextView(frame: frame, textContainer: container)
        let projection = ScreenplayTextContentDelegate()
        content.delegate = projection
        view.screenplayContentStorage = content
        view.screenplayContentDelegate = projection
        container.screenplayTextStorage = view.textStorage
        view.writingToolsBehavior = NSWritingToolsBehavior.none
        view.isAutomaticTextCompletionEnabled = false
        return view
    }

    var geometry = ScreenplayPageGeometry() {
        didSet { (textContainer as? ScreenplayPageTextContainer)?.geometry = geometry }
    }
    var documentOptions = ScreenplayDocumentOptions() {
        didSet { (textContainer as? ScreenplayPageTextContainer)?.singleEpisodePage = documentOptions.projectFormat == .shortDrama }
    }
    var productionOptions = ScreenplayProductionOptions()
    /// The paper of the chosen theme. It decides the sheet on screen; a page
    /// colour left in an old document's options no longer does.
    var paperColor = ScreenplayPaperColor.white {
        didSet {
            backgroundColor = paperColor.paper
            if oldValue != paperColor { needsDisplay = true }
        }
    }
    var documentTitle = ""
    var showsDocumentInvisibles = false
    var sceneIDs: [String] = []
    var elementMenuProvider: (() -> NSMenu?)?
    var productionMenuProvider: (() -> NSMenu?)?
    var insertionPointDidMove: (() -> Void)?
    /// Remainder of a character name or scene word, drawn but not inserted.
    var ghostSuffix = "" {
        didSet { if oldValue != ghostSuffix { invalidateGhostDisplay() } }
    }
    /// Last band painted for the ghost, so clearing it does not redraw the page.
    private var ghostDisplayRect = NSRect.null
    var elementShortcutHandler: ((NSEvent) -> Bool)?
    /// Keys for an open Elements chooser, before the input method sees them.
    var pickerKeyHandler: ((NSEvent) -> Bool)?
    /// Whether a lowercase letter typed now starts a sentence.
    var capitalizesTypedLetter: (() -> Bool)?
    var modifierFlagsDidChange: ((NSEvent.ModifierFlags) -> Void)?
    var focusDidLeave: (() -> Void)?
    /// The input method started or changed a composition.
    var markedTextDidChange: (() -> Void)?
    /// Present only on a proposal buffer. Drawn behind the text, in the margin.
    var proposalMarks: ScreenplayProposalMarks? {
        didSet { if oldValue != proposalMarks { needsDisplay = true } }
    }
    /// Product default: browse and edit as one scrolling column. Pagination is
    /// for export, not for laying out a 60k-character episode on screen.
    var usesContinuousScroll = true {
        didSet {
            guard oldValue != usesContinuousScroll else { return }
            (textContainer as? ScreenplayPageTextContainer)?.paginatesInEditor = !usesContinuousScroll
            invalidatePagination()
            ScreenplayTextLayoutGeometry.invalidateLayout(in: self)
            needsLayout = true
            needsDisplay = true
        }
    }
    var zoomScale: CGFloat = 1 {
        didSet {
            guard abs(oldValue - zoomScale) > 0.001 else { return }
            (textContainer as? ScreenplayPageTextContainer)?.scale = zoomScale
            invalidatePagination()
            ScreenplayTextLayoutGeometry.invalidateLayout(in: self)
            needsLayout = true
            needsDisplay = true
        }
    }
    private var cachedParagraphsValue: [FountainParagraphSnapshot]?
    private var cachedPageSlices: [ScreenplayPageSlice]?
    private var cachedPageSliceZoom: CGFloat = -1
    private var cachedPageSliceHeight: CGFloat = -1
    private var contentHeightCache: CGFloat?
    private var contentHeightZoom: CGFloat = -1

    override func becomeFirstResponder() -> Bool {
        if ScreenplayEditorSync.scriptYieldsKeyFocus { return false }
        let accepted = super.becomeFirstResponder()
        if accepted {
            NotificationCenter.default.post(name: ScreenplayEditorSync.scriptDidFocus, object: self)
        }
        return accepted
    }

    func invalidateContentCache() {
        cachedParagraphsValue = nil
        contentHeightCache = nil
        invalidatePagination()
    }

    func invalidatePagination() {
        cachedPageSlices = nil
    }

    func cachedParagraphs() -> [FountainParagraphSnapshot] {
        if let cachedParagraphsValue { return cachedParagraphsValue }
        let parsed = FountainParser.paragraphs(in: string)
        cachedParagraphsValue = parsed
        return parsed
    }

    override func didChangeText() {
        invalidateContentCache()
        super.didChangeText()
    }

    /// The colour panel never paints the script: ink comes from the element
    /// styles. While the panel picks a theme colour in 设置, AppKit also sends
    /// the colour here and the selected text would take it.
    override func changeColor(_ sender: Any?) {}

    /// Moving the caret or typing loads the ink under it into the colour
    /// panel. While the panel is open for a theme colour, that would turn
    /// the colour being edited into the colour of the text.
    override func updateFontPanel() {
        if NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible { return }
        super.updateFontPanel()
    }

    var paperPageCount: Int {
        if usesContinuousScroll {
            let stride = max(1, geometry.stride * zoomScale)
            return max(1, Int(ceil(continuousContentHeight() / stride)))
        }
        if documentOptions.projectFormat == .shortDrama {
            resolveEpisodeSheetHeight()
            return 1
        }
        guard let manager = textLayoutManager else { return 1 }
        ScreenplayTextLayoutGeometry.ensureDocumentLayout(in: self)
        let used = manager.usageBoundsForTextContainer
        return max(1, geometry.page(y: max(0, used.maxY - 1), scale: zoomScale) + 1)
    }

    var caretPage: Int {
        if documentOptions.projectFormat == .shortDrama { return 1 }
        let pages = paperPageCount
        guard pages > 1, !string.isEmpty else { return 1 }
        let index = min(selectedRange().location, string.utf16.count)
        guard let line = ScreenplayTextLayoutGeometry.line(atUTF16: index, in: self) else { return 1 }
        return min(pages, geometry.page(y: line.rect.minY, scale: zoomScale) + 1)
    }

    override func layout() {
        super.layout()
        let paperLeft = (bounds.width - geometry.width * zoomScale) / 2
        let inset = NSSize(width: max(12, paperLeft + geometry.left * zoomScale), height: geometry.top * zoomScale)
        textContainer?.widthTracksTextView = false
        if let container = textContainer as? ScreenplayPageTextContainer {
            container.paginatesInEditor = !usesContinuousScroll
        }
        if let container = textContainer, abs(container.size.width - geometry.lineWidth * zoomScale) > 0.5 {
            container.containerSize = NSSize(width: geometry.lineWidth * zoomScale, height: .greatestFiniteMagnitude)
        }
        if abs(textContainerInset.width - inset.width) > 0.5 || abs(textContainerInset.height - inset.height) > 0.5 {
            textContainerInset = inset
        }
        if usesContinuousScroll {
            isVerticallyResizable = false
            let height = max(continuousContentHeight(), enclosingScrollView?.contentSize.height ?? 0)
            if abs(minSize.height - height) > 1 || abs(frame.height - height) > 1 {
                minSize = NSSize(width: 0, height: height)
                setFrameSizePreservingScroll(NSSize(width: max(frame.width, geometry.width * zoomScale), height: height))
            }
            return
        }
        resolveEpisodeSheetHeight()
        let fullHeight = (CGFloat(paperPageCount) * geometry.stride - geometry.gap) * zoomScale
        if abs(minSize.height - fullHeight) > 0.5 {
            minSize = NSSize(width: 0, height: fullHeight)
            if frame.height < fullHeight {
                setFrameSizePreservingScroll(NSSize(width: frame.width, height: fullHeight))
            }
        }
        if documentOptions.projectFormat == .shortDrama {
            let height = max(fullHeight, enclosingScrollView?.contentSize.height ?? 0)
            if abs(frame.height - height) > 0.5 { setFrameSizePreservingScroll(NSSize(width: frame.width, height: height)) }
        }
    }

    /// Wrapped-line estimate. Overestimates CJK wrapping so the scroll range
    /// reaches the end without laying out the whole document. As TextKit 2
    /// discovers a larger extent, include it without shrinking the viewport.
    func continuousContentHeight() -> CGFloat {
        let laidOutHeight = (textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0)
            + (geometry.top + geometry.bottom) * zoomScale + 120
        if let contentHeightCache, abs(contentHeightZoom - zoomScale) < 0.001 {
            return max(contentHeightCache, laidOutHeight)
        }
        let ns = string as NSString
        let unitsPerLine = 20
        var visualLines = 1
        var location = 0
        while location < ns.length {
            let line = ns.lineRange(for: NSRange(location: location, length: 0))
            if line.length == 0 { break }
            visualLines += max(1, (line.length + unitsPerLine - 1) / unitsPerLine)
            let next = NSMaxRange(line)
            if next <= location { break }
            location = next
        }
        let height = geometry.top * zoomScale + CGFloat(visualLines) * 22 * zoomScale + geometry.bottom * zoomScale + 120
        contentHeightCache = height
        contentHeightZoom = zoomScale
        return max(height, laidOutHeight)
    }

    private func resolveEpisodeSheetHeight() {
        guard documentOptions.projectFormat == .shortDrama, let manager = textLayoutManager else { return }
        ScreenplayTextLayoutGeometry.ensureDocumentLayout(in: self)
        let used = manager.usageBoundsForTextContainer
        let height = max(CGFloat(documentOptions.pageHeight), ceil(used.maxY / zoomScale) + geometry.top + geometry.bottom + 2)
        if abs(geometry.height - height) > 0.5 { geometry.height = height }
    }

    /// The paper column of the continuous editor, on whole device pixels.
    var continuousPaperRect: NSRect {
        let width = geometry.width * zoomScale
        return backingAlignedRect(NSRect(x: (bounds.width - width) / 2, y: bounds.minY, width: width, height: bounds.height),
                                  options: .alignAllEdgesNearest)
    }

    /// Typing and scrolling redraw one line at a time, and a line's rect often
    /// starts or ends partway through a pixel. This used to fill the whole rect
    /// with the workspace colour and then the paper over it, both antialiased,
    /// so every half-covered pixel row came out darker: the thin lines that
    /// built up across the page. Now each pixel gets exactly one colour: the
    /// redraw is widened to whole pixels, the paper and the margins on either
    /// side never overlap, and the fills are not antialiased.
    private func drawContinuousPaper(in rect: NSRect) {
        let area = backingAlignedRect(rect, options: .alignAllEdgesOutward)
        let paper = continuousPaperRect
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.shouldAntialias = false
        ScreenplayEditorPalette.workspaceNSColor.setFill()
        NSRect(x: area.minX, y: area.minY, width: max(0, min(paper.minX, area.maxX) - area.minX), height: area.height).fill()
        let rightStart = max(paper.maxX, area.minX)
        NSRect(x: rightStart, y: area.minY, width: max(0, area.maxX - rightStart), height: area.height).fill()
        paperColor.paper.setFill()
        let sheet = NSRect(x: paper.minX, y: area.minY, width: paper.width, height: area.height).intersection(area)
        if !sheet.isEmpty { sheet.fill() }
        // One quiet rule where each page ends, on a whole pixel row.
        let stride = geometry.stride * zoomScale
        if stride > 1, !sheet.isEmpty {
            paperColor.pageRule.setFill()
            var page = max(0, Int(floor(area.minY / stride)) - 1)
            let last = Int(floor(area.maxY / stride))
            while page <= last {
                let rule = backingAlignedRect(NSRect(x: paper.minX, y: CGFloat(page + 1) * stride - 0.5, width: paper.width,
                                                     height: 1), options: .alignAllEdgesNearest)
                if rule.intersects(area) { rule.intersection(sheet).fill() }
                page += 1
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    var pageSlices: [ScreenplayPageSlice] {
        if documentOptions.projectFormat == .shortDrama {
            return [ScreenplayPageSlice(id: 0, range: NSRange(location: 0, length: string.utf16.count))]
        }
        if let cachedPageSlices, cachedPageSliceZoom == zoomScale, cachedPageSliceHeight == geometry.height {
            return cachedPageSlices
        }
        guard textLayoutManager != nil else { return [] }
        // Materialize all fragments only when callers explicitly need page
        // boundaries (export/production tools), never during viewport drawing.
        let lines = ScreenplayTextLayoutGeometry.documentLines(in: self)
        let length = string.utf16.count
        var starts = [Int: Int]()
        for line in lines where line.range.length > 0 {
            let page = geometry.page(y: line.rect.minY, scale: zoomScale)
            starts[page] = min(starts[page] ?? line.range.location, line.range.location)
        }
        starts[0] = 0
        let count = max(1, (starts.keys.max() ?? 0) + 1)
        var cursor = 0
        let slices = (0..<count).map { page in
            let start = cursor
            let end = min(length, max(start, ((page + 1)..<count).compactMap { starts[$0] }.first ?? length))
            cursor = end
            return ScreenplayPageSlice(id: page, range: NSRange(location: start, length: max(0, end - start)))
        }
        cachedPageSlices = slices
        cachedPageSliceZoom = zoomScale
        cachedPageSliceHeight = geometry.height
        return slices
    }

    override func drawBackground(in rect: NSRect) {
        if usesContinuousScroll {
            drawContinuousPaper(in: rect)
            drawProposalMarks(in: rect)
            return
        }
        defer { drawProposalMarks(in: rect) }
        ScreenplayEditorPalette.workspaceNSColor.setFill()
        rect.fill()
        let width = geometry.width * zoomScale
        let stride = geometry.stride * zoomScale
        let first = max(0, Int(floor(rect.minY / stride)))
        let last = min(paperPageCount - 1, Int(floor(rect.maxY / stride)))
        guard first <= last else { return }
        let slices = pageSlices
        let labels = slices.indices.map { "\($0 + 1)" }
        for page in first...last {
            let paper = NSRect(x: (bounds.width - width) / 2, y: CGFloat(page) * stride,
                               width: width, height: geometry.height * zoomScale)
            var color = paperColor.paper
            if productionOptions.showPageColors, let slice = slices.first(where: { $0.id == page }),
               let mark = productionOptions.revisionMarks.last(where: { NSIntersectionRange($0.range.nsRange, slice.range).length > 0 && ScreenplayRevisionRendering.isVisible($0, options: productionOptions) }),
               let set = productionOptions.revisionSets.first(where: { $0.id == mark.revisionSetID }),
               let tint = NSColor(studioHex: set.pageColorHex) { color = tint }
            color.setFill()
            paper.fill()
            paperColor.pageBorder.setStroke()
            NSBezierPath(rect: paper.insetBy(dx: 0.25, dy: 0.25)).stroke()
            let label = productionOptions.lockedPages.isEmpty ? String(page + documentOptions.firstPageNumber) : labels[page]
            drawPageFurniture(paper: paper, page: page, label: label)
        }
    }

    /// A soft band behind the trial window, a margin rule beside every changed
    /// line, a tick where lines were removed, and a "试稿" label at the top.
    private func drawProposalMarks(in dirtyRect: NSRect) {
        guard let marks = proposalMarks, textLayoutManager != nil else { return }
        let origin = textContainerOrigin
        let width = geometry.width * zoomScale
        let paperLeft = (bounds.width - width) / 2
        let containerRect = dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -8, dy: -40)
        let visible = ScreenplayTextLayoutGeometry.visibleCharacterRange(in: self, containerRect: containerRect)
        let accent = NSColor.controlAccentColor
        func lineRects(_ range: NSRange) -> [NSRect] {
            let shown = NSIntersectionRange(range, NSRange(location: visible.location, length: visible.length + 1))
            guard shown.length > 0 || (range.length == 0 && NSLocationInRange(range.location, NSRange(location: visible.location, length: visible.length + 1))) else { return [] }
            if range.length == 0 {
                return ScreenplayTextLayoutGeometry.caretRect(atUTF16: range.location, in: self)
                    .map { [$0.offsetBy(dx: origin.x, dy: origin.y)] } ?? []
            }
            return ScreenplayTextLayoutGeometry.lines(for: shown, in: self).map { $0.rect.offsetBy(dx: origin.x, dy: origin.y) }
        }
        let bandX = paperLeft + 0.55 * 72 * zoomScale
        let bandWidth = width - 1.1 * 72 * zoomScale
        // The band comes from the window's true first and last lines, so every
        // partial redraw paints the same rectangle.
        let length = string.utf16.count
        let firstLine = marks.window.location >= length
            ? ScreenplayTextLayoutGeometry.caretRect(atUTF16: length, in: self)
            : ScreenplayTextLayoutGeometry.line(atUTF16: marks.window.location, in: self)?.rect
        let lastLine = marks.window.length == 0 || NSMaxRange(marks.window) > length
            ? firstLine
            : ScreenplayTextLayoutGeometry.line(atUTF16: NSMaxRange(marks.window) - 1, in: self)?.rect
        if let first = firstLine?.offsetBy(dx: origin.x, dy: origin.y),
           let last = lastLine?.offsetBy(dx: origin.x, dy: origin.y),
           first.minY <= dirtyRect.maxY + 40, last.maxY >= dirtyRect.minY - 40 {
            let top = first.minY, bottom = max(first.maxY, last.maxY)
            let band = NSRect(x: bandX, y: top - 3 * zoomScale, width: bandWidth, height: bottom - top + 6 * zoomScale)
            if band.intersects(dirtyRect) {
                accent.withAlphaComponent(0.06).setFill()
                NSBezierPath(roundedRect: band, xRadius: 6 * zoomScale, yRadius: 6 * zoomScale).fill()
                accent.withAlphaComponent(0.28).setStroke()
                let outline = NSBezierPath(roundedRect: band, xRadius: 6 * zoomScale, yRadius: 6 * zoomScale)
                outline.lineWidth = 1
                outline.setLineDash([4 * zoomScale, 3 * zoomScale], count: 2, phase: 0)
                outline.stroke()
            }
            do {
                let label = "试稿" as NSString
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 10 * zoomScale, weight: .semibold),
                    .foregroundColor: accent.withAlphaComponent(0.85)
                ]
                label.draw(at: NSPoint(x: bandX - label.size(withAttributes: attributes).width - 8 * zoomScale, y: top), withAttributes: attributes)
            }
        }
        accent.withAlphaComponent(0.85).setFill()
        for range in marks.changed {
            for line in lineRects(range) where line.intersects(dirtyRect.insetBy(dx: 0, dy: -4)) {
                NSRect(x: bandX + 3 * zoomScale, y: line.minY, width: 3 * zoomScale, height: line.height).fill()
            }
        }
        NSColor.systemRed.withAlphaComponent(0.75).setFill()
        for location in marks.deletions {
            for line in lineRects(NSRange(location: location, length: 0)) where line.intersects(dirtyRect.insetBy(dx: 0, dy: -6)) {
                let tick = NSBezierPath()
                let y = line.minY
                tick.move(to: NSPoint(x: bandX + 1 * zoomScale, y: y - 3 * zoomScale))
                tick.line(to: NSPoint(x: bandX + 9 * zoomScale, y: y))
                tick.line(to: NSPoint(x: bandX + 1 * zoomScale, y: y + 3 * zoomScale))
                tick.close()
                tick.fill()
            }
        }
    }

    private func drawPageFurniture(paper: NSRect, page: Int, label: String) {
        let options = documentOptions
        let font = NSFont(name: options.headerFontName, size: max(6, options.headerFontSize) * zoomScale) ?? .monospacedSystemFont(ofSize: max(6, options.headerFontSize) * zoomScale, weight: .regular)
        let furnitureColor = paperColor.ink(for: options.textColorHex).withAlphaComponent(0.62)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: furnitureColor]
        let slice = pageSlices.first { $0.id == page }
        let sceneParagraphs = cachedParagraphs().filter { $0.inferredType == .sceneHeading }
        let currentScene = sceneParagraphs.lastIndex { $0.utf16Range.location <= (slice?.range.location ?? 0) } ?? 0
        let sceneKey = sceneIDs.indices.contains(currentScene) ? sceneIDs[currentScene] : ""
        let sceneLabel = productionOptions.sceneNumbers[sceneKey] ?? String(currentScene + 1)
        let pageSetIDs = Set(productionOptions.revisionMarks.filter { mark in
            guard let slice else { return false }
            return NSIntersectionRange(mark.range.nsRange, slice.range).length > 0 && ScreenplayRevisionRendering.isVisible(mark, options: productionOptions)
        }.map(\.revisionSetID))
        let pageRevisions = productionOptions.revisionSets.filter { pageSetIDs.contains($0.id) }.map(\.name).joined(separator: " / ")
        func resolved(_ text: String) -> String {
            text.replacingOccurrences(of: "{page}", with: label)
                .replacingOccurrences(of: "{label}", with: label)
                .replacingOccurrences(of: "{scene}", with: sceneParagraphs.isEmpty ? "" : sceneLabel)
                .replacingOccurrences(of: "{collatedRevisions}", with: pageRevisions)
                .replacingOccurrences(of: "{title}", with: documentTitle)
                .replacingOccurrences(of: "{date}", with: Date.now.formatted(date: .numeric, time: .omitted))
                .replacingOccurrences(of: "{revision}", with: productionOptions.revisionSets.first { $0.id == productionOptions.activeRevisionSetID }?.name ?? "")
        }
        func line(_ values: [String], y: CGFloat) {
            for (index, value) in values.enumerated() {
                let text = resolved(value) as NSString
                let width = text.size(withAttributes: attributes).width
                let x = index == 0 ? paper.minX + geometry.left * zoomScale : index == 1 ? paper.midX - width / 2 : paper.maxX - geometry.right * zoomScale - width
                text.draw(at: NSPoint(x: x, y: y), withAttributes: attributes)
            }
        }
        if options.showHeader && (page > 0 || options.showHeaderOnFirstPage || options.showPageNumberOnFirstPage) {
            line([options.headerLeft, options.headerCenter, options.headerRight], y: paper.minY + options.headerDistance * zoomScale)
        }
        if options.showFooter && (page > 0 || options.showFooterOnFirstPage) {
            line([options.footerLeft, options.footerCenter, options.footerRight], y: paper.maxY - options.footerDistance * zoomScale - 14 * zoomScale)
        }
        if !options.watermarkText.isEmpty {
            NSGraphicsContext.saveGraphicsState()
            let transform = AffineTransform(translationByX: paper.midX, byY: paper.midY)
            (transform as NSAffineTransform).concat()
            let rotation = NSAffineTransform(); rotation.rotate(byDegrees: CGFloat(options.watermarkAngle)); rotation.concat()
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: options.watermarkSize * zoomScale, weight: .bold), .foregroundColor: NSColor.gray.withAlphaComponent(options.watermarkOpacity)]
            let text = options.watermarkText as NSString
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: -size.width / 2, y: -size.height / 2), withAttributes: attributes)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawGhostSuffix()
        if showsStructureLines { drawStructureLines(dirtyRect) }
        drawTypewriterMark(dirtyRect)
        if usesContinuousScroll, !showsDocumentInvisibles { return }
        guard textLayoutManager != nil, !string.isEmpty else { return }
        let origin = textContainerOrigin
        let containerRect = dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -8, dy: -24)
        let visibleCharacters = ScreenplayTextLayoutGeometry.visibleCharacterRange(in: self, containerRect: containerRect)
        if showsDocumentInvisibles {
            let source = string as NSString
            let color = NSColor(studioHex: documentOptions.invisiblesColorHex) ?? .secondaryLabelColor
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 10 * zoomScale, weight: .regular), .foregroundColor: color]
            for index in visibleCharacters.location..<min(NSMaxRange(visibleCharacters), source.length) {
                let symbol: String
                switch source.character(at: index) { case 32: symbol = "·"; case 9: symbol = "→"; case 10: symbol = "¶"; default: continue }
                let character = source.rangeOfComposedCharacterSequence(at: index)
                guard let box = ScreenplayTextLayoutGeometry.segmentRects(for: character, in: self).first
                    ?? ScreenplayTextLayoutGeometry.caretRect(atUTF16: character.location, in: self) else { continue }
                (symbol as NSString).draw(at: NSPoint(x: box.minX + origin.x, y: box.minY + origin.y), withAttributes: attrs)
            }
        }
        if usesContinuousScroll { return }
        let font = NSFont(name: productionOptions.numbering.fontName, size: productionOptions.numbering.fontSize * zoomScale) ?? .monospacedSystemFont(ofSize: 12 * zoomScale, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        let paperLeft = (bounds.width - geometry.width * zoomScale) / 2
        let paragraphs = cachedParagraphs()
        var sceneIndex = 0
        for paragraph in paragraphs {
            let key = sceneIDs.indices.contains(sceneIndex) ? sceneIDs[sceneIndex] : "legacy-\(sceneIndex)"
            let scene = paragraph.inferredType == .sceneHeading
            if scene { sceneIndex += 1 }
            let number = scene ? productionOptions.sceneNumbers[key] : productionOptions.numberedElements["offset:\(paragraph.utf16Range.location)"]
            guard paragraph.utf16Range.location < string.utf16.count,
                  let label = number,
                  paragraphIntersects(paragraph, visibleCharacters),
                  let line = ScreenplayTextLayoutGeometry.line(atUTF16: paragraph.utf16Range.location, in: self) else { continue }
            let rect = line.rect.offsetBy(dx: origin.x, dy: origin.y)
            guard rect.intersects(dirtyRect) else { continue }
            if productionOptions.numbering.drawOnLeft { (label as NSString).draw(at: NSPoint(x: paperLeft + productionOptions.numbering.leftLocation * 72 * zoomScale, y: rect.minY), withAttributes: attrs) }
            if productionOptions.numbering.drawOnRight { (label as NSString).draw(at: NSPoint(x: paperLeft + productionOptions.numbering.rightLocation * 72 * zoomScale, y: rect.minY), withAttributes: attrs) }
        }
        for mark in productionOptions.revisionMarks where ScreenplayRevisionRendering.isVisible(mark, options: productionOptions) {
            guard let set = productionOptions.revisionSets.first(where: { $0.id == mark.revisionSetID }), mark.range.location < string.utf16.count else { continue }
            let safe = NSRange(location: mark.range.location, length: min(max(1, mark.range.length), string.utf16.count - mark.range.location))
            let visibleMark = NSIntersectionRange(safe, visibleCharacters)
            guard visibleMark.length > 0 else { continue }
            for fragmentLine in ScreenplayTextLayoutGeometry.lines(for: visibleMark, in: self) {
                let line = fragmentLine.rect.offsetBy(dx: origin.x, dy: origin.y)
                if line.intersects(dirtyRect) {
                    (set.mark as NSString).draw(at: NSPoint(x: paperLeft + (self.geometry.width - 36) * self.zoomScale, y: line.minY), withAttributes: attrs)
                }
            }
        }
        let continuedFont = NSFont(name: documentOptions.continuedFontName, size: max(6, documentOptions.continuedFontSize) * zoomScale) ?? .monospacedSystemFont(ofSize: 12 * zoomScale, weight: .regular)
        let continuedAttrs: [NSAttributedString.Key: Any] = [.font: continuedFont, .foregroundColor: NSColor.secondaryLabelColor]
        if documentOptions.projectFormat != .shortDrama && documentOptions.automaticCharacterContinueds {
            var previousCharacter: String?
            for paragraph in paragraphs {
                if paragraph.inferredType == .sceneHeading { previousCharacter = nil }
                guard paragraph.inferredType == .character, paragraph.utf16Range.location < string.utf16.count else { continue }
                let name = paragraph.trimmedText.trimmingCharacters(in: CharacterSet(charactersIn: "@^ "))
                defer { previousCharacter = name }
                guard name == previousCharacter, !name.contains(documentOptions.continuedText),
                      paragraphIntersects(paragraph, visibleCharacters),
                      let line = ScreenplayTextLayoutGeometry.line(atUTF16: paragraph.utf16Range.location, in: self) else { continue }
                let used = line.rect.offsetBy(dx: origin.x, dy: origin.y)
                guard used.intersects(dirtyRect) else { continue }
                ((" " + documentOptions.continuedText) as NSString).draw(at: NSPoint(x: used.maxX, y: used.minY), withAttributes: continuedAttrs)
            }
        }
        if documentOptions.projectFormat != .shortDrama && documentOptions.automaticContinueds {
            let heads = paragraphs.filter { $0.inferredType == .sceneHeading }
            var continuingCounts: [Int: Int] = [:]
            for slice in pageSlices.dropFirst() {
                guard let heading = heads.last(where: { $0.utf16Range.location < slice.range.location }),
                      !heads.contains(where: { $0.utf16Range.location == slice.range.location }) else { continue }
                let index = heads.firstIndex(where: { $0.id == heading.id }) ?? 0
                continuingCounts[index, default: 1] += 1
                let count = continuingCounts[index, default: 2]
                guard pageIntersects(slice.id, dirtyRect) else { continue }
                let key = sceneIDs.indices.contains(index) ? sceneIDs[index] : "legacy-\(index)"
                let number = productionOptions.sceneNumbers[key].map { $0 + " " } ?? ""
                let suffix = documentOptions.continuedPageNumbers ? " (\(count))" : ""
                let top = CGFloat(slice.id) * geometry.stride * zoomScale
                ((number + documentOptions.sceneContinuedTop + suffix) as NSString).draw(at: NSPoint(x: paperLeft + geometry.left * zoomScale, y: top + (geometry.top - 34) * zoomScale), withAttributes: continuedAttrs)
                (documentOptions.sceneContinuedBottom as NSString).draw(at: NSPoint(x: paperLeft + (geometry.width - geometry.right - 108) * zoomScale, y: top - (geometry.gap + geometry.bottom - 26) * zoomScale), withAttributes: continuedAttrs)
            }
        }
        if documentOptions.projectFormat != .shortDrama && documentOptions.automaticMores {
            for slice in pageSlices.dropFirst() where pageIntersects(slice.id, dirtyRect) {
                let at = slice.range.location
                guard let paragraph = paragraphs.first(where: { at > $0.utf16Range.location && at < NSMaxRange($0.utf16Range) }), paragraph.inferredType == .dialogue else { continue }
                let previous = paragraphs.prefix { $0.index < paragraph.index }.last { $0.inferredType == .character }
                let pageTop = CGFloat(slice.id) * geometry.stride * zoomScale
                let label = (previous?.trimmedText ?? "") + " " + documentOptions.continuedText
                (label as NSString).draw(at: NSPoint(x: paperLeft + 216 * zoomScale, y: pageTop + (geometry.top - 18) * zoomScale), withAttributes: continuedAttrs)
                (documentOptions.moreText as NSString).draw(at: NSPoint(x: paperLeft + 216 * zoomScale, y: pageTop - (geometry.gap + geometry.bottom - 8) * zoomScale), withAttributes: continuedAttrs)
            }
        }
    }

    private func paragraphIntersects(_ paragraph: FountainParagraphSnapshot, _ visible: NSRange) -> Bool {
        paragraph.utf16Range.length == 0 || NSIntersectionRange(paragraph.utf16Range, visible).length > 0
    }

    private func pageIntersects(_ page: Int, _ dirtyRect: NSRect) -> Bool {
        let top = CGFloat(page) * geometry.stride * zoomScale
        let paper = NSRect(x: 0, y: top - geometry.gap * zoomScale, width: bounds.width, height: (geometry.height + geometry.gap) * zoomScale)
        return paper.intersects(dirtyRect)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return elementMenuProvider?() }
        if let elements = elementMenuProvider?() {
            menu.addItem(.separator())
            let item = NSMenuItem(title: "剧本元素", action: nil, keyEquivalent: "")
            item.submenu = elements
            menu.addItem(item)
        }
        if let tags = productionMenuProvider?() {
            menu.addItem(.separator())
            let item = NSMenuItem(title: "标记选中文本", action: nil, keyEquivalent: "")
            item.submenu = tags
            menu.addItem(item)
        }
        return menu
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        insertionPointDidMove?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !hasMarkedText(), window?.firstResponder === self,
           elementShortcutHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // Marked text belongs to the input method; an open chooser takes
        // its letters before the input method can start composing.
        if !hasMarkedText(), pickerKeyHandler?(event) == true { return }
        // Esc leaves focus mode, as in Final Draft. Otherwise Esc stays with the text view.
        if event.keyCode == 53, !hasMarkedText(), exitFocusHandler?() == true { return }
        super.keyDown(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        modifierFlagsDidChange?(event.modifierFlags)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { focusDidLeave?() }
        return resigned
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { focusDidLeave?() }
        super.viewWillMove(toWindow: newWindow)
    }

    private var focusObservers: [NSObjectProtocol] = []

    /// ⌘ released in another window or app never reaches flagsChanged here,
    /// so leaving the window ends the held-⌘ hint and closes any list.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusObservers.forEach(NotificationCenter.default.removeObserver)
        focusObservers = []
        guard let window else { return }
        let leave: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.focusDidLeave?() }
        }
        focusObservers = [
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window,
                                                   queue: .main, using: leave),
            NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                                   queue: .main, using: leave)
        ]
    }

    private(set) var isAcceptingGhostCompletion = false

    var scrollOrigin: NSPoint {
        enclosingScrollView?.contentView.bounds.origin ?? .zero
    }

    /// Resizing the paper must not send the clip view back to the first page.
    func setFrameSizePreservingScroll(_ size: NSSize) {
        let origin = scrollOrigin
        setFrameSize(size)
        restoreScrollOrigin(origin)
    }

    func restoreScrollOrigin(_ origin: NSPoint) {
        guard let clip = enclosingScrollView?.contentView else { return }
        let maxX = max(0, bounds.width - clip.bounds.width)
        let maxY = max(0, bounds.height - clip.bounds.height)
        let clamped = NSPoint(x: min(max(0, origin.x), maxX), y: min(max(0, origin.y), maxY))
        guard abs(clip.bounds.origin.x - clamped.x) > 0.5 || abs(clip.bounds.origin.y - clamped.y) > 0.5 else { return }
        clip.scroll(to: clamped)
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    /// An in-place accept can temporarily move the clip view while TextKit
    /// relays out the edited line. The caret was already visible before the
    /// completion was accepted, so revealing it again here is harmful: a
    /// stale line fragment can make `scrollToVisible` choose the document top.
    /// Restore only the writer's previous viewport after layout has settled.
    func keepScrollNear(_ origin: NSPoint) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.restoreScrollOrigin(origin)
            // A delegate-driven restyle can enqueue one more layout pass.
            // Restore once more after it, without calling any caret scrolling
            // API. This keeps Space scoped to completion acceptance only.
            DispatchQueue.main.async { [weak self] in
                self?.restoreScrollOrigin(origin)
            }
        }
    }

    private func invalidateGhostDisplay() {
        if !ghostDisplayRect.isNull, !ghostDisplayRect.isEmpty {
            setNeedsDisplay(ghostDisplayRect)
        }
        let band = ghostBand()
        ghostDisplayRect = band
        if !band.isNull, !band.isEmpty { setNeedsDisplay(band) }
    }

    /// Only the caret line. A full-view invalidate flashes the page on click.
    private func ghostBand() -> NSRect {
        let length = (string as NSString).length
        let caret = min(selectedRange().location, length)
        guard let rect = ScreenplayTextLayoutGeometry.caretRect(atUTF16: caret, in: self) else {
            return NSRect(x: 0, y: textContainerOrigin.y, width: bounds.width, height: 24)
        }
        guard rect.height > 0.5 else { return .null }
        var band = rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        band.origin.x = 0
        band.size.width = max(bounds.width, 1)
        return band.insetBy(dx: 0, dy: -6)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        markedTextDidChange?()
    }

    /// Accepts a SmartType suggestion in place. The caret line was already
    /// visible, so only the writer's viewport is restored afterwards.
    func insertCompletion(_ text: String, replacing range: NSRange) {
        let origin = scrollOrigin
        isAcceptingGhostCompletion = true
        defer { isAcceptingGhostCompletion = false }
        ghostSuffix = ""
        insertText(text, replacementRange: range)
        keepScrollNear(origin)
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        // The setting belongs to the selected element. IME composition stays
        // with NSTextInputClient; only committed plain text is transformed.
        guard let string = insertString as? String else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }
        if typingAttributes[.screenplayUppercase] as? Bool == true {
            super.insertText(string.uppercased(), replacementRange: replacementRange)
        } else if string.count == 1, string.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) }),
                  capitalizesTypedLetter?() == true {
            super.insertText(string.uppercased(), replacementRange: replacementRange)
        } else {
            super.insertText(string, replacementRange: replacementRange)
        }
    }

    private func drawGhostSuffix() {
        guard !ghostSuffix.isEmpty, !hasMarkedText() else { return }
        let length = (string as NSString).length
        let caret = min(selectedRange().location, length)
        // Do not lay out the whole container here. That redraws every page
        // and is the full-screen flash on click.
        let origin = textContainerOrigin
        guard let rect = ScreenplayTextLayoutGeometry.caretRect(atUTF16: caret, in: self), rect.height > 0.5 else { return }
        let point = NSPoint(x: rect.minX + origin.x, y: rect.minY + origin.y)
        ghostDisplayRect = NSRect(x: 0, y: point.y - 6, width: bounds.width, height: 28)
        let font = (typingAttributes[.font] as? NSFont) ?? NSFont(name: "Songti SC", size: 13) ?? .systemFont(ofSize: 13)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.secondaryLabelColor.withAlphaComponent(0.45)
        ]
        (ghostSuffix as NSString).draw(at: point, withAttributes: attrs)
    }
}

struct ScreenplayInchRuler: View {
    @Environment(\.interfaceTypography) private var typography
    let zoom: Double
    let leftIndent: Double
    let rightBoundary: Double
    var pageWidth: Double = ScreenplayDocumentOptions.a4Width
    var onChangeBoundaries: ((Double, Double) -> Void)?
    @State private var draggingLeft: Bool?
    @State private var previewBoundary: Double?

    var body: some View {
        GeometryReader { proxy in
        Canvas { context, size in
            let paperLeft = (size.width - pageWidth * zoom) / 2
            for tick in 0...Int((pageWidth / 72 * 8).rounded(.down)) {
                let inch = Double(tick) / 8
                let x = paperLeft + inch * 72 * zoom
                guard x >= 0, x <= size.width else { continue }
                let height: CGFloat = tick % 8 == 0 ? 8 : (tick % 4 == 0 ? 5 : 3)
                var path = Path()
                path.move(to: CGPoint(x: x, y: size.height - height))
                path.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(path, with: .color(.secondary.opacity(0.5)), lineWidth: 0.5)
                if tick % 8 == 0 {
                    context.draw(Text("\(tick / 8)").font(typography.font(.system(size: 8, design: .monospaced))).foregroundStyle(.secondary),
                                 at: CGPoint(x: x, y: typography.pointSize(6)))
                }
            }
            let left = draggingLeft == true ? (previewBoundary ?? leftIndent) : leftIndent
            let right = draggingLeft == false ? (previewBoundary ?? rightBoundary) : rightBoundary
            for inches in [left, right] {
                let x = paperLeft + inches * 72 * zoom
                var marker = Path()
                marker.move(to: CGPoint(x: x - 4, y: size.height - 7))
                marker.addLine(to: CGPoint(x: x + 4, y: size.height - 7))
                marker.addLine(to: CGPoint(x: x, y: size.height - 2))
                marker.closeSubpath()
                context.fill(marker, with: .color(.accentColor))
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { value in
                let paperLeft = (proxy.size.width - pageWidth * zoom) / 2
                let startingInch = (value.startLocation.x - paperLeft) / (72 * zoom)
                if draggingLeft == nil {
                    let tolerance = 10 / (72 * zoom)
                    if abs(startingInch - leftIndent) < tolerance { draggingLeft = true }
                    else if abs(startingInch - rightBoundary) < tolerance { draggingLeft = false }
                    else { return }
                }
                let inch = (((value.location.x - paperLeft) / (72 * zoom)) * 8).rounded() / 8
                previewBoundary = draggingLeft == true
                    ? min(max(0, inch), rightBoundary - 0.25)
                    : min(pageWidth / 72, max(leftIndent + 0.25, inch))
            }
            .onEnded { _ in
                if let draggingLeft, let previewBoundary {
                    onChangeBoundaries?(draggingLeft ? previewBoundary : leftIndent,
                                        draggingLeft ? rightBoundary : previewBoundary)
                }
                draggingLeft = nil
                previewBoundary = nil
            })
        }
        .onDisappear { draggingLeft = nil; previewBoundary = nil }
        .frame(height: typography.pointSize(20))
        .background(.bar)
        .help("拖动蓝色标记调整当前元素的左右边界")
        .accessibilityLabel("英寸标尺，当前元素左缩进 \(leftIndent.formatted())，右边界 \(rightBoundary.formatted())")
    }
}
