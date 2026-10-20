import SwiftUI

/// A shared surface for custom navigation and compact action containers.
/// Manuscript pages, long-form text, and native sidebars keep their own surfaces.
/// Nearby instances belong in the same `GlassEffectContainer` at their call site.
private struct StudioGlassSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency || contrast == .increased {
            content
                .background(.background, in: shape)
                .overlay {
                    shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : 0.16), lineWidth: 1)
                        .allowsHitTesting(false)
                }
        } else {
            content.glassEffect(.regular, in: shape)
        }
    }
}

extension View {
    /// Call after sizing and padding the complete control group, not individual rows.
    func studioGlassSurface(cornerRadius: CGFloat = 12) -> some View {
        modifier(StudioGlassSurface(cornerRadius: cornerRadius))
    }
}
