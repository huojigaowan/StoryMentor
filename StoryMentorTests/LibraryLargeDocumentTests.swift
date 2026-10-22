import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct LibraryLargeDocumentTests {
    @Test func snapshotPreservesUTF16AndDoesNotFollowLaterEdits() {
        let original = "前言\n中文👨‍👩‍👧‍👦e\u{301}é\r\n[[林舟]]\n结尾"
        let storage = NSTextStorage(string: original)
        let whole = NSRange(location: 0, length: storage.length)
        let part = (original as NSString).range(of: "中文👨‍👩‍👧‍👦e\u{301}é")
        let snapshot = LibraryTextEditor.snapshot(storage.mutableString, range: whole)
        let excerpt = LibraryTextEditor.snapshot(storage.mutableString, range: part)
        #expect(snapshot.isContiguousUTF8)
        #expect(Array(snapshot.utf16) == Array(original.utf16))
        #expect(Array(excerpt.utf16) == Array("中文👨‍👩‍👧‍👦e\u{301}é".utf16))
        #expect(LibraryTextEditor.snapshot(storage.mutableString,
                                          range: NSRange(location: storage.length, length: 0)).isEmpty)
        storage.replaceCharacters(in: whole, with: "修改后的正文")
        #expect(Array(snapshot.utf16) == Array(original.utf16))
    }

    @Test func largeBridgedSnapshotsCompareWithoutScalarWalking() {
        let storage = NSTextStorage(string: LibraryLongTextBenchmark.novel(characters: 1_500_000))
        let before = storage.string
        let location = storage.length - 100
        let replacement = storage.mutableString.character(at: location) == 0x5B57 ? "句" : "字"
        storage.replaceCharacters(in: NSRange(location: location, length: 1), with: replacement)
        let after = storage.string
        let id = UUID()
        let lhs = LibraryTextEditor.Segment(sheetID: id, text: before)
        let rhs = LibraryTextEditor.Segment(sheetID: id, text: after)
        let change = LibraryEditorSync.Change(text: before, origin: id, serial: 1)
        let next = LibraryEditorSync.Change(text: after, origin: id, serial: 2)
        let elapsed = ContinuousClock().measure {
            for _ in 0..<5 {
                #expect(lhs != rhs)
                #expect(change != next)
                #expect(lhs == lhs)
            }
        }
        // A deliberately broad budget detects the old repeated ~80 ms
        // foreign-string comparisons without depending on a frame deadline.
        #expect(elapsed < .milliseconds(200))
        let canonical = LibraryTextEditor.Segment(sheetID: id, text: "é")
        let decomposed = LibraryTextEditor.Segment(sheetID: id, text: "e\u{301}")
        #expect(canonical != decomposed, "Source offsets distinguish these UTF-16 sequences.")
    }


    private func checkScrolling(_ view: LibraryTextView) async throws {
        let scroll = try #require(view.enclosingScrollView)
        var longestScroll = Duration.zero
        for fraction: CGFloat in [0.1, 0.9, 0.3, 1, 0] {
            longestScroll = max(longestScroll, ContinuousClock().measure {
                let clip = scroll.contentView
                let room = max(0, view.bounds.height - clip.bounds.height)
                clip.scroll(to: NSPoint(x: 0, y: room * fraction))
                scroll.reflectScrolledClipView(clip)
                view.displayIfNeeded()
            })
            try await Task.sleep(for: .milliseconds(50))
        }
        print("LARGE distant scroll \(longestScroll)")
        #expect(longestScroll < .milliseconds(250))
        #expect(view.textLayoutManager != nil)
    }
}
