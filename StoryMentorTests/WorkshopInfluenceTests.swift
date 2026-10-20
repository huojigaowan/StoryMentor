import Foundation
import Testing
@testable import StoryMentor

struct WorkshopInfluenceTests {
    private func card(_ area: WorkshopArea, _ value: UInt8, episode: Int = 1) -> WorkshopCard {
        var result = WorkshopCard(area: area, title: area.rawValue, episodeOrdinal: episode)
        result.id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", value))!
        return result
    }

    private func document(_ cards: [WorkshopCard]) -> StoryWorkshop {
        StoryWorkshop(projectID: UUID(), cards: cards, spec: SeriesPlanSpec(episodeCount: 3, ending: ""))
    }

    @Test func everyAreaHasOneInfluenceLevelAndOrderedAreasExcludeManuscript() {
        let all = WorkshopArea.allCases
        #expect(Set(all.map(\.influenceOrder)).count == all.count)
        #expect(Set(all.map(\.influenceLevel)).count == WorkshopInfluenceLevel.allCases.count)
        #expect(WorkshopInfluencePolicy.orderedAreas(in: .detail).contains(.expression))
        #expect(!WorkshopInfluencePolicy.orderedAreas(in: .detail).contains(.manuscript))
        #expect(WorkshopArea.premise.influenceLevel == .global)
        #expect(WorkshopArea.theme.influenceLevel == .global)
        #expect(WorkshopArea.conflict.influenceLevel == .global)
        #expect(WorkshopArea.rule.influenceLevel == .global)
        #expect(WorkshopArea.ending.influenceLevel == .global)
        #expect(WorkshopArea.synopsis.influenceLevel == .story)
        #expect(WorkshopArea.premise.influenceOrder < WorkshopArea.synopsis.influenceOrder)
        #expect([WorkshopArea.premise, .theme, .conflict, .rule, .ending]
            .allSatisfy { $0.influenceLevel == .global && $0.influenceOrder < WorkshopArea.synopsis.influenceOrder })
    }

    @Test func downstreamUsesBasisOnlyAndTerminatesCycles() {
        var root = card(.world, 1)
        var sameLevel = card(.characters, 2)
        var scene = card(.scenes, 3)
        let related = card(.prop, 4)
        sameLevel.links = [.init(sourceID: root.id, role: .basis)]
        scene.links = [.init(sourceID: sameLevel.id, role: .basis)]
        root.links = [.init(sourceID: scene.id, role: .basis)]
        var relatedCard = related
        relatedCard.links = [.init(sourceID: root.id, role: .related)]
        let ids = WorkshopInfluencePolicy.downstreamIDs(of: root.id, in: document([root, sameLevel, scene, relatedCard]))
        #expect(ids == Set([sameLevel.id, scene.id]))
        #expect(!ids.contains(relatedCard.id))
        #expect(!ids.contains(root.id))
    }

    @Test func globalCardsCoverActiveCardsButIgnoreArchive() {
        let premise = card(.premise, 10)
        let active = card(.scenes, 11)
        var archived = card(.characters, 12); archived.archived = true
        let ids = WorkshopInfluencePolicy.downstreamIDs(of: premise.id, in: document([premise, active, archived]))
        #expect(ids == Set([active.id]))

        var archivedPremise = premise
        archivedPremise.archived = true
        #expect(WorkshopInfluencePolicy.downstreamIDs(of: archivedPremise.id, in: document([archivedPremise, active])) == [])
    }

    @Test func orderingUsesLevelCoverageAreaEpisodeAndStableFreeCards() {
        let root = card(.conflict, 20)
        var high = card(.characters, 21, episode: 2)
        high.links = [.init(sourceID: root.id, role: .basis)]
        let low = card(.characters, 22, episode: 1)
        var synopsis = card(.synopsis, 23)
        synopsis.links = [.init(sourceID: root.id, role: .basis)]
        var dependentScene = card(.scenes, 24)
        dependentScene.links = [.init(sourceID: high.id, role: .basis)]
        let document = document([root, high, low, synopsis, dependentScene])
        let free = ScreenplayBeat(id: UUID(uuidString: "00000000-0000-0000-0000-000000000099")!, title: "自由")
        let beats = [
            ScreenplayBeat(id: low.id, templateAreaRaw: WorkshopArea.characters.rawValue, workshopCardID: low.id),
            free,
            ScreenplayBeat(id: synopsis.id, templateAreaRaw: WorkshopArea.synopsis.rawValue, workshopCardID: synopsis.id),
            ScreenplayBeat(id: high.id, templateAreaRaw: WorkshopArea.characters.rawValue, workshopCardID: high.id),
            ScreenplayBeat(id: root.id, templateAreaRaw: WorkshopArea.conflict.rawValue, workshopCardID: root.id),
            ScreenplayBeat(id: dependentScene.id, templateAreaRaw: WorkshopArea.scenes.rawValue, workshopCardID: dependentScene.id)
        ]
        let ordered = WorkshopInfluencePolicy.orderedBeats(beats, document: document)
        #expect(ordered.map(\.id) == [root.id, high.id, low.id, synopsis.id, dependentScene.id, free.id])
        #expect(ordered.first?.x == beats[4].x)
    }

    @Test func templateAreaKeepsFreeCardAndMissingMappingDefaultsToDetail() {
        let free = ScreenplayBeat(title: "自由", templateAreaRaw: WorkshopArea.expression.rawValue)
        let unknown = ScreenplayBeat(title: "未知")
        let result = WorkshopInfluencePolicy.orderedBeats([unknown, free], document: nil)
        #expect(result.map(\.id) == [free.id, unknown.id])
    }

    @Test func effectiveLevelRaisesMultiEpisodePropButIgnoresRelatedAndGlobalReach() {
        let prop = card(.prop, 30)
        var firstScene = card(.scenes, 31, episode: 1)
        firstScene.links = [.init(sourceID: prop.id, role: .basis)]
        var secondScene = card(.scenes, 32, episode: 2)
        secondScene.links = [.init(sourceID: prop.id, role: .basis)]
        let beat = ScreenplayBeat(workshopCardID: prop.id)
        #expect(WorkshopInfluencePolicy.level(of: beat, document: document([prop, firstScene, secondScene])) == .story)

        var relatedScene = card(.scenes, 33, episode: 2)
        relatedScene.links = [.init(sourceID: prop.id, role: .related)]
        #expect(WorkshopInfluencePolicy.level(of: beat, document: document([prop, firstScene, relatedScene])) == .scene)

        var premise = card(.premise, 34)
        premise.links = [.init(sourceID: prop.id, role: .basis)]
        #expect(WorkshopInfluencePolicy.level(of: beat, document: document([prop, premise])) == .scene)
        #expect(WorkshopInfluencePolicy.level(of: beat, document: document([prop])) == .scene)
    }
}
