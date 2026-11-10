import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct MaterialPlanningTests {
    private func entry(_ area: WorkshopArea, _ title: String) -> ScreenplayBeat {
        ScreenplayBeat(title: title, body: "作者已写的内容。", templateAreaRaw: area.rawValue)
    }

    @Test func referencesRoundTripAndOldPlansStillDecode() throws {
        var plan = ScreenplayStoryPlan()
        let person = entry(.characters, "林舟")
        let event = entry(.events, "林舟交出钥匙")
        plan.beats = [person, event]
        let added0 = plan.addReference(event.id, to: person.id, kind: .character)
        #expect(added0)
        let saved = try JSONEncoder().encode(plan)
        #expect(try JSONDecoder().decode(ScreenplayStoryPlan.self, from: saved) == plan)
        var legacy = try #require(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        legacy.removeValue(forKey: "materialReferences")
        let old = try JSONDecoder().decode(ScreenplayStoryPlan.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(old.beats == plan.beats)
        #expect(old.materialReferences.isEmpty)
        let merged = old.unioning(plan)
        #expect(merged.materialReferences == plan.materialReferences)
        #expect(merged.unioning(plan).materialReferences.count == 1)
    }

    @Test func referencesRejectInvalidTargetsAndContainmentCyclesButAllowNetworks() {
        var plan = ScreenplayStoryPlan()
        let sequence = entry(.sequence, "营救")
        let scene = entry(.scenes, "潜入")
        let person = entry(.characters, "林舟")
        plan.beats = [sequence, scene, person]
        let added1 = plan.addReference(scene.id, to: scene.id, kind: .reference)
        #expect(!added1)
        let added2 = plan.addReference(scene.id, to: UUID(), kind: .reference)
        #expect(!added2)
        let added3 = plan.addReference(scene.id, to: sequence.id, kind: .character)
        #expect(!added3)
        let added4 = plan.addReference(sequence.id, to: scene.id, kind: .contains)
        #expect(added4)
        let added5 = plan.addReference(scene.id, to: sequence.id, kind: .contains)
        #expect(!added5)
        let added6 = plan.addReference(scene.id, to: person.id, kind: .character)
        #expect(added6)
        let added7 = plan.addReference(scene.id, to: person.id, kind: .character)
        #expect(!added7)
        let added8 = plan.addReference(person.id, to: scene.id, kind: .reference)
        #expect(added8)
        plan.removeBeat(person.id)
        #expect(plan.materialReferences.count == 1)
        #expect(plan.beats.map(\.body) == ["作者已写的内容。", "作者已写的内容。"])
    }

    @Test func planningLanesPreserveCustomNamesAndPlacement() {
        var plan = ScreenplayStoryPlan()
        let scene = entry(.scenes, "潜入")
        plan.beats = [scene]
        plan.lanes[0].title = "作者自己的主线"
        plan.place(scene.id, episode: 1, lane: plan.lanes[0].id)
        let placement = plan.timeline
        plan.preparePlanningLanes()
        #expect(plan.lanes[0].title == "作者自己的主线")
        #expect(plan.lanes.contains { $0.title == "序列" })
        #expect(plan.lanes.contains { $0.title == "分场" })
        #expect(plan.timeline == placement)
        let count = plan.lanes.count
        plan.preparePlanningLanes()
        #expect(plan.lanes.count == count)
    }
}
