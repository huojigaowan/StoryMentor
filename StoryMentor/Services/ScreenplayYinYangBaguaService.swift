import CoreGraphics
import Foundation

/// 八卦方位的几何：卦位在计划上的落点。
enum ScreenplayYinYangBaguaService {
    /// 根据卦位计算推荐的落盘坐标 (x, y)
    static func position(for trigram: BaguaTrigram, boardCenter: CGPoint, ringRadius: CGFloat = 520) -> CGPoint {
        // 角度（0度为正上方）转换为笛卡尔坐标弧度：0度对应 y 负方向（上方），90度对应 x 正方向（右方）
        let rad = (trigram.angleDegrees - 90.0) * Double.pi / 180.0
        let x = boardCenter.x + CGFloat(cos(rad)) * ringRadius
        let y = boardCenter.y + CGFloat(sin(rad)) * ringRadius
        return CGPoint(x: max(60, x - ScreenplayBeat.defaultWidth / 2), y: max(60, y - ScreenplayBeat.defaultHeight / 2))
    }
}
