import AppKit

/// The editor's only bridge between persisted UTF-16 ranges and TextKit 2.
/// Rectangles returned here are in text-container coordinates; callers add
/// `textContainerOrigin` when drawing inside the view.
@MainActor
enum ScreenplayTextLayoutGeometry {
    struct Line {
        let range: NSRange
        let rect: NSRect
    }

    static func textRange(_ range: NSRange, in view: NSTextView) -> NSTextRange? {
        guard let content = view.textLayoutManager?.textContentManager else { return nil }
        let length = content.offset(from: content.documentRange.location, to: content.documentRange.endLocation)
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= length, range.length <= length - range.location else { return nil }
        let source = view.string as NSString
        guard source.length == length,
              isCharacterBoundary(range.location, in: source),
              isCharacterBoundary(NSMaxRange(range), in: source),
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let end = content.location(start, offsetBy: range.length) else { return nil }
        return NSTextRange(location: start, end: end)
    }

    private static func isCharacterBoundary(_ offset: Int, in source: NSString) -> Bool {
        offset == source.length || (offset >= 0 && offset < source.length
            && source.rangeOfComposedCharacterSequence(at: offset).location == offset)
    }

    static func characterRange(_ range: NSTextRange, in view: NSTextView) -> NSRange? {
        guard let content = view.textLayoutManager?.textContentManager else { return nil }
        let start = content.offset(from: content.documentRange.location, to: range.location)
        let length = content.offset(from: range.location, to: range.endLocation)
        let documentLength = content.offset(from: content.documentRange.location, to: content.documentRange.endLocation)
        guard start >= 0, length >= 0, start <= documentLength, length <= documentLength - start else { return nil }
        return NSRange(location: start, length: length)
    }

    /// NSTextView owns transactions for typing/IME. Programmatic changes and
    /// attribute-only restyles must also notify the content manager atomically.
    static func performEditingTransaction(in view: NSTextView, _ changes: () -> Void) {
        guard let content = view.textLayoutManager?.textContentManager else {
            assertionFailure("The screenplay editor requires a TextKit 2 content manager.")
            return
        }
        if content.hasEditingTransaction {
            changes()
        } else {
            content.performEditingTransaction(changes)
        }
    }

    static func invalidateLayout(in view: NSTextView) {
        guard let manager = view.textLayoutManager, let content = manager.textContentManager else { return }
        manager.invalidateLayout(for: content.documentRange)
    }

    /// Full-document layout is reserved for explicit pagination requests.
    /// Caret, selection, and drawing use bounded ranges or viewport rectangles.
    static func ensureDocumentLayout(in view: NSTextView) {
        guard let manager = view.textLayoutManager, let content = manager.textContentManager else { return }
        manager.ensureLayout(for: content.documentRange)
    }

    static func segmentRects(
        for range: NSRange,
        in view: NSTextView,
        type: NSTextLayoutManager.SegmentType = .standard
    ) -> [NSRect] {
        guard let manager = view.textLayoutManager, let range = textRange(range, in: view) else { return [] }
        manager.ensureLayout(for: range)
        var result: [NSRect] = []
        manager.enumerateTextSegments(in: range, type: type, options: [.rangeNotRequired]) { _, rect, _, _ in
            if rect.origin.x.isFinite, rect.origin.y.isFinite, rect.height.isFinite, rect.height > 0 {
                result.append(rect)
            }
            return true
        }
        return result
    }

    static func caretRect(atUTF16 offset: Int, in view: NSTextView) -> NSRect? {
        // Empty selections let TextKit resolve bidi text, composed characters,
        // and the extra line at EOF without indexing the preceding code unit.
        if let rect = segmentRects(for: NSRange(location: offset, length: 0), in: view, type: .selection).first {
            return rect
        }
        guard let line = line(atUTF16: offset, in: view) else { return nil }
        return NSRect(x: line.rect.minX, y: line.rect.minY, width: 0, height: line.rect.height)
    }

    static func line(atUTF16 offset: Int, in view: NSTextView) -> Line? {
        guard let manager = view.textLayoutManager,
              let range = textRange(NSRange(location: offset, length: 0), in: view) else { return nil }
        manager.ensureLayout(for: range)
        var candidates: [Line] = []
        manager.enumerateTextLayoutFragments(from: range.location, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            candidates = lines(in: fragment, view: view)
            return false
        }
        // Prefer the following line at a wrapping boundary, and the empty
        // trailing fragment when the insertion point follows a newline.
        return candidates.last(where: { $0.range.location == offset })
            ?? candidates.first(where: { NSLocationInRange(offset, $0.range) })
            ?? candidates.last(where: { NSMaxRange($0.range) == offset })
    }

    static func lines(for range: NSRange, in view: NSTextView) -> [Line] {
        guard let manager = view.textLayoutManager,
              let textRange = textRange(range, in: view) else { return [] }
        manager.ensureLayout(for: textRange)
        var result: [Line] = []
        manager.enumerateTextLayoutFragments(from: textRange.location, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            guard let fragmentRange = characterRange(fragment.rangeInElement, in: view) else { return false }
            if fragmentRange.location > NSMaxRange(range) { return false }
            result.append(contentsOf: lines(in: fragment, view: view).filter { line in
                if range.length == 0 { return line.range.location <= range.location && NSMaxRange(line.range) >= range.location }
                return NSIntersectionRange(line.range, range).length > 0
            })
            return NSMaxRange(fragmentRange) < NSMaxRange(range)
        }
        return result
    }

    static func documentLines(in view: NSTextView) -> [Line] {
        guard let manager = view.textLayoutManager, let content = manager.textContentManager else { return [] }
        manager.ensureLayout(for: content.documentRange)
        var result: [Line] = []
        manager.enumerateTextLayoutFragments(from: content.documentRange.location, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            result.append(contentsOf: lines(in: fragment, view: view))
            return true
        }
        return result
    }

    static func visibleCharacterRange(in view: NSTextView, containerRect: NSRect? = nil) -> NSRange {
        guard let manager = view.textLayoutManager, let content = manager.textContentManager else {
            return NSRange(location: 0, length: 0)
        }
        let rect = containerRect ?? view.visibleRect.offsetBy(dx: -view.textContainerOrigin.x, dy: -view.textContainerOrigin.y)
        guard rect.width > 0, rect.height > 0, rect.minY.isFinite, rect.maxY.isFinite else {
            return NSRange(location: 0, length: 0)
        }
        manager.ensureLayout(for: rect)
        let viewport = manager.textViewportLayoutController.viewportRange
        let firstFragment = manager.textLayoutFragment(for: NSPoint(x: max(0, rect.minX), y: max(0, rect.minY)))
        guard let start = firstFragment?.rangeInElement.location ?? viewport?.location else {
            return NSRange(location: min(view.selectedRange().location, view.string.utf16.count), length: 0)
        }
        var visible: NSRange?
        manager.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            if fragment.layoutFragmentFrame.minY > rect.maxY { return false }
            for line in lines(in: fragment, view: view) where line.rect.maxY >= rect.minY && line.rect.minY <= rect.maxY {
                visible = visible.map { NSUnionRange($0, line.range) } ?? line.range
            }
            return true
        }
        return visible ?? viewport.flatMap { characterRange($0, in: view) }
            ?? characterRange(NSTextRange(location: content.documentRange.location), in: view)
            ?? NSRange(location: 0, length: 0)
    }

    private static func lines(in fragment: NSTextLayoutFragment, view: NSTextView) -> [Line] {
        guard let content = view.textLayoutManager?.textContentManager else { return [] }
        // A line's characterRange belongs to its paragraph's attributedString,
        // even when that paragraph spans several layout fragments.
        let elementStart = fragment.textElement?.elementRange?.location ?? fragment.rangeInElement.location
        let base = content.offset(from: content.documentRange.location, to: elementStart)
        let documentLength = content.offset(from: content.documentRange.location, to: content.documentRange.endLocation)
        guard base >= 0, base <= documentLength else { return [] }
        return fragment.textLineFragments.compactMap { line in
            let local = line.characterRange
            guard local.location != NSNotFound, local.location >= 0, local.length >= 0,
                  local.location <= documentLength - base else { return nil }
            let start = base + local.location
            let range = NSRange(location: start, length: min(local.length, documentLength - start))
            let rect = line.typographicBounds.offsetBy(dx: fragment.layoutFragmentFrame.minX, dy: fragment.layoutFragmentFrame.minY)
            guard rect.minX.isFinite, rect.minY.isFinite, rect.height.isFinite else { return nil }
            return Line(range: range, rect: rect)
        }
    }
}

/// Display-only Fountain projection. Equal UTF-16 length is a requirement of
/// NSTextContentStorageDelegate: editing, undo, copy, and persistence continue
/// to address the unmodified source in the backing NSTextStorage.
nonisolated final class ScreenplayTextContentDelegate: NSObject, NSTextContentStorageDelegate {
    func textContentStorage(_ textContentStorage: NSTextContentStorage, textParagraphWith range: NSRange) -> NSTextParagraph? {
        guard let source = textContentStorage.attributedString,
              range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= source.length, range.length <= source.length - range.location else { return nil }
        let paragraph = source.attributedSubstring(from: range)
        var hiddenRanges: [NSRange] = []
        paragraph.enumerateAttribute(.screenplayHiddenMarkup, in: NSRange(location: 0, length: paragraph.length)) { value, range, _ in
            if value as? Bool == true { hiddenRanges.append(range) }
        }
        guard !hiddenRanges.isEmpty else { return nil }
        let projected = NSMutableAttributedString(attributedString: paragraph)
        let original = paragraph.string as NSString
        for hidden in hiddenRanges {
            let units: [UInt16] = (hidden.location..<NSMaxRange(hidden)).map { index in
                // Preserve paragraph/line boundaries, including CRLF pairs.
                let unit = original.character(at: index)
                return unit == 10 || unit == 13 || unit == 0x2028 || unit == 0x2029 ? unit : 0x2060
            }
            projected.replaceCharacters(in: hidden, with: String(decoding: units, as: UTF16.self))
        }
        return NSTextParagraph(attributedString: projected)
    }
}
