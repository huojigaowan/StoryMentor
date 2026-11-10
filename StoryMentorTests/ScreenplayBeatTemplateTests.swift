import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct ScreenplayBeatTemplateTests {
    @Test func everyTypeStartsAnEmptyEntryWithoutADialog() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        for area in WorkshopArea.allCases where area != .manuscript {
            let id = try #require(fixture.controller.addTemplate(area))
            let beat = try #require(fixture.controller.plan.beats.first { $0.id == id })
            let source = try #require(fixture.workshop.card(beat.workshopCardID))
            #expect(source.area == area)
            // Nothing is written for the author, not even the type's headings.
            #expect(source.draft.isEmpty)
            #expect(beat.body.isEmpty)
            #expect(beat.templateArea == area)
            #expect(fixture.controller.focusTitleBeatID == id)
            #expect(fixture.controller.editingBeat == nil)
        }
        #expect(fixture.controller.plan.beats.count == WorkshopArea.allCases.count - 1)
        #expect(fixture.controller.addTemplate(.manuscript) == nil)
        #expect(fixture.workshop.document.cards(in: .manuscript).isEmpty)
        #expect(fixture.controller.plan.beats.allSatisfy { $0.templateArea != .manuscript })
    }

    @Test func existingRecordsKeepTheirIdentityHistoryAndOneAuthoritativeText() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let id = try fixture.workshop.add(.characters)
        try fixture.workshop.edit(id, title: "沈清晏", text: "她坚持查明真相。")
        try fixture.workshop.lockAsAnEarlierVersionDid(id)
        let lockID = try #require(fixture.workshop.card(id)?.activeLockID)
        fixture.controller.synchronizeWorkshop()
        let beat = try #require(fixture.controller.plan.beats.first)
        #expect(beat.id == id)
        #expect(beat.workshopCardID == id)
        #expect(fixture.controller.isReadOnly(beat))
        fixture.controller.editText(beat.id, title: "不能改锁定项", body: "不能改锁定原文")
        #expect(fixture.controller.plan.beats.first?.body == "她坚持查明真相。")
        // 资料 has no locks any more: the old one is retired, its text kept as history.
        fixture.controller.retireLocks()
        fixture.controller.editText(beat.id, title: "沈清晏的新选择", body: "她决定公开证据。")
        #expect(fixture.controller.flushTextEdits())
        #expect(fixture.workshop.card(id)?.draft == "她决定公开证据。")
        #expect(fixture.workshop.card(id)?.versions.first?.id == lockID)
        #expect(fixture.workshop.card(id)?.versions.first?.text == "她坚持查明真相。")
        let reopened = try WorkshopSession(projectID: fixture.project.id, store: fixture.store)
        #expect(reopened.card(id)?.title == "沈清晏的新选择")
        #expect(reopened.card(id)?.draft == "她决定公开证据。")
        fixture.controller.deleteBeat(beat.id)
        #expect(fixture.workshop.card(id)?.archived == true)
        #expect(fixture.controller.plan.beats.isEmpty)
        try fixture.workshop.archive(id, archived: false)
        fixture.controller.synchronizeWorkshop()
        fixture.controller.synchronizeWorkshop()
        #expect(fixture.controller.plan.beats.count == 1)
        #expect(fixture.controller.plan.beats.first?.id == id)
        #expect(fixture.workshop.card(id)?.versions.first?.text == "她坚持查明真相。")
    }

    @Test func deletingASelectedBeatUndoesAfterWorkshopSync() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let id = try #require(fixture.controller.addTemplate(.events))
        let beat = try #require(fixture.controller.plan.beats.first { $0.id == id })
        let cardID = try #require(beat.workshopCardID)
        fixture.controller.deleteBeat(beat.id)
        #expect(fixture.controller.plan.beats.isEmpty)
        #expect(fixture.workshop.card(cardID)?.archived == true)
        fixture.controller.synchronizeWorkshop()
        #expect(fixture.controller.canUndo)
        fixture.controller.undo()
        #expect(fixture.controller.plan.beats.count == 1)
        #expect(fixture.controller.plan.beats.first?.id == id)
        #expect(fixture.workshop.card(cardID)?.archived == false)
        fixture.controller.redo()
        #expect(fixture.controller.plan.beats.isEmpty)
        #expect(fixture.workshop.card(cardID)?.archived == true)
    }

    @Test func mergingKeepsLayoutAndImportedSnapshotsWhileNotCopyingDiscussionOrLocks() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let sourceID = try fixture.workshop.add(.prop)
        try fixture.workshop.edit(sourceID, text: "一封旧信。")
        fixture.controller.synchronizeWorkshop()
        fixture.controller.moveBeat(sourceID, to: CGPoint(x: 520, y: 320))
        try fixture.workshop.edit(sourceID, text: "一封未寄出的旧信。")
        fixture.controller.synchronizeWorkshop()
        let beat = try #require(fixture.controller.plan.beats.first)
        #expect(beat.x == 520)
        #expect(beat.y == 320)
        #expect(beat.body == "一封未寄出的旧信。")
        var foreign = ScreenplayStoryPlan()
        foreign.beats = [beat]
        let emptyProject = StoryWorkshop(projectID: UUID(), spec: fixture.workshop.document.spec)
        let imported = foreign.mergingWorkshop(emptyProject)
        #expect(imported.beats.count == 1)
        #expect(imported.beats[0].workshopCardID == nil)
        #expect(imported.beats[0].body == beat.body)
        #expect(imported.beats[0].templateArea == .prop)
    }

    @Test func manuscriptStaysInTheEditorAndOffTheBoard() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let scriptID = try fixture.workshop.add(.manuscript, sourceText: "内. 书房 - 夜\n\n她打开信。")
        var planted = ScreenplayStoryPlan()
        planted.beats = [ScreenplayBeat(id: scriptID, title: "第1集", body: "她打开信。",
                                        templateAreaRaw: WorkshopArea.manuscript.rawValue, workshopCardID: scriptID)]
        let merged = planted.mergingWorkshop(fixture.workshop.document)
        #expect(merged.beats.isEmpty)
        #expect(fixture.workshop.card(scriptID)?.area == .manuscript)
    }

    private final class Fixture {
        let container: ModelContainer
        let project: StoryProject
        let store: LockedBundleStore
        let workshop: WorkshopSession
        let controller: ScreenplayPlanningController
        init() throws {
            container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            project = StoryProject(title: "节拍模板测试")
            let context = container.mainContext
            context.insert(project)
            _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
            let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
            store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
            workshop = try WorkshopSession(projectID: project.id, store: store)
            let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
            controller = ScreenplayPlanningController(session: session, workshop: workshop)
        }
        func cleanup() {
            try? FileManager.default.removeItem(at: store.root)
            if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) }
        }
    }
}

/// Older versions could lock a card; the app no longer can. This writes one
/// the way they did, so retiring old locks stays tested.
@MainActor
extension WorkshopSession {
    func lockAsAnEarlierVersionDid(_ id: UUID) throws {
        try change { document in
            guard let index = document.cards.firstIndex(where: { $0.id == id }) else { return }
            let card = document.cards[index]
            let version = WorkshopLockVersion(id: UUID(), number: card.versions.count + 1, title: card.title,
                text: card.draft, episodeOrdinal: card.episodeOrdinal, dependencyHash: "",
                contentHash: LockedBundleStore.hash(card.title + "|\(card.episodeOrdinal)|" + card.draft), createdAt: .now)
            document.cards[index].versions.append(version)
            document.cards[index].activeLockID = version.id
        }
    }
}
