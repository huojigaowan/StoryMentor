import AppKit
import SwiftUI

/// Read-only candidate content stays interactive for scrolling, selection and
/// copy. It deliberately has no binding or edit delegate; the editable candidate
/// continues to use SwiftUI's TextEditor and the session's existing save path.
struct CreativeManuscriptPreview: NSViewRepresentable {
    let text: String
    let accessibilityLabel: String

    func makeNSView(context: Context) -> NSScrollView {
        Self.makeScrollView(text: text, accessibilityLabel: accessibilityLabel)
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        Self.update(scrollView, text: text, accessibilityLabel: accessibilityLabel)
    }

    static func makeScrollView(text: String, accessibilityLabel: String) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        // Apple's TextKit 2 initializer owns its text network. Never access the
        // compatibility layoutManager, including for sizing or scrolling.
        let textView = NSTextView(usingTextLayoutManager: true)
        textView.isRichText = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.allowsUndo = false
        textView.importsGraphics = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.drawsBackground = true
        textView.writingToolsBehavior = NSWritingToolsBehavior.none
        textView.isAutomaticTextCompletionEnabled = false
        scrollView.documentView = textView
        update(scrollView, text: text, accessibilityLabel: accessibilityLabel)
        return scrollView
    }

    static func update(_ scrollView: NSScrollView, text: String, accessibilityLabel: String) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.setAccessibilityLabel(accessibilityLabel)
        // Inspector updates (for example status messages) must not jump the
        // reader back to the beginning or clear their selection.
        guard !textView.string.utf16.elementsEqual(text.utf16) else { return }
        textView.string = text
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }
}
