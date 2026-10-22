import AppKit
import SwiftUI

/// 剧本元素现代视觉色彩体系
///
/// 针对编剧长时期写作的护眼舒适度与认知效率设计：
/// 1. 场景标题：醒目的冰川蓝/群青，凸显剧本时空锚点与场次切换
/// 2. 人物角色：温暖明媚的琥珀金/杏黄，一眼辨认对话发起者
/// 3. 对白台词：高对比纯净霜白/浓黑，令台词清晰跃然纸上
/// 4. 动作叙述：温润护眼的月影灰白/深石墨，大段动作描写不刺眼、不抢戏
/// 5. 括号修白：轻柔优雅的丁香淡紫，指示表演情绪而不干扰主视线
/// 6. 转场切分：鲜明活力的珊瑚粉红，清晰标记视听转场
/// 7. 镜头视点：清亮薄荷天青，区分运镜指示
/// 8. 歌词律动：清新嫩草绿，呈现韵律段落
/// 9. 备忘注释：便签暖金黄，温和提醒幕后要点
enum ScreenplayElementPalette {

    // MARK: - 暗色纸张（深色模式）默认色彩 (Hex)
    enum DarkHex {
        static let sceneHeading = "#60A5FA"   // 冰川青蓝 (Blue 400) - 场景结构锚点
        static let character    = "#FBBF24"   // 琥珀金 (Amber 400) - 角色发言主体
        static let dialogue     = "#FFFFFF"   // 纯净霜白 - 台词纯净高对比
        static let action       = "#D1D5DB"   // 月影灰白 (Gray 300) - 动作温润护眼
        static let parenthetical = "#C084FC"   // 丁香紫 (Purple 400) - 修白轻柔指示
        static let transition   = "#F87171"   // 珊瑚粉红 (Red 400) - 转场界标
        static let shot         = "#38BDF8"   // 薄荷水青 (Sky 400) - 镜头视点
        static let lyrics       = "#4ADE80"   // 嫩叶翠绿 (Green 400) - 歌词韵律
        static let section      = "#A855F7"   // 华丽大幕紫 (Purple 500) - 分幕大纲
        static let synopsis     = "#9CA3AF"   // 云雾中灰 (Gray 400) - 故事梗概
        static let note         = "#FDE047"   // 便签亮黄 (Yellow 300) - 幕后备忘
        static let general      = "#E5E7EB"   // 通用常规浅灰
    }

    // MARK: - 亮色纸张（浅色模式）默认色彩 (Hex)
    enum LightHex {
        static let sceneHeading = "#1D4ED8"   // 普鲁士深蓝 (Blue 700) - 沉稳有力
        static let character    = "#B45309"   // 暖金栗褐 (Amber 700) - 鲜明不浮夸
        static let dialogue     = "#111827"   // 浓郁纯墨黑 (Gray 900) - 台词深黑
        static let action       = "#374151"   // 优雅深石墨灰 (Gray 700) - 动作舒适长读
        static let parenthetical = "#7E22CE"   // 雅致深紫罗兰 (Purple 700) - 修白温和
        static let transition   = "#DC2626"   // 胭脂深绯红 (Red 600) - 醒目转场
        static let shot         = "#0D9488"   // 墨玉碧青 (Teal 600) - 镜头视点
        static let lyrics       = "#15803D"   // 浓郁墨绿 (Green 700) - 歌词诗意
        static let section      = "#6B21A8"   // 尊贵深紫 (Purple 800) - 分幕大纲
        static let synopsis     = "#4B5563"   // 沉稳铅灰 (Gray 600) - 梗概副文
        static let note         = "#A16207"   // 暖芥末黄褐 (Yellow 700) - 备忘注释
        static let general      = "#1F2937"   // 通用常规深色
    }

    /// 获取特定元素类型在深色/浅色模式下的默认 Hex 颜色
    static func defaultHex(for baseType: FountainElementType, isDark: Bool) -> String {
        if isDark {
            switch baseType {
            case .sceneHeading:  return DarkHex.sceneHeading
            case .character:     return DarkHex.character
            case .dialogue:      return DarkHex.dialogue
            case .action:        return DarkHex.action
            case .parenthetical: return DarkHex.parenthetical
            case .transition:    return DarkHex.transition
            case .shot:          return DarkHex.shot
            case .lyrics:        return DarkHex.lyrics
            case .section:       return DarkHex.section
            case .synopsis:      return DarkHex.synopsis
            case .note:          return DarkHex.note
            case .dualDialogue:  return DarkHex.character
            case .pageBreak:     return DarkHex.synopsis
            case .general:       return DarkHex.general
            }
        } else {
            switch baseType {
            case .sceneHeading:  return LightHex.sceneHeading
            case .character:     return LightHex.character
            case .dialogue:      return LightHex.dialogue
            case .action:        return LightHex.action
            case .parenthetical: return LightHex.parenthetical
            case .transition:    return LightHex.transition
            case .shot:          return LightHex.shot
            case .lyrics:        return LightHex.lyrics
            case .section:       return LightHex.section
            case .synopsis:      return LightHex.synopsis
            case .note:          return LightHex.note
            case .dualDialogue:  return LightHex.character
            case .pageBreak:     return LightHex.synopsis
            case .general:       return LightHex.general
            }
        }
    }

    /// 获取元素的有效 Hex 颜色（优先使用用户的自定义颜色，若未定义则根据深浅模式自动选用专业配色）
    static func hex(for style: ScreenplayElementStyleDefinition, isDark: Bool) -> String {
        if let custom = style.customColorHex?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return defaultHex(for: style.baseType, isDark: isDark)
    }

    /// 计算元素在编辑器纸张上的最终渲染颜色（NSColor）
    static func color(
        for style: ScreenplayElementStyleDefinition,
        paperColor: ScreenplayPaperColor,
        documentHex: String
    ) -> NSColor {
        // 如果用户在样式中单独指定了自定义颜色，直接使用该颜色
        if let custom = style.customColorHex?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty,
           let parsed = NSColor(studioHex: custom) {
            return parsed
        }

        // 如果用户显式指定了文档特殊的全局墨色（非默认黑色），并且不是自动模式，尊重用户选择
        if !ScreenplayPaperColor.isDefaultInk(documentHex),
           let userDocumentInk = NSColor(studioHex: documentHex) {
            return userDocumentInk
        }

        let hexValue = defaultHex(for: style.baseType, isDark: paperColor.isDark)
        if let elementColor = NSColor(studioHex: hexValue) {
            return elementColor
        }

        return paperColor.ink(for: documentHex)
    }

    /// SwiftUI 适用的元素代表颜色（供选择器、列表点缀、状态圆点使用）
    static func swiftUIColor(for baseType: FountainElementType, isDark: Bool) -> Color {
        let hex = defaultHex(for: baseType, isDark: isDark)
        if let ns = NSColor(studioHex: hex) {
            return Color(nsColor: ns)
        }
        return isDark ? .white : .black
    }

    /// SwiftUI 适用的样式代表颜色
    static func swiftUIColor(for style: ScreenplayElementStyleDefinition, isDark: Bool) -> Color {
        let hexValue = hex(for: style, isDark: isDark)
        if let ns = NSColor(studioHex: hexValue) {
            return Color(nsColor: ns)
        }
        return isDark ? .white : .black
    }
}
