import Foundation
import Testing
@testable import StoryMentor

struct StoryPillarTests {
    @Test func theLibraryIsThemeCharactersPlotThenWhatIsLeftToSort() {
        #expect(StoryMaterialGroup.allCases == [.theme, .characters, .plot, .legacy])
        #expect(StoryMaterialGroup.allCases.map(\.title) == ["主题", "人物", "情节", "待整理"])
        #expect(StoryMaterialGroup.digestGroups == [.theme, .characters, .plot])
        #expect(WorkshopArea.theme.pillar == .theme)
        #expect(WorkshopArea.characters.pillar == .character)
        #expect(WorkshopArea.structure.pillar == .plot)
        // Every older type is kept, on the 待整理 shelf, with no table of its own.
        for area in WorkshopArea.allCases where area.pillar == nil {
            #expect(area.materialGroup == .legacy)
        }
        // Saved digest records with old shelves still read.
        #expect(StoryMaterialGroup(rawValue: "world")?.canonical == .legacy)
        #expect(StoryMaterialGroup(rawValue: "premise")?.canonical == .legacy)
    }

    @Test func aTableReadsBackFromItsText() {
        var form = StoryForm()
        form["生理维度"] = "女，二十七岁，清瘦"
        form["想要什么"] = "清算背叛者\n护住幼子"
        form.checked = ["三维度", "致命影响"]
        let text = form.render(as: .character)
        #expect(text == "生理维度：女，二十七岁，清瘦\n想要什么：清算背叛者\n护住幼子\n已核对：三维度、致命影响")
        let read = StoryForm.parse(text, as: .character)
        #expect(read == form)
        #expect(read.render(as: .character) == text)
        #expect(!read.hasRemainder)
        #expect(read.hasEmptyField(of: .character))
    }

    @Test func oldTextIsKeptAsTheRemainderWordForWord() {
        let old = "姓名身份：沈清晏（字昭宁），27岁；欲望动机：清算背叛者\n\n能力弱点边界：精于医学验伪"
        let form = StoryForm.parse(old, as: .character)
        #expect(form.remainder == old)
        #expect(form.values.isEmpty)
        // Filling a column keeps the old text below it, labelled.
        var edited = form
        edited["心理维度"] = "冷静、克制"
        let text = edited.render(as: .character)
        #expect(text == "心理维度：冷静、克制\n原资料：\n" + old)
        #expect(StoryForm.parse(text, as: .character).remainder == old)
    }

    @Test func theTenthsOfThePlotAreColumnsToo() {
        let text = "主动机线：她要回家\n1/10：女儿被绑架\n10/10：她回到家，却已不是原来的人"
        let form = StoryForm.parse(text, as: .plot)
        #expect(form["1/10"] == "女儿被绑架")
        #expect(form["10/10"].hasPrefix("她回到家"))
        #expect(StoryPillar.plot.fields.map(\.label).filter { $0.hasSuffix("/10") }.count == 10)
    }

    @Test func theAIIsGivenTheColumnsAndTheChecklist() {
        #expect(WorkshopArea.theme.templateFields == StoryPillar.theme.fields.map(\.label))
        #expect(WorkshopArea.characters.craftFocus == StoryPillar.character.craftFocus)
        #expect(WorkshopArea.structure.planningReviewInstruction.contains("情节拐点（平衡被打破）清晰"))
        let reorganize = StoryPillar.theme.reorganizeInstruction(legacyTitles: ["故事前提"])
        #expect(reorganize.contains("「故事前提」") && reorganize.contains("不新增设定"))
        // Older types keep their own guidance.
        #expect(WorkshopArea.world.templateFields.first == "时代与地域背景")
    }

    @Test func aTrialMarksTheColumnsItChanged() {
        let base = "主题：贫穷导致犯罪"
        let candidate = "主题：贫穷导致犯罪\n意义的增长点：良知在贫穷面前退位"
        #expect(StoryForm.changedLabels(from: base, to: candidate, as: .theme) == ["意义的增长点"])
    }
}
