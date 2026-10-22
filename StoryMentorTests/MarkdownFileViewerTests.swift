import AppKit
import Foundation
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct MarkdownFileViewerTests {
    @Test func aFileOpenedFromTheFinderIsShownReadOnlyAndLeftAsItWas() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("投稿须知.md")
        let source = "# 投稿须知\n\n| 平台 | 要求 |\n| --- | --- |\n| 甲 | **双重思维模式** |\n"
        try Data(source.utf8).write(to: url)

        MarkdownFileWindows.open([url])
        let window = try #require(Self.windows(showing: url).first)
        defer { window.close() }
        #expect(window.title == "投稿须知.md")
        #expect(window.subtitle == "只读")
        try? await Task.sleep(for: .milliseconds(400))
        let view = try #require(Self.textView(in: window.contentView))
        #expect(!view.isEditable)
        #expect(view.string == source)

        // Opening it again reads it again, in the same window.
        let revised = source + "补充说明\n"
        try Data(revised.utf8).write(to: url)
        MarkdownFileWindows.open([url])
        #expect(Self.windows(showing: url).count == 1)
        try? await Task.sleep(for: .milliseconds(400))
        #expect(Self.textView(in: window.contentView)?.string == revised)
        window.close()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(try Data(contentsOf: url) == Data(revised.utf8))
    }

    @Test func olderChineseEncodingsAreReadAndOtherFilesRefused() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = "# 第一集\n\n她推开门。"
        let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let url = folder.appendingPathComponent("旧稿.md")
        try #require(text.data(using: gb18030)).write(to: url)
        #expect(try MarkdownFile(url: url).text == text)

        let image = folder.appendingPathComponent("封面.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: image)
        #expect(throws: WorkbenchError.self) { try MarkdownFile(url: image) }
    }

    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func windows(showing url: URL) -> [NSWindow] {
        NSApp.windows.filter { $0.representedURL == url.standardizedFileURL && $0.isVisible }
    }

    private static func textView(in view: NSView?) -> LibraryTextView? {
        guard let view else { return nil }
        if let found = view as? LibraryTextView { return found }
        for subview in view.subviews {
            if let found = textView(in: subview) { return found }
        }
        return nil
    }
}
