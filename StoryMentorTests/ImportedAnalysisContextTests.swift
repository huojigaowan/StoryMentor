import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct ImportedAnalysisContextTests {
    @Test func analysisContextExcludesUneditedImportDraftsButKeepsAuthorWorkAndLocks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("analysis-context-\(UUID().uuidString)", isDirectory: true)
        let store = LockedBundleStore(root: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let projectID = UUID()

        var old = WorkshopCard(area: .premise, title: "旧导入", episodeOrdinal: 1)
        old.draft = "旧导入长草案"
        old.sourceTextHash = "source"
        var edited = WorkshopCard(area: .synopsis, title: "作者改写", episodeOrdinal: 1)
        edited.draft = "作者改写后的事实摘要"
        edited.sourceTextHash = "source"
        var locked = WorkshopCard(area: .theme, title: "已锁主题", episodeOrdinal: 1)
        locked.draft = "已锁主题事实"
        locked.sourceTextHash = "source"
        let lockDependency = WorkshopPolicy.dependencyHash(for: locked, in: StoryWorkshop(projectID: projectID, spec: SeriesPlanSpec(episodeCount: 1, ending: "")))
        let lock = WorkshopLockVersion(id: UUID(), number: 1, title: locked.title, text: locked.draft,
                                       episodeOrdinal: 1, dependencyHash: lockDependency,
                                       contentHash: LockedBundleStore.hash(locked.title + "|1|" + locked.draft + lockDependency),
                                       createdAt: .now)
        locked.versions = [lock]
        locked.activeLockID = lock.id
        var manual = WorkshopCard(area: .characters, title: "手写卡", episodeOrdinal: 1)
        manual.draft = "作者手写事实"
        var archived = WorkshopCard(area: .prop, title: "旧归档", episodeOrdinal: 1)
        archived.draft = "旧导入归档"
        archived.sourceTextHash = "old-source"
        archived.archived = true
        var archivedPriorBatch = WorkshopCard(area: .location, title: "更早归档", episodeOrdinal: 1)
        archivedPriorBatch.draft = "不在当前清单的旧批归档"
        archivedPriorBatch.sourceTextHash = "older-source"
        archivedPriorBatch.archived = true

        var document = StoryWorkshop(projectID: projectID, spec: SeriesPlanSpec(episodeCount: 1, ending: ""))
        document.cards = [old, edited, locked, manual, archived, archivedPriorBatch]
        document.refinement = WorkshopRefinement(
            cardIDs: [old.id, edited.id, locked.id, archived.id], sourceHash: "source", fileName: "import.fountain",
            createdAt: .now, isComplete: false,
            baselineHashes: [
                old.id: baseline(old),
                edited.id: baseline(WorkshopCard(area: .synopsis, title: edited.title, episodeOrdinal: 1)),
                locked.id: baseline(locked),
                archived.id: baseline(archived)
            ])
        try WorkshopStore.save(document, store: store, expectedRevision: nil)
        var plan = ScreenplayStoryPlan()
        let oldBeat = ScreenplayBeat(id: UUID(), title: "旧导入节拍", body: "旧导入长草案", templateAreaRaw: old.area.rawValue, workshopCardID: old.id)
        let freeBeat = ScreenplayBeat(id: UUID(), title: "自由节拍", body: "保留自由板卡")
        plan.beats = [oldBeat, freeBeat]
        try store.write(String(decoding: JSONEncoder().encode(plan), as: UTF8.self), to: SeriesStoryPlanStore.path)

        let complete = try PromptAssembler.beatBoardContext(store: store)
        let analysis = try PromptAssembler.beatBoardContext(store: store, excludingUnreviewedImportDrafts: true)
        #expect(complete.text.contains("旧导入长草案"))
        #expect(complete.text.contains("模板模型（每个模板均保留完整字段）："))
        #expect(complete.text.contains(old.id.uuidString))
        #expect(complete.text.contains("不在当前清单的旧批归档"))
        #expect(!analysis.text.contains("旧导入长草案"))
        #expect(!analysis.text.contains(old.id.uuidString))
        #expect(!analysis.text.contains("不在当前清单的旧批归档"))
        #expect(!analysis.text.contains("模板模型（每个模板均保留完整字段）："))
        #expect(analysis.text.contains("作者改写后的事实摘要"))
        #expect(analysis.text.contains("已锁主题事实"))
        #expect(analysis.text.contains("作者手写事实"))
        // A board idea that never went onto the timeline is brainstorming.
        #expect(!analysis.text.contains("保留自由板卡"))
        #expect(!complete.text.contains("保留自由板卡"))
    }

    private func baseline(_ card: WorkshopCard) -> String {
        LockedBundleStore.hash(card.title + "|" + String(card.episodeOrdinal) + "|" + card.draft)
    }
}
