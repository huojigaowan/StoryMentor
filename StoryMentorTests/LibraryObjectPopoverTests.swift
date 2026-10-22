import AppKit
import SwiftUI
import Testing
@testable import StoryMentor

/// These host the actual fields and buttons. They exercise the AppKit input
/// clients under SwiftUI, without opening the author's library or preferences.
@MainActor
@Suite(.serialized)
struct LibraryObjectPopoverTests {
    @Test func linkFieldsKeepEditsPrivateUntilCompletionAndCancelDiscardsThem() async throws {
        let original = LibraryTextObject(kind: .link, source: "[旧链接](https://example.com)",
                                         label: "旧链接", destination: "https://example.com")
        let cancelled = ObjectPopoverHarness(object: original)
        defer { cancelled.close() }
        await cancelled.waitFor { cancelled.fields.count == 2 }
        try await cancelled.replaceField(containing: "旧链接", with: "新的中文链接")
        #expect(cancelled.results.saved.isEmpty)
        #expect(cancelled.press("取消"))
        await cancelled.settle()
        #expect(cancelled.results.cancellations == 1)
        #expect(cancelled.results.saved.isEmpty)
        #expect(cancelled.results.deletions == 0)

        let saved = ObjectPopoverHarness(object: original)
        defer { saved.close() }
        await saved.waitFor { saved.fields.count == 2 }
        #expect(saved.fields.contains { $0.stringValue == "旧链接" })
        try await saved.replaceField(containing: "旧链接", with: "新的中文链接")
        try await saved.replaceField(containing: "https://example.com", with: "https://example.com/雨夜")
        #expect(saved.results.saved.isEmpty)
        #expect(saved.press("完成"))
        await saved.settle()
        let result = try #require(saved.results.saved.first)
        #expect(saved.results.saved.count == 1)
        #expect(result.label == "新的中文链接")
        #expect(result.destination == "https://example.com/雨夜")
        #expect(result.source == original.source)
    }

    @Test func tableCellsEditChineseAndStructuralChangesRemainADraft() async throws {
        let original = LibraryTextObject(kind: .table, source: "原始表格", rows: [["人物", "地点"], ["林舟", "旧站"]],
                                         alignments: [.left, .right])
        let host = ObjectPopoverHarness(object: original)
        defer { host.close() }
        await host.waitFor { host.fields.count == 4 }
        try await host.replaceField(containing: "旧站", with: "雨夜站台")
        #expect(host.press("添加行"))
        await host.waitFor { host.fields.count == 6 }
        #expect(host.press("添加列"))
        await host.waitFor { host.fields.count == 9 }
        #expect(host.fields.count == 9)
        #expect(host.results.saved.isEmpty)
        #expect(host.press("完成"))
        await host.settle()

        let result = try #require(host.results.saved.first)
        #expect(result.rows == [["人物", "地点", ""], ["林舟", "雨夜站台", ""], ["", "", ""]])
        #expect(result.alignments == [.left, .right, .unspecified])
        #expect(host.results.saved.count == 1)
        #expect(original.rows == [["人物", "地点"], ["林舟", "旧站"]])
    }

    @Test func linkCompletionWaitsForCompositionThenReadsTheLastFieldValue() async throws {
        let host = ObjectPopoverHarness(object: LibraryTextObject(kind: .link, label: "原文字",
                                                                  destination: "https://example.com"))
        defer { host.close() }
        await host.waitFor { host.fields.count == 2 }
        let field = try #require(host.fields.first { $0.stringValue == "原文字" })
        #expect(host.window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
        editor.setMarkedText("zhongwen", selectedRange: NSRange(location: 8, length: 0),
                             replacementRange: editor.selectedRange())
        #expect(editor.hasMarkedText())
        #expect(host.press("完成"))
        await host.settle()
        #expect(host.results.saved.isEmpty)
        #expect(editor.hasMarkedText())

        editor.insertText("中文链接", replacementRange: editor.markedRange())
        #expect(!editor.hasMarkedText())
        // Do not resign the field editor or wait for a run-loop turn here:
        // 完成 itself must end editing and read the newly committed binding.
        #expect(host.press("完成"))
        await host.settle()
        #expect(host.results.saved.map(\.label) == ["中文链接"])
    }

    @Test func choosingASuggestedManuscriptKeepsTheSelectedLinkText() async throws {
        let host = ObjectPopoverHarness(
            object: LibraryTextObject(kind: .link, label: "参考段落", destination: "车"),
            linkTitles: { $0 == "车" ? ["车站的夜晚"] : [] })
        defer { host.close() }
        await host.waitFor { host.fields.count == 2 }
        #expect(host.press("链接到文稿：车站的夜晚"))
        await host.settle()
        #expect(host.results.saved.isEmpty)
        #expect(host.press("完成"))
        await host.settle()
        let result = try #require(host.results.saved.first)
        #expect(result.kind == .wikiLink)
        #expect(result.destination == "车站的夜晚")
        #expect(result.label == "参考段落")
    }

    @Test func footnoteCompositionAndReturnNeverSubmitTheObject() async throws {
        let host = ObjectPopoverHarness(object: LibraryTextObject(kind: .footnote, source: "[^原注]", label: "原注"))
        defer { host.close() }
        await host.waitFor { host.multilineEditor != nil }
        let editor = try #require(host.multilineEditor)
        #expect(host.window.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
        editor.setMarkedText("zhongwen", selectedRange: NSRange(location: 8, length: 0),
                             replacementRange: editor.selectedRange())
        #expect(editor.hasMarkedText())
        await host.settle()
        #expect(host.results.saved.isEmpty)
        #expect(host.press("完成"))
        await host.settle()
        #expect(host.results.saved.isEmpty)
        #expect(editor.hasMarkedText())

        // Deliver Return through the window, where a default button shortcut
        // would steal it. This is marked-text simulation, not a real IME test.
        host.sendReturn()
        await host.settle()
        #expect(host.results.saved.isEmpty)
        #expect(host.results.cancellations == 0)

        editor.unmarkText()
        editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
        editor.insertText("中文脚注\n第二行", replacementRange: editor.selectedRange())
        editor.insertNewline(nil)
        await host.settle()
        #expect(host.results.saved.isEmpty)
        #expect(editor.string == "中文脚注\n第二行\n")
        #expect(host.press("完成"))
        await host.settle()
        #expect(host.results.saved.map(\.label) == ["中文脚注\n第二行\n"])
    }

    @Test func wideTableKeepsEveryColumnEditableWithinAScrollablePopover() async throws {
        let rows = [(1...8).map { "列\($0)" }, (1...8).map { "内容\($0)" }]
        let host = ObjectPopoverHarness(object: LibraryTextObject(kind: .table, rows: rows))
        defer { host.close() }
        await host.waitFor { host.fields.count == 16 }
        let farCell = try #require(host.fields.first { $0.stringValue == "内容8" })
        #expect(host.window.makeFirstResponder(farCell))
        await host.settle()
        #expect(farCell.visibleRect.width > 0)
        try await host.replaceField(containing: "内容8", with: "第八列的中文")
        #expect(host.press("完成"))
        await host.settle()
        let result = try #require(host.results.saved.first)
        #expect(result.rows[1][7] == "第八列的中文")
        #expect(result.rows[0] == rows[0])
        #expect(result.rows[1].prefix(7) == rows[1].prefix(7))
    }
}

@MainActor
private final class ObjectPopoverHarness {
    final class Results {
        var saved: [LibraryTextObject] = []
        var cancellations = 0
        var deletions = 0
    }

    let window: NSPanel
    let results: Results
    private let previousAccessibilityState: Any?
    private static let enhancedAccessibility = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")

    init(object: LibraryTextObject, linkTitles: ((String) -> [String])? = nil) {
        // SwiftUI builds its virtual accessibility elements lazily. Enable
        // their in-process tree for this fixture and restore it on close;
        // this does not enable VoiceOver or change a system preference.
        previousAccessibilityState = NSApp.accessibilityAttributeValue(Self.enhancedAccessibility)
        NSApp.accessibilitySetValue(true, forAttribute: Self.enhancedAccessibility)
        let results = Results()
        self.results = results
        let root = LibraryObjectPopover(object: object, onSave: { results.saved.append($0) },
            onDelete: { results.deletions += 1 }, onCancel: { results.cancellations += 1 }, linkTitles: linkTitles)
        window = NSPanel(contentRect: NSRect(x: 80, y: 80, width: 720, height: 520),
                         styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.becomesKeyOnlyIfNeeded = false
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
    }

    var fields: [NSTextField] {
        Self.subviews(of: window.contentView).compactMap { $0 as? NSTextField }.filter(\.isEditable)
    }

    var multilineEditor: NSTextView? {
        Self.subviews(of: window.contentView).compactMap { $0 as? NSTextView }
            .first { $0.isEditable && !$0.isFieldEditor }
    }

    func replaceField(containing oldValue: String, with text: String) async throws {
        window.makeKeyAndOrderFront(nil)
        let field = try #require(fields.first { $0.stringValue == oldValue }, "Missing editable field: \(oldValue)")
        #expect(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
        editor.insertText(text, replacementRange: editor.selectedRange())
        await settle()
        window.makeFirstResponder(nil)
        await settle()
    }

    @discardableResult
    func press(_ title: String) -> Bool {
        for node in accessibilityNodes() {
            // SwiftUI's virtual AccessibilityNode implements these public
            // Objective-C methods without declaring NSAccessibilityProtocol.
            // A protocol cast silently excludes every SwiftUI Button.
            let element: AnyObject = node
            guard element.accessibilityRole?() == .button,
                  element.accessibilityLabel?() == title || element.accessibilityTitle?() == title else { continue }
            return element.accessibilityPerformPress?() ?? false
        }
        return false
    }

    func sendReturn() {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        window.sendEvent(event)
    }

    func settle() async { try? await Task.sleep(for: .milliseconds(150)) }

    func waitFor(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(4)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        await settle()
    }

    func close() {
        window.orderOut(nil)
        window.close()
        NSApp.accessibilitySetValue(previousAccessibilityState ?? false, forAttribute: Self.enhancedAccessibility)
    }

    private static func subviews(of view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return [view] + view.subviews.flatMap { subviews(of: $0) }
    }

    private func accessibilityNodes() -> [NSObject] {
        var result: [NSObject] = []
        var queue: [Any] = [window.contentView as Any]
        var visited = Set<ObjectIdentifier>()
        while !queue.isEmpty {
            guard let node = queue.removeFirst() as? NSObject,
                  visited.insert(ObjectIdentifier(node)).inserted else { continue }
            result.append(node)
            let element: AnyObject = node
            if let children = element.accessibilityChildren?() {
                queue.append(contentsOf: children)
            }
            if let view = node as? NSView { queue.append(contentsOf: view.subviews) }
        }
        return result
    }
}
