import Foundation
import Testing
@testable import StoryMentor

/// AI 协作稿沿用作者原稿的中文写法：“夜，符纸铺后灶。”“脚店后堂。”这样的场景标题，
/// 以及对白里带“把”的人物发言。这些必须被认成场景标题、人物名和对白。
@MainActor
struct ChineseScreenplayRecognitionTests {
    private func types(_ text: String) -> [String: FountainElementType] {
        var result: [String: FountainElementType] = [:]
        for paragraph in FountainParser.paragraphs(in: text) where !paragraph.trimmedText.isEmpty {
            result[paragraph.trimmedText] = paragraph.inferredType
        }
        return result
    }

    private let excerpt = """
    夜，符纸铺后灶。

    门帘一掀，符纸铺老板探进头。

    老板
    三郎，脚店那边有人找。魏家的管事。

    脚店后堂。

    魏家管事坐在条凳上，面前摊着一份契纸。见沈砚进来，把契往前一推。

    管事
    你妹妹的灵契到期了。魏家要续。

    沈砚
    我要是不签呢？

    管事
    不签也行。魏家把沈禾转给城东刘家，刘家正缺个能听地脉响的养灵童，出价比魏家高。

    沈砚
    我把那行划了。

    管事笑了一下。

    管事
    行。晌午前。
    """

    @Test func timeAndPlaceLinesAreSceneHeadings() {
        let found = types("夜，符纸铺后灶。\n\n沈砚拿长柄勺搅了两圈。\n\n次日，魏家大院\n\n门开了。")
        #expect(found["夜，符纸铺后灶。"] == .sceneHeading)
        #expect(found["次日，魏家大院"] == .sceneHeading)
        #expect(found["沈砚拿长柄勺搅了两圈。"] == .action)
    }

    @Test func timeLinesThatAreSentencesStayAction() {
        let found = types("夜，风很大。\n\n日，他走进后堂。\n\n夜，沈砚走进符纸铺。")
        #expect(found["夜，风很大。"] == .action)
        #expect(found["日，他走进后堂。"] == .action)
        #expect(found["夜，沈砚走进符纸铺。"] == .action)
    }

    @Test func standaloneLocationLineIsASceneHeading() {
        let found = types(excerpt)
        #expect(found["脚店后堂。"] == .sceneHeading)
        #expect(found["夜，符纸铺后灶。"] == .sceneHeading)
    }

    @Test func aShortAnswerUnderACueIsNotAHeading() {
        #expect(types("沈砚\n祠堂。")["祠堂。"] == .dialogue)
        #expect(types("沈砚\n\n祠堂。")["祠堂。"] == .dialogue)
        // 地点名紧贴着下一行时是人物名，不是场景标题。
        #expect(types("守门\n你站住。")["守门"] != .sceneHeading)
    }

    @Test func sceneListFollowsChineseHeadings() {
        let scenes = FountainParser.scenes(in: excerpt)
        #expect(scenes.map(\.heading) == ["夜，符纸铺后灶。", "脚店后堂。"])
        #expect(!scenes.contains { $0.heading == "未建立场景标题" })
    }

    @Test func aCueStaysACueWhenItsSpeechContainsBaOrIsLong() {
        let parsed = FountainParser.paragraphs(in: excerpt).filter { !$0.trimmedText.isEmpty }
        let speakers = parsed.filter { $0.inferredType == .character }.map(\.trimmedText)
        #expect(speakers == ["老板", "管事", "沈砚", "管事", "沈砚", "管事"])
        let long = "不签也行。魏家把沈禾转给城东刘家，刘家正缺个能听地脉响的养灵童，出价比魏家高。"
        #expect(parsed.first { $0.trimmedText == long }?.inferredType == .dialogue)
        #expect(parsed.first { $0.trimmedText == "我把那行划了。" }?.inferredType == .dialogue)
    }

    @Test func firstPersonSpeechWithBaIsDialogueEvenForANewName() {
        let parsed = FountainParser.paragraphs(in: "沈砚\n我把那行划了。")
        #expect(parsed.first { $0.trimmedText == "沈砚" }?.inferredType == .character)
        #expect(parsed.first { $0.trimmedText == "我把那行划了。" }?.inferredType == .dialogue)
    }

    @Test func narrationAfterANameStaysAction() {
        let parsed = FountainParser.paragraphs(in: "张伟\n她走进房间，把灯打开。")
        #expect(parsed.first { $0.trimmedText == "张伟" }?.inferredType == .action)
        #expect(parsed.first { $0.trimmedText == "她走进房间，把灯打开。" }?.inferredType == .action)
    }

    @Test func actionLinesThatStartWithACueNameStayAction() {
        let found = types(excerpt)
        #expect(found["管事笑了一下。"] == .action)
    }

    @Test func aPrefixMatchNeverCopiesACueStyleOntoNeighbouringAction() {
        let text = "魏家管事坐下。\n\n管事笑了一下。\n\n管事\n你妹妹的灵契到期了。"
        let paragraphs = FountainParser.paragraphs(in: text)
        let cue = paragraphs.first { $0.trimmedText == "管事" }!
        let sentence = paragraphs.first { $0.trimmedText == "管事笑了一下。" }!
        let characterID = ScreenplayElementStyleID.character
        let result = ScreenplayParagraphAssignmentReconciler.reconcile(
            paragraphs: paragraphs,
            previous: [ScreenplayParagraphElementAssignment(
                paragraphIndex: cue.index, elementStyleID: characterID, textFingerprint: "管事")],
            attributedStyleIDs: [:],
            validStyleIDs: [characterID, ScreenplayElementStyleID.action]
        )
        #expect(result.first { $0.paragraphIndex == cue.index }?.elementStyleID == characterID)
        #expect(!result.contains { $0.paragraphIndex == sentence.index })
    }

    @Test func typingAfterACueNameStillFollowsItsOwnAssignment() {
        // “管”→“管事”：原来那段文字已经不在文档里，样式跟着这一段走。
        let paragraphs = FountainParser.paragraphs(in: "管事")
        let characterID = ScreenplayElementStyleID.character
        let result = ScreenplayParagraphAssignmentReconciler.reconcile(
            paragraphs: paragraphs,
            previous: [ScreenplayParagraphElementAssignment(
                paragraphIndex: 0, elementStyleID: characterID, textFingerprint: "管")],
            attributedStyleIDs: [:],
            validStyleIDs: [characterID, ScreenplayElementStyleID.action]
        )
        #expect(result.first { $0.paragraphIndex == 0 }?.elementStyleID == characterID)
    }

    // MARK: 带场号、场景序号的中文场景标题

    @Test func numberedProductionSlugsInAnyOrderAreSceneHeadings() {
        let headings = [
            "**1-1荒郊雪地 日 外**",
            "**3-1 顾府门前 日 外**",
            "**10-1 日 内 顾氏总号**",
            "10-3 日 内 顾府·偏院",
            "第1集 2-3 正厅 夜 内",
            "1-1 顾府正厅",
            "12. 码头 夜 外",
            "3-2 回廊 夜外",
            "场景一 花果山 日 外",
            "场景四 水帘洞内 日",
            "场景十三 三星洞 三更 内",
            "场景一",
            "第一场：灵霄殿（日/内）",
            "第3场 花果山 涧边 日/外",
            "顾府正厅 日 内",
            "**内. 顾府 - 日**",
            "场景1：顾府正厅 - 日 - 内",
            "1-4 雨巷 — 夜 — 外",
            "顾府正厅 - 日 - 内",
        ]
        for heading in headings {
            #expect(FountainParser.isSceneHeading(heading), "\(heading)")
            // 作者的原行不被改写：加粗、场号、语序都保留。
            #expect(FountainParser.localizedSceneHeading(heading) == heading, "\(heading)")
        }
        let parts = FountainParser.sceneHeadingComponents("**10-1 日 内 顾氏总号**")
        #expect(parts?.locationKind == .interior)
        #expect(parts?.locationName == "顾氏总号")
        #expect(parts?.timeOfDay == "日")
        #expect(FountainParser.sceneHeadingComponents("1-1荒郊雪地 日 外")?.locationKind == .exterior)
        // 横线只是分隔：地点是“顾府正厅”，不是“顾府正厅 - -”；间隔号留在地名里。
        let dashed = FountainParser.sceneHeadingComponents("场景1：顾府正厅 - 日 - 内")
        #expect(dashed?.locationName == "顾府正厅")
        #expect(dashed?.timeOfDay == "日")
        #expect(dashed?.locationKind == .interior)
        #expect(FountainParser.sceneHeadingComponents("10-3 日 内 顾府·偏院")?.locationName == "顾府·偏院")
    }

    @Test func sentencesThatLookNumberedStayAction() {
        let lines = [
            "第一场雪落下来了。",
            "场景一片狼藉。",
            "第二场 戏开始了",
            "第一 我们要冷静",
            "1. 拿起刀",
            "1. 他走进来 日 外",
            "他 日 内",
            "今天是1-1的比分。",
            "1-1 他说：快走 日 内",
            "2-1 比分是三比一",
            "**人物：沈清晏，顾珩，安若初，婴儿**",
            "**第一集**",
            "沈清晏（疑惑）：小姐？",
        ]
        for line in lines {
            #expect(!FountainParser.isSceneHeading(line), "\(line)")
        }
    }

    @Test func importedMarkdownScriptListsItsScenes() {
        let text = """
        **第一集**

        **1-1荒郊雪地 日 外**

        **人物：沈清晏，顾珩，安若初，婴儿**

        △风雪漫天，一支并蒂莲主簪掉在雪地上。

        沈清晏VO：若有来世，我定要让这对狗男女血债血偿！

        **1-2城门口 日 外**

        张怀月（疑惑）：小姐？

        **10-1 日 内 顾氏总号**

        顾珩翻着账本。
        """
        let scenes = FountainParser.scenes(in: text)
        #expect(scenes.count == 3)
        #expect(scenes.allSatisfy { $0.hasHeading })
        #expect(scenes.map { FountainParser.displaySceneHeading($0.heading) }
                == ["1-1荒郊雪地 日 外", "1-2城门口 日 外", "10-1 日 内 顾氏总号"])
        // 侧栏显示去掉加粗；场景快照保留原行，替换场景时原样写回。
        #expect(scenes.first?.heading == "**1-1荒郊雪地 日 外**")
    }

    @Test func aDraftWithoutHeadingsHasNoRealScene() {
        let scenes = FountainParser.scenes(in: "沈砚拿长柄勺搅了两圈。\n\n他手一抖。")
        #expect(scenes.count == 1)
        #expect(scenes.first?.hasHeading == false)
        #expect(FountainParser.scenes(in: "场景一 花果山 日 外\n\n石猴落地。").first?.hasHeading == true)
    }
}
