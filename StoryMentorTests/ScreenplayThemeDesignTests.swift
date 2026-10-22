import Foundation
import Testing
@testable import StoryMentor

@MainActor @Suite(.serialized)
struct ScreenplayThemeDesignTests {

    @Test func testParseValidProposals() throws {
        let json = """
        {
            "proposals": [
                {
                    "genre": "叙事型前提 · 商业Logline",
                    "theoryBasis": "约翰·特鲁比三要素 ＋ 布莱克·斯奈德《救猫咪》",
                    "premise": "当一名失业父亲为了病危妻子被迫接下危险运输时，他意外卷入跨国人体实验阴谋，必须在屈从保命与揭发真相之间做出抉择。",
                    "breakdown": "【开启事件】妻子临产与失业窘迫 + 【主角界定】底层爱家男人 + 【结局走向】铤而走险反抗阴谋",
                    "analysis": "救猫咪反讽张力强，锁定结局高潮必写场景。"
                },
                {
                    "genre": "论证型前提 · 主控思想",
                    "theoryBasis": "拉约什·埃格里「人物-冲突-结论」三段式命题法",
                    "premise": "对家庭的爱与懦弱本能，迫使底层小人物对抗资本强权，最终以牺牲自我换取人性救赎。",
                    "breakdown": "【人物性格】爱与懦弱 导致 【冲突】对抗强权 导致 【结论】精神救赎",
                    "analysis": "X 导致 Y 句式，严守单一性与作者笃信。"
                },
                {
                    "genre": "高概念困境 · 核心设计原则",
                    "theoryBasis": "迈克尔·克莱顿设计原则 ＋ 两难抉择",
                    "premise": "在AI垄断生存资源的未来，一名活体实验小白鼠必须决定是独善其身苟活，还是摧毁网络玉石俱焚。",
                    "breakdown": "【高概念设计】AI生物奴役 + 【核心两难】独活 vs 毁灭",
                    "analysis": "具有推演必然性，锁定终极两难抉择高潮。"
                }
            ],
            "summary": "提炼出的 3 组方案"
        }
        """

        let result = try ScreenplayThemeDesignService.parseProposals(from: json)
        #expect(result.count == 3)
        #expect(result[0].genre == "叙事型前提 · 商业Logline")
        #expect(result[0].theoryBasis.contains("特鲁比"))
        #expect(result[1].genre == "论证型前提 · 主控思想")
        #expect(result[1].theoryBasis.contains("埃格里"))
        #expect(result[2].genre == "高概念困境 · 核心设计原则")
    }

    @Test func testParseInvalidJSONThrows() {
        let invalid = "{ invalid json }"
        #expect(throws: Error.self) {
            _ = try ScreenplayThemeDesignService.parseProposals(from: invalid)
        }
    }

    @Test func testCreativePreviewThemeDesignFlow() async throws {
        var plan = ScreenplayStoryPlan()
        plan.beats.append(ScreenplayBeat(title: "主角失业窘迫", body: "连住院费都交不起", x: 100, y: 100))
        plan.beats.append(ScreenplayBeat(title: "神秘组织招募", body: "承诺只要完成一趟地下运送即可获巨款", x: 200, y: 200))

        let client = CreativePreviewClient()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))

        let proposals = try await ScreenplayThemeDesignService.generate(
            plan: plan,
            frame: "现代悬疑都市剧",
            store: store,
            client: client
        )

        #expect(proposals.count == 3)
        #expect(!proposals[0].premise.isEmpty)
        #expect(!proposals[1].breakdown.isEmpty)
        #expect(!proposals[2].analysis.isEmpty)
    }

    @Test func testWritePremisePreservesHistory() {
        var plan = ScreenplayStoryPlan()
        plan.ensurePremise()
        #expect(plan.premise != nil)

        // 第一版
        plan.keepPremiseVersion(plan.premiseText ?? "")
        if let idx = plan.beats.firstIndex(where: \.isPremise) {
            plan.beats[idx].body = "第一版一句话前提"
        }
        #expect(plan.premiseText == "第一版一句话前提")

        // 采用新方案
        let proposal = ThemeDesignProposal(
            genre: "叙事型前提",
            theoryBasis: "特鲁比三要素",
            premise: "第二版AI生成的前提",
            breakdown: "拆解",
            analysis: "分析"
        )

        plan.keepPremiseVersion(plan.premiseText ?? "")
        if let idx = plan.beats.firstIndex(where: \.isPremise) {
            plan.beats[idx].body = proposal.premise
        }

        #expect(plan.premiseText == "第二版AI生成的前提")
        #expect(plan.premiseVersions.contains("第一版一句话前提"))
    }
}
