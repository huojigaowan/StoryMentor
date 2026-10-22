import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// 进度 and the 作品框架: a frame read only from the author's own words,
/// every request carrying it first, progress in four parts that moves only
/// with the work, and one small next step. Canned and preview replies only:
/// no model is contacted.
@MainActor @Suite(.serialized)
struct ScreenplayFlowTests {
    // MARK: 作品框架

    @Test func theFrameIsReadFromTheAuthorsOwnWords() {
        #expect(WorkFrame.episodeCount(in: "一共40集，每集375–500字") == 40)
        #expect(WorkFrame.episodeCount(in: "全剧 24 集") == 24)
        #expect(WorkFrame.episodeCount(in: "第3集她回来了") == nil)
        let length = WorkFrame.length(in: "每集375-500字")
        #expect(length?.unit == .characters)
        #expect(length?.low == 375)
        #expect(length?.high == 500)
        #expect(WorkFrame.length(in: "每集 2 分钟")?.unit == .minutes)
        #expect(WorkFrame.length(in: "第3页写着") == nil)

        let read = WorkFrame.suggestion(from: [
            (title: "类型", text: "古代传奇人生，大男主，权谋\n一共40集，每集375-500字"),
            (title: "时代背景", text: "大雍王朝末年"),
            (title: "人物", text: "沈砚：想夺回家业")])
        #expect(read?.genre == "古代传奇人生，大男主，权谋")
        #expect(read?.world == "大雍王朝末年")
        #expect(read?.episodeCount == 40)
        #expect(read?.target == 375...500)
        // Nothing the cards say about the frame: nothing is suggested.
        #expect(WorkFrame.suggestion(from: [(title: "人物", text: "沈砚：想夺回家业")]) == nil)
    }

    @Test func theFrameSaysWhatItHoldsInAFewWords() throws {
        let frame = WorkFrame(genre: "古代传奇", episodeCount: 40, lengthMin: 500, lengthMax: 375)
        #expect(frame.target == 375...500)
        #expect(frame.lengthLabel == "375–500 字")
        #expect(frame.summary == "古代传奇 · 40 集 · 每集 375–500 字")
        #expect(frame.materialText == "类型与基调：古代传奇\n集数：40 集\n每集篇幅：375–500 字")
        #expect(WorkFrame(lengthMax: 90).target == 90...90)
        #expect(WorkFrame().isEmpty)
        #expect(!WorkFrame(episodeCount: 3).hasGenre)
        // A frame file written by another version still reads.
        let partial = try JSONDecoder().decode(WorkFrame.self, from: Data(#"{"genre":"悬疑","later":true}"#.utf8))
        #expect(partial.genre == "悬疑")
        #expect(partial.unit == .characters)
        #expect(partial.skipped.isEmpty)
    }

    @Test func everyRequestCarriesTheFrameFirst() throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        #expect(try StoryMaterialCatalog.current(store: store).allSatisfy { !$0.isWorkFrame })
        try WorkFrameStore.write(WorkFrame(genre: "古代传奇", episodeCount: 40), store: store)
        #expect(try WorkFrameStore.read(store: store)?.genre == "古代传奇")
        let materials = try StoryMaterialCatalog.current(store: store)
        #expect(materials.first?.isWorkFrame == true)
        #expect(materials.first?.text == "类型与基调：古代传奇\n集数：40 集")
        // A frame with nothing in it adds nothing.
        #expect(StoryMaterialCatalog.materials(plan: ScreenplayStoryPlan(), workshop: nil, frame: WorkFrame()).isEmpty)

        // A 资料 trial puts it first too, ahead of the tables.
        let frame = CreativeStoryMaterial(id: UUID(), group: .genre, kind: WorkFrame.title, title: WorkFrame.title,
                                          status: .current, text: "类型与基调：古代传奇")
        let theme = CreativeStoryMaterial(id: UUID(), group: .theme, kind: "主题", title: "主题",
                                          status: .current, text: "主题：谎言救不了人。")
        let request = MaterialWritingRequest(entryID: UUID(), area: .characters, title: "人物", text: "",
                                             scope: .init(kind: .draft), instruction: "", notes: [], conversation: [],
                                             currentProposal: nil, materials: [theme, frame], board: MaterialBoard())
        let input = try MaterialWritingService.prepare(request).input
        let json = try #require(try JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        let sent = try #require(json["storyMaterials"] as? [[String: Any]])
        #expect(sent.first?["kind"] as? String == WorkFrame.title)
    }

    @Test func theModelIsToldWhatItCannotKnow() {
        for task in [StoryAITask.creativeWriting, .materialWriting, .boardPushback, .boardLens] {
            #expect(task.instruction.contains("先认清自己的局限"))
        }
        let creative = StoryAITask.creativeWriting.instruction
        #expect(creative.contains("第一条「作品框架」"))
        #expect(creative.contains("不凭空编一场"))
        #expect(!creative.contains("非关键细节可暂拟"))
        #expect(StoryAITask.materialWriting.instruction.contains("找不到依据的栏目留空"))
        // A blank page has nothing to sharpen: its first line is the author's.
        #expect(CreativeQuickAction.available(in: .beginning).isEmpty)
        #expect(!CreativeQuickAction.available(in: .scene).isEmpty)
    }

    // MARK: 进度

    private static func table(_ pillar: StoryPillar, _ values: [String: String], title: String? = nil) -> ScreenplayBeat {
        var form = StoryForm()
        for (label, value) in values { form[label] = value }
        return ScreenplayBeat(title: title ?? pillar.title, body: form.render(as: pillar),
                              templateAreaRaw: pillar.area.rawValue)
    }

    @Test func theNextStepIsOneSmallThingAndSkippingMovesPastIt() {
        var frame = WorkFrame()
        var plan = ScreenplayStoryPlan()
        func next(_ place: ScreenplayFlow.Place = .board, episodes: [ScreenplayFlow.Episode] = [],
                  current: Int = 1) -> ScreenplayFlow.Step {
            ScreenplayFlow.snapshot(frame: frame, plan: plan, episodes: episodes, current: current, place: place).next
        }
        // Without the genre nothing comes first, on the board or the paper.
        #expect(next() == .frame)
        #expect(next(.paper) == .frame)
        frame = WorkFrame(genre: "古代传奇", episodeCount: 3, lengthMin: 375, lengthMax: 500)
        // On the board the 一句话 follows the frame; an empty one is not written.
        #expect(next() == .premise)
        plan.ensurePremise()
        #expect(next() == .premise)
        // No theme, hero or plot table to fill first: the outline follows the 一句话.
        plan.beats[0].body = "一个替死人写信的邮差，收到了写给自己的信。"
        #expect(next() == .outline(episode: 1))
        // An older table written, or its steps skipped in an older frame, changes nothing.
        plan.beats.append(Self.table(.theme, ["主题": "谎言救不了人"]))
        frame.skipped = ["theme", "hero", "obstacle"]
        #expect(next() == .outline(episode: 1))
        // Skipped, the 一句话 waits; the outline comes next.
        plan.beats[0].body = ""
        frame.skipped.append(ScreenplayFlow.Step.premise.key)
        #expect(next() == .outline(episode: 1))
        frame.skipped += [ScreenplayFlow.Step.outline(episode: 1).key]
        #expect(next() == .draft(episode: 1))
        // On the paper the step is the writing, whatever planning is left.
        frame.skipped = []
        #expect(next(.paper) == .draft(episode: 1))
        #expect(next(.paper, episodes: [.init(ordinal: 1, measure: 400)]) == .draft(episode: 2))
        #expect(next(.paper, episodes: [.init(ordinal: 1, measure: 400)], current: 3) == .draft(episode: 3))
        let all = (1...3).map { ScreenplayFlow.Episode(ordinal: $0, measure: 420) }
        #expect(next(.paper, episodes: all) == .finished)
        // The frame and the writing cannot be skipped; an outline can.
        #expect(!ScreenplayFlow.Step.frame.canSkip)
        #expect(!ScreenplayFlow.Step.draft(episode: 1).canSkip)
        #expect(ScreenplayFlow.Step.outline(episode: 2).canSkip)
        #expect(ScreenplayFlow.Step.premise.canSkip)
    }

    @Test func progressMovesOnlyWithTheWork() {
        var frame = WorkFrame(genre: "古代传奇", episodeCount: 2, lengthMin: 100)
        var plan = ScreenplayStoryPlan()
        func snapshot(_ episodes: [ScreenplayFlow.Episode] = []) -> ScreenplayFlow.Snapshot {
            ScreenplayFlow.snapshot(frame: frame, plan: plan, episodes: episodes, current: 1, place: .board)
        }
        // Four parts: the frame, the 一句话, the outlines, the 正文.
        #expect(ScreenplayFlow.weights == ["frame": 4, "premise": 4, "outline": 18, "draft": 74])
        let start = snapshot()
        #expect(start.stages.map(\.stage) == [.frame, .premise, .outline, .draft])
        #expect(start.fraction == 0.04)
        #expect(start.stages[1].detail == "还没写")
        plan.ensurePremise()
        plan.beats[0].body = "一个替死人写信的邮差，收到了写给自己的信。"
        #expect(snapshot().stages[1].isDone)
        #expect(snapshot().stages[1].detail == "一个替死人写信的邮差，收到了写给自己的信。")
        #expect(snapshot().fraction == 0.08)
        plan = ScreenplayStoryPlan()
        // An older 主题 table is no part of the work's progress.
        plan.beats = [Self.table(.theme, ["主题": "谎言救不了人"])]
        #expect(snapshot().fraction == start.fraction)
        let half = snapshot([.init(ordinal: 1, measure: 50)])
        #expect(half.fraction > start.fraction)
        #expect(half.measures[1] == 50)
        #expect(half.writtenEpisodes.isEmpty)
        let one = snapshot([.init(ordinal: 1, measure: 120)])
        #expect(one.writtenEpisodes == [1])
        #expect(one.stages.last?.detail == "1/2 集写够 · 共 120 / 200 字")
        // The same work always shows the same progress.
        #expect(snapshot([.init(ordinal: 1, measure: 120)]) == one)
        // A skipped outline leaves the sum: all of the rest done is all of it.
        frame.skipped = ScreenplayFlow.keys(of: .outline) + ScreenplayFlow.keys(of: .premise)
        #expect(ScreenplayFlow.keys(of: .outline) == ["outline"])
        #expect(ScreenplayFlow.keys(of: .premise) == ["premise"])
        #expect(snapshot([.init(ordinal: 1, measure: 100), .init(ordinal: 2, measure: 100)]).fraction == 1)
    }

    // MARK: Answering

    @Test func anEpisodesLineIsACardOnItsOutline() throws {
        let rig = try FlowRig()
        defer { rig.cleanup() }
        let controller = rig.controller
        // The frame is written in 进度 and an episode on the paper; only an outline line is answered here.
        #expect(!controller.answer(.frame, with: "古代传奇"))
        #expect(!controller.answer(.draft(episode: 1), with: "沈砚翻开账本"))
        #expect(!controller.answer(.outline(episode: 2), with: "   "))
        #expect(controller.answer(.outline(episode: 2), with: "  沈砚回府，发现账本被烧  "))
        let card = try #require(controller.plan.beats.first { $0.title == "第2集" })
        #expect(card.body == "沈砚回府，发现账本被烧")
        #expect(card.templateArea == nil)
        #expect(controller.plan.slot(for: card.id)?.episode == 2)
        #expect(controller.flowSnapshot(place: .board).stages.first { $0.stage == .outline }?.done == 1)
        controller.undo()
        #expect(controller.plan.slot(for: card.id) == nil)
    }

    @Test func skippingIsKeptWithTheFrameAndCanBeTakenBack() throws {
        let rig = try FlowRig()
        defer { rig.cleanup() }
        rig.controller.skip(.outline(episode: 1))
        rig.controller.skip(.frame)
        WorkFrameStore.shared.forget(rig.project.id)
        #expect(rig.controller.frame.skipped == ["outline"])
        rig.controller.unskip(["outline"])
        WorkFrameStore.shared.forget(rig.project.id)
        #expect(rig.controller.frame.skipped.isEmpty)
    }

    @Test func theOpenEpisodeIsMeasuredFromThePaper() throws {
        let rig = try FlowRig()
        defer { rig.cleanup() }
        let text = "内. 书房 - 夜\n\n沈砚翻开账本。"
        rig.project.screenplayText = text
        #expect(WorkFrameStore.shared.save(WorkFrame(genre: "古代传奇", episodeCount: 2, lengthMin: 375),
                                           for: rig.project.id))
        let snapshot = rig.controller.flowSnapshot(place: .paper)
        #expect(snapshot.measures[1] == Double(ManuscriptWordCount.count(in: text)))
        #expect(snapshot.next == .draft(episode: 1))
    }

    // MARK: Nothing is sent without the genre

    @Test func aMaterialTrialWaitsForTheGenre() async throws {
        let rig = try FlowRig()
        defer { rig.cleanup() }
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let settings = AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: URL(string: "https://example.invalid")!, model: "test", thinkingEnabled: false))
        let id = try #require(rig.controller.addTemplate(.characters))
        rig.controller.editText(id, title: "沈砚", body: "想要什么：夺回家业")
        rig.controller.flushTextEdits()
        rig.controller.beginTrial(id, scope: .init(kind: .fill), instruction: "", settings: settings)
        let first = try #require(rig.controller.trialSession(for: try rig.beat(id)))
        #expect(!first.isSending)
        #expect(first.errorMessage == WorkFrame.missingGenre)
        // With the genre written the same request goes.
        try WorkFrameStore.write(WorkFrame(genre: "古代传奇"), store: rig.store)
        rig.controller.beginTrial(id, scope: .init(kind: .fill), instruction: "", settings: settings)
        let trial = try #require(rig.controller.trialSession(for: try rig.beat(id)))
        for _ in 0..<100 where trial.isSending { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!trial.isSending)
        #expect(trial.errorMessage.isEmpty)
    }
}

@MainActor
private final class FlowRig {
    let container: ModelContainer
    let project: StoryProject
    let controller: ScreenplayPlanningController
    let store: LockedBundleStore
    let suite = "ScreenplayFlowTests.\(UUID().uuidString)"

    init() throws {
        container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        project = StoryProject(title: "进度")
        context.insert(project)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context,
                                              editor: FountainEditorController())
        let workshop = try WorkshopSession(projectID: project.id, store: .project(project.id))
        controller = ScreenplayPlanningController(session: session, workshop: workshop)
        store = try LockedBundleStore.project(project.id)
        controller.digests = StoryDigestCoordinator(defaults: UserDefaults(suiteName: suite)!)
    }

    func beat(_ id: UUID) throws -> ScreenplayBeat {
        try #require(controller.plan.beats.first { $0.id == id })
    }

    func cleanup() {
        WorkFrameStore.shared.forget(project.id)
        try? FileManager.default.removeItem(at: store.root)
        UserDefaults().removePersistentDomain(forName: suite)
    }
}
