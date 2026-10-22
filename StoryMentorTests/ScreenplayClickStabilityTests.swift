import AppKit
import SwiftData
import Testing
@testable import StoryMentor

/// Clicking the paper must never move it. The real page (正文 and 并排) in a
/// window, real clicks on the text view, and a look at where the text sits
/// before and after.
///
/// What used to happen: a document that had never had production options read
/// them back as a brand-new default (new ids) every time, so the editor decided
/// "the options changed" on every SwiftUI update. A click publishes the caret,
/// SwiftUI updates the editor, and the editor restyled the whole episode and
/// threw away its layout. TextKit 2 laid the viewport out again from estimates,
/// and the text under the pointer ended up hundreds of points away.
@MainActor
@Suite(.serialized)
struct ScreenplayClickStabilityTests {
    @Test func aDocumentWithoutProductionOptionsReadsTheSameOnesEveryTime() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "选项稳定")
        container.mainContext.insert(project)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: container.mainContext)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: container.mainContext)
        #expect(state.productionOptionsData.isEmpty)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: container.mainContext,
                                              editor: FountainEditorController())
        #expect(session.productionOptions == session.productionOptions)
        #expect(session.productionOptions == ScreenplayProductionOptions.standard)

        // Saved options still come back as saved.
        var edited = session.productionOptions
        edited.tagsMode = true
        session.productionOptions = edited
        #expect(session.productionOptions == edited)
        #expect(session.productionOptions == session.productionOptions)
    }

    @Test func theEditorFindsNothingToRestyleWhenNothingChanged() async throws {
        let page = try ScreenplayPageHarness(text: Self.screenplay(scenes: 6), mode: .script)
        defer { page.close() }
        await page.waitForPage()
        let coordinator = try #require(page.editorCoordinator)
        #expect(!coordinator.configureStudio())
        #expect(!coordinator.configureStudio())
    }

    @Test(arguments: [ScreenplaySplitAxis.off, ScreenplaySplitAxis.vertical])
    func clickingAnywhereOnALongPaperLeavesTheTextWhereItWas(splitAxis: ScreenplaySplitAxis) async throws {
        let page = try ScreenplayPageHarness(text: Self.screenplay(scenes: 40), mode: .script, splitAxis: splitAxis)
        defer { page.close() }
        await page.waitForPage()
        let paper = try #require(page.paper)
        let scroll = try #require(page.scrollView)
        let edits = EditCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: NSTextStorage.didProcessEditingNotification, object: paper.textStorage, queue: nil) { _ in
            edits.count += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        for depth in [0.0, 2500.0, 9000.0] {
            await scrollGradually(to: depth, in: page)
            await page.settle(0.6)
            // The bottom of the window is where the jump used to be largest.
            for fraction in [0.5, 0.9, 0.1] {
                let before = TextAtPoint(page: page, fraction: fraction)
                let originBefore = scroll.contentView.bounds.origin.y
                edits.count = 0
                let visible = scroll.contentView.bounds
                page.click(paperPoint: NSPoint(x: paper.bounds.midX, y: visible.minY + visible.height * fraction))
                await page.settle(0.6)
                let label = "\(splitAxis.rawValue) depth \(Int(depth)) click at \(fraction)"
                #expect(edits.count == 0, "\(label): the click rewrote the text storage \(edits.count) times")
                #expect(abs(scroll.contentView.bounds.origin.y - originBefore) < 1, "\(label): the view scrolled")
                let after = before.whereItIsNow(in: page)
                #expect(after.startNow == before.start, "\(label): the point now shows other text (\(String(describing: before.start)) → \(String(describing: after.startNow)))")
                #expect(abs(after.moved) < 1, "\(label): the text moved \(Int(after.moved)) pt")
            }
        }
    }

    // MARK: Helpers

    /// A person wheel-scrolling down: many small steps, each one laid out.
    private func scrollGradually(to target: CGFloat, in page: ScreenplayPageHarness) async {
        guard let scroll = page.scrollView, let paper = page.paper else { return }
        let clip = scroll.contentView
        let goal = min(target, max(0, paper.bounds.height - clip.bounds.height))
        var y = clip.bounds.origin.y
        while abs(y - goal) > 0.5 {
            y = y < goal ? min(goal, y + 110) : max(goal, y - 110)
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
            paper.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    /// The text under a point of the screen, read without asking TextKit to lay anything out.
    private struct TextAtPoint {
        let start: Int?
        let frame: CGRect?
        let origin: CGFloat
        let screenY: CGFloat

        @MainActor init(page: ScreenplayPageHarness, fraction: CGFloat) {
            guard let paper = page.paper, let scroll = page.scrollView else {
                start = nil; frame = nil; origin = 0; screenY = 0
                return
            }
            let visible = scroll.contentView.bounds
            origin = visible.minY
            screenY = visible.height * fraction
            let point = NSPoint(x: paper.bounds.midX - paper.textContainerOrigin.x,
                                y: visible.minY + screenY - paper.textContainerOrigin.y)
            let fragment = paper.textLayoutManager?.textLayoutFragment(for: point)
            frame = fragment?.layoutFragmentFrame
            start = fragment.flatMap { ScreenplayTextLayoutGeometry.characterRange($0.rangeInElement, in: paper)?.location }
        }

        /// What is at the same screen point now, and how far the old text moved on screen.
        @MainActor func whereItIsNow(in page: ScreenplayPageHarness) -> (startNow: Int?, moved: CGFloat) {
            guard let paper = page.paper, let scroll = page.scrollView else { return (nil, .infinity) }
            let originNow = scroll.contentView.bounds.origin.y
            let point = NSPoint(x: paper.bounds.midX - paper.textContainerOrigin.x,
                                y: originNow + screenY - paper.textContainerOrigin.y)
            let fragmentNow = paper.textLayoutManager?.textLayoutFragment(for: point)
            let startNow = fragmentNow.flatMap { ScreenplayTextLayoutGeometry.characterRange($0.rangeInElement, in: paper)?.location }
            // Read last: this lookup may lay out.
            var moved = CGFloat.infinity
            if let start, let frame, let content = paper.textLayoutManager?.textContentManager,
               let location = content.location(content.documentRange.location, offsetBy: start),
               let old = paper.textLayoutManager?.textLayoutFragment(for: location) {
                moved = (old.layoutFragmentFrame.minY - originNow) - (frame.minY - origin)
            }
            return (startNow, moved)
        }
    }

    /// A long episode of the shape the author writes: headings, action, cues, dialogue.
    static func screenplay(scenes: Int) -> String {
        var parts: [String] = []
        for index in 1...scenes {
            parts.append("外景 渡船 夜 雨")
            parts.append("女人先跨上船板，船身一晃。年轻人跟上，脚下一滑，手按在她腰侧。她没躲，抽走渡票，塞进他湿外套内袋，手指停了一瞬。第\(index)场。")
            parts.append("女人\n票我收着。你人，我看看。")
            parts.append("年轻人\n看什么？")
            parts.append("女人\n看你会不会掉下去。")
            parts.append("船又一晃。年轻人抓住她手腕。她低头看那只手，没挣。")
            parts.append("年轻人\n（低声）\n她怎么知道货？")
            parts.append("女人\n一。")
            parts.append("武士没动。女人两指按住刀镡，替他推回去。")
        }
        return parts.joined(separator: "\n\n")
    }
}

private final class EditCounter: @unchecked Sendable {
    nonisolated(unsafe) var count = 0
}
