import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// The 资料 page without locks: trials kept as versions, taken back, restored,
/// and 正文整理 merged into one entry per thing instead of one per episode.
@MainActor
@Suite(.serialized)
struct MaterialPageTests {
    @Test func everyNewCategoryCanBeWrittenAndSavedAsAnOrdinaryMaterial() throws {
        let rig = try PageRig()
        defer { rig.cleanup() }
        for pillar in StoryPillar.allCases {
            let group = pillar.area.materialGroup
            let id = try rig.addEntry(group.blankArea, title: group.title, body: "作者的故事决定：" + group.title)
            let beat = try rig.beat(id)
            #expect(!rig.controller.isReadOnly(beat))
            #expect(beat.templateArea?.materialGroup == group)
            #expect(beat.templateArea?.pillar == pillar)
            rig.controller.checkpoint(id)
            #expect(try rig.controller.history(of: beat).latest?.text == beat.body)
        }
        let secondPerson = try rig.addEntry(.characters, title: "配角林青", body: "她也有自己的目标。")
        #expect(try rig.beat(secondPerson).title == "配角林青")
        #expect(rig.controller.plan.beats.filter { $0.templateArea == .characters }.count == 2)
        let saved = try SeriesStoryPlanStore.read(projectID: rig.project.id)
        #expect(saved?.beats.count == 4)
    }

    @Test func keepingATrialMakesAVersionAndTakingItBackRestoresTheOneBefore() async throws {
        let rig = try PageRig()
        defer { rig.cleanup() }
        let id = try rig.addEntry(.world, title: "群岛", body: "时代与地域背景：浮空群岛。\n社会阶层与权力关系：")
        let trial = try await rig.runTrial(id, scope: .init(kind: .fill))
        let candidate = try #require(trial.candidate)
        #expect(candidate != rig.body(id))

        #expect(rig.controller.keepTrial(id))
        #expect(rig.body(id) == candidate)
        #expect(trial.record == nil)
        let kept = try #require(rig.controller.keptTrial)
        var history = try rig.controller.history(of: rig.beat(id))
        #expect(history.versions.map(\.source) == [.author, .ai])
        #expect(history.latest?.id == kept.versionID)
        #expect(history.latest?.note == "补全空白")

        rig.controller.takeBackKeptTrial()
        #expect(rig.body(id) == "时代与地域背景：浮空群岛。\n社会阶层与权力关系：")
        history = try rig.controller.history(of: rig.beat(id))
        #expect(history.versions.map(\.source) == [.author])
        #expect(rig.controller.keptTrial == nil)
    }

    @Test func restoringAnEarlierVersionKeepsTheOneItReplaces() throws {
        let rig = try PageRig()
        defer { rig.cleanup() }
        let id = try rig.addEntry(.characters, title: "林乔", body: "想找回妹妹。")
        rig.controller.checkpoint(id)
        rig.controller.editText(id, body: "想找回妹妹，哪怕交出记忆。")
        rig.controller.checkpoint(id)
        let first = try #require(try rig.controller.history(of: rig.beat(id)).versions.first)

        rig.controller.restore(first, in: id)
        #expect(rig.body(id) == "想找回妹妹。")
        let history = try rig.controller.history(of: rig.beat(id))
        #expect(history.versions.map(\.source) == [.author, .author, .restore])
        #expect(history.versions[1].text == "想找回妹妹，哪怕交出记忆。")
        #expect(history.latest?.note == "恢复第 1 版")
    }

    @Test func aTrialOnAnEntryThatChangedSinceCannotBeKept() async throws {
        let rig = try PageRig()
        defer { rig.cleanup() }
        let id = try rig.addEntry(.rule, title: "魔力", body: "规则事实：魔力会枯竭。")
        let trial = try await rig.runTrial(id, scope: .init(kind: .whole), instruction: "写清代价")
        rig.controller.editText(id, body: "规则事实：魔力会枯竭，也能借。")
        rig.controller.flushTextEdits()
        #expect(trial.isStale(text: rig.body(id)))
        #expect(!rig.controller.keepTrial(id))
        #expect(rig.body(id) == "规则事实：魔力会枯竭，也能借。")
    }

    @Test func newsIsWorkedInByATrialAndComesBackIfTheTrialIsTakenBack() async throws {
        let rig = try PageRig()
        defer { rig.cleanup() }
        let id = try rig.addEntry(.characters, title: "船夫", body: "姓名：船夫\n欲望：")
        let item = StoryDigestItem(group: .characters, title: "撑船的人", text: "说父亲昨晚来过。", quote: nil, targetID: id)
        try rig.saveDigest(episode: rig.project.currentDocumentID, ordinal: 1, items: [item])
        var news = rig.controller.digestResolution().notesByEntry[id] ?? []
        #expect(news.map(\.id) == [item.id])

        let notes = [MaterialTrialNote(itemID: item.id, episodeID: rig.project.currentDocumentID, episode: "第1集",
                                       text: item.text, quote: nil)]
        _ = try await rig.runTrial(id, scope: .init(kind: .merge), notes: notes)
        #expect(rig.controller.keepTrial(id))
        #expect(rig.controller.digestResolution().notesByEntry[id] == nil)
        #expect(try rig.controller.history(of: rig.beat(id)).latest?.source == .digest)

        rig.controller.takeBackKeptTrial()
        news = rig.controller.digestResolution().notesByEntry[id] ?? []
        #expect(news.map(\.id) == [item.id])
    }

    @Test func oneThingFoundInTwoEpisodesBecomesOneEntry() throws {
        let rig = try PageRig()
        defer { rig.cleanup() }
        let second = rig.addEpisode(2)
        let early = StoryDigestItem(group: .characters, title: "年轻人", text: "背着货上船。", quote: nil)
        let later = StoryDigestItem(group: .characters, title: "年轻人", text: "原来是武士的儿子。", quote: nil)
        try rig.saveDigest(episode: rig.project.currentDocumentID, ordinal: 1, items: [early])
        try rig.saveDigest(episode: second.id, ordinal: 2, items: [later])

        let clusters = rig.controller.digestResolution().newByGroup[.characters] ?? []
        #expect(clusters.count == 1)
        let cluster = try #require(clusters.first)
        #expect(cluster.entries.map(\.id) == [early.id, later.id])

        let id = try #require(rig.controller.createEntry(from: cluster))
        #expect(rig.controller.plan.beats.filter { $0.title == "年轻人" }.map(\.id) == [id])
        #expect(rig.body(id) == "背着货上船。")
        let after = rig.controller.digestResolution()
        #expect(after.newByGroup[.characters] == nil)
        #expect(after.notesByEntry[id]?.map(\.id) == [later.id])
        #expect(try rig.controller.history(of: rig.beat(id)).versions.map(\.source) == [.digest])
    }

    @Test func entriesHoldingOnlyTheirTypesOldHeadingsAreEmptiedAndNothingElse() throws {
        let rig = try PageRig()
        defer { rig.cleanup() }
        let untouched = try rig.addEntry(.world, title: "时代与社会环境 1", body: WorkshopArea.world.template)
        let written = try rig.addEntry(.characters, title: "林乔",
                                       body: WorkshopArea.characters.template.replacingOccurrences(of: "外在戏剧需求与动机：", with: "外在戏剧需求与动机：找回妹妹"))
        let olderStructure = try rig.addEntry(.structure, title: "结构", body:
            "采用的模型与适用理由（可自定义或不套模型）：\n知识库参考与适用范围：\n节拍顺序及对应事件、集数：\n关键转折与人物变化：\n缺失、重复或因果断点：\n偏离模型的创作决定：\n")

        rig.controller.clearUntouchedTemplates()
        #expect(rig.body(untouched).isEmpty)
        #expect(rig.body(olderStructure).isEmpty)
        #expect(rig.body(written).contains("找回妹妹"))
        let cardID = try #require(rig.beat(untouched).workshopCardID)
        #expect(rig.controller.workshop?.card(cardID)?.draft.isEmpty == true)
    }

    @Test func aPronounNeverPicksAnEntryByNameButANamedTargetDoes() throws {
        let rig = try PageRig()
        defer { rig.cleanup() }
        let id = try rig.addEntry(.characters, title: "她", body: "第一集里的女人。")
        let byName = StoryDigestItem(group: .characters, title: "她", text: "另一个她。", quote: nil)
        let named = StoryDigestItem(group: .characters, title: "她", text: "就是那个她。", quote: nil, targetID: id)
        let ordinary = StoryDigestItem(group: .world, title: "渡口", text: "夜里只有一班船。", quote: nil)
        let place = try rig.addEntry(.location, title: "渡口", body: "旧码头。")
        try rig.saveDigest(episode: rig.project.currentDocumentID, ordinal: 1, items: [byName, named, ordinary])

        let found = rig.controller.digestResolution()
        #expect(found.notesByEntry[id]?.map(\.id) == [named.id])
        #expect(found.newByGroup[.characters]?.first?.entries.map(\.id) == [byName.id])
        #expect(found.notesByEntry[place]?.map(\.id) == [ordinary.id])
    }
}

@MainActor
private final class PageRig {
    let container: ModelContainer
    let project: StoryProject
    let controller: ScreenplayPlanningController
    let store: LockedBundleStore
    let suite = "MaterialPageTests.\(UUID().uuidString)"

    init() throws {
        container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        project = StoryProject(title: "资料版本")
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

    func addEntry(_ area: WorkshopArea, title: String, body: String) throws -> UUID {
        let id = try #require(controller.addTemplate(area))
        controller.editText(id, title: title, body: body)
        controller.flushTextEdits()
        return id
    }

    func addEpisode(_ ordinal: Int) -> StoryEpisode {
        let episode = StoryEpisode(ordinal: ordinal, title: "第 \(ordinal) 集")
        episode.project = project
        project.episodes.append(episode)
        container.mainContext.insert(episode)
        return episode
    }

    func beat(_ id: UUID) throws -> ScreenplayBeat {
        try #require(controller.plan.beats.first { $0.id == id })
    }

    func body(_ id: UUID) -> String {
        controller.plan.beats.first { $0.id == id }?.body ?? ""
    }

    /// One round with the preview model, which answers without a connection.
    func runTrial(_ id: UUID, scope: MaterialTrialScope, instruction: String = "",
                  notes: [MaterialTrialNote] = []) async throws -> MaterialTrialSession {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let settings = AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: URL(string: "https://example.invalid")!, model: "test", thinkingEnabled: false))
        // No request goes out without the 作品框架's 类型.
        if try WorkFrameStore.read(store: store) == nil {
            try WorkFrameStore.write(WorkFrame(genre: "现代都市悬疑"), store: store)
        }
        controller.beginTrial(id, scope: scope, instruction: instruction, notes: notes, settings: settings)
        let trial = try #require(controller.trialSession(for: try beat(id)))
        for _ in 0..<100 where trial.isSending { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!trial.isSending)
        #expect(trial.errorMessage.isEmpty)
        return trial
    }

    func saveDigest(episode: UUID, ordinal: Int, items: [StoryDigestItem]) throws {
        let digest = StoryDigest(id: episode, episodeTitle: "", episodeOrdinal: ordinal, sourceHash: "h",
                                 provider: nil, model: nil, items: items, conflicts: [])
        try StoryDigestStore.save(digest, store: store)
        controller.digests.load(projectID: project.id, store: store)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: store.root)
        UserDefaults().removePersistentDomain(forName: suite)
    }
}
