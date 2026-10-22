import AppKit
import SwiftUI

/// The export preview's text: read only, in the column the editor uses, and kept
/// out of the colour panel's two-way link with focused text (开发与测试).
final class LibraryPreviewTextView: NSTextView {
    var columnWidth: CGFloat = 640 { didSet { if oldValue != columnWidth { updateInsets() } } }
    var onFocus: (() -> Void)?
    var pageColor: NSColor = .textBackgroundColor { didSet { needsDisplay = true } }
    var showsPage = false { didSet { if oldValue != showsPage { needsDisplay = true } } }

    static func make() -> LibraryPreviewTextView {
        let content = NSTextContentStorage()
        let manager = NSTextLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 640, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        manager.textContainer = container
        content.addTextLayoutManager(manager)
        let view = LibraryPreviewTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), textContainer: container)
        view.writingToolsBehavior = NSWritingToolsBehavior.none
        return view
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateInsets()
    }

    func updateInsets() {
        let horizontal = max(24, ((bounds.width - columnWidth) / 2).rounded(.down))
        let inset = NSSize(width: horizontal, height: LibraryTextView.verticalInset)
        if textContainerInset != inset { textContainerInset = inset }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }

    override func mouseDown(with event: NSEvent) {
        onFocus?()
        super.mouseDown(with: event)
    }

    /// The colour panel picks theme colours in 设置; none of it reaches here.
    override func changeColor(_ sender: Any?) {}

    /// Moving the selection would load the text's colour into the panel
    /// while it edits a theme colour.
    override func updateFontPanel() {
        if NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible { return }
        super.updateFontPanel()
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard showsPage else { return }
        let margin = (columnWidth * 0.07).rounded()
        let minX = max(bounds.minX, textContainerOrigin.x - margin)
        let maxX = min(bounds.maxX, textContainerOrigin.x + columnWidth + margin)
        pageColor.setFill()
        NSRect(x: minX, y: bounds.minY, width: max(0, maxX - minX), height: bounds.height).intersection(rect).fill()
    }
}
