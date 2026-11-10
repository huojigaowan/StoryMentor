import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// The 资料 page without locks: entries written, versioned and restored.
@MainActor
@Suite(.serialized)
struct MaterialPageTests {
    @Test func everyNewCategoryCanBeWrittenAndSavedAsAnOrdinaryMaterial() throws {
        let rig = try PageRig()
        defer { rig.cleanup() }
        for pillar in StoryPillar.allCases {
            let group = pillar.area.materialGroup
            let id = try rig.addEntry(pillar.area, title: group.title, body: "作者的故事决定：" + group.title)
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

    func cleanup() {
        try? FileManager.default.removeItem(at: store.root)
        UserDefaults().removePersistentDomain(forName: suite)
    }
}
