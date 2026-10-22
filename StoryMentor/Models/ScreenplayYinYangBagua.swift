import CoreGraphics
import Foundation
import SwiftUI

/// 太极两仪属性：阳（显性推进、主观欲望、公开行动、建构秩序）与阴（隐性反噬、潜意识恐惧、隐藏代价、解构毁灭）
enum TaijiPolarity: String, Codable, CaseIterable, Identifiable, Sendable {
    case yang = "阳"
    case yin = "阴"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .yang: return "阳仪 · 情真显行（立主脑）"
        case .yin: return "阴仪 · 机变关隘（生波澜）"
        }
    }

    var subtitle: String {
        switch self {
        case .yang: return "主脑志向 · 显豁情真 · 破套生发"
        case .yin: return "暗伏关目 · 草蛇灰线 · 造化反噬"
        }
    }

    var color: Color {
        switch self {
        case .yang: return Color(red: 0.96, green: 0.80, blue: 0.38)
        case .yin: return Color(red: 0.40, green: 0.72, blue: 0.98)
        }
    }

    var symbol: String {
        switch self {
        case .yang: return "sun.max.fill"
        case .yin: return "moon.stars.fill"
        }
    }
}

/// 八卦阵八个卦位定义，结合传统易经生克与经典编剧结构极限制约
enum BaguaTrigram: String, Codable, CaseIterable, Identifiable, Sendable {
    case qian = "乾"
    case kun = "坤"
    case zhen = "震"
    case xun = "巽"
    case kan = "坎"
    case li = "离"
    case gen = "艮"
    case dui = "兑"

    var id: String { rawValue }

    /// 卦象符号
    var symbol: String {
        switch self {
        case .qian: return "☰"
        case .kun: return "☷"
        case .zhen: return "☳"
        case .xun: return "☴"
        case .kan: return "☵"
        case .li: return "☲"
        case .gen: return "☶"
        case .dui: return "☱"
        }
    }

    /// 五行与自然意象
    var elementImage: String {
        switch self {
        case .qian: return "天 · 金"
        case .kun: return "地 · 土"
        case .zhen: return "雷 · 木"
        case .xun: return "风 · 木"
        case .kan: return "水 · 水"
        case .li: return "火 · 火"
        case .gen: return "山 · 土"
        case .dui: return "泽 · 金"
        }
    }

    /// 李渔《闲情偶寄》东方戏曲法门
    var dramaticRole: String {
        switch self {
        case .zhen: return "【脱套奇发 · 破题立机】"
        case .xun: return "【密针细线 · 草蛇灰线】"
        case .li: return "【重机趣 · 关目显豁】"
        case .kun: return "【贵显浅 · 本色厚德】"
        case .dui: return "【动情魄 · 啼笑相感】"
        case .qian: return "【立极则 · 统摄风骨】"
        case .kan: return "【生波澜 · 跌宕险阻】"
        case .gen: return "【减头绪 · 关隘顿挫】"
        }
    }

    /// 李渔《闲情偶寄·词曲部》戏剧指要
    var craftConstraintSummary: String {
        switch self {
        case .zhen: return "李渔云：词曲之变，贵在脱套。陈言务去，洗发新意。发端奇拔突兀，一声惊雷劈开局势，立起主脑。"
        case .xun: return "李渔云：密针线，暗中照顾。如草蛇灰线，行万里而不失其统。先于未然之前，伏其机而不露。"
        case .li: return "李渔云：填词全在机趣，机趣者词曲之灵魂。关目显豁，如火洞照，当面对质，令人拍案惊奇。"
        case .kun: return "李渔云：贵显浅，本色当行。话须通俗，意要深远。情真意切，生旦净丑皆承载于世情人伦之厚土。"
        case .dui: return "李渔云：动人情魄者，全在啼笑交感。悦乐之后生悲，极悲之中寓喜，欢谑悲喜，泽润人心。"
        case .qian: return "李渔云：一篇之终，必有大义立于其间。乾纲天理，善人心，敦风化，统摄全篇风骨神理。"
        case .kan: return "李渔云：生波澜，一折一波。若一马平川，径情直遂，观者索然。必使舟行险滩，峰回路转。"
        case .gen: return "李渔云：减头绪，截断芜杂。头绪纷繁则主脑不彰。关山横阻，抑扬顿挫，止于当止，引而不发。"
        }
    }

    /// 在圆盘上的角度（以正上方为 0 度，顺时针排列）
    var angleDegrees: Double {
        switch self {
        case .li: return 0.0        // 正南 / 上方：火明高照
        case .kun: return 45.0      // 西南 / 右上
        case .dui: return 90.0      // 正西 / 正右
        case .qian: return 135.0    // 西北 / 右下
        case .kan: return 180.0     // 正北 / 正下：深水深渊
        case .gen: return 225.0     // 东北 / 左下
        case .zhen: return 270.0    // 正东 / 正左：震雷初生
        case .xun: return 315.0     // 东南 / 左上
        }
    }

    /// 卦位对冲互搏卦（先天八卦相对之位）
    var oppositeTrigram: BaguaTrigram {
        switch self {
        case .li: return .kan
        case .kan: return .li
        case .qian: return .kun
        case .kun: return .qian
        case .zhen: return .xun
        case .xun: return .zhen
        case .gen: return .dui
        case .dui: return .gen
        }
    }

    /// 专属东方阵法主题色
    var themeColor: Color {
        switch self {
        case .qian: return Color(red: 1.00, green: 0.84, blue: 0.38) // 琉璃金
        case .kun: return Color(red: 0.88, green: 0.68, blue: 0.48)  // 赭石褐
        case .zhen: return Color(red: 0.36, green: 0.90, blue: 0.58) // 苍木绿
        case .xun: return Color(red: 0.28, green: 0.86, blue: 0.82)  // 碧风青
        case .kan: return Color(red: 0.38, green: 0.68, blue: 1.00)  // 深渊蓝
        case .li: return Color(red: 1.00, green: 0.44, blue: 0.40)   // 离火朱红
        case .gen: return Color(red: 0.82, green: 0.74, blue: 0.46)  // 沉山橄榄
        case .dui: return Color(red: 0.96, green: 0.58, blue: 0.78)  // 泽悦桃粉
        }
    }

    /// 阴阳两仪属性归属
    var polarity: TaijiPolarity {
        switch self {
        case .qian, .zhen, .kan, .gen: return .yang
        case .kun, .xun, .li, .dui: return .yin
        }
    }

    /// 对应节拍板推荐卡片颜色
    var suggestedBeatColor: ScreenplayBeatColor {
        switch self {
        case .qian: return .yellow
        case .kun: return .brown
        case .zhen: return .green
        case .xun: return .teal
        case .kan: return .blue
        case .li: return .red
        case .gen: return .olive
        case .dui: return .pink
        }
    }
}

/// 八卦创作工坊的四大东方戏剧设计维度（宗李渔《闲情偶寄》）：立主脑、生旦谱、周天折、排场录
enum BaguaDesignAspect: String, CaseIterable, Identifiable, Sendable {
    case theme = "立主脑"       // 李渔：凡作传奇，第一要立主脑（一人一事）
    case characters = "生旦谱"   // 李渔：生旦净丑，当行本色
    case plot = "周天折"         // 李渔：传奇八折，草蛇灰线
    case episodes = "排场录"     // 李渔：出出立关目，紧打慢唱，锁尾留扣

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .theme: return "circle.lefthalf.filled"
        case .characters: return "person.2.fill"
        case .plot: return "scroll.fill"
        case .episodes: return "list.bullet.rectangle.portrait.fill"
        }
    }

    var liYuSubtitle: String {
        switch self {
        case .theme: return "立主脑第一 · 一人一事"
        case .characters: return "生旦净丑 · 当行本色"
        case .plot: return "周天八折 · 密针波澜"
        case .episodes: return "出目排场 · 锁尾留扣"
        }
    }
}
