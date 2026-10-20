import Foundation
import Testing
@testable import StoryMentor

struct WorkshopRevisionPolicyTests {
    private func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
    private func card(_ n: Int, _ area: WorkshopArea, _ title: String, _ draft: String = "", links: [WorkshopLink] = []) -> WorkshopCard {
        var result = WorkshopCard(area: area, title: title); result.id = id(n); result.draft = draft; result.links = links; return result
    }
    private func document(_ cards: [WorkshopCard]) -> StoryWorkshop {
        StoryWorkshop(projectID: id(900), cards: cards, spec: SeriesPlanSpec(episodeCount: 3, ending: ""))
    }

    @Test func impactsTraverseBasisAndSkipUnrelatedCards() {
        let source = card(1, .characters, "许照", "旧")
        let middle = card(2, .structure, "结构", links: [.init(sourceID: source.id, role: .basis)])
        let leaf = card(3, .scenes, "场景", links: [.init(sourceID: middle.id, role: .basis)])
        let unrelated = card(4, .prop, "道具")
        let impacts = WorkshopRevisionPolicy.impacts(document: document([source, middle, leaf, unrelated]), changedIDs: [source.id])
        #expect(Set(impacts.map(\.id)) == Set([middle.id, leaf.id]))
        #expect(impacts.first(where: { $0.id == leaf.id })?.sourceIDs == [source.id])
    }

    @Test func impactsUseNamesEpisodesAndDirectionWithoutLinks() {
        var character = card(1, .characters, "许照")
        character.draft = "修复师"
        var scene = card(2, .scenes, "夜里", "许照走进房间"); scene.episodeOrdinal = 1
        var outline = card(3, .outline, "第一集"); outline.episodeOrdinal = 1
        let impacts = WorkshopRevisionPolicy.impacts(document: document([character, scene, outline]), changedIDs: [character.id])
        #expect(impacts.count == 1)
        #expect(impacts.first(where: { $0.id == scene.id })?.inferred == true)
    }

    @Test func namesExtract主体AliasesAndHistoricalTitles() {
        let character = card(1, .characters, "人物：沈清晏（昭宁）")
        let scene = card(2, .scenes, "夜里", "昭宁走进房间")
        var doc = document([character, scene])
        let old = card(1, .characters, "人物：沈清晏（昭宁）")
        var renamed = character; renamed.title = "人物：沈清晏"
        doc.revisionChanges = [WorkshopCardChange(before: WorkshopCardSnapshot(old), after: WorkshopCardSnapshot(renamed), changedAt: .now)]
        let impacts = WorkshopRevisionPolicy.impacts(document: doc, changedIDs: [character.id])
        #expect(impacts.map(\.id) == [scene.id])
    }

    @Test func explicitBasisWinsOverNameHeuristicAndDirectionsAreConservative() {
        let source = card(1, .characters, "人物：沈清晏（昭宁）")
        let scene = card(2, .scenes, "场景", "昭宁走进房间", links: [.init(sourceID: source.id, role: .basis)])
        let theme = card(3, .theme, "另一主题")
        let ending = card(4, .ending, "结局", "她最终离开")
        let person = card(5, .characters, "人物乙", "等待选择")
        let themeOther = card(6, .theme, "同层主题")
        let doc = document([source, scene, theme, ending, person, themeOther])
        let themeImpacts = WorkshopRevisionPolicy.impacts(document: doc, changedIDs: [theme.id])
        #expect(themeImpacts.contains { $0.id == themeOther.id && $0.inferred })
        let endingImpacts = WorkshopRevisionPolicy.impacts(document: doc, changedIDs: [ending.id])
        #expect(endingImpacts.contains { $0.id == person.id && $0.inferred })
        let sourceImpacts = WorkshopRevisionPolicy.impacts(document: doc, changedIDs: [source.id])
        #expect(sourceImpacts.first { $0.id == scene.id }?.inferred == false)
    }

    @Test func recordChangesKeepsInitialBeforeAndRemovesRevert() {
        let original = card(1, .theme, "主题", "旧")
        var before = document([original]); var after = before
        after.cards[0].draft = "新"
        WorkshopRevisionPolicy.recordChanges(before: before, after: &after)
        #expect(after.revisionChanges?.first?.before.draft == "旧")
        before = after; after.cards[0].draft = "最终"
        WorkshopRevisionPolicy.recordChanges(before: before, after: &after)
        #expect(after.revisionChanges?.first?.before.draft == "旧")
        before = after; after.cards[0].draft = "旧"
        WorkshopRevisionPolicy.recordChanges(before: before, after: &after)
        #expect(after.revisionChanges == nil)
    }

    @Test func messagesDoNotCreateAChange() {
        let original = card(1, .theme, "主题", "旧")
        var before = document([original]); var after = before
        after.cards[0].messages = [.init(role: "user", text: "讨论")]
        WorkshopRevisionPolicy.recordChanges(before: before, after: &after)
        #expect(after.revisionChanges == nil)
    }

    @Test func orderingTraversesUnselectedBasisAndRejectsCycles() throws {
        let base = card(1, .premise, "前提")
        let middle = card(2, .structure, "结构", links: [.init(sourceID: base.id, role: .basis)])
        let leaf = card(3, .scenes, "场景", links: [.init(sourceID: middle.id, role: .basis)])
        let doc = document([leaf, middle, base])
        #expect(try WorkshopRevisionPolicy.orderedCardIDs([leaf.id], document: doc) == [leaf.id])
        #expect(try WorkshopRevisionPolicy.orderedCardIDs([base.id, leaf.id], document: doc) == [base.id, leaf.id])
        var a = base; a.links = [.init(sourceID: leaf.id, role: .basis)]
        #expect(throws: WorkbenchError.self) { try WorkshopRevisionPolicy.orderedCardIDs([a.id], document: document([a, middle, leaf])) }
    }
}
