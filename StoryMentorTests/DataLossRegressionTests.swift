import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct DataLossRegressionTests {
    @Test func damagedPlanIsPreservedAndAllEditingIsBlocked() throws {
        let rig = try SafetyRig()
        defer { rig.cleanup() }
        let damaged = #"{"beats":[{"title":"可以人工抢救的资料"}]"#
        try rig.store.write(damaged, to: SeriesStoryPlanStore.path)
        let controller = ScreenplayPlanningController(session: rig.session)
        #expect(controller.storageProblem != nil)
        #expect(rig.session.showsError)
        #expect(controller.addTemplate(.characters) == nil)
        controller.change { $0.beats.append(ScreenplayBeat(title: "不能覆盖")) }
        #expect(try rig.store.read(SeriesStoryPlanStore.path) == damaged)
    }

    @Test func brokenHistoryPreventsAdoptionAndKeepsBothTexts() throws {
        let rig = try SafetyRig()
        defer { rig.cleanup() }
        let controller = ScreenplayPlanningController(session: rig.session)
        let id = try #require(controller.addTemplate(.characters))
        controller.editText(id, title: "人物", body: "作者原文")
        _ = controller.flushTextEdits()
        let beat = try #require(controller.plan.beats.first { $0.id == id })
        try rig.store.write("{broken", to: MaterialHistoryStore.path(id))
        var trial = MaterialTrialRecord(entryID: id, baseTitle: beat.title, baseText: beat.body,
                                        scope: .init(kind: .whole), notes: [])
        trial.draft = "AI 候选"
        try rig.store.write(String(decoding: JSONEncoder().encode(trial), as: UTF8.self), to: MaterialTrialSession.path(id))
        let session = try #require(controller.trialSession(for: beat))
        let adopted = controller.keepTrial(id)
        #expect(!adopted)
        #expect(controller.plan.beats.first { $0.id == id }?.body == "作者原文")
        #expect(session.candidate == "AI 候选")
        #expect(try rig.store.read(MaterialHistoryStore.path(id)) == "{broken")
        #expect(FileManager.default.fileExists(atPath: try rig.store.url(MaterialTrialSession.path(id)).path))
    }

    @Test func aPlanCorruptedAfterOpeningCannotBeOverwritten() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let plan = ScreenplayStoryPlan()
        try SeriesStoryPlanStore.write(plan, store: store)
        try store.write("{damaged-later", to: SeriesStoryPlanStore.path)
        #expect(throws: (any Error).self) { try SeriesStoryPlanStore.write(plan, store: store) }
        #expect(try store.read(SeriesStoryPlanStore.path) == "{damaged-later")
    }

    @Test func unreadableNotesCannotBeOverwrittenByAppendingOrClearing() {
        let sheet = LibrarySheet(text: "正文")
        let damaged = Data(#"[{"text":"重要旧备注"}"#.utf8)
        sheet.notesData = damaged
        #expect(!sheet.notesAreReadable)
        sheet.notes.append(LibrarySheetNote(text: "新备注"))
        #expect(sheet.notesData == damaged)
        sheet.notes = []
        #expect(sheet.notesData == damaged)
    }
}

@MainActor private struct SafetyRig {
    let container: ModelContainer
    let session: ScreenplayStudioSession
    let store: LockedBundleStore
    init() throws {
        container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "独立故障回归")
        container.mainContext.insert(project)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: container.mainContext)
        session = ScreenplayStudioSession(project: project, workspace: state,
            modelContext: container.mainContext, editor: FountainEditorController())
        store = try LockedBundleStore.project(project.id)
    }
    func cleanup() { try? FileManager.default.removeItem(at: store.root) }
}
