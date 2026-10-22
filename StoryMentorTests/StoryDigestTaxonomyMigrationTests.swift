import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct StoryDigestTaxonomyMigrationTests {
    private let source = "她选择信任同伴，放弃逃走，回到渡口救人。"

    @Test func oldBroadGroupsFindTheOneExistingMaterialInItsNewCategory() {
        let theme = beat(.theme, "信任")
        let ending = beat(.ending, "渡口重逢")
        let relationship = beat(.relationships, "林乔与船夫")
        let items = [item(.direction, "信任"), item(.direction, "渡口重逢"), item(.characters, "林乔与船夫")]
        let saved = digest(items)
        let found = StoryDigestPresentation.resolve([saved], beats: [theme, ending, relationship], texts: [saved.id: source])
        #expect(found.notesByEntry[theme.id]?.map(\.id) == [items[0].id])
        #expect(found.notesByEntry[ending.id]?.map(\.id) == [items[1].id])
        #expect(found.notesByEntry[relationship.id]?.map(\.id) == [items[2].id])
        #expect(found.newByGroup.isEmpty)
    }

    @Test func sameNameAcrossCompatibleCategoriesRemainsAnIndependentSuggestion() {
        let premise = beat(.premise, "归途")
        let theme = beat(.theme, "归途")
        let ending = beat(.ending, "归途")
        let old = item(.direction, "归途")
        let saved = digest([old])
        let found = StoryDigestPresentation.resolve([saved], beats: [premise, theme, ending], texts: [saved.id: source])
        #expect(found.notesByEntry.isEmpty)
        #expect(found.newByGroup.values.flatMap { $0 }.flatMap(\.entries).map(\.id) == [old.id])
    }

    @Test func explicitTargetWinsOverNameAndFormerShelf() {
        let theme = beat(.theme, "归途")
        let ending = beat(.ending, "归途")
        let old = item(.direction, "归途", target: ending.id)
        let saved = digest([old])
        let found = StoryDigestPresentation.resolve([saved], beats: [theme, ending], texts: [saved.id: source])
        #expect(found.notesByEntry[ending.id]?.map(\.id) == [old.id])
        #expect(found.notesByEntry[theme.id] == nil)
        #expect(found.newByGroup.isEmpty)
    }

    @Test func anUnrelatedShelfOrGenericPronounCannotMatchByName() {
        let world = beat(.world, "归途")
        let theme = beat(.theme, "她")
        let character = beat(.characters, "对手")
        let items = [item(.direction, "归途"), item(.direction, "她"), item(.world, "对手")]
        let saved = digest(items)
        let found = StoryDigestPresentation.resolve([saved], beats: [world, theme, character], texts: [saved.id: source])
        #expect(found.notesByEntry.isEmpty)
        #expect(Set(found.newByGroup.values.flatMap { $0 }.flatMap(\.entries).map(\.id)) == Set(items.map(\.id)))
    }

    @Test func adoptedAndIgnoredChoicesSurviveReclassification() {
        var ignoredTheme = item(.direction, "信任")
        ignoredTheme.dismissed = true
        var adoptedEnding = item(.direction, "渡口重逢")
        adoptedEnding.adoptedBeatID = UUID()
        var ignoredRelationship = item(.characters, "林乔与船夫")
        ignoredRelationship.dismissed = true
        let old = digest([ignoredTheme, adoptedEnding, ignoredRelationship])
        let fresh = digest([
            item(.theme, "信任"), item(.plot, "渡口重逢", target: adoptedEnding.adoptedBeatID),
            item(.antagonism, "林乔与船夫"),
        ], id: old.id)
        let carried = fresh.carryingChoices(from: old)
        #expect(carried.items[0].dismissed)
        #expect(carried.items[1].adoptedBeatID == adoptedEnding.adoptedBeatID)
        #expect(carried.items[2].dismissed)
        #expect(carried.items.allSatisfy { !$0.isOpen })
    }

    @Test func aDecisionCannotFanOutToDifferentSameNameItems() {
        var oldItem = item(.direction, "归途")
        oldItem.dismissed = true
        let old = digest([oldItem])
        let fresh = digest([item(.theme, "归途"), item(.plot, "归途")], id: old.id)
        #expect(fresh.carryingChoices(from: old).items.allSatisfy { $0.isOpen })

        var another = item(.direction, "归途")
        another.adoptedBeatID = UUID()
        let ambiguousOld = digest([oldItem, another])
        let oneNew = digest([item(.theme, "归途")], id: ambiguousOld.id)
        #expect(oneNew.carryingChoices(from: ambiguousOld).items[0].isOpen)
    }

    @Test func stableTargetsDisambiguateChoicesAndConflictingTargetsNeverInherit() {
        let intendedID = UUID()
        let otherID = UUID()
        var intended = item(.direction, "归途", target: intendedID)
        intended.dismissed = true
        var other = item(.direction, "归途", target: otherID)
        other.adoptedBeatID = otherID
        let old = digest([intended, other])
        let fresh = digest([
            item(.theme, "归途", target: intendedID), item(.plot, "归途", target: otherID),
            item(.theme, "归途", target: UUID()),
        ], id: old.id)
        let carried = fresh.carryingChoices(from: old)
        #expect(carried.items[0].dismissed)
        #expect(carried.items[0].adoptedBeatID == nil)
        #expect(carried.items[1].adoptedBeatID == otherID)
        #expect(carried.items[2].isOpen)
    }

    @Test func readingLegacyGroupsPreservesStoredItemsAndDecisions() throws {
        var ignored = item(.direction, "信任")
        ignored.dismissed = true
        var adopted = item(.characters, "林乔与船夫")
        adopted.adoptedBeatID = UUID()
        let original = digest([ignored, adopted, item(.genre, "作品形式")])
        let saved = try JSONEncoder().encode(original)
        let restored = try JSONDecoder().decode(StoryDigest.self, from: saved)
        #expect(restored == original)
        let found = StoryDigestPresentation.resolve([restored], beats: [], texts: [restored.id: source])
        #expect(found.newByGroup[.legacy]?.flatMap(\.entries).map(\.id) == [original.items[2].id])
        #expect(found.notesByEntry.isEmpty)
    }

    private func beat(_ area: WorkshopArea, _ title: String) -> ScreenplayBeat {
        ScreenplayBeat(title: title, body: "作者已有的资料。", templateAreaRaw: area.rawValue)
    }

    private func item(_ group: StoryMaterialGroup, _ title: String, target: UUID? = nil) -> StoryDigestItem {
        StoryDigestItem(group: group, title: title, text: source, quote: source, targetID: target)
    }

    private func digest(_ items: [StoryDigestItem], id: UUID = UUID()) -> StoryDigest {
        StoryDigest(id: id, episodeTitle: "第1集", episodeOrdinal: 1, sourceHash: LockedBundleStore.hash(source),
                    provider: "test", model: "test", items: items, conflicts: [])
    }
}
