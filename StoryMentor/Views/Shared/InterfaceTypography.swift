import AppKit
import SwiftUI

/// Application chrome only. Manuscript, screenplay and export typography have their own stores.
nonisolated struct InterfaceTypography: Equatable {
    static let familyKey = "storymentor.interface.fontFamily"
    static let scaleKey = "storymentor.interface.textScale"
    static let boldKey = "storymentor.interface.boldText"
    static let scaleRange = 0.9...1.5

    var family = ""
    var scale = 1.0
    var boldText = false

    var effectiveScale: Double {
        scale.isFinite ? min(Self.scaleRange.upperBound, max(Self.scaleRange.lowerBound, scale)) : 1
    }

    static func read(from defaults: UserDefaults) -> Self {
        Self(family: defaults.string(forKey: familyKey) ?? "",
             scale: (defaults.object(forKey: scaleKey) as? Double) ?? 1,
             boldText: defaults.bool(forKey: boldKey))
    }

    func pointSize(_ base: CGFloat) -> CGFloat { base * effectiveScale }

    @MainActor
    func nativeFont(size: CGFloat, weight: NSFont.Weight = .regular, monospaced: Bool = false) -> NSFont {
        let size = pointSize(size)
        let resolvedWeight: NSFont.Weight = boldText ? max(weight, .semibold) : weight
        let fallback = monospaced
            ? NSFont.monospacedSystemFont(ofSize: size, weight: resolvedWeight)
            : NSFont.systemFont(ofSize: size, weight: resolvedWeight)
        guard !family.isEmpty else { return fallback }
        // Select the requested weight within the family; unsupported families fall back safely.
        let fontWeight = resolvedWeight >= .bold ? 9 : (resolvedWeight >= .semibold ? 8 : (resolvedWeight >= .medium ? 6 : 5))
        return NSFontManager.shared.font(withFamily: family, traits: [], weight: fontWeight, size: size)
            ?? NSFont(name: family, size: size)
            ?? fallback
    }

    @MainActor
    func font(_ style: InterfaceTextStyle) -> Font {
        var font = Font(nativeFont(size: style.size, weight: style.nativeWeight, monospaced: style.isMonospaced))
        if style.isItalic { font = font.italic() }
        if style.hasMonospacedDigits { font = font.monospacedDigit() }
        return font
    }
}

/// Retains each component's hierarchy while resolving its family and scale centrally.
nonisolated struct InterfaceTextStyle {
    var size: CGFloat
    var nativeWeight: NSFont.Weight = .regular
    var isMonospaced = false
    var isItalic = false
    var hasMonospacedDigits = false

    static let title = Self(size: 22)
    static let title2 = Self(size: 17)
    static let title3 = Self(size: 15)
    static let headline = Self(size: 13, nativeWeight: .bold)
    static let body = Self(size: 13)
    static let callout = Self(size: 12)
    static let subheadline = Self(size: 11)
    static let footnote = Self(size: 10)
    static let caption = Self(size: 10)
    static let caption2 = Self(size: 10)

    static func system(size: CGFloat, weight: NSFont.Weight = .regular, design: Font.Design = .default) -> Self {
        Self(size: size, nativeWeight: weight, isMonospaced: design == .monospaced)
    }

    static func system(_ style: Self, design: Font.Design = .default) -> Self {
        var result = style
        result.isMonospaced = design == .monospaced
        return result
    }

    func weight(_ weight: NSFont.Weight) -> Self {
        var result = self
        result.nativeWeight = weight
        return result
    }

    func bold() -> Self { weight(.bold) }

    func italic() -> Self {
        var result = self
        result.isItalic = true
        return result
    }

    func monospacedDigit() -> Self {
        var result = self
        result.hasMonospacedDigits = true
        return result
    }
}

private nonisolated struct InterfaceTypographyKey: EnvironmentKey {
    static let defaultValue = InterfaceTypography()
}

extension EnvironmentValues {
    nonisolated var interfaceTypography: InterfaceTypography {
        get { self[InterfaceTypographyKey.self] }
        set { self[InterfaceTypographyKey.self] = newValue }
    }
}

private struct InterfaceTypographyPreferences: ViewModifier {
    @AppStorage(InterfaceTypography.familyKey) private var family = ""
    @AppStorage(InterfaceTypography.scaleKey) private var scale = 1.0
    @AppStorage(InterfaceTypography.boldKey) private var boldText = false

    func body(content: Content) -> some View {
        let typography = InterfaceTypography(family: family, scale: scale, boldText: boldText)
        content
            .environment(\.interfaceTypography, typography)
            .font(typography.font(.body))
            .environment(\.defaultMinListRowHeight, typography.pointSize(24))
    }
}

private struct InterfaceFontModifier: ViewModifier {
    @Environment(\.interfaceTypography) private var typography
    let style: InterfaceTextStyle

    nonisolated init(style: InterfaceTextStyle) {
        self.style = style
        self._typography = Environment(\.interfaceTypography)
    }

    func body(content: Content) -> some View {
        content.font(typography.font(style))
    }
}

private struct InterfaceMinHeightModifier: ViewModifier {
    @Environment(\.interfaceTypography) private var typography
    let height: CGFloat

    func body(content: Content) -> some View {
        content.frame(minHeight: height * max(1, typography.effectiveScale))
    }
}

extension View {
    /// Install at every scene or independently hosted SwiftUI root.
    func interfaceTypographyPreferences() -> some View {
        modifier(InterfaceTypographyPreferences())
    }

    nonisolated func interfaceFont(_ style: InterfaceTextStyle) -> some View {
        modifier(InterfaceFontModifier(style: style))
    }

    /// Text-bearing chrome can grow without changing document or canvas coordinates.
    func interfaceMinHeight(_ height: CGFloat) -> some View {
        modifier(InterfaceMinHeightModifier(height: height))
    }
}
