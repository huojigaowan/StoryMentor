import CoreGraphics
import Foundation

/// 八卦页的选卦，与太极中宫在计划上的位置。
extension ScreenplayPlanningController {
    /// 切换选中的卦位：罗盘与详情栏都跟着这一处选中态走
    func selectTrigram(_ trigram: BaguaTrigram?) {
        baguaRitualSession.selectedTrigram = trigram
    }

    /// 计算当前八卦阵的中心坐标基准（严格以一句话故事为太极轴心）
    func baguaCenterPoint() -> CGPoint {
        if let premise = plan.beats.first(where: \.isPremise) {
            return CGPoint(x: premise.x + premise.width / 2, y: premise.y + premise.height / 2)
        }
        if let first = plan.beats.first {
            return CGPoint(x: first.x + first.width / 2, y: first.y + first.height / 2)
        }
        return CGPoint(x: 1200, y: 800)
    }
}
