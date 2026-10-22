import Testing
import AppKit
import SwiftUI
@testable import StoryMentor

@Suite("ScreenplayElementPaletteTests")
@MainActor
struct ScreenplayElementPaletteTests {

    @Test func defaultElementColorsAreDistinctInDarkMode() {
        let types: [FountainElementType] = [
            .sceneHeading,
            .character,
            .dialogue,
            .action,
            .parenthetical,
            .transition,
            .shot,
            .lyrics,
            .note
        ]

        let colors = types.map { ScreenplayElementPalette.defaultHex(for: $0, isDark: true) }
        // 确保关键剧本元素色彩互不相同，具有高度区分性
        let uniqueColors = Set(colors)
        #expect(uniqueColors.count == types.count, "Each major screenplay element must have an intuitive distinct color")

        // 验证关键色彩意图
        #expect(ScreenplayElementPalette.defaultHex(for: .sceneHeading, isDark: true) == ScreenplayElementPalette.DarkHex.sceneHeading)
        #expect(ScreenplayElementPalette.defaultHex(for: .character, isDark: true) == ScreenplayElementPalette.DarkHex.character)
        #expect(ScreenplayElementPalette.defaultHex(for: .action, isDark: true) == ScreenplayElementPalette.DarkHex.action)
        #expect(ScreenplayElementPalette.defaultHex(for: .dialogue, isDark: true) == ScreenplayElementPalette.DarkHex.dialogue)
        #expect(ScreenplayElementPalette.defaultHex(for: .parenthetical, isDark: true) == ScreenplayElementPalette.DarkHex.parenthetical)
    }

    @Test func defaultElementColorsAreDistinctInLightMode() {
        let heading = ScreenplayElementPalette.defaultHex(for: .sceneHeading, isDark: false)
        let character = ScreenplayElementPalette.defaultHex(for: .character, isDark: false)
        let action = ScreenplayElementPalette.defaultHex(for: .action, isDark: false)
        let dialogue = ScreenplayElementPalette.defaultHex(for: .dialogue, isDark: false)

        #expect(heading != character)
        #expect(character != action)
        #expect(action != dialogue)
    }

    @Test func customColorHexOverridesDefaultSemanticColor() {
        var style = ScreenplayElementStyleDefinition.defaultStyle(id: ScreenplayElementStyleID.sceneHeading)!
        style.customColorHex = "#FF00FF"

        let paper = ScreenplayPaperColor.white
        let color = ScreenplayElementPalette.color(for: style, paperColor: paper, documentHex: "#000000")
        let hex = ScreenplayPaperColor(color)?.hex
        #expect(hex == "#FF00FF")
    }

    @Test func styleDefinitionDecodesWithoutCustomColorHex() throws {
        // 模拟旧版本没有 customColorHex 的 JSON
        let json = """
        {
            "id": "builtin.scene-heading",
            "name": "场景标题",
            "baseTypeRawValue": "场景标题",
            "fontName": "Songti SC",
            "fontSize": 16,
            "isBold": true,
            "isItalic": false,
            "isUppercase": true,
            "alignment": "left",
            "leftIndentInches": 1.5,
            "rightBoundaryInches": 7.5,
            "spacingBefore": 24,
            "spacingAfter": 0,
            "lineSpacing": 1.15,
            "nextStyleID": "builtin.action",
            "startsNewPage": false,
            "isBuiltIn": true,
            "shortcutKey": "1",
            "shortcutUsesCommand": true,
            "shortcutUsesControl": false,
            "shortcutUsesOption": false,
            "shortcutUsesShift": false
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(ScreenplayElementStyleDefinition.self, from: json)
        #expect(decoded.id == "builtin.scene-heading")
        #expect(decoded.customColorHex == nil)
    }
}
