import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct MaterialTaxonomyPromptTests {
    @Test(arguments: [WorkshopArea.theme, .characters, .structure, .premise, .conflict, .world, .outline])
    func eachCategorySuppliesItsDramaticPurposeToTheActualWritingRequest(area: WorkshopArea) throws {
        let request = MaterialWritingRequest(entryID: UUID(), area: area, title: "作者的资料", text: "",
            scope: .init(kind: .draft), instruction: "", notes: [], conversation: [], currentProposal: nil,
            materials: [])
        let prepared = try MaterialWritingService.prepare(request)
        let packet = try object(prepared.input)
        let entry = try #require(packet["entry"] as? [String: Any])
        #expect(entry["kind"] as? String == area.title)
        #expect(entry["group"] as? String == area.materialGroup.title)
        // 主题、人物、情节 are tables; older types are written as they were.
        #expect(entry["form"] as? Bool == (area.pillar != nil))
        let fields = try #require(entry["fields"] as? [String])
        let focus = try #require(entry["focus"] as? [String])
        let guidance = fields.joined(separator: "\n") + focus.joined(separator: "\n")
        let expected: [String]
        switch area {
        case .premise: expected = ["核心假想", "一两句话", "起因", "核心动作", "归宿", "待决定"]
        case .theme: expected = ["主题", "意义的增长点", "与时代的关联", "怎样呈现", "冲突和结果", "只有一个主题", "不让人物直接说出来"]
        case .characters: expected = ["生理维度", "社会维度", "心理维度", "想要什么", "得不到会怎样", "压力下的选择", "弧光", "内部动机"]
        case .conflict: expected = ["对手", "环境", "内部心魔", "人物网", "依赖", "代价"]
        case .structure: expected = ["主动机线", "情节拐点", "升级冲突", "1/10", "10/10", "高潮与结局", "核心空间", "决定性瞬间"]
        case .world: expected = ["时代", "空间", "社会", "边界", "戏剧情境", "危机"]
        case .outline: expected = ["这一集", "因果", "选择", "上下集", "不扩写成正文"]
        default: expected = []
        }
        for concept in expected { #expect(guidance.contains(concept), "Missing concept: \(concept)") }
        #expect(!fields.isEmpty)
        #expect(!focus.isEmpty)
    }

    @Test func relationshipTrialPreservesItsSpecificTypeFactsAndScope() throws {
        let original = "两人是同父异母的姐妹。\n姐姐隐瞒账本去向。"
        let selected = "姐姐隐瞒账本去向。"
        let format = CreativeStoryMaterial(id: UUID(), group: .genre, kind: "故事类型", title: "旧作品规格",
            status: .current, text: "形式：互动游戏；题材：科幻；作者未定篇幅。")
        let laterEpisode = CreativeStoryMaterial(id: UUID(), group: .episodes, kind: "分集方案", title: "第8集梗概",
            status: .reference, text: "妹妹在第8集才找到失踪的账本。", episode: 8)
        let request = MaterialWritingRequest(entryID: UUID(), area: .relationships, title: "姐妹关系", text: original,
            scope: .init(kind: .selection, range: .init((original as NSString).range(of: selected))),
            instruction: "写清互相牵制的目标", notes: [], conversation: [], currentProposal: nil,
            materials: [format, laterEpisode])
        let packet = try object(MaterialWritingService.prepare(request).input)
        let entry = try #require(packet["entry"] as? [String: Any])
        #expect(entry["kind"] as? String == WorkshopArea.relationships.title)
        #expect(entry["text"] as? String == original)
        #expect((entry["focus"] as? [String])?.joined().contains("双方") == true)
        let scope = try #require(packet["scope"] as? [String: Any])
        let selection = try #require(scope["selection"] as? [String: Any])
        #expect(scope["kind"] as? String == "selection")
        #expect(selection["text"] as? String == selected)
        #expect(selection["before"] as? String == "两人是同父异母的姐妹。\n")
        let materials = try #require(packet["storyMaterials"] as? [[String: Any]])
        let sentFormat = try #require(materials.first { $0["title"] as? String == format.title })
        #expect(sentFormat["text"] as? String == format.text)
        #expect(sentFormat["binding"] as? Bool == true)
        let sentEpisode = try #require(materials.first { $0["title"] as? String == laterEpisode.title })
        #expect(sentEpisode["episode"] as? Int == 8)
        #expect(sentEpisode["binding"] as? Bool == false)
    }

    @Test func allCurrentPromptsUseTheThreeTablesAndDigestSendsMatchingKeys() throws {
        let episode = StoryDigestEpisode(id: UUID(), title: "第1集", ordinal: 1, text: "姐姐烧掉账本，妹妹失去了追查的线索。")
        let prepared = try StoryDigestService.prepare(episode: episode, materials: [])
        let packet = try object(prepared.input)
        let groups = try #require(packet["groups"] as? [[String: Any]])
        #expect(groups.compactMap { $0["key"] as? String } == ["theme", "characters", "plot"])
        for task in [StoryAITask.materialWriting, .creativeWriting, .storyDigest] {
            for group in groups {
                let title = try #require(group["title"] as? String)
                #expect(task.instruction.contains(title), "\(task.rawValue) is missing \(title)")
            }
        }
        #expect(StoryAITask.storyDigest.instruction.contains("不从一句台词推定全剧结论"))
        #expect(StoryAITask.storyDigest.instruction.contains("不为凑结构虚构因果"))
        #expect(StoryAITask.storyDigest.instruction.contains("不必输出"))
        #expect(StoryAITask.materialWriting.instruction.contains("entry.form 为 true"))
        #expect(StoryAITask.materialWriting.instruction.contains("待整理"))
        #expect(!StoryAITask.storyDigest.instruction.contains("direction 组"))
        #expect(!StoryAITask.materialWriting.instruction.contains("「故事类型」组"))
        #expect(!StoryAITask.materialWriting.instruction.contains("「故事方向」组"))
    }

    private func object(_ json: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }
}
