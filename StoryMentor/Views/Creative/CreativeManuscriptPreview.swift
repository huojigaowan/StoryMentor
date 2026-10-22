import AppKit
import SwiftUI

/// Read-only preview text view that ensures standard pasteboard types (such as
/// `.string` / UTF-8 plain text) are supported by `writeSelection(to:types:)`
/// without falling back from TextKit 2 to TextKit 1.
final class CreativeManuscriptTextView: NSTextView {
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        var types = super.writablePasteboardTypes
        if !types.contains(.string) {
            types.insert(.string, at: 0)
        }
        return types
    }

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        var typesToWrite = types
        if types.contains(.string) {
            let legacyString = NSPasteboard.PasteboardType("NSStringPboardType")
            if !typesToWrite.contains(legacyString) {
                typesToWrite.append(legacyString)
            }
        }
        return super.writeSelection(to: pboard, types: typesToWrite)
    }
}

/// Read-only candidate content stays interactive for scrolling, selection and
/// copy. It deliberately has no binding or edit delegate; the editable candidate
/// continues to use SwiftUI's TextEditor and the session's existing save path.
struct CreativeManuscriptPreview: NSViewRepresentable {
    let text: String
    let accessibilityLabel: String

    func makeNSView(context: Context) -> NSScrollView {
        Self.makeScrollView(text: text, accessibilityLabel: accessibilityLabel, typography: context.environment.interfaceTypography)
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        Self.update(scrollView, text: text, accessibilityLabel: accessibilityLabel, typography: context.environment.interfaceTypography)
    }

    static func makeScrollView(text: String, accessibilityLabel: String, typography: InterfaceTypography = .init()) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        // Apple's TextKit 2 initializer owns its text network. Never access the
        // compatibility layoutManager, including for sizing or scrolling.
        let textView = CreativeManuscriptTextView(usingTextLayoutManager: true)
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
        textView.font = typography.nativeFont(size: NSFont.systemFontSize, monospaced: true)
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.drawsBackground = true
        textView.writingToolsBehavior = NSWritingToolsBehavior.none
        textView.isAutomaticTextCompletionEnabled = false
        scrollView.documentView = textView
        update(scrollView, text: text, accessibilityLabel: accessibilityLabel, typography: typography)
        return scrollView
    }

    static func update(_ scrollView: NSScrollView, text: String, accessibilityLabel: String, typography: InterfaceTypography = .init()) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        let font = typography.nativeFont(size: NSFont.systemFontSize, monospaced: true)
        if textView.font != font {
            let selection = textView.selectedRanges
            textView.font = font
            textView.selectedRanges = selection
        }
        textView.setAccessibilityLabel(accessibilityLabel)
        // Inspector updates (for example status messages) must not jump the
        // reader back to the beginning or clear their selection.
        guard !textView.string.utf16.elementsEqual(text.utf16) else { return }
        textView.string = text
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }
}
