import AppKit
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct InterfaceTypographyTests {
    @Test func preferenceStorageDoesNotChangeDocumentTypography() throws {
        let name = "InterfaceTypographyTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("Songti SC", forKey: EditorPreferences.fontNameKey)
        defaults.set(19.0, forKey: EditorPreferences.fontSizeKey)
        let styles = ScreenplayElementStyleDefinition.defaultStyles
        defaults.set("PingFang SC", forKey: InterfaceTypography.familyKey)
        defaults.set(1.5, forKey: InterfaceTypography.scaleKey)
        defaults.set(true, forKey: InterfaceTypography.boldKey)
        let loaded = InterfaceTypography.read(from: defaults)
        #expect(loaded.family == "PingFang SC")
        #expect(loaded.nativeFont(size: 12).pointSize == 18)
        #expect(loaded.boldText)
        #expect(defaults.string(forKey: EditorPreferences.fontNameKey) == "Songti SC")
        #expect(defaults.double(forKey: EditorPreferences.fontSizeKey) == 19)
        #expect(ScreenplayElementStyleDefinition.defaultStyles == styles)
    }

    @Test func invalidScaleAndUnavailableFamilyHaveReadableFallbacks() {
        #expect(InterfaceTypography(scale: .nan).effectiveScale == 1)
        #expect(InterfaceTypography(scale: .infinity).effectiveScale == 1)
        #expect(InterfaceTypography(scale: 0).effectiveScale == 0.9)
        #expect(InterfaceTypography(scale: 8).effectiveScale == 1.5)
        let font = InterfaceTypography(family: "Missing-Family-\(UUID())", scale: 1.5).nativeFont(size: 12)
        #expect(font.pointSize == 18)
        #expect(font.familyName == NSFont.systemFont(ofSize: 18).familyName)
    }

    @Test func selectedFamilyAndWeightAreResolvedAtTheRequestedSize() throws {
        let regular = InterfaceTypography(family: "Songti SC", scale: 1.25).nativeFont(size: 12)
        let bold = InterfaceTypography(family: "Songti SC", scale: 1.25, boldText: true).nativeFont(size: 12)
        #expect(regular.familyName == "Songti SC")
        #expect(bold.familyName == regular.familyName)
        #expect(regular.pointSize == 15)
        #expect(NSFontManager.shared.weight(of: bold) >= NSFontManager.shared.weight(of: regular))
    }

    @Test func previewFontChangePreservesUnicodeSelectionAndTextKit() throws {
        let source = String(repeating: "猴王说：Cafe\u{301}，👩🏽‍⚕️等我回来。\n", count: 30)
        let scroll = CreativeManuscriptPreview.makeScrollView(text: source, accessibilityLabel: "预览")
        let text = try #require(scroll.documentView as? NSTextView)
        let manager = text.textLayoutManager
        let selection = (source as NSString).range(of: "👩🏽‍⚕️")
        text.setSelectedRange(selection)
        CreativeManuscriptPreview.update(scroll, text: source, accessibilityLabel: "预览",
            typography: InterfaceTypography(family: "Songti SC", scale: 1.5))
        #expect(text.string.utf16.elementsEqual(source.utf16))
        #expect(text.selectedRange() == selection)
        #expect(text.font?.familyName == "Songti SC")
        #expect(text.textLayoutManager === manager)
    }

    @Test func livePreferencesReachTwoWindowsAndPreserveMaterialUndo() async throws {
        let name = "InterfaceTypographyTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let first = MaterialFixture(defaults: defaults)
        let second = MaterialFixture(defaults: defaults)
        defer { first.close(); second.close() }
        try await Task.sleep(for: .milliseconds(150))
        let text = try #require(first.textView)
        let other = try #require(second.textView)
        let original = text.string
        text.setSelectedRange(NSRange(location: (original as NSString).length, length: 0))
        text.insertText("新增", replacementRange: text.selectedRange())
        text.breakUndoCoalescing()
        let typed = text.string
        let selection = NSRange(location: 0, length: 2)
        text.setSelectedRange(selection)
        let canUndo = text.undoManager?.canUndo
        #expect(canUndo == true)

        defaults.set("Songti SC", forKey: InterfaceTypography.familyKey)
        defaults.set(1.5, forKey: InterfaceTypography.scaleKey)
        defaults.set(true, forKey: InterfaceTypography.boldKey)
        try await Task.sleep(for: .milliseconds(250))

        let font = try #require(text.typingAttributes[.font] as? NSFont)
        let otherFont = try #require(other.typingAttributes[.font] as? NSFont)
        #expect(font.familyName == "Songti SC")
        #expect(font.pointSize == 21)
        #expect(otherFont == font)
        #expect(text.string == typed)
        #expect(text.selectedRange() == selection)
        #expect(text.undoManager?.canUndo == canUndo)
        text.undoManager?.undo()
        #expect(text.string == original)

        // Reopening a window reads the same durable preference without touching the document.
        let reopened = MaterialFixture(defaults: defaults)
        defer { reopened.close() }
        try await Task.sleep(for: .milliseconds(150))
        #expect((reopened.textView?.typingAttributes[.font] as? NSFont)?.pointSize == 21)
    }

    @Test func liveFontChangeWaitsForChineseCompositionToCommit() async throws {
        let name = "InterfaceTypographyTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let fixture = MaterialFixture(defaults: defaults)
        defer { fixture.close() }
        try await Task.sleep(for: .milliseconds(150))
        let text = try #require(fixture.textView)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        text.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
        defaults.set(1.5, forKey: InterfaceTypography.scaleKey)
        try await Task.sleep(for: .milliseconds(150))
        #expect(text.hasMarkedText())
        #expect(text.string.hasPrefix("zhong"))
        text.insertText("中", replacementRange: text.markedRange())
        try await Task.sleep(for: .milliseconds(150))
        #expect(!text.hasMarkedText())
        #expect(text.string.hasPrefix("中"))
        #expect((text.typingAttributes[.font] as? NSFont)?.pointSize == 21)
    }
}

@MainActor
private final class MaterialFixture {
    var value = "资料：角色的愿望与冲突。"
    let window: NSWindow

    init(defaults: UserDefaults) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 300),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let binding = Binding(get: { self.value }, set: { self.value = $0 })
        window.contentView = NSHostingView(rootView: MaterialTextView(text: binding)
            .interfaceTypographyPreferences().defaultAppStorage(defaults))
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
    }

    var textView: NSTextView? { window.contentView.flatMap(findTextView) }

    private func findTextView(_ view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        return view.subviews.lazy.compactMap(findTextView).first
    }

    func close() {
        window.contentView = nil
        window.close()
    }
}
