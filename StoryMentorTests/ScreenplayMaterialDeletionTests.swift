import AppKit
import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import StoryMentor

/// The 资料 page: click an entry, press Delete.
@MainActor
@Suite(.serialized)
struct ScreenplayMaterialDeletionTests {
    @Test func materialReferencesReturnWithDeletionUndo() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let first = try rig.addEntry(title: "林舟", body: "哥哥。")
        let second = try rig.addEntry(title: "林叶", body: "妹妹。")
        rig.controller.change { $0.addReference(first, to: second, kind: .reference) }
        let saved = rig.controller.plan.materialReferences
        rig.controller.deleteBeat(first)
        #expect(rig.controller.plan.materialReferences.isEmpty)
        rig.controller.undo()
        #expect(rig.controller.plan.materialReferences == saved)
        rig.controller.redo()
        #expect(rig.controller.plan.materialReferences.isEmpty)
    }

    // MARK: What Delete removes

    @Test func anEntryOfTheAuthorsOwnGoesAndCommandZBringsItBack() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let id = try rig.addEntry(title: "沈清晏", body: "法医。")
        rig.controller.select(id)
        #expect(rig.controller.hasDeletableMaterialSelection)

        #expect(rig.controller.deleteSelectedMaterial() == .deleted)
        #expect(!rig.controller.plan.beats.contains { $0.id == id })
        #expect(rig.controller.selectedBeatID == nil)
        #expect(!rig.controller.hasDeletableMaterialSelection)

        rig.controller.undo()
        #expect(rig.controller.plan.beats.contains { $0.id == id })
    }

    @Test func anEntryAnEarlierVersionLockedGoesOnceLocksAreRetired() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let id = try rig.addEntry(title: "沈清晏", body: "法医。")
        let cardID = try #require(rig.controller.plan.beats.first { $0.id == id }?.workshopCardID)
        // A project from before 资料 dropped locks.
        try #require(rig.controller.workshop).lock(cardID)
        rig.controller.select(id)
        #expect(rig.controller.deleteSelectedMaterial() == .locked)
        #expect(rig.controller.plan.beats.contains { $0.id == id })

        rig.controller.retireLocks()
        #expect(rig.controller.deleteSelectedMaterial() == .deleted)
        #expect(!rig.controller.plan.beats.contains { $0.id == id })
    }

    @Test func aCardPickedOnTheBoardIsNotDeletedFromTheMaterialPage() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let card = rig.controller.addBeat()
        rig.controller.select(card)
        // It is selected, but the 资料 page does not list it.
        #expect(rig.controller.selectedBeatID == card)
        #expect(!rig.controller.hasDeletableMaterialSelection)
        #expect(rig.controller.deleteSelectedMaterial() == .nothing)
        #expect(rig.controller.plan.beats.contains { $0.id == card })
    }

    @Test func nothingPickedMeansNothingHappens() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let id = try rig.addEntry(title: "沈清晏", body: "法医。")
        rig.controller.selectedBeatID = nil
        #expect(!rig.controller.hasDeletableMaterialSelection)
        #expect(rig.controller.deleteSelectedMaterial() == .nothing)
        #expect(rig.controller.plan.beats.contains { $0.id == id })
    }

    // MARK: Several at once

    @Test func severalPickedEntriesGoTogetherAndOneCommandZBringsAllBack() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let a = try rig.addEntry(title: "沈清晏", body: "法医。")
        let b = try rig.addEntry(title: "安若初", body: "侍妾。")
        let c = try rig.addEntry(title: "顾珩", body: "世子。")
        #expect(rig.controller.pickMaterials([a, b]))
        #expect(rig.controller.selectedBeatID == nil)
        #expect(rig.controller.hasDeletableMaterialSelection)

        #expect(rig.controller.deleteSelectedMaterial() == .deleted)
        let left = Set(rig.controller.plan.beats.map(\.id))
        #expect(!left.contains(a) && !left.contains(b) && left.contains(c))
        #expect(rig.controller.pickedMaterialIDs.isEmpty)

        rig.controller.undo()
        let back = Set(rig.controller.plan.beats.map(\.id))
        #expect(back.isSuperset(of: [a, b, c]))
        rig.controller.redo()
        #expect(!rig.controller.plan.beats.contains { $0.id == a || $0.id == b })
    }

    @Test func aLockedEntryStaysWhileTheOthersGo() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let a = try rig.addEntry(title: "沈清晏", body: "法医。")
        let b = try rig.addEntry(title: "安若初", body: "侍妾。")
        let cardID = try #require(rig.controller.plan.beats.first { $0.id == a }?.workshopCardID)
        try #require(rig.controller.workshop).lock(cardID)

        #expect(rig.controller.deleteMaterials([a, b]) == .partlyLocked)
        let left = Set(rig.controller.plan.beats.map(\.id))
        #expect(left.contains(a) && !left.contains(b))
        #expect(rig.controller.deleteMaterials([a]) == .locked)
    }

    @Test func picksOfEntriesAndSuggestionsAreDeletedTogether() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let digest = try rig.saveDigest()
        let a = try rig.addEntry(title: "沈清晏", body: "法医。")
        let suggestion = digest.items[0].id
        #expect(rig.controller.pickMaterials([a, suggestion]))
        #expect(rig.controller.deleteSelectedMaterial() == .deleted)
        #expect(!rig.controller.plan.beats.contains { $0.id == a })
        let open = StoryDigestPresentation.entries(rig.controller.digests.digests(for: rig.project.id),
                                                   texts: [digest.id: "正文"]).items.values.flatMap { $0 }
        #expect(open.map(\.title) == ["武士"])
    }

    @Test func pickingOneTheOrdinaryWayEndsTheSeveral() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let a = try rig.addEntry(title: "沈清晏", body: "法医。")
        let b = try rig.addEntry(title: "安若初", body: "侍妾。")
        rig.controller.pickMaterials([a, b])
        rig.controller.select(a)
        #expect(rig.controller.pickedMaterialIDs.isEmpty)
        #expect(rig.controller.deleteSelectedMaterial() == .deleted)
        #expect(rig.controller.plan.beats.contains { $0.id == b })
    }

    @Test func picksThatNoLongerExistAreNotDeletable() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        rig.controller.pickMaterials([UUID(), UUID()])
        #expect(!rig.controller.hasDeletableMaterialSelection)
        #expect(rig.controller.deleteSelectedMaterial() == .nothing)
    }

    // MARK: 整理 suggestions

    @Test func aSuggestionIsIgnoredAndStaysIgnoredAfterReload() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let digest = try rig.saveDigest()
        rig.controller.selectedDigestID = digest.items[0].id
        #expect(rig.controller.selectedBeatID == nil)
        #expect(rig.controller.hasDeletableMaterialSelection)

        #expect(rig.controller.deleteSelectedMaterial() == .deleted)
        #expect(rig.controller.selectedDigestID == nil)
        let open = StoryDigestPresentation.entries(rig.controller.digests.digests(for: rig.project.id),
                                                   texts: [digest.id: "正文"]).items.values.flatMap { $0 }
        #expect(open.map(\.title) == ["武士"])

        let reloaded = StoryDigestCoordinator(defaults: rig.defaults)
        reloaded.load(projectID: rig.project.id, store: rig.store)
        let saved = try #require(reloaded.digests(for: rig.project.id).first)
        #expect(saved.items.first { $0.id == digest.items[0].id }?.dismissed == true)
        #expect(saved.items.first { $0.id == digest.items[1].id }?.dismissed == false)
        #expect(saved.conflicts.first?.dismissed == false)
    }

    @Test func aConflictIsIgnoredTheSameWay() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let digest = try rig.saveDigest()
        rig.controller.selectedDigestID = digest.conflicts[0].id
        #expect(rig.controller.deleteSelectedMaterial() == .deleted)
        let reloaded = StoryDigestCoordinator(defaults: rig.defaults)
        reloaded.load(projectID: rig.project.id, store: rig.store)
        let saved = try #require(reloaded.digests(for: rig.project.id).first)
        #expect(saved.conflicts.first?.dismissed == true)
        #expect(saved.items.allSatisfy { !$0.dismissed })
    }

    @Test func aSuggestionThatIsGoneIsNotDeletable() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let digest = try rig.saveDigest()
        rig.controller.selectedDigestID = digest.items[0].id
        try rig.controller.digests.dismiss(entryID: digest.items[0].id, episodeID: digest.id,
                                           projectID: rig.project.id, store: rig.store)
        // Still "picked", but nothing is listed under it any more.
        #expect(!rig.controller.hasDeletableMaterialSelection)
        #expect(rig.controller.deleteSelectedMaterial() == .nothing)
        rig.controller.selectedDigestID = UUID()
        #expect(!rig.controller.hasDeletableMaterialSelection)
    }

    @Test func pickingAnEntryOrASuggestionUnpicksTheOther() throws {
        let rig = try Rig()
        defer { rig.cleanup() }
        let digest = try rig.saveDigest()
        let id = try rig.addEntry(title: "沈清晏", body: "法医。")
        rig.controller.selectedDigestID = digest.items[0].id
        rig.controller.select(id)
        #expect(rig.controller.selectedDigestID == nil)
        #expect(rig.controller.selectedBeatID == id)
        rig.controller.selectedDigestID = digest.items[1].id
        #expect(rig.controller.selectedBeatID == nil)
        #expect(rig.controller.selectedDigestID == digest.items[1].id)
        // Deleting the suggestion leaves the entry alone.
        #expect(rig.controller.deleteSelectedMaterial() == .deleted)
        #expect(rig.controller.plan.beats.contains { $0.id == id })
    }
}

@MainActor
private final class Rig {
    let container: ModelContainer
    let project: StoryProject
    let controller: ScreenplayPlanningController
    let store: LockedBundleStore
    let suite = "ScreenplayMaterialDeletionTests.\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    init() throws {
        container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        project = StoryProject(title: "资料删除")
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

    func addEntry(title: String, body: String) throws -> UUID {
        let id = try #require(controller.addTemplate(StoryMaterialGroup.characters.blankArea))
        controller.editText(id, title: title, body: body)
        controller.flushTextEdits()
        return id
    }

    /// Two suggestions and one conflict, saved the way 整理 saves them.
    func saveDigest() throws -> StoryDigest {
        let digest = StoryDigest(id: project.currentDocumentID, episodeTitle: "", episodeOrdinal: 1, sourceHash: "h",
            provider: nil, model: nil,
            items: [StoryDigestItem(group: .characters, title: "年轻人", text: "背着货的人。", quote: nil),
                    StoryDigestItem(group: .characters, title: "武士", text: "刀不出鞘。", quote: nil)],
            conflicts: [StoryDigestConflict(materialID: UUID(), materialTitle: "沈清晏", quote: "她没躲。",
                                            explanation: "与锁定的设定不一致。")])
        try StoryDigestStore.save(digest, store: store)
        controller.digests.load(projectID: project.id, store: store)
        return digest
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: store.root)
        UserDefaults().removePersistentDomain(forName: suite)
    }
}
