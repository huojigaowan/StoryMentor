import AppKit
import Foundation
import Testing
@testable import StoryMentor

/// Click an entry on the 资料 page, press Delete: the real page, a real key
/// event, and the monitor that decides who gets the key.
@MainActor
@Suite(.serialized)
struct ScreenplayMaterialKeyboardTests {
    @Test func deleteRemovesThePickedEntryOnTheMaterialPageAndCommandZReturnsIt() async throws {
        let page = try ScreenplayPageHarness(text: "她推开门。", mode: .board, withWorkshop: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        let first = try entry(controller, "沈清晏")
        let second = try entry(controller, "渡口")
        await page.settle(0.3)

        pick(first, in: controller, on: page)
        await page.settle(0.2)
        page.pressDelete()
        await page.settle(0.2)
        #expect(!controller.plan.beats.contains { $0.id == first }, "\(page.keyboardState)")
        #expect(controller.plan.beats.contains { $0.id == second })
        #expect(page.project.screenplayText == "她推开门。")

        page.pressCommandZ()
        await page.settle(0.2)
        #expect(controller.plan.beats.contains { $0.id == first })
    }

    @Test func aLockFromAnEarlierVersionIsRetiredByThePageAndDeleteWorks() async throws {
        let page = try ScreenplayPageHarness(text: "她推开门。", mode: .board, withWorkshop: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        let id = try entry(controller, "沈清晏")
        let cardID = try #require(controller.plan.beats.first { $0.id == id }?.workshopCardID)
        // What an older project carries: a lock the page has not seen yet.
        try #require(controller.workshop).lock(cardID)
        await page.settle(0.3)
        #expect(controller.workshop?.card(cardID)?.activeLockID == nil)
        #expect(!controller.isReadOnly(try #require(controller.plan.beats.first { $0.id == id })))
        pick(id, in: controller, on: page)
        await page.settle(0.2)
        page.pressDelete()
        await page.settle(0.2)
        #expect(!controller.plan.beats.contains { $0.id == id })
    }

    @Test func deleteDismissesThePickedSuggestion() async throws {
        let page = try ScreenplayPageHarness(text: "她推开门。", mode: .board, withWorkshop: true)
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
        #expect(saved.items[0].dismissed, "\(page.keyboardState)")
        #expect(!saved.items[1].dismissed)
        #expect(controller.selectedDigestID == nil)
        #expect(page.project.screenplayText == "她推开门。")
    }

    @Test func aCardPickedOnTheBoardIsNotDeletedFromTheMaterialPage() async throws {
        let page = try ScreenplayPageHarness(text: "她推开门。", mode: .board, withWorkshop: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        let id = try entry(controller, "沈清晏")
        let card = controller.addBeat()
        controller.focusTitleBeatID = nil
        pick(card, in: controller, on: page)
        await page.settle(0.3)
        page.pressDelete()
        await page.settle(0.2)
        #expect(controller.plan.beats.contains { $0.id == card }, "\(page.keyboardState)")

        // Same key, same page: an entry the list shows does go.
        pick(id, in: controller, on: page)
        await page.settle(0.3)
        page.pressDelete()
        await page.settle(0.2)
        #expect(!controller.plan.beats.contains { $0.id == id }, "\(page.keyboardState)")
        #expect(controller.plan.beats.contains { $0.id == card })
    }

    @Test func besideTheScriptTheKeyStillBelongsToTheScriptUntilAnEntryIsPicked() async throws {
        let page = try ScreenplayPageHarness(text: "你好世界", mode: .split, withWorkshop: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        let paper = try #require(page.paper)
        let id = try entry(controller, "沈清晏")
        await page.settle(0.3)

        // The writer is typing in the script: Delete edits the script.
        #expect(page.window.makeFirstResponder(paper))
        paper.setSelectedRange(NSRange(location: 4, length: 0))
        await page.settle(0.2)
        page.pressDelete()
        await page.settle(0.2)
        #expect(controller.plan.beats.contains { $0.id == id })
        #expect(paper.string == "你好世", "script after Delete: \(paper.string)")

        // Picking an entry hands the key to the list: the script stays as it is.
        pick(id, in: controller, on: page)
        await page.settle(0.3)
        page.pressDelete()
        await page.settle(0.2)
        #expect(!controller.plan.beats.contains { $0.id == id }, "\(page.keyboardState)")
        #expect(paper.string == "你好世")
    }

    @Test func besideTheScriptPickingASuggestionTakesTheKeyAwayFromTheScript() async throws {
        let page = try ScreenplayPageHarness(text: "你好世界", mode: .split, withWorkshop: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        let paper = try #require(page.paper)
        let digest = try saveDigest(for: page)
        controller.digests.load(projectID: page.project.id, store: try LockedBundleStore.project(page.project.id))
        #expect(page.window.makeFirstResponder(paper))
        paper.setSelectedRange(NSRange(location: 4, length: 0))
        await page.settle(0.3)

        pickSuggestion(digest.items[1].id, in: controller, on: page)
        await page.settle(0.3)
        page.pressDelete()
        await page.settle(0.2)
        let saved = try #require(controller.digests.digests(for: page.project.id).first)
        #expect(saved.items[1].dismissed, "\(page.keyboardState)")
        #expect(paper.string == "你好世界", "the script must not lose a character: \(paper.string)")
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
