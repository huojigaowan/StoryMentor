import AppKit
import SwiftUI

/// The paper of a 资料 entry: plain text, always editable, with a trial's
/// additions marked in place. It has its own undo history, so replacing the
/// text from outside (a kept trial, a restored version) never touches the
/// 正文's, and it leaves the text alone while an input method is composing.
struct MaterialTextView: NSViewRepresentable {
    @Environment(\.interfaceTypography) private var typography
    @Binding var text: String
    var highlights: [NSRange] = []
    var isEditable = true
    var accessibilityLabel = "资料全文"
    var onSelectionChange: (NSRange) -> Void = { _ in }
    var onFocusChange: (Bool) -> Void = { _ in }

    private var font: NSFont { typography.nativeFont(size: 14) }

    static var paragraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        return style
    }

    private var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: font, .paragraphStyle: Self.paragraphStyle, .foregroundColor: NSColor.textColor]
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        let textView = MaterialPaperTextView(usingTextLayoutManager: true)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 14, height: 16)
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.defaultParagraphStyle = Self.paragraphStyle
        textView.typingAttributes = baseAttributes
        textView.setAccessibilityLabel(accessibilityLabel)
        textView.delegate = context.coordinator
        scrollView.documentView = textView
        context.coordinator.applyTypography(to: textView)
        context.coordinator.replace(textView, with: text)
        textView.isEditable = isEditable
        context.coordinator.apply(highlights, to: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? MaterialPaperTextView else { return }
        context.coordinator.parent = self
        textView.onFocusChange = onFocusChange
        if textView.isEditable != isEditable { context.coordinator.scheduleEditabilityChange(of: textView) }
        // Composing Chinese: the text on screen is not the author's yet.
        guard !textView.hasMarkedText() else { return }
        context.coordinator.applyTypography(to: textView)
        if textView.string != text { context.coordinator.replace(textView, with: text) }
        context.coordinator.apply(highlights, to: textView)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MaterialTextView
        private let undo = UndoManager()
        private var applied: [NSRange]?
        private var appliedTypography: InterfaceTypography?
        private var selectionUpdate: Task<Void, Never>?
        private var editabilityUpdate: Task<Void, Never>?

        init(_ parent: MaterialTextView) { self.parent = parent }

        /// Switching editability retires the input context; the input method
        /// can pump a nested run loop that re-enters SwiftUI's update, so the
        /// switch waits for the update to return.
        func scheduleEditabilityChange(of textView: NSTextView) {
            guard editabilityUpdate == nil else { return }
            editabilityUpdate = Task { @MainActor [weak self, weak textView] in
                guard let self else { return }
                self.editabilityUpdate = nil
                guard let textView, textView.isEditable != self.parent.isEditable else { return }
                textView.isEditable = self.parent.isEditable
            }
        }

        /// A display preference must not replace characters, clear selection, or become an undo step.
        func applyTypography(to textView: NSTextView) {
            guard !textView.hasMarkedText(), appliedTypography != parent.typography else { return }
            let selection = textView.selectedRanges
            let undoEnabled = undo.isUndoRegistrationEnabled
            if undoEnabled { undo.disableUndoRegistration() }
            textView.textStorage?.addAttributes(parent.baseAttributes,
                range: NSRange(location: 0, length: (textView.string as NSString).length))
            textView.typingAttributes = parent.baseAttributes
            textView.selectedRanges = selection
            if undoEnabled { undo.enableUndoRegistration() }
            appliedTypography = parent.typography
        }

        func replace(_ textView: NSTextView, with text: String) {
            let selection = textView.selectedRange()
            textView.string = text
            let length = (text as NSString).length
            textView.textStorage?.setAttributes(parent.baseAttributes, range: NSRange(location: 0, length: length))
            textView.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
            // Steps recorded against the old text would land in the wrong places.
            undo.removeAllActions()
            applied = nil
        }

        /// Marks additions without changing the text: rendering attributes are
        /// not part of what the author types, so new text never inherits them.
        func apply(_ ranges: [NSRange], to textView: NSTextView) {
            guard ranges != applied, let layout = textView.textLayoutManager,
                  let content = layout.textContentManager else { return }
            applied = ranges
            let document = layout.documentRange
            layout.removeRenderingAttribute(.backgroundColor, for: document)
            let length = (textView.string as NSString).length
            for range in ranges where range.length > 0 && NSMaxRange(range) <= length {
                guard let start = content.location(document.location, offsetBy: range.location),
                      let end = content.location(start, offsetBy: range.length),
                      let textRange = NSTextRange(location: start, end: end) else { continue }
                layout.addRenderingAttribute(.backgroundColor,
                                             value: NSColor.controlAccentColor.withAlphaComponent(0.2), for: textRange)
            }
        }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView, !textView.hasMarkedText() else { return }
            applyTypography(to: textView)
            textView.typingAttributes = parent.baseAttributes
            parent.text = textView.string
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            // AppKit also sends this while makeNSView/updateNSView replaces text.
            // Publish after that update, coalescing notifications to the final selection.
            selectionUpdate?.cancel()
            selectionUpdate = Task { @MainActor [weak self, weak textView] in
                guard !Task.isCancelled, let self, let textView else { return }
                self.selectionUpdate = nil
                self.parent.onSelectionChange(textView.selectedRange())
            }
        }
    }
}

/// Tells its page when it holds the keyboard, so 并排 can tell which paper
/// ⌘↩ belongs to.
final class MaterialPaperTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocusChange?(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { onFocusChange?(false) }
        return accepted
    }

    /// The colour panel never paints 资料 text. While it picks the 正文 paper
    /// colour (并排), AppKit also sends the colour here and the whole entry
    /// would take it.
    override func changeColor(_ sender: Any?) {}
}
