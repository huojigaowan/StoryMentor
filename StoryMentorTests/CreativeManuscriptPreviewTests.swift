import AppKit
import Testing
@testable import StoryMentor

@MainActor
struct CreativeManuscriptPreviewTests {
    @Test func longReadOnlyDraftCanScrollAndCopyWithoutLeavingTextKit2() throws {
        let source = String(repeating: "她推开门。👩🏽‍⚕️林舟说：Cafe\u{301}，等我回来。\n", count: 600)
        let scrollView = CreativeManuscriptPreview.makeScrollView(text: source, accessibilityLabel: "采用稿")
        let textView = try #require(scrollView.documentView as? NSTextView)
        let manager = try #require(textView.textLayoutManager)
        #expect(scrollView.frame.size == .zero)
        layout(scrollView, textView: textView)

        #expect(!textView.isEditable)
        #expect(textView.isSelectable)
        #expect(textView.writingToolsBehavior == .none)
        #expect(abs(textView.frame.width - scrollView.contentSize.width) < 1)
        #expect(textView.frame.height > scrollView.contentSize.height)
        let scroller = try #require(scrollView.verticalScroller)
        #expect(scroller.isEnabled)
        #expect(scroller.knobProportion < 1)

        // Exercise the actual native clip view on a laid-out long document.
        // Making the text read-only must not disable its scrolling container.
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 440))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        #expect(scrollView.contentView.bounds.origin.y > 0)
        #expect(scroller.doubleValue > 0)

        let selectedText = "👩🏽‍⚕️林舟说：Cafe\u{301}"
        let range = (source as NSString).range(of: selectedText)
        textView.setSelectedRange(range)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(textView.writeSelection(to: pasteboard, types: [.string]))
        #expect(pasteboard.string(forType: .string)?.utf16.elementsEqual(selectedText.utf16) == true)
        #expect(textView.string.utf16.elementsEqual(source.utf16))
        #expect(textView.textLayoutManager === manager)
    }

    @Test func statusRefreshPreservesReadingPositionAndSelection() throws {
        let source = String(repeating: "这一场还有很长的对白，读完后再决定。\n", count: 500)
        let scrollView = CreativeManuscriptPreview.makeScrollView(text: source, accessibilityLabel: "候选正文")
        let textView = try #require(scrollView.documentView as? NSTextView)
        layout(scrollView, textView: textView)
        textView.setSelectedRange(NSRange(location: 18, length: 5))
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 380))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        let position = scrollView.contentView.bounds.origin
        let selection = textView.selectedRange()

        CreativeManuscriptPreview.update(scrollView, text: source, accessibilityLabel: "采用稿")

        #expect(scrollView.contentView.bounds.origin == position)
        #expect(textView.selectedRange() == selection)
        #expect(!textView.isEditable)
        #expect(textView.isSelectable)
    }

    @Test func replacingPreviewClearsOldSelectionAndKeepsLiteralUnicode() throws {
        let old = String(repeating: "旧候选很长。\n", count: 300)
        let scrollView = CreativeManuscriptPreview.makeScrollView(text: old, accessibilityLabel: "候选正文")
        let textView = try #require(scrollView.documentView as? NSTextView)
        layout(scrollView, textView: textView)
        textView.setSelectedRange(NSRange(location: old.utf16.count - 5, length: 5))
        let new = "👩🏽‍⚕️\nCafe\u{301}\n"

        CreativeManuscriptPreview.update(scrollView, text: new, accessibilityLabel: "采用稿")

        #expect(textView.string.utf16.elementsEqual(new.utf16))
        #expect(textView.selectedRange() == NSRange(location: 0, length: 0))
        #expect(textView.textLayoutManager != nil)
        #expect(!textView.isEditable)
    }

    private func layout(_ scrollView: NSScrollView, textView: NSTextView) {
        // The standalone fixture supplies the size SwiftUI normally proposes.
        // Legacy scroller style makes its geometry independent of user settings.
        scrollView.scrollerStyle = .legacy
        scrollView.frame = NSRect(x: 0, y: 0, width: 380, height: 240)
        scrollView.layoutSubtreeIfNeeded()
        if let manager = textView.textLayoutManager, let content = manager.textContentManager {
            manager.ensureLayout(for: content.documentRange)
        }
        // Do not manually enlarge the document view or call sizeToFit here:
        // the production preview relies on native vertical text resizing.
        scrollView.layoutSubtreeIfNeeded()
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}
