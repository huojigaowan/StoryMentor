import AppKit
import SwiftUI

/// The 正文 paper on screen, from the 文库's theme (视图 › 主题): its
/// background is the paper, and its text colour the ink while the document
/// keeps the default black ink. The light or dark version follows the
/// window, unless 总是使用浅色主题. Only the screen changes: PDF export
/// draws no background and keeps the document's ink, so every export is
/// white whatever theme is chosen.
struct ScreenplayPaperColor: Equatable {
    static let white = ScreenplayPaperColor(red: 255, green: 255, blue: 255)

    /// sRGB, 0…255 each; the paper is always opaque.
    let red: Int
    let green: Int
    let blue: Int
    /// The theme's text colour, “#RRGGBB”; nil leaves the document's ink.
    var inkHex: String?
    /// 插入点: the ink, or the system accent.
    var caretUsesInk = false

    init(red: Int, green: Int, blue: Int) {
        self.red = min(255, max(0, red))
        self.green = min(255, max(0, green))
        self.blue = min(255, max(0, blue))
    }

    /// A colour made opaque sRGB. nil when it has no RGB values to give (a
    /// pattern image, for one).
    init?(_ color: NSColor) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        self.init(red: byte(rgb.redComponent), green: byte(rgb.greenComponent), blue: byte(rgb.blueComponent))
    }

    init?(hex: String) {
        var digits = Substring(hex.trimmingCharacters(in: .whitespaces))
        if digits.hasPrefix("#") { digits = digits.dropFirst() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = Int(digits, radix: 16) else { return nil }
        self.init(red: value >> 16 & 0xFF, green: value >> 8 & 0xFF, blue: value & 0xFF)
    }

    /// The page of a theme, light or dark.
    static func theme(_ theme: EditorTheme, dark: Bool) -> ScreenplayPaperColor {
        let palette = theme.palette(dark: dark)
        var paper = ScreenplayPaperColor(palette.background) ?? .white
        paper.inkHex = ScreenplayPaperColor(palette.text)?.hex
        return paper
    }

    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }

    var isWhite: Bool { red == 255 && green == 255 && blue == 255 }

    var paper: NSColor {
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }

    var swatch: Color { Color(nsColor: paper) }

    /// The theme's ink, when it has one.
    var ink: NSColor? { inkHex.flatMap(ScreenplayPaperColor.init(hex:))?.paper }

    /// What the text is written in: the theme's ink while the document keeps
    /// the default black, else the document's own colour.
    func ink(for documentHex: String) -> NSColor {
        if let ink, Self.isDefaultInk(documentHex) { return ink }
        return NSColor(studioHex: documentHex) ?? ink ?? ScreenplayEditorPalette.primaryText
    }

    static func isDefaultInk(_ hex: String) -> Bool {
        let digits = hex.trimmingCharacters(in: .whitespaces).uppercased()
        return digits.isEmpty || digits == "#000000" || digits == "000000"
    }

    var caret: NSColor { caretUsesInk ? (ink ?? ScreenplayEditorPalette.primaryText) : .controlAccentColor }

    /// The faint rule where one page ends.
    var pageRule: NSColor { tint.withAlphaComponent(0.28) }

    /// The outline of each sheet when pages are laid out one by one.
    var pageBorder: NSColor { tint.withAlphaComponent(0.45) }

    /// WCAG relative luminance, 0 (black) to 1 (white).
    var luminance: Double {
        func linear(_ value: Int) -> Double {
            let channel = Double(value) / 255
            return channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    var isDark: Bool { luminance < 0.18 }

    /// The paper's own hue, darker on a light paper and lighter on a dark
    /// one, so the rule and the outline show on any colour.
    private var tint: NSColor {
        let toward: CGFloat = isDark ? 1 : 0
        func mix(_ value: Int) -> CGFloat { CGFloat(value) / 255 * 0.55 + toward * 0.45 }
        return NSColor(srgbRed: mix(red), green: mix(green), blue: mix(blue), alpha: 1)
    }
}
