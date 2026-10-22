import Foundation

/// Prepare a complete, editable catalog before showing the panel and before
/// saving. Typography is not tied to US Letter or a particular font-size range.
@MainActor
enum ScreenplayElementStyleEditingPolicy {
    static func prepare(
        _ styles: [ScreenplayElementStyleDefinition],
        fallbackStyles: [ScreenplayElementStyleDefinition] = [],
        format: StoryProjectFormat = .standard,
        restoreMissingBuiltIns: Bool = true
    ) -> [ScreenplayElementStyleDefinition] {
        let defaults = ScreenplayElementStyleDefinition.defaultStyles(for: format)
        var seen = Set<String>()
        var result = styles.map { original in
            var style = original
            if style.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !seen.insert(style.id).inserted {
                style.id = "custom.\(UUID().uuidString.lowercased())"
                style.isBuiltIn = false
                seen.insert(style.id)
            }
            let preset = defaults.first { $0.id == style.id }
                ?? defaults.first { $0.baseType == style.baseType }
                ?? style
            let previous = fallbackStyles.first { $0.id == style.id } ?? preset
            let fallback = normalized(previous, fallback: preset)
            return normalized(style, fallback: fallback)
        }
        if restoreMissingBuiltIns {
            let removed = ScreenplayElementCatalog.removedIDs
            result += defaults.filter { !seen.contains($0.id) && !removed.contains($0.id) }
        }
        let validIDs = Set(result.map(\.id))
        for index in result.indices {
            if !validIDs.contains(result[index].nextStyleID) {
                result[index].nextStyleID = result[index].id
            }
        }
        // Resolve a newly edited shortcut before an existing owner's shortcut.
        // On initial preparation, custom conflicts yield to built-in bindings.
        let priorities = result.map { style in
            let previous = fallbackStyles.first { $0.id == style.id }
                ?? defaults.first { $0.id == style.id }
            let changed = previous.map { shortcutSignature($0) != shortcutSignature(style) } ?? true
            return (changed ? 2 : 0) + (style.isBuiltIn ? 0 : 1)
        }
        let shortcutOrder = result.indices.sorted { lhs, rhs in
            let left = priorities[lhs], right = priorities[rhs]
            return left == right ? lhs < rhs : left > right
        }
        for index in shortcutOrder {
            // Optional shortcut problems must not prevent typography saving.
            // Keep a previous valid combination, or leave the shortcut unset.
            if shortcutIssue(for: result[index], in: result) != nil {
                let previous = fallbackStyles.first { $0.id == result[index].id }
                    ?? defaults.first { $0.id == result[index].id }
                var replacement = result[index]
                replacement.shortcutKey = previous?.shortcutKey ?? ""
                if let previous {
                    replacement.shortcutUsesCommand = previous.shortcutUsesCommand
                    replacement.shortcutUsesControl = previous.shortcutUsesControl
                    replacement.shortcutUsesOption = previous.shortcutUsesOption
                    replacement.shortcutUsesShift = previous.shortcutUsesShift
                }
                if shortcutIssue(for: replacement, in: result) != nil {
                    replacement.shortcutKey = ""
                }
                result[index] = replacement
            }
        }
        return result
    }

    private static func shortcutSignature(_ style: ScreenplayElementStyleDefinition) -> String {
        "\(style.shortcutKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())|\(style.shortcutUsesCommand)|\(style.shortcutUsesControl)|\(style.shortcutUsesOption)|\(style.shortcutUsesShift)"
    }

    static func shortcutIssue(
        for style: ScreenplayElementStyleDefinition,
        in styles: [ScreenplayElementStyleDefinition]
    ) -> String? {
        let key = style.shortcutKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        guard key.count == 1,
              style.shortcutUsesCommand || style.shortcutUsesControl
                || style.shortcutUsesOption || style.shortcutUsesShift else {
            return "快捷键需使用单个字符和修饰键；保存时保留原快捷键，文字与版式正常保存。"
        }
        let conflict = styles.contains { other in
            other.id != style.id && !(other.isBuiltIn && style.isBuiltIn)
                && other.shortcutKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == key.uppercased()
                && other.shortcutUsesCommand == style.shortcutUsesCommand
                && other.shortcutUsesControl == style.shortcutUsesControl
                && other.shortcutUsesOption == style.shortcutUsesOption
                && other.shortcutUsesShift == style.shortcutUsesShift
        }
        return conflict
            ? "快捷键与其他元素重复；保存时保留可用的原快捷键，文字与版式正常保存。"
            : nil
    }

    private static func normalized(
        _ original: ScreenplayElementStyleDefinition,
        fallback: ScreenplayElementStyleDefinition
    ) -> ScreenplayElementStyleDefinition {
        var style = original
        if style.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            style.name = fallback.displayName
        }
        if style.fontName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            style.fontName = fallback.fontName
        }
        if !style.fontSize.isFinite || style.fontSize <= 0 {
            style.fontSize = fallback.fontSize
        }
        if !style.leftIndentInches.isFinite || !style.rightBoundaryInches.isFinite
            || style.rightBoundaryInches <= style.leftIndentInches {
            style.leftIndentInches = fallback.leftIndentInches
            style.rightBoundaryInches = fallback.rightBoundaryInches
        }
        if !style.spacingBefore.isFinite || style.spacingBefore < 0 {
            style.spacingBefore = fallback.spacingBefore
        }
        if !style.spacingAfter.isFinite || style.spacingAfter < 0 {
            style.spacingAfter = fallback.spacingAfter
        }
        if !style.lineSpacing.isFinite || style.lineSpacing <= 0 {
            style.lineSpacing = fallback.lineSpacing
        }
        style.shortcutKey = style.shortcutKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hex = style.customColorHex?.trimmingCharacters(in: .whitespacesAndNewlines), !hex.isEmpty {
            style.customColorHex = hex
        } else {
            style.customColorHex = nil
        }
        return style
    }
}
