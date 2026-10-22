import CoreGraphics
import Foundation
import Testing
@testable import StoryMentor

/// 八卦页的几何、阴阳、规划模式与设计维度。旧的一次性阴阳推演已经删掉，
/// 起卦演算的测试在 `BaguaZhouTianTests.swift`。
@MainActor @Suite(.serialized)
struct ScreenplayYinYangBaguaTests {
    @Test func baguaTrigramsCoverageAndGeometry() {
        let trigrams = BaguaTrigram.allCases
        #expect(trigrams.count == 8)

        // 验证每个卦位具有独立的符号与角度
        let symbols = Set(trigrams.map(\.symbol))
        #expect(symbols.count == 8)

        let angles = Set(trigrams.map(\.angleDegrees))
        #expect(angles.count == 8)

        // 离火在正上方（0度），坎水在正下方（180度）
        #expect(BaguaTrigram.li.angleDegrees == 0.0)
        #expect(BaguaTrigram.kan.angleDegrees == 180.0)
        #expect(BaguaTrigram.zhen.angleDegrees == 270.0)
        #expect(BaguaTrigram.dui.angleDegrees == 90.0)

        // 验证极坐标计算：以 (500, 500) 为圆心，离卦（0度，正上）的 y 坐标应小于圆心 y
        let center = CGPoint(x: 500, y: 500)
        let posLi = ScreenplayYinYangBaguaService.position(for: .li, boardCenter: center, ringRadius: 300)
        #expect(posLi.y < center.y)

        let posKan = ScreenplayYinYangBaguaService.position(for: .kan, boardCenter: center, ringRadius: 300)
        #expect(posKan.y > center.y)
    }

    @Test func taijiPolarityEnumIntegrity() {
        let polarities = TaijiPolarity.allCases
        #expect(polarities.count == 2)
        #expect(TaijiPolarity.yang.rawValue == "阳")
        #expect(TaijiPolarity.yin.rawValue == "阴")
        #expect(TaijiPolarity.yang.symbol == "sun.max.fill")
        #expect(TaijiPolarity.yin.symbol == "moon.stars.fill")
    }

    @Test func screenplayPlanningModeBaguaIntegrity() {
        let modes = ScreenplayPlanningMode.allCases
        #expect(modes.count == 2)
        #expect(modes.contains(.bagua))
        #expect(ScreenplayPlanningMode.bagua.displayTitle == "故事")
        #expect(ScreenplayPlanningMode.bagua.hidesScript == true)
        #expect(ScreenplayPlanningMode.script.hidesScript == false)
    }

    @Test func baguaDesignAspectsCoverTheFourDimensions() {
        let aspects = BaguaDesignAspect.allCases
        #expect(aspects.count == 4)
        #expect(aspects.map(\.rawValue) == ["立主脑", "生旦谱", "周天折", "排场录"])
        // 每一道推演工序都落在一个设计维度上；问卦、起卦、立世界不属于四维
        #expect(BaguaRitualStage.oracle.aspect == .theme)
        #expect(BaguaRitualStage.personas.aspect == .characters)
        #expect(BaguaRitualStage.arc.aspect == .plot)
        #expect(BaguaRitualStage.episodes.aspect == .episodes)
        #expect(BaguaRitualStage.world.aspect == nil)
    }
}
