import Foundation
import Testing
@testable import StoryMentor

struct StoryMaterialTaxonomyTests {
    @Test func threeTablesAreTheOnlyThingsToAdd() {
        #expect(StoryMaterialGroup.allCases.map(\.title) == ["主题", "人物", "情节", "待整理"])
        let offered = StoryMaterialGroup.allCases.flatMap(\.areas)
        #expect(offered == [.theme, .characters, .structure])
        #expect(WorkshopArea.relationships.materialArea == .relationships)
        #expect(WorkshopArea.relationships.materialGroup == .legacy)
    }

    @Test func everyHistoricalCardTypeHasACurrentShelfWithoutChangingItsStorageType() throws {
        let expected: [(StoryMaterialGroup, [WorkshopArea])] = [
            (.theme, [.theme]),
            (.characters, [.characters]),
            (.plot, [.structure]),
            (.legacy, [.genre, .premise, .synopsis, .relationships, .expression, .conflict, .ending, .events,
                       .storyline, .timeline, .information, .viewpoint, .world, .rule, .location, .prop,
                       .outline, .sequence, .scenes, .manuscript]),
        ]
        #expect(Set(expected.flatMap(\.1)) == Set(WorkshopArea.allCases))
        for (group, areas) in expected {
            for area in areas {
                #expect(area.materialGroup == group)
                #expect(area.materialArea == area)
                let encoded = try JSONEncoder().encode(area)
                #expect(try JSONDecoder().decode(WorkshopArea.self, from: encoded) == area)
            }
        }
    }

    @Test func oldGroupRawValuesStillRoundTripAndUseTheCurrentPresentation() throws {
        for rawValue in ["genre", "direction", "premise", "antagonism", "world", "episodes"] {
            let data = Data("\"\(rawValue)\"".utf8)
            let old = try JSONDecoder().decode(StoryMaterialGroup.self, from: data)
            #expect(old.rawValue == rawValue)
            #expect(old.canonical == .legacy)
            #expect(old.title == StoryMaterialGroup.legacy.title)
            #expect(old.areas.isEmpty)
            #expect(try JSONEncoder().encode(old) == data)
        }
        #expect(StoryMaterialGroup.allCases.allSatisfy { $0.canonical == $0 })
    }

    @Test func aSavedRequestRetainsItsOriginalMaterialFactsAndGrouping() throws {
        let original = CreativeStoryMaterial(
            id: UUID(), group: .direction, kind: "主题问题", title: "失去与信任",
            status: .locked, text: "她选择相信同伴，救回了被困的人。", episode: nil
        )
        let restored = try JSONDecoder().decode(CreativeStoryMaterial.self, from: JSONEncoder().encode(original))
        #expect(restored == original)
        #expect(restored.group == .direction)
        #expect(restored.group.canonical == .legacy)
        #expect(restored.isBinding)
    }

    @Test func regroupingDoesNotRewriteCardIDsDraftsLocksLinksOrHistory() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for area in WorkshopArea.allCases {
            var original = WorkshopCard(area: area, title: "原作者的标题", episodeOrdinal: 4)
            original.draft = "保留作者当前写的正文。"
            original.messages = [WorkshopMessage(role: "user", text: "这条讨论仍需保留。")]
            original.proposal = "尚未采用的试稿。"
            original.proposalFingerprint = "proposal-fingerprint"
            let lock = WorkshopLockVersion(
                id: UUID(), number: 3, title: "旧版标题", text: "旧版定下的正文。", episodeOrdinal: 2,
                dependencyHash: "original-dependencies", contentHash: "original-content", createdAt: .now
            )
            original.versions = [lock]
            original.activeLockID = lock.id
            original.adoptedTextHash = "adopted-text"
            original.sourceTextHash = "source-text"
            original.links = [WorkshopLink(sourceID: UUID(), role: .basis)]
            original.usesLegacyContext = true
            original.migratedDependencyHash = "migration-baseline"

            let saved = try encoder.encode(original)
            let restored = try JSONDecoder().decode(WorkshopCard.self, from: saved)
            #expect(restored.area.materialGroup.canonical == area.materialGroup)
            #expect(restored.area.materialArea == area)
            // Presentation lookups do not migrate or discard the serialized
            // identity, original type, current text, pending trial, or history.
            #expect(try encoder.encode(restored) == saved)
            #expect(restored.lock?.text == lock.text)
        }
    }
}
