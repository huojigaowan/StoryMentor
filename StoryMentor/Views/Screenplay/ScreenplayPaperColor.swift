import AppKit
import SwiftUI

/// The colour of the 正文 paper on screen. The author picks it in the macOS
/// colour panel, once for the whole app. Only the screen changes: PDF export
/// draws no background, so every export is white whatever is chosen here.
/// The ink stays the document's dark text colour, on a dark paper too.
struct ScreenplayPaperColor: Equatable {
    /// "#RRGGBB"; empty until the author picks a colour.
    static let storageKey = "storymentor.paper.color"
    /// Where the previous version kept its preset papers (mist, warm, …).
    static let legacyThemeKey = "storymentor.paper.theme"
    static let white = ScreenplayPaperColor(red: 255, green: 255, blue: 255)

    /// sRGB, 0…255 each; the paper is always opaque.
    let red: Int
    let green: Int
    let blue: Int

    init(red: Int, green: Int, blue: Int) {
        self.red = min(255, max(0, red))
        self.green = min(255, max(0, green))
        self.blue = min(255, max(0, blue))
    }

    /// A colour from the panel, made opaque sRGB. nil when it has no RGB
    /// values to give (a pattern image, for one).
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

    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }

    /// The paper to show: the stored colour. Before the author has picked
    /// one, a tint chosen among the previous version's presets stays as it
    /// was, so the screen does not change by itself; otherwise white.
    static func resolve(stored: String, legacyTheme: String) -> ScreenplayPaperColor {
        ScreenplayPaperColor(hex: stored) ?? legacyPresets[legacyTheme] ?? .white
    }

    private static let legacyPresets: [String: ScreenplayPaperColor] = [
        "mist": ScreenplayPaperColor(red: 226, green: 234, blue: 241),
        "warm": ScreenplayPaperColor(red: 231, green: 227, blue: 216),
        "celadon": ScreenplayPaperColor(red: 222, green: 233, blue: 220),
        "gray": ScreenplayPaperColor(red: 229, green: 229, blue: 227),
    ]

    var isWhite: Bool { self == .white }

    var paper: NSColor {
        NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }

    var swatch: Color { Color(nsColor: paper) }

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

/// The macOS colour panel, working for the paper. While it is open from here
/// every colour picked in it goes to the paper. AppKit also ties the panel to
/// the focused text, both ways, and the papers cut both: the picked colour
/// reaches the text as well (`changeColor`, ignored by the script and 资料
/// papers), and moving the caret loads the ink into the panel
/// (`updateFontPanel`, skipped by the script paper while the panel is here;
/// otherwise the paper turns the colour of the ink).
@MainActor
final class ScreenplayPaperColorPanel: NSObject {
    static let shared = ScreenplayPaperColorPanel()

    private var apply: ((ScreenplayPaperColor) -> Void)?
    private var closeObserver: NSObjectProtocol?

    /// The panel is open for the paper.
    var isAttached: Bool { apply != nil }

    func show(current: ScreenplayPaperColor, apply: @escaping (ScreenplayPaperColor) -> Void) {
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.isContinuous = true
        // macOS would bring the panel back at the next launch, open but no
        // longer working for the paper.
        panel.isRestorable = false
        self.apply = apply
        panel.setTarget(self)
        panel.setAction(#selector(panelColorDidChange(_:)))
        // Open on the paper as it is. Setting the colour sends it on, so
        // only when the panel shows something else.
        if ScreenplayPaperColor(panel.color) != current { panel.color = current.paper }
        if closeObserver == nil {
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: panel, queue: .main
            ) { _ in
                MainActor.assumeIsolated { ScreenplayPaperColorPanel.shared.release() }
            }
        }
        panel.orderFront(nil)
    }

    /// The paper changed elsewhere (恢复白纸) while the panel is open: show
    /// that, so the next touch in the panel starts from it.
    func follow(_ color: ScreenplayPaperColor) {
        let panel = NSColorPanel.shared
        guard isAttached, ScreenplayPaperColor(panel.color) != color else { return }
        panel.color = color.paper
    }

    @objc private func panelColorDidChange(_ sender: NSColorPanel) {
        guard let color = ScreenplayPaperColor(sender.color) else { return }
        apply?(color)
    }

    /// Closed: the panel goes back to its usual set-up.
    private func release() {
        guard isAttached else { return }
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        apply = nil
    }
}
