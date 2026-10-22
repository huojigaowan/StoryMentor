import AppKit
import Testing
@testable import StoryMentor

/// 打字机：打字时打字位置保持在约三分之一处，光标移动不滚动；标记选项与 Final Draft 的菜单一致。
@MainActor
@Suite(.serialized)
struct ScreenplayTypewriterTests {
    @Test func theTypingSpotSitsAboutAThirdDownTheVisibleArea() {
        // 光标中线在 900、可见高度 600：滚动到 700，光标正好落在可见区域三分之一处。
        #expect(ScreenplayTypewriter.scrollOriginY(caretMidY: 900, visibleHeight: 600) == 700)
    }

    @Test func markChoicesMatchFinalDraftsTypewriterMenu() {
        #expect(ScreenplayTypewriterMark.allCases.map(\.title) == ["框", "线", "无"])
        #expect(ScreenplayTypewriterMark(rawValue: "line") == .line)
    }

    @Test(arguments: [false, true])
    func livePageKeepsTheEditedRowOnScreen(typewriter: Bool) async throws {
        let prefix = String(repeating: "她站在账房外，手扶廊柱。\n\n沈清晏\n（低声）\n回来了。\n\n", count: 20)
        let page = try ScreenplayPageHarness(text: prefix + "每天我都在这里等待消息。" + "\n\n她望向门外。",
                                             mode: .script, typewriter: typewriter)
        defer { page.close() }
        await page.waitForPage()
        await page.settle(1)
        let paper = try #require(page.paper)
        let scroll = try #require(page.scrollView)
        let offset = prefix.utf16.count + 6
        paper.setSelectedRange(NSRange(location: offset, length: 0))
        paper.scrollRangeToVisible(paper.selectedRange())
        await page.settle(0.4)
        func screenY() throws -> CGFloat {
            let row = try #require(ScreenplayTextLayoutGeometry.line(atUTF16: paper.selectedRange().location, in: paper))
            return row.rect.minY + paper.textContainerOrigin.y - scroll.contentView.bounds.minY
        }
        let before = try screenY()
        for word in ["测试", "文字", "提交"] {
            paper.setMarkedText("ceshi", selectedRange: NSRange(location: 5, length: 0),
                                replacementRange: NSRange(location: NSNotFound, length: 0))
            await page.settle(0.1)
            #expect(abs(try screenY() - before) < 2, "Pinyin composition moved the row")
            paper.insertText(word, replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(abs(try screenY() - before) < 2, "Chinese commit moved the row")
            await page.settle(0.7)
            #expect(abs(try screenY() - before) < 2, "SwiftUI/save moved the row")
            paper.deleteBackward(nil)
            await page.settle(0.3)
            #expect(abs(try screenY() - before) < 2, "Backspace moved the row")
        }
    }

}
