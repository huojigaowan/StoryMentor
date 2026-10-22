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

    @Test func typingMovesTheTypingSpotButMovingTheCaretDoesNot() async throws {
        let page = try ScreenplayPageHarness(text: ScreenplayClickStabilityTests.screenplay(scenes: 12),
                                             mode: .script, typewriter: true)
        defer { page.close() }
        await page.waitForPage()
        let paper = try #require(page.paper)
        let scroll = try #require(page.scrollView)
        let middle = (paper.string as NSString).length / 2
        paper.setSelectedRange(NSRange(location: middle, length: 0))
        await page.settle(0.6)

        // 只移动光标，不打字：视图不滚动。
        let before = scroll.contentView.bounds.origin.y
        paper.setSelectedRange(NSRange(location: middle + 4, length: 0))
        await page.settle(0.6)
        #expect(abs(scroll.contentView.bounds.origin.y - before) < 1)

        // 打字：光标所在行落在可见区域约三分之一处。
        paper.insertText("字", replacementRange: paper.selectedRange())
        await page.settle(0.6)
        let caret = try #require(ScreenplayTextLayoutGeometry.caretRect(atUTF16: paper.selectedRange().location, in: paper))
        let visible = scroll.contentView.bounds
        let caretInView = caret.midY + paper.textContainerOrigin.y - visible.origin.y
        #expect(abs(caretInView - visible.height / 3) < 3)
    }
}
