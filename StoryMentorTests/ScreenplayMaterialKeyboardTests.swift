import AppKit
import Foundation
import Testing
@testable import StoryMentor

/// Pick a 正文整理 suggestion beside the 节拍板, press Delete: the real page,
/// a real key event, and the monitor that decides who gets the key.
@MainActor
@Suite(.serialized)
struct ScreenplayMaterialKeyboardTests {


    @Test func deleteDismissesThePickedSuggestion() async throws {
        let page = try ScreenplayPageHarness(text: "她推开门。", mode: .bagua, withWorkshop: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        let digest = try saveDigest(for: page)
        controller.digests.load(projectID: page.project.id, store: try LockedBundleStore.project(page.project.id))
        await page.settle(0.3)

        pickSuggestion(digest.items[0].id, in: controller, on: page)
        await page.settle(0.2)
        page.pressDelete()
        await page.settle(0.2)
        let saved = try #require(controller.digests.digests(for: page.project.id).first)
        #expect(saved.items[0].dismissed)
        #expect(!saved.items[1].dismissed)
        #expect(controller.selectedDigestID == nil)
        #expect(page.project.screenplayText == "她推开门。")
    }


    // MARK: Helpers

    /// A new entry of the author's own, with nothing left in a text field.
    private func entry(_ controller: ScreenplayPlanningController, _ title: String) throws -> UUID {
        let id = try #require(controller.addTemplate(StoryMaterialGroup.characters.blankArea))
        controller.focusTitleBeatID = nil
        controller.editText(id, title: title, body: "内容")
        controller.flushTextEdits()
        return id
    }

    /// What clicking its row does: the list takes the key, so no text view keeps it.
    private func pick(_ id: UUID, in controller: ScreenplayPlanningController, on page: ScreenplayPageHarness) {
        controller.focusTitleBeatID = nil
        controller.select(id)
        _ = page.window.makeFirstResponder(nil)
    }

    private func pickSuggestion(_ id: UUID, in controller: ScreenplayPlanningController, on page: ScreenplayPageHarness) {
        controller.claimKeyboard()
        controller.focusTitleBeatID = nil
        controller.selectedDigestID = id
        _ = page.window.makeFirstResponder(nil)
    }

    private func saveDigest(for page: ScreenplayPageHarness) throws -> StoryDigest {
        let digest = StoryDigest(id: page.project.currentDocumentID, episodeTitle: "", episodeOrdinal: 1, sourceHash: "h",
            provider: nil, model: nil,
            items: [StoryDigestItem(group: .characters, title: "年轻人", text: "背着货的人。", quote: nil),
                    StoryDigestItem(group: .characters, title: "武士", text: "刀不出鞘。", quote: nil)],
            conflicts: [])
        try StoryDigestStore.save(digest, store: try LockedBundleStore.project(page.project.id))
        return digest
    }
}
