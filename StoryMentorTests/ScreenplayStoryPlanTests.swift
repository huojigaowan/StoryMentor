import Foundation
import CoreGraphics
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct ScreenplayStoryPlanTests {
    @Test func aiBoardContextKeepsTheTimelineAndTemplatesButNeverBoardIdeas() throws {
        let projectID = UUID()
        defer { if let root = try? LockedBundleStore.project(projectID).root { try? FileManager.default.removeItem(at: root) } }
        var plan = ScreenplayStoryPlan()
        let idea = ScreenplayBeat(title: "灵感甲", body: "只是头脑风暴")
        let placed = ScreenplayBeat(title: "时间线卡片", body: "完整卡片正文", templateAreaRaw: WorkshopArea.characters.rawValue)
        let scheduled = ScreenplayBeat(title: "排进第三集的节拍", body: "已经决定的节拍")
        plan.beats = [idea, placed, scheduled]
        plan.place(placed.id, episode: 3, lane: "sequences", start: 2)
        plan.place(scheduled.id, episode: 3, lane: "beats")
        try SeriesStoryPlanStore.write(plan, projectID: projectID)
        let context = try PromptAssembler.beatBoardContext(store: LockedBundleStore.project(projectID))
        #expect(!context.text.contains("灵感甲"))
        #expect(!context.text.contains("只是头脑风暴"))
        #expect(context.text.contains("时间线卡片"))
        #expect(context.text.contains("已经决定的节拍"))
        #expect(context.text.contains("### 第3集"))
        #expect(context.text.contains("第3集 · 大纲 2 · 第2–2.5页"))
        #expect(context.text.contains("人物"))
        #expect(context.text.contains("身份事实："))
        #expect(context.text.contains("</完整节拍板>"))
        #expect(!context.fingerprint.isEmpty)
    }

    @Test func aiBoardContextUsesSuppliedRootAndRejectsCorruptBoard() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("board-context-\(UUID().uuidString)", isDirectory: true)
        let store = LockedBundleStore(root: root)
        defer { try? FileManager.default.removeItem(at: root) }
        try store.write("not-json", to: SeriesStoryPlanStore.path)
        #expect(throws: (any Error).self) { try PromptAssembler.beatBoardContext(store: store) }
    }

    @Test func legacyDocumentsGetAStableEmptyPlanAndKeepTheirSettings() throws {
        let data = Data(#"{"pageWidth":595,"headerLeft":"旧稿","targetScriptLength":90}"#.utf8)
        let a = try JSONDecoder().decode(ScreenplayDocumentOptions.self, from: data)
        let b = try JSONDecoder().decode(ScreenplayDocumentOptions.self, from: data)
        #expect(a.storyPlan == b.storyPlan)
        #expect(a.storyPlan.beats.isEmpty)
        #expect(a.storyPlan.timeline.isEmpty)
        #expect(a.pageWidth == 595)
        #expect(a.headerLeft == "旧稿")
        #expect(a.targetScriptLength == 90)
    }

    @Test func laneHeightsMigrateClampAndStayWithTheirLaneWhenReordered() throws {
        let legacy = Data(#"{"outlineLanes":[{"id":"beats","title":"主线","indent":0},{"id":"sequences","title":"支线","indent":1}]}"#.utf8)
        var plan = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: legacy)
        #expect(plan.lanes.map(\.height) == [40, 40])
        plan.resizeLane("beats", height: 94.4)
        plan.resizeLane("sequences", height: 61.6)
        plan.moveLane("beats", by: 1)
        #expect(plan.lanes.map(\.height) == [62, 94])
        #expect(plan.lane("beats")?.title == "主线")
        let reopened = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: JSONEncoder().encode(plan))
        #expect(reopened == plan)
        #expect(ScreenplayTimelineLayout.lanesHeight(plan.lanes) == 156)
        #expect(ScreenplayTimelineLayout.height(lanes: plan.lanes) == 215)
        plan.resizeLane("beats", height: -100)
        #expect(plan.lane("beats")?.height == ScreenplayOutlineLane.minimumHeight)
        plan.resizeLane("beats", height: .nan)
        #expect(plan.lane("beats")?.height == ScreenplayOutlineLane.defaultHeight)
        let oversized = Data(#"{"id":"big","title":"大纲","height":10000}"#.utf8)
        #expect(try JSONDecoder().decode(ScreenplayOutlineLane.self, from: oversized).height == ScreenplayOutlineLane.maximumHeight)
        let undersized = Data(#"{"id":"small","title":"大纲","height":-5}"#.utf8)
        #expect(try JSONDecoder().decode(ScreenplayOutlineLane.self, from: undersized).height == ScreenplayOutlineLane.minimumHeight)
        #expect(ScreenplayTimelineLayout.barHeight(laneHeight: ScreenplayOutlineLane.minimumHeight) >= 14)
        #expect(ScreenplayTimelineLayout.visibleHeight(lanes: plan.lanes, maximum: 120) == 120)
    }

    @Test func resizingOneLaneSavesAcrossReopeningAndIsOneUndoStep() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "泳道高度")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)
        controller.resizeLane("beats", height: 96)
        controller.resizeLane("sequences", height: 64)
        #expect(controller.plan.lanes.map(\.height) == [96, 64])
        #expect(controller.undoStack.count == 2)
        controller.undo()
        #expect(controller.plan.lanes.map(\.height) == [96, 40])
        controller.redo()
        let reopened = ScreenplayPlanningController(session: session)
        #expect(reopened.plan.lanes.map(\.height) == [96, 64])
        let card = UUID()
        reopened.timelineViewport = CGRect(x: 90, y: 0, width: 900, height: 100)
        // The second lane is partly outside the vertical scroll viewport.
        reopened.outlineLaneFrames = ["beats": CGRect(x: -100, y: -26, width: 12_000, height: 96),
                                      "sequences": CGRect(x: -100, y: 70, width: 12_000, height: 64)]
        #expect(reopened.timelineTarget(for: card, at: CGPoint(x: 250, y: 69))?.lane == "beats")
        #expect(reopened.timelineTarget(for: card, at: CGPoint(x: 250, y: 70))?.lane == "sequences")
        #expect(reopened.timelineTarget(for: card, at: CGPoint(x: 250, y: 99))?.start == 3.875)
        #expect(reopened.timelineTarget(for: card, at: CGPoint(x: 250, y: 115)) == nil)
        #expect(reopened.timelineTarget(for: card, at: CGPoint(x: 50, y: 70)) == nil)
    }

    @Test func planningRoundTripsInsideVersionMetadataWithoutLosingIDsOrChinese() throws {
        var options = ScreenplayDocumentOptions()
        let first = ScreenplayBeat(title: "她发现信", body: "未寄出。\n邮戳是昨天。", color: .pink, x: 264, y: 408)
        let second = ScreenplayBeat(title: "父亲回避")
        options.storyPlan.beats = [first, second]
        options.storyPlan.place(first.id, episode: 12, lane: "sequences", start: 4.5)
        options.storyPlan.connect(first.id, to: second.id)
        let revision = ScreenplayRevision(title: "节拍版", fountainText: "保留原稿", documentOptionsData: try JSONEncoder().encode(options))
        let reopened = try JSONDecoder().decode(ScreenplayRevision.self, from: JSONEncoder().encode(revision))
        let restored = try JSONDecoder().decode(ScreenplayDocumentOptions.self, from: #require(reopened.documentOptionsData))
        #expect(restored.storyPlan == options.storyPlan)
        #expect(restored.storyPlan.slot(for: first.id)?.episode == 12)
        #expect(restored.storyPlan.slot(for: first.id)?.lane == "sequences")
        #expect(restored.storyPlan.slot(for: first.id)?.start == 4.5)
        #expect(reopened.fountainText == "保留原稿")
    }

    @Test func aCardHasOnePlaceOnTheTimelineAndEpisodesAreClamped() {
        var plan = ScreenplayStoryPlan()
        let beat = ScreenplayBeat()
        plan.beats = [beat]
        plan.place(beat.id, episode: -10, lane: "beats")
        #expect(plan.timeline.count == 1)
        #expect(plan.timeline[0].episode == 1)
        let slotID = plan.timeline[0].id
        plan.place(beat.id, episode: 7, lane: "sequences")
        #expect(plan.timeline.count == 1)
        #expect(plan.timeline[0].id == slotID)
        #expect(plan.timeline[0].episode == 7)
        #expect(plan.timeline[0].lane == "sequences")
        plan.place(UUID(), episode: 3, lane: "beats")
        #expect(plan.timeline.count == 1)
        // A lane that is not on the outline takes nothing.
        plan.place(beat.id, episode: 3, lane: "nowhere")
        #expect(plan.timeline[0].episode == 7)
        plan.place(beat.id, episode: 5_000, lane: "beats")
        #expect(plan.timeline[0].episode == ScreenplayStoryPlan.maximumEpisode)
    }

    @Test func unplacingKeepsTheCardAndRemovingACardCleansItsSlotAndConnections() {
        var plan = ScreenplayStoryPlan()
        let a = ScreenplayBeat(title: "A"), b = ScreenplayBeat(title: "B")
        plan.beats = [a, b]
        plan.connect(a.id, to: a.id)
        plan.connect(a.id, to: UUID())
        #expect(plan.connections.isEmpty)
        plan.connect(a.id, to: b.id)
        plan.connect(a.id, to: b.id)
        #expect(plan.connections.count == 1)
        plan.place(a.id, episode: 1, lane: "beats")
        plan.unplace(a.id)
        #expect(plan.beats.count == 2)
        #expect(plan.timeline.isEmpty)
        #expect(plan.connections.count == 1)
        plan.place(b.id, episode: 2, lane: "beats")
        plan.removeBeat(b.id)
        #expect(plan.beats.map(\.id) == [a.id])
        #expect(plan.connections.isEmpty)
        #expect(plan.timeline.isEmpty)
    }

    @Test func aLaneRunsByStartPageAndACardDroppedWithoutOneGoesAfterTheLast() {
        var plan = ScreenplayStoryPlan()
        let one = ScreenplayBeat(title: "一"), two = ScreenplayBeat(title: "二"), three = ScreenplayBeat(title: "三")
        let scene = ScreenplayBeat(title: "码头")
        plan.beats = [one, two, three, scene]
        plan.place(one.id, episode: 2, lane: "beats")
        plan.place(two.id, episode: 2, lane: "beats")
        plan.place(three.id, episode: 2, lane: "beats")
        plan.place(scene.id, episode: 2, lane: "sequences")
        // Half a page each, end to end.
        #expect(plan.slots(episode: 2, lane: "beats").map(\.beatID) == [one.id, two.id, three.id])
        #expect(plan.slots(episode: 2, lane: "beats").map(\.start) == [1, 1.5, 2])
        // Where it is dropped is where it starts, in eighths of a page, never before page 1.
        plan.place(three.id, episode: 2, lane: "beats", start: 1.3)
        #expect(plan.slots(episode: 2, lane: "beats").map(\.beatID) == [one.id, three.id, two.id])
        #expect(plan.slot(for: three.id)?.start == 1.25)
        plan.place(three.id, episode: 2, lane: "beats", start: -3)
        #expect(plan.slot(for: three.id)?.start == 1)
        plan.place(three.id, episode: 2, lane: "beats", start: 7.3)
        #expect(plan.slot(for: three.id)?.start == 7.25)
        #expect(plan.slots(episode: 2, lane: "beats").map(\.beatID) == [one.id, two.id, three.id])
        plan.place(two.id, episode: 3, lane: "beats")
        #expect(plan.slots(episode: 2, lane: "beats").map(\.beatID) == [one.id, three.id])
        #expect(plan.slots(episode: 2, lane: "beats").map(\.order) == [0, 1])
        #expect(plan.slots(episode: 3, lane: "beats").map(\.beatID) == [two.id])
        #expect(plan.slots(episode: 2, lane: "sequences").map(\.beatID) == [scene.id])
        #expect(plan.lastPlannedEpisode == 3)
        #expect(plan.lastPage(episode: 2) == 7.75)
        #expect(plan.lastPage(episode: 9) == 1)
    }

    @Test func lanesAreAddedNamedSetInAndMovedAsInFinalDraft() throws {
        var plan = ScreenplayStoryPlan()
        #expect(plan.lanes.map(\.title) == ["大纲 1", "大纲 2"])
        #expect(plan.lanes.map(\.indent) == [0, 1])
        let card = ScreenplayBeat(title: "相遇")
        plan.beats = [card]
        // A new lane goes under the one it was added from, set in as far.
        let added = plan.addLane(after: "sequences")
        let third = try #require(added)
        #expect(plan.lanes.map(\.title) == ["大纲 1", "大纲 2", "大纲 3"])
        #expect(plan.lane(third)?.indent == 1)
        #expect(plan.canIndent(third))
        plan.indentLane(third, by: 1)
        #expect(plan.lane(third)?.indent == 2)
        // No deeper than one past the lane above.
        #expect(!plan.canIndent(third))
        plan.indentLane(third, by: 1)
        #expect(plan.lane(third)?.indent == 2)
        #expect(!plan.canIndent("beats"))
        #expect(!plan.canOutdent("beats"))
        plan.indentLane(third, by: -1)
        #expect(plan.lane(third)?.indent == 1)
        plan.renameLane(third, to: "  场景  ")
        #expect(plan.laneTitle(third) == "场景")
        plan.renameLane(third, to: "   ")
        #expect(plan.laneTitle(third) == "场景")
        // Moved to the top it is not set in.
        plan.moveLane(third, by: -1)
        plan.moveLane(third, by: -1)
        #expect(plan.lanes.map(\.id) == [third, "beats", "sequences"])
        #expect(plan.lanes[0].indent == 0)
        plan.moveLane(third, by: -1)
        #expect(plan.lanes[0].id == third)
        // Removing a lane takes its cards off the outline; they stay on the board.
        plan.place(card.id, episode: 1, lane: third)
        plan.removeLane(third)
        #expect(plan.lane(third) == nil)
        #expect(plan.slot(for: card.id) == nil)
        #expect(plan.beats.count == 1)
        plan.removeLane("beats")
        plan.removeLane("sequences")
        #expect(plan.lanes.map(\.id) == ["sequences"])
        while plan.addLane(after: plan.lanes[plan.lanes.count - 1].id) != nil {}
        #expect(plan.lanes.count == ScreenplayOutlineLane.maximumCount)
        #expect(Set(plan.lanes.map(\.title)).count == plan.lanes.count)
        let reopened = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: JSONEncoder().encode(plan))
        #expect(reopened == plan)
    }

    @Test func theOldPageTimelineBecomesUnassignedCardsThatNoEpisodeIsGiven() throws {
        let premise = UUID(), idea = UUID(), synopsis = UUID(), laneA = UUID(), laneB = UUID()
        let json = """
        {"beats":[{"id":"\(premise)","title":"故事前提 1","body":"前提","templateAreaRaw":"premise"},
                  {"id":"\(idea)","title":"灵感","body":"自由"},
                  {"id":"\(synopsis)","title":"全剧梗概 1","body":"梗概"}],
         "lanes":[{"id":"\(laneA)","title":"第一时间线"},{"id":"\(laneB)","title":"第二时间线"}],
         "placements":[{"id":"\(UUID())","beatID":"\(synopsis)","laneID":"\(laneB)","startPage":7,"length":10.125},
                       {"id":"\(UUID())","beatID":"\(premise)","laneID":"\(laneA)","startPage":1,"length":6},
                       {"id":"\(UUID())","beatID":"\(idea)","laneID":"\(laneA)","startPage":7,"length":1},
                       {"id":"\(UUID())","beatID":"\(UUID())","laneID":"\(laneA)","startPage":2,"length":1}],
         "connections":[],"targetPages":90,"snapsToGrid":false}
        """
        let plan = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: Data(json.utf8))
        #expect(plan.beats.count == 3)
        #expect(!plan.snapsToGrid)
        // Pages say nothing about episodes: the cards wait under 未定集 in their old order.
        #expect(plan.slots(episode: nil, lane: "beats").map(\.beatID) == [premise, idea, synopsis])
        #expect(plan.slots(episode: nil, lane: "beats").map(\.start) == [1, 2, 3])
        #expect(plan.timeline.allSatisfy { $0.episode == nil })
        #expect(plan.episodePlan(1) == nil)
        #expect(plan.generationBrief(episode: 1).isEmpty)
        let encoded = try JSONEncoder().encode(plan)
        #expect(try JSONDecoder().decode(ScreenplayStoryPlan.self, from: encoded) == plan)
        let text = String(decoding: encoded, as: UTF8.self)
        #expect(!text.contains("placements"))
        #expect(!text.contains(#""lanes""#))
        var moved = plan
        moved.place(idea, episode: 2, lane: "beats")
        #expect(moved.slots(episode: nil, lane: "beats").map(\.beatID) == [premise, synopsis])
        #expect(moved.episodePlan(2)?.cards.map(\.title) == ["灵感"])
    }

    @Test func fdxExportAndReimportPreservesTheBoardInAppMetadata() throws {
        var options = ScreenplayDocumentOptions()
        let beat = ScreenplayBeat(title: "旧信曝光", color: .teal)
        options.storyPlan.beats = [beat]
        options.storyPlan.place(beat.id, episode: 6, lane: "sequences", start: 3.125)
        let xml = FinalDraftXMLExporter.xml(title: "测试", screenplayText: "内. 书房 - 日\n\n她打开信。", options: options)
        let imported = try FinalDraftXMLImporter.parse(xml: xml)
        #expect(imported.documentOptions.storyPlan == options.storyPlan)
        #expect(imported.fountainText.contains("她打开信。"))
    }

    @Test func checkpointsCaptureBoardOnlyChangesWithUnchangedScript() throws {
        let state = ScreenplayWorkspaceState(projectID: UUID())
        defer {
            if let root = try? ScreenplayVersionStore.root(for: state.projectID) { try? FileManager.default.removeItem(at: root) }
        }
        var options = ScreenplayDocumentOptions()
        options.storyPlan.beats = [ScreenplayBeat(title: "原节拍")]
        state.documentOptionsData = try JSONEncoder().encode(options)
        #expect(state.addRevision(title: "规划一", fountainText: "正文保持原样"))
        let old = try #require(state.revisions.first)
        options.storyPlan.beats[0].title = "改过的节拍"
        state.documentOptionsData = try JSONEncoder().encode(options)
        #expect(state.addRevision(title: "规划二", fountainText: "正文保持原样"))
        let new = try #require(state.revisions.first)
        #expect(new.contentHash != old.contentHash)
        let restored = try JSONDecoder().decode(ScreenplayDocumentOptions.self, from: #require(old.documentOptionsData))
        #expect(restored.storyPlan.beats.first?.title == "原节拍")
    }

    @Test func episodesAreIsolatedAndUndoDoesNotOverwriteUnrelatedOptions() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "规划隔离")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        let first = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)
        let beatID = controller.addBeat()
        #expect(controller.editingBeat == nil)
        #expect(controller.focusTitleBeatID == beatID)
        var options = session.documentOptions
        options.headerLeft = "不应被撤销覆盖"
        session.documentOptions = options
        controller.undo()
        #expect(controller.plan.beats.isEmpty)
        #expect(session.documentOptions.headerLeft == "不应被撤销覆盖")
        controller.redo()
        #expect(controller.plan.beats.first?.id == beatID)
        let second = StoryEpisodeStore.createEpisode(project: project, title: "第2集", in: context)
        _ = try StoryEpisodeStore.activate(episodeID: second.id, project: project, in: context)
        let otherState = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let other = ScreenplayPlanningController(session: ScreenplayStudioSession(project: project, workspace: otherState,
            modelContext: context, editor: FountainEditorController()))
        #expect(other.plan.beats.first?.id == beatID)
        controller.deleteBeat(beatID) // A stale episode surface cannot mutate the series plan.
        #expect(controller.plan.beats.count == 1)
        #expect(other.plan.beats.count == 1)
        _ = try StoryEpisodeStore.activate(episodeID: first.id, project: project, in: context)
        let reopened = ScreenplayPlanningController(session: session)
        #expect(reopened.plan.beats.first?.id == beatID)
        #expect(reopened.session.documentOptions.headerLeft == "不应被撤销覆盖")
    }

    @Test func inlineTypingFlushesIntoTheDocumentAndUndoesAsOneEditingGroup() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "直接编辑")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)
        let id = controller.addBeat()
        controller.editText(id, title: "旧信")
        controller.editText(id, title: "旧信曝光", body: "她打开信。\n父亲阻拦。")
        #expect(controller.plan.beats.first?.title == "旧信曝光")
        #expect(controller.editingBeat == nil)
        controller.flushTextEdits()
        let reopened = ScreenplayPlanningController(session: session)
        #expect(reopened.plan.beats.first?.title == "旧信曝光")
        #expect(reopened.plan.beats.first?.body == "她打开信。\n父亲阻拦。")
        controller.undo()
        #expect(controller.plan.beats.count == 1)
        #expect(controller.plan.beats.first?.title == "")
        #expect(controller.plan.beats.first?.body == "")
        controller.redo()
        #expect(controller.plan.beats.first?.title == "旧信曝光")
        // The outline is the open episode's; its lanes are where the view drew them.
        controller.timelineViewport = CGRect(x: 100, y: 50, width: 500, height: 126)
        controller.outlineLaneFrames = ["beats": CGRect(x: -100, y: 50, width: 12_000, height: 15),
                                        "sequences": CGRect(x: -100, y: 65, width: 12_000, height: 15)]
        controller.outlinePointsPerPage = 120
        controller.updateTimelineDrop(id, at: CGPoint(x: 250, y: 70))
        #expect(controller.timelineDropTarget == ScreenplayTimelineDropTarget(lane: "sequences", start: 3.875,
                                                                               length: ScreenplayTimelineSlot.defaultLength))
        #expect(controller.dropOnTimeline(id))
        #expect(controller.timelineDropTarget == nil)
        #expect(controller.plan.slot(for: id)?.episode == controller.outlineEpisode)
        #expect(controller.plan.slot(for: id)?.lane == "sequences")
        #expect(controller.plan.slot(for: id)?.start == 3.875)
        // Held a quarter page into its bar, it keeps that grip as it moves.
        #expect(controller.grabPages(id, at: CGPoint(x: -100 + 120 * 3.125, y: 70)) == 0.25)
        controller.updateTimelineDrop(id, at: CGPoint(x: 400, y: 55), grab: 0.25)
        #expect(controller.timelineDropTarget?.lane == "beats")
        #expect(controller.timelineDropTarget?.start == 4.875)
        // Outside the visible outline nothing is scheduled.
        controller.updateTimelineDrop(id, at: CGPoint(x: 50, y: 70))
        #expect(controller.timelineDropTarget == nil)
        #expect(!controller.dropOnTimeline(id))
        #expect(controller.plan.slot(for: id)?.lane == "sequences")
    }

    @Test func boardDragMapsIntoThePlanningSpaceFromTheTopLeadingScaleAnchor() {
        let point = ScreenplayPlanningController.planningPoint(
            forBoardLocation: CGPoint(x: 100, y: 40),
            boardFrame: CGRect(x: 12, y: 80, width: 400, height: 300),
            zoom: 1.5)
        #expect(point.x == 162)
        #expect(point.y == 140)
        let identity = ScreenplayPlanningController.planningPoint(
            forBoardLocation: CGPoint(x: 10, y: 20),
            boardFrame: CGRect(x: 5, y: 6, width: 1, height: 1),
            zoom: 0)
        #expect(identity.x == 15)
        #expect(identity.y == 26)
    }

    @MainActor
    @Test func aCardMadeOnALaneIsOneUndoStepAndTheBoardSnapsToItsGrid() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "落点")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)
        let a = controller.addBeat(episode: 2, lane: "beats")
        let b = controller.addBeat(episode: 2, lane: "beats", start: 4)
        let c = controller.addBeat(episode: 2, lane: "beats")
        #expect(controller.plan.slots(episode: 2, lane: "beats").map(\.beatID) == [a, b, c])
        #expect(controller.plan.slots(episode: 2, lane: "beats").map(\.start) == [1, 4, 4.5])
        controller.undo()
        #expect(controller.plan.slots(episode: 2, lane: "beats").map(\.beatID) == [a, b])
        #expect(controller.plan.beats.count == 2)
        controller.redo()
        // Changing where a bar starts and ends is one step too.
        controller.resizeOnTimeline(b, start: 3.3, length: 1.06)
        #expect(controller.plan.pageRange(of: b) == "3.25–4.25")
        controller.undo()
        #expect(controller.plan.pageRange(of: b) == "4–4.5")

        // The board: a new card's corner and a move go to the 40-point grid.
        let card = controller.addBeat(at: CGPoint(x: 61, y: 99))
        #expect(controller.plan.beats.first { $0.id == card }?.boardFrame.origin == CGPoint(x: 80, y: 80))
        controller.moveBeat(card, to: CGPoint(x: 133, y: 18))
        #expect(controller.plan.beats.first { $0.id == card }?.boardFrame.origin == CGPoint(x: 120, y: 0))
        // Pulled by its left and top edges, the other two stay.
        controller.resizeBeat(card, to: CGRect(x: 75, y: -30, width: 285, height: 130))
        #expect(controller.plan.beats.first { $0.id == card }?.boardFrame == CGRect(x: 80, y: 0, width: 280, height: 100))
        controller.resizeBeat(card, to: CGRect(x: 80, y: 0, width: 20, height: 9_000))
        #expect(controller.plan.beats.first { $0.id == card }?.boardFrame
                == CGRect(x: 80, y: 0, width: ScreenplayBeat.minWidth, height: ScreenplayBeat.maxHeight))
        controller.change { $0.snapsToGrid = false }
        controller.moveBeat(card, to: CGPoint(x: 133, y: 18))
        #expect(controller.plan.beats.first { $0.id == card }?.boardFrame.origin == CGPoint(x: 133, y: 18))
        controller.alignToGrid(card)
        #expect(controller.plan.beats.first { $0.id == card }?.boardFrame.origin == CGPoint(x: 120, y: 0))
    }

    @Test func aCardOnTheOutlineCoversPagesAndKeepsThemWhereverItGoes() throws {
        var plan = ScreenplayStoryPlan()
        let act = ScreenplayBeat(title: "第一幕"), meet = ScreenplayBeat(title: "相遇"), quest = ScreenplayBeat(title: "上路")
        plan.beats = [act, meet, quest]
        plan.place(act.id, episode: 1, lane: "beats")
        plan.place(meet.id, episode: 1, lane: "sequences")
        plan.place(quest.id, episode: 1, lane: "sequences", start: 3)
        #expect(plan.slot(for: act.id)?.length == ScreenplayTimelineSlot.defaultLength)
        plan.resize(act.id, length: 6.1)
        plan.resize(meet.id, length: 2)
        // Eighths of a page, from wherever each starts.
        #expect(plan.slot(for: act.id)?.length == 6.125)
        #expect(plan.pageRange(of: act.id) == "1–7.125")
        #expect(plan.pageRange(of: meet.id) == "1–3")
        #expect(plan.pageRange(of: quest.id) == "3–3.5")
        plan.resize(quest.id, length: 0.3)
        #expect(plan.pageRange(of: quest.id) == "3–3.25")
        plan.resize(quest.id, length: -4)
        #expect(plan.slot(for: quest.id)?.length == ScreenplayTimelineSlot.step)
        plan.resize(quest.id, length: .infinity)
        #expect(plan.slot(for: quest.id)?.length == ScreenplayTimelineSlot.defaultLength)
        plan.resize(quest.id, start: -2, length: 1)
        #expect(plan.pageRange(of: quest.id) == "1–2")
        // Moved to another lane, episode or page, it keeps its length.
        plan.place(meet.id, episode: 4, lane: "beats")
        #expect(plan.slot(for: meet.id)?.length == 2)
        plan.place(meet.id, episode: 1, lane: "sequences", start: 2)
        #expect(plan.slots(episode: 1, lane: "sequences").map(\.beatID) == [quest.id, meet.id])
        #expect(plan.pageRange(of: meet.id) == "2–4")
        #expect(plan.pageRange(of: UUID()) == nil)
        let reopened = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: JSONEncoder().encode(plan))
        #expect(reopened == plan)
        // As Final Draft writes them at a card's corner.
        #expect(plan.goalText(of: act.id, episode: 1) == "目标：1 – 7⅛")
        #expect(plan.goalText(of: act.id, episode: 2) == "第1集：1 – 7⅛")
        #expect(plan.goalText(of: UUID(), episode: 1) == nil)
        #expect(ScreenplayTimelineSlot.pageFraction(4.5) == "4½")
        #expect(ScreenplayTimelineSlot.pageFraction(5.125) == "5⅛")
        #expect(ScreenplayTimelineSlot.pageFraction(0.75) == "¾")
        #expect(ScreenplayTimelineSlot.pageFraction(12) == "12")
        #expect(ScreenplayTimelineSlot.pageLabel(5.125) == "5.125")
        #expect(ScreenplayTimelineSlot.pageLabel(4.5) == "4.5")
    }

    @Test func cardsPlacedBeforeTheOutlineHadPagesAreLaidEndToEndInTheirLanes() throws {
        let beat = UUID(), next = UUID(), scene = UUID(), material = UUID()
        let json = """
        {"beats":[{"id":"\(beat)","title":"旧节拍"},{"id":"\(next)","title":"下一个","color":"pink"},
                  {"id":"\(scene)","title":"旧场景"},
                  {"id":"\(material)","title":"人物","templateAreaRaw":"characters"}],
         "timeline":[{"id":"\(UUID())","beatID":"\(next)","episode":2,"track":"beats","order":1,"length":0.25},
                     {"id":"\(UUID())","beatID":"\(beat)","episode":2,"track":"beats","order":0},
                     {"id":"\(UUID())","beatID":"\(scene)","episode":2,"track":"scenes","order":0,"length":9000}],
         "connections":[],"snapsToGrid":true}
        """
        let plan = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: Data(json.utf8))
        // The old 场景 row comes back as a third lane, set in under 大纲 2.
        #expect(plan.lanes.map(\.title) == ["大纲 1", "大纲 2", "大纲 3"])
        #expect(plan.lanes.map(\.indent) == [0, 1, 2])
        #expect(plan.slot(for: beat)?.lane == "beats")
        #expect(plan.slot(for: beat)?.length == 1)
        #expect(plan.pageRange(of: beat) == "1–2")
        #expect(plan.pageRange(of: next) == "2–2.25")
        #expect(plan.slot(for: scene)?.lane == "scenes")
        #expect(plan.slot(for: scene)?.length == ScreenplayTimelineSlot.maximumLength)
        // Board cards were blue by default; Final Draft's are grey. A colour
        // the author picked, and 资料, stay as they were.
        #expect(plan.beats.first { $0.id == beat }?.color == ScreenplayBeatColor.none)
        #expect(plan.beats.first { $0.id == next }?.color == .pink)
        #expect(plan.beats.first { $0.id == material }?.color == .blue)
        let text = String(decoding: try JSONEncoder().encode(plan), as: UTF8.self)
        #expect(text.contains(#""track":"beats""#))
        #expect(text.contains("outlineLanes"))
        // Read again, nothing changes: the migration ran once.
        var again = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: Data(text.utf8))
        #expect(again == plan)
        again.beats[0].color = .blue
        let blue = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: JSONEncoder().encode(again))
        #expect(blue.beats[0].color == .blue)
    }

    @Test func theOutlineRunsTheEpisodesTargetOrFurtherAndTheRulerKeepsItsNumbersApart() {
        // The target, the script or the last card, whichever goes furthest, and room past it.
        #expect(ScreenplayTimelineLayout.pages(target: 1, script: 0, lastCardEnd: 1) == 3)
        #expect(ScreenplayTimelineLayout.pages(target: 120, script: 3.2, lastCardEnd: 1) == 122)
        #expect(ScreenplayTimelineLayout.pages(target: 1, script: 3.2, lastCardEnd: 1) == 6)
        #expect(ScreenplayTimelineLayout.pages(target: 1, script: 0, lastCardEnd: 9.5) == 11)
        #expect(ScreenplayTimelineLayout.labelInterval(pointsPerPage: 120) == 1)
        #expect(ScreenplayTimelineLayout.labelInterval(pointsPerPage: 6) == 10)
        #expect(ScreenplayTimelineLayout.tickInterval(pointsPerPage: 120) == 0.125)
        #expect(ScreenplayTimelineLayout.gridInterval(pointsPerPage: 120) == 0.5)
        #expect(ScreenplayTimelineLayout.clampedPointsPerPage(10_000) == ScreenplayTimelineLayout.maximumPointsPerPage)
        #expect(ScreenplayTimelineLayout.clampedPointsPerPage(.nan) == ScreenplayTimelineLayout.defaultPointsPerPage)
        #expect(ScreenplayTimelineLayout.height(lanes: ScreenplayOutlineLane.standard)
                == 2 * ScreenplayOutlineLane.defaultHeight + ScreenplayTimelineLayout.rulerHeight
                    + ScreenplayTimelineLayout.scriptHeight + ScreenplayTimelineLayout.scrollerHeight)
    }

    @Test func theScriptRowShowsEachSceneAsLongAsItRuns() {
        let short = "内. 书房 - 日\n\n她打开信。"
        let long = "外. 码头 - 夜\n\n" + Array(repeating: "雨很大，船没有来，她一直站着。", count: 120).joined(separator: "\n\n")
        let scenes = ScreenplayOutlineScript.scenes(in: short + "\n\n" + long)
        #expect(scenes.map(\.hasHeading) == [true, true])
        #expect(scenes[0].heading.contains("书房"))
        #expect(scenes[1].pages > scenes[0].pages)
        #expect(scenes.allSatisfy { $0.pages > 0 })
        #expect(ScreenplayOutlineScript.scenes(in: "").isEmpty)
        let cache = ScreenplayOutlineScript()
        #expect(cache.scenes(episode: 1, text: short).count == 1)
        #expect(cache.scenes(episode: 1, text: short + "\n\n" + long).count == 2)
    }

    @Test func olderBeatFilesKeepTheOriginalCardSize() throws {
        let data = Data(#"{"title":"旧节拍","body":"","color":"pink","x":96,"y":120}"#.utf8)
        let beat = try JSONDecoder().decode(ScreenplayBeat.self, from: data)
        #expect(beat.width == ScreenplayBeat.defaultWidth)
        #expect(beat.height == ScreenplayBeat.legacyHeight)
        // A new card is the size Final Draft gives one.
        #expect(ScreenplayBeat().width == 240 && ScreenplayBeat().height == 100)
        #expect(beat.color == .pink)
        #expect(beat.x == 96)
        let grown = ScreenplayBeat(title: "大", width: 480, height: 360)
        let restored = try JSONDecoder().decode(ScreenplayBeat.self, from: JSONEncoder().encode(grown))
        #expect(restored.width == 480)
        #expect(restored.height == 360)
        #expect(restored.title == "大")
        let snapped = ScreenplayBeat.snappedSize(width: 10, height: 9_000, grid: 24)
        #expect(snapped.width == ScreenplayBeat.minWidth)
        #expect(snapped.height == ScreenplayBeat.maxHeight)
        let free = ScreenplayBeat.snappedSize(width: 200.4, height: 150.2, grid: 1)
        #expect(free.width == 200)
        #expect(free.height == 150)
    }

    @Test func generationBriefIsTheEpisodesOwnTimelineInOrderAndNothingFromTheBoard() throws {
        var plan = ScreenplayStoryPlan()
        let premise = ScreenplayBeat(title: "处境", body: "她要保住底片。", templateAreaRaw: WorkshopArea.premise.rawValue)
        let later = ScreenplayBeat(title: "后发生", body: "拔簪。", x: 40, y: 40)
        let earlier = ScreenplayBeat(title: "先发生", body: "对账。", x: 900, y: 40)
        let idea = ScreenplayBeat(title: "没排的灵感", body: "不该出现")
        plan.beats = [premise, later, earlier, idea]
        plan.place(later.id, episode: 1, lane: "beats", start: 3)
        plan.place(earlier.id, episode: 2, lane: "beats")
        let brief = plan.generationBrief(episode: 1)
        #expect(brief.contains("写第1集"))
        #expect(brief.contains("拔簪。"))
        #expect(brief.contains("不能改写已锁定的人设、事实或规则"))
        #expect(!brief.contains("没排的灵感"))
        #expect(!brief.contains("处境"))
        // Another episode's card is named only so it stays out of this one.
        let reserved = try #require(brief.range(of: "不要写进第1集")?.lowerBound)
        #expect(brief[reserved...].contains("第2集：先发生"))
        #expect(!brief.contains("对账。"))
        let second = plan.generationBrief(episode: 2)
        #expect(second.contains("对账。"))
        #expect(!second.contains("拔簪。"))
        #expect(brief.contains("## 大纲 1"))
        #expect(brief.contains("1. 后发生（第3–3.5页）"))
        // Left to right on the outline, whatever the board coordinates.
        plan.place(earlier.id, episode: 1, lane: "beats", start: 1)
        let reordered = plan.generationBrief(episode: 1)
        let earlierAt = try #require(reordered.range(of: "先发生")?.lowerBound)
        let laterAt = try #require(reordered.range(of: "后发生")?.lowerBound)
        #expect(earlierAt < laterAt)
        // A lane set in is the one above broken into parts, and the brief says so.
        let part = ScreenplayBeat(title: "细分", body: "")
        plan.beats.append(part)
        plan.place(part.id, episode: 1, lane: "sequences")
        #expect(plan.generationBrief(episode: 1).contains("##   大纲 2\n1. 细分（第1–1.5页）"))
        #expect(ScreenplayStoryPlan().generationBrief(episode: 1).isEmpty)
    }

    @MainActor
    @Test func reorderingEpisodesCarriesTheirTimelineCardsWithThem() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "重排")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        let first = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let second = StoryEpisodeStore.createEpisode(project: project, title: "", in: context)
        let third = StoryEpisodeStore.createEpisode(project: project, title: "", in: context)
        var plan = ScreenplayStoryPlan()
        let one = ScreenplayBeat(title: "第一集的节拍"), three = ScreenplayBeat(title: "第三集的场景")
        let planned = ScreenplayBeat(title: "还没写的第五集")
        plan.beats = [one, three, planned]
        plan.place(one.id, episode: 1, lane: "beats")
        plan.place(three.id, episode: 3, lane: "sequences", start: 2)
        plan.place(planned.id, episode: 5, lane: "beats")
        try SeriesStoryPlanStore.write(plan, projectID: project.id)
        try StoryEpisodeStore.reorder(third, to: 1, project: project)
        #expect([third.ordinal, first.ordinal, second.ordinal] as [Int] == [1, 2, 3])
        let saved = try #require(SeriesStoryPlanStore.read(projectID: project.id))
        #expect(saved.slot(for: three.id)?.episode == 1)
        #expect(saved.slot(for: three.id)?.lane == "sequences")
        #expect(saved.slot(for: three.id)?.start == 2)
        #expect(saved.slot(for: one.id)?.episode == 2)
        #expect(saved.slot(for: planned.id)?.episode == 5)
    }

    @MainActor
    @Test func beatOrderCanBeShiftedAndReorderedByBoardPosition() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "节拍编号排序")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)

        let a = controller.addBeat(at: CGPoint(x: 100, y: 100))
        let b = controller.addBeat(at: CGPoint(x: 100, y: 300))
        let c = controller.addBeat(at: CGPoint(x: 300, y: 200))

        #expect(controller.plan.beats.map(\.id) == [a, b, c])

        // Move b earlier by 1 (swap b and a)
        controller.moveBeatOrder(b, offset: -1)
        #expect(controller.plan.beats.map(\.id) == [b, a, c])

        // Move c to first position
        controller.moveBeatOrder(c, toIndex: 0)
        #expect(controller.plan.beats.map(\.id) == [c, b, a])

        // Undo restores previous order
        controller.undo()
        #expect(controller.plan.beats.map(\.id) == [b, a, c])

        // Reorder by board position (y first: a at y=100, c at y=200, b at y=300)
        controller.reorderBeatsByPosition()
        #expect(controller.plan.beats.map(\.id) == [a, c, b])

        // Reorder by board columns (x first: a at x=100, b at x=100, c at x=300)
        controller.reorderBeatsByColumns()
        #expect(controller.plan.beats.map(\.id) == [a, b, c])
    }
}
