import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// 资料 is cards on the 节拍板: no page of its own, a type on each card, the
/// table opened beside the board.
@MainActor
struct ScreenplayMaterialBoardTests {
    @Test func savedPagesOpenTheBoardForTheOldMaterialPage() {
        #expect(ScreenplayPlanningMode.allCases == [.script, .bagua])
        #expect(ScreenplayPlanningMode.stored(ScreenplayPlanningMode.legacyMaterialPage) == .bagua)
        #expect(ScreenplayPlanningMode.stored("节拍规划") == .bagua)
        #expect(ScreenplayPlanningMode.stored("剧本") == .script)
        #expect(ScreenplayPlanningMode.stored("并排") == .bagua)
        #expect(ScreenplayPlanningMode.stored("") == .script)
    }

    @Test func legacyCardTypesKeepTheirShelf() {
        for area in WorkshopArea.allCases where area != .manuscript {
            #expect(StoryMaterialGroup.allCases.contains(area.materialGroup))
        }
        for group in StoryMaterialGroup.allCases where group.pillar != nil {
            #expect(group.areas == [group.blankArea])
            #expect(group.areas.allSatisfy { $0.materialGroup == group })
        }
        #expect(WorkshopArea.location.materialGroup == .legacy)
    }

    @Test func materialsMoveBesideTheBoardOnceInAColumnPerGroup() throws {
        var plan = ScreenplayStoryPlan()
        let ideas = [ScreenplayBeat(title: "灵感", x: 40, y: 40), ScreenplayBeat(title: "反转", x: 320, y: 200)]
        let theme = ScreenplayBeat(title: "主题", x: 48, y: 48, templateAreaRaw: WorkshopArea.theme.rawValue)
        let people = (0..<9).map {
            ScreenplayBeat(title: "人物\($0)", x: 48, y: 48, templateAreaRaw: WorkshopArea.characters.rawValue)
        }
        let plot = ScreenplayBeat(title: "情节", x: 312, y: 48, height: 180, templateAreaRaw: WorkshopArea.structure.rawValue)
        let old = ScreenplayBeat(title: "账房", x: 48, y: 252, templateAreaRaw: WorkshopArea.location.rawValue)
        plan.beats = ideas + [old, theme] + people + [plot]

        let placed = plan.placingMaterialsOnBoard()
        #expect(placed.materialsOnBoard)
        func frame(_ id: UUID) throws -> CGRect { try #require(placed.beats.first { $0.id == id }).boardFrame }
        // The board's own cards stay where the author put them.
        #expect(try frame(ideas[0].id) == ideas[0].boardFrame)
        #expect(try frame(ideas[1].id) == ideas[1].boardFrame)
        // 主题, 人物 (eight to a column), 情节, then 待整理, left to right past the ideas.
        #expect(try frame(theme.id).origin == CGPoint(x: 640, y: 40))
        #expect(try frame(people[0].id).origin == CGPoint(x: 920, y: 40))
        #expect(try frame(people[1].id).origin == CGPoint(x: 920, y: 200))
        #expect(try frame(people[8].id).origin == CGPoint(x: 1200, y: 40))
        #expect(try frame(plot.id).origin == CGPoint(x: 1480, y: 40))
        #expect(try frame(plot.id).size == plot.boardFrame.size)
        #expect(try frame(old.id).origin == CGPoint(x: 1760, y: 40))
        let frames = placed.beats.map(\.boardFrame)
        for (index, a) in frames.enumerated() {
            for b in frames[(index + 1)...] { #expect(!a.intersects(b)) }
        }
        // Once: the author's later arrangement is never redone.
        var arranged = placed
        arranged.beats[2].x = 0
        #expect(arranged.placingMaterialsOnBoard() == arranged)
        let saved = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: JSONEncoder().encode(placed))
        #expect(saved.materialsOnBoard)
        let older = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: Data(#"{"beats":[]}"#.utf8))
        #expect(!older.materialsOnBoard)
    }

    @Test func aNewCardGoesWhereNoCardIs() {
        var plan = ScreenplayStoryPlan()
        #expect(plan.openSpot() == CGPoint(x: 40, y: 40))
        plan.beats = [ScreenplayBeat(x: 40, y: 40)]
        #expect(plan.openSpot() == CGPoint(x: 320, y: 40))
        plan.beats += [ScreenplayBeat(x: 320, y: 40), ScreenplayBeat(x: 600, y: 40), ScreenplayBeat(x: 880, y: 40)]
        let below = plan.openSpot()
        #expect(below.x == 40 && below.y >= 160)
        #expect(!plan.beats.contains { $0.boardFrame.intersects(CGRect(origin: below, size: CGSize(width: 240, height: 100))) })
        plan.beats = [ScreenplayBeat(x: 0, y: 0, width: 960, height: 720)]
        let spot = plan.openSpot()
        #expect(!plan.beats[0].boardFrame.intersects(CGRect(origin: spot, size: CGSize(width: 240, height: 100))))
    }

    @Test func materialCardsOpenBesideTheBoardAndStayOffTheOutline() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "资料卡片")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let workshop = try WorkshopSession(projectID: project.id, store: .project(project.id))
        let controller = ScreenplayPlanningController(session: session, workshop: workshop)

        let freeID = controller.addBeat()
        let blankID = try #require(controller.addTemplate(StoryMaterialGroup.characters.blankArea))
        let blank = try #require(controller.material(blankID))
        #expect(blank.body.isEmpty)
        #expect(blank.templateArea == .characters)
        #expect(controller.materialPanel == .entry(blankID))
        let free = try #require(controller.plan.beats.first { $0.id == freeID })
        #expect(!free.boardFrame.intersects(blank.boardFrame))
        #expect(controller.boardSelectionIDs == [blankID])
        let cardID = try #require(blank.workshopCardID)
        controller.editText(blankID, title: "沈清晏", body: "法医。不知道父亲还活着。")
        controller.flushTextEdits()
        #expect(workshop.card(cardID)?.draft == "法医。不知道父亲还活着。")

        // 资料 is read whole on every request: its card does not go onto an outline.
        controller.timelineViewport = CGRect(x: 0, y: 0, width: 1000, height: 200)
        controller.outlineLaneFrames = ["beats": CGRect(x: 0, y: 0, width: 1000, height: 40)]
        let onLane = CGPoint(x: 300, y: 20)
        #expect(controller.timelineTarget(for: freeID, at: onLane) != nil)
        #expect(controller.timelineTarget(for: blankID, at: onLane) == nil)

        controller.closeMaterialPanel()
        #expect(controller.materialPanel == nil)
        controller.editText(freeID, title: "渡口", body: "每晚只开一班船。")
        controller.flushTextEdits()
        let before = try #require(controller.plan.beats.first { $0.id == freeID })
        #expect(controller.addTemplate(.structure, replacing: freeID) == freeID)
        let converted = try #require(controller.material(freeID))
        #expect(converted.title == "渡口")
        #expect(converted.body == "每晚只开一班船。")
        #expect(converted.workshopCardID != nil)
        #expect(converted.boardFrame.origin == before.boardFrame.origin)
        #expect(converted.templateArea?.materialGroup == .plot)
        #expect(controller.materialPanel == .entry(freeID))

        controller.deleteBeat(freeID)
        #expect(controller.materialPanel == nil)
        #expect(controller.material(freeID) == nil)
    }
}
