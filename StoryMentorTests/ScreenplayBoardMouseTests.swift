import AppKit
import Foundation
import Testing
@testable import StoryMentor

/// The 节拍板 page with real mouse events, as Final Draft's Beat Board and
/// Outline Editor take them: double-clicks on the board, cards dragged and
/// resized by their edges, bars moved and stretched along the outline.
@MainActor
@Suite(.serialized)
struct ScreenplayBoardMouseTests {
    private static func grid(_ value: Double) -> Double {
        (value / ScreenplayBeatBoardLayout.grid).rounded() * ScreenplayBeatBoardLayout.grid
    }

    @Test func doubleClickAnywhereEmptyOnTheBoardMakesACardOnTheGridThere() async throws {
        let page = try ScreenplayPageHarness(text: "她推开门。", mode: .plan, clickable: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        await page.waitFor { controller.boardViewport.height > 100 }
        let board = controller.boardViewport
        await page.doubleClick(planningPoint: CGPoint(x: board.minX + 310, y: board.maxY - 90))
        await page.settle(0.5)
        let first = try #require(controller.plan.beats.first)
        #expect(controller.plan.beats.count == 1)
        #expect(first.x == 320)
        #expect(first.y == Self.grid(board.height - 90))
        #expect(first.width == ScreenplayBeat.defaultWidth && first.height == ScreenplayBeat.defaultHeight)
        #expect(first.color == .none)
        #expect(controller.plan.slot(for: first.id) == nil)
        // A new card's title takes the typing.
        await page.waitFor { controller.activeTextBeatID == first.id }
        #expect(controller.activeTextBeatID == first.id)

        // While it does, another double-click elsewhere.
        await page.doubleClick(planningPoint: CGPoint(x: board.minX + 700, y: board.minY + 60))
        await page.settle(0.5)
        #expect(controller.plan.beats.count == 2)
        await page.doubleClick(planningPoint: CGPoint(x: board.minX + 900, y: board.minY + 300))
        await page.settle(0.5)
        #expect(controller.plan.beats.count == 3)
    }

    @Test func aClickPicksACardAndADoubleClickEditsItsWords() async throws {
        let page = try ScreenplayPageHarness(text: "她推开门。", mode: .plan, clickable: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        let card = controller.addBeat(at: CGPoint(x: 80, y: 80))
        controller.focusTitleBeatID = nil
        controller.selectedBeatID = nil
        await page.waitFor { controller.boardViewport.height > 100 }
        await page.settle(0.3)
        let board = controller.boardContentFrame
        let inside = CGPoint(x: board.minX + 80 + 120, y: board.minY + 80 + 60)
        await page.click(planningPoint: inside)
        await page.settle(0.4)
        #expect(controller.selectedBeatID == card)
        #expect(controller.activeTextBeatID == nil)
        // Its title, near the top.
        await page.doubleClick(planningPoint: CGPoint(x: board.minX + 80 + 60, y: board.minY + 80 + 14))
        await page.waitFor { controller.activeTextBeatID == card }
        #expect(controller.activeTextBeatID == card)
        #expect(controller.plan.beats.count == 1)
    }

    @Test func aCardsLeftEdgeResizesItAndTheRightEdgeStays() async throws {
        let page = try ScreenplayPageHarness(text: "她推开门。", mode: .plan, clickable: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        let card = controller.addBeat(at: CGPoint(x: 80, y: 80))
        controller.focusTitleBeatID = nil
        await page.waitFor { controller.boardViewport.height > 100 }
        await page.settle(0.3)
        let board = controller.boardContentFrame
        let edge = CGPoint(x: board.minX + 82, y: board.minY + 80 + 50)
        await page.drag(fromPlanning: edge, to: CGPoint(x: edge.x - 40, y: edge.y))
        await page.settle(0.4)
        let resized = try #require(controller.plan.beats.first { $0.id == card })
        #expect(resized.x == 40)
        #expect(resized.width == ScreenplayBeat.defaultWidth + 40)
        #expect(resized.y == 80 && resized.height == ScreenplayBeat.defaultHeight)
        controller.undo()
        #expect(controller.plan.beats.first { $0.id == card }?.boardFrame == CGRect(x: 80, y: 80, width: 240, height: 100))
    }

    @Test func aBarDraggedAlongTheOutlineMovesToThePageAndLaneUnderIt() async throws {
        let page = try ScreenplayPageHarness(text: "她推开门。", mode: .plan, clickable: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        let card = controller.addBeat(episode: 1, lane: "beats", start: 2)
        controller.editText(card, title: "第一幕")
        controller.flushTextEdits()
        controller.focusTitleBeatID = nil
        await page.waitFor { controller.outlineLaneFrames["beats"] != nil && controller.outlineLaneFrames["sequences"] != nil }
        await page.settle(0.3)
        let lane = try #require(controller.outlineLaneFrames["beats"])
        #expect(abs(lane.height - ScreenplayTimelineLayout.laneHeight) < 0.5)
        let perPage = ScreenplayTimelineLayout.defaultPointsPerPage
        // A quarter page into the half-page bar that starts on page 2.
        let grab = CGPoint(x: lane.minX + perPage * 1.25, y: lane.midY)
        await page.drag(fromPlanning: grab, to: CGPoint(x: grab.x + perPage * 1.5, y: grab.y + ScreenplayTimelineLayout.laneHeight))
        await page.settle(0.4)
        let slot = try #require(controller.plan.slot(for: card))
        #expect(slot.lane == "sequences")
        #expect(slot.start == 3.5)
        #expect(slot.length == ScreenplayTimelineSlot.defaultLength)
        #expect(slot.episode == 1)
    }

    @Test func draggingABarsRightEdgeSetsThePagesItCoversInEighths() async throws {
        let page = try ScreenplayPageHarness(text: "她推开门。", mode: .plan, clickable: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        let act = controller.addBeat(episode: 1, lane: "beats", start: 1)
        controller.editText(act, title: "第一幕")
        controller.flushTextEdits()
        controller.focusTitleBeatID = nil
        await page.waitFor { controller.outlineLaneFrames["beats"] != nil }
        await page.settle(0.3)
        let lane = try #require(controller.outlineLaneFrames["beats"])
        let perPage = ScreenplayTimelineLayout.defaultPointsPerPage
        let edge = CGPoint(x: lane.minX + perPage * ScreenplayTimelineSlot.defaultLength - 2, y: lane.midY)
        await page.drag(fromPlanning: edge, to: CGPoint(x: edge.x + perPage * 1.55, y: edge.y))
        await page.settle(0.4)
        #expect(controller.plan.slot(for: act)?.start == 1)
        #expect(controller.plan.slot(for: act)?.length == 2)
        #expect(controller.plan.pageRange(of: act) == "1–3")
        controller.undo()
        #expect(controller.plan.slot(for: act)?.length == ScreenplayTimelineSlot.defaultLength)
    }

    @Test func aBoardCardDroppedOnALaneStartsOnThePageUnderThePointer() async throws {
        let page = try ScreenplayPageHarness(text: "她推开门。", mode: .plan, clickable: true)
        defer { page.close() }
        await page.waitForPage()
        let controller = try #require(page.planning)
        let card = controller.addBeat(at: CGPoint(x: 96, y: 96))
        controller.editText(card, title: "相遇")
        controller.flushTextEdits()
        controller.focusTitleBeatID = nil
        await page.waitFor { controller.outlineLaneFrames["sequences"] != nil && controller.boardViewport.height > 100 }
        await page.settle(0.3)
        let target = try #require(controller.outlineLaneFrames["sequences"])
        let board = controller.boardContentFrame
        let perPage = ScreenplayTimelineLayout.defaultPointsPerPage
        // Anywhere on a card that is not being edited lifts it.
        let hold = CGPoint(x: board.minX + 80 + 120, y: board.minY + 80 + 60)
        await page.drag(fromPlanning: hold, to: CGPoint(x: target.minX + perPage * 2 + 20, y: target.midY), steps: 20)
        await page.settle(0.6)
        let slot = try #require(controller.plan.slot(for: card))
        #expect(slot.episode == 1)
        #expect(slot.lane == "sequences")
        #expect(slot.start == 3.125)
        #expect(slot.length == ScreenplayTimelineSlot.defaultLength)
        // It went to the outline, so it stays where it was on the board.
        let moved = controller.plan.beats.first { $0.id == card }
        #expect(moved?.x == 80 && moved?.y == 80)
        #expect(controller.plan.goalText(of: card, episode: 1) == "目标：3⅛ – 3⅝")
    }
}
