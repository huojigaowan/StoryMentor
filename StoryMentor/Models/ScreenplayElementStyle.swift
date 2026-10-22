import AppKit
import Foundation

enum ScreenplayElementTextAlignment: String, CaseIterable, Codable, Hashable, Identifiable {
    case left
    case center
    case right

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .left: "左对齐"
        case .center: "居中"
        case .right: "右对齐"
        }
    }

    var nsTextAlignment: NSTextAlignment {
        switch self {
        case .left: .left
        case .center: .center
        case .right: .right
        }
    }
}

/// The four conventional font-face combinations shown by native writing apps.
/// The persisted screenplay schema keeps the existing bold/italic booleans;
/// this value only gives the Format menu one clear, mutually-exclusive choice.
enum ScreenplayElementFontStyle: String, CaseIterable, Hashable, Identifiable {
    case regular
    case bold
    case italic
    case boldItalic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .regular: "常规"
        case .bold: "粗体"
        case .italic: "斜体"
        case .boldItalic: "粗斜体"
        }
    }

    var isBold: Bool {
        self == .bold || self == .boldItalic
    }

    var isItalic: Bool {
        self == .italic || self == .boldItalic
    }

    init(isBold: Bool, isItalic: Bool) {
        switch (isBold, isItalic) {
        case (false, false): self = .regular
        case (true, false): self = .bold
        case (false, true): self = .italic
        case (true, true): self = .boldItalic
        }
    }
}

enum ScreenplayElementStyleID {
    static let general = "builtin.general"
    static let sceneHeading = "builtin.scene-heading"
    static let action = "builtin.action"
    static let character = "builtin.character"
    static let parenthetical = "builtin.parenthetical"
    static let dialogue = "builtin.dialogue"
    static let dualDialogue = "builtin.dual-dialogue"
    static let transition = "builtin.transition"
    static let shot = "builtin.shot"
    static let lyrics = "builtin.lyrics"
    static let section = "builtin.section"
    static let synopsis = "builtin.synopsis"
    static let note = "builtin.note"
    static let pageBreak = "builtin.page-break"
}

/// A compact screenplay-oriented catalog for the native Format menu.  The
/// editor may persist any previously chosen family, while the menu deliberately
/// includes Chinese reading faces alongside installed fixed-pitch families.
@MainActor
enum ScreenplayFontCatalog {
    static let installedFixedPitchFamilies: [String] = {
        let preferred = [
            "Songti SC",
            "PingFang SC",
            "Courier Final Draft",
            "Courier Prime",
            "Courier",
            "SF Mono",
            "Menlo",
            "Monaco",
        ]
        let available = Set(NSFontManager.shared.availableFontFamilies)
        let preferredAvailable = preferred.filter { available.contains($0) }
        let discovered = available.filter { family in
            guard let font = NSFont(name: family, size: 12) else { return false }
            return font.fontDescriptor.symbolicTraits.contains(.monoSpace)
        }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var seen = Set<String>()
        return (preferredAvailable + discovered).filter { seen.insert($0).inserted }
    }()
}

struct ScreenplayElementStyleDefinition: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var baseTypeRawValue: String

    var fontName: String
    var fontSize: Double
    var isBold: Bool
    var isItalic: Bool
    var isUppercase: Bool

    var alignment: ScreenplayElementTextAlignment
    var leftIndentInches: Double
    var rightBoundaryInches: Double
    var spacingBefore: Double
    var spacingAfter: Double
    var lineSpacing: Double

    var nextStyleID: String
    var startsNewPage: Bool
    var isBuiltIn: Bool

    var shortcutKey: String
    var shortcutUsesCommand: Bool
    var shortcutUsesControl: Bool
    var shortcutUsesOption: Bool
    var shortcutUsesShift: Bool
    var customColorHex: String? = nil

    init(
        id: String,
        name: String,
        baseTypeRawValue: String,
        fontName: String = "Songti SC",
        fontSize: Double = 13,
        isBold: Bool = false,
        isItalic: Bool = false,
        isUppercase: Bool = false,
        alignment: ScreenplayElementTextAlignment = .left,
        leftIndentInches: Double = 1.5,
        rightBoundaryInches: Double = 7.5,
        spacingBefore: Double = 0,
        spacingAfter: Double = 5,
        lineSpacing: Double = 1.15,
        nextStyleID: String,
        startsNewPage: Bool = false,
        isBuiltIn: Bool,
        shortcutKey: String = "",
        shortcutUsesCommand: Bool = true,
        shortcutUsesControl: Bool = false,
        shortcutUsesOption: Bool = false,
        shortcutUsesShift: Bool = false,
        customColorHex: String? = nil
    ) {
        self.id = id
        self.name = name
        self.baseTypeRawValue = baseTypeRawValue
        self.fontName = fontName
        self.fontSize = fontSize
        self.isBold = isBold
        self.isItalic = isItalic
        self.isUppercase = isUppercase
        self.alignment = alignment
        self.leftIndentInches = leftIndentInches
        self.rightBoundaryInches = rightBoundaryInches
        self.spacingBefore = spacingBefore
        self.spacingAfter = spacingAfter
        self.lineSpacing = lineSpacing
        self.nextStyleID = nextStyleID
        self.startsNewPage = startsNewPage
        self.isBuiltIn = isBuiltIn
        self.shortcutKey = shortcutKey
        self.shortcutUsesCommand = shortcutUsesCommand
        self.shortcutUsesControl = shortcutUsesControl
        self.shortcutUsesOption = shortcutUsesOption
        self.shortcutUsesShift = shortcutUsesShift
        self.customColorHex = customColorHex
    }

    var baseType: FountainElementType {
        get { FountainElementType(rawValue: baseTypeRawValue) ?? .action }
        set { baseTypeRawValue = newValue.rawValue }
    }

    var fontStyle: ScreenplayElementFontStyle {
        get {
            ScreenplayElementFontStyle(
                isBold: isBold,
                isItalic: isItalic
            )
        }
        set {
            isBold = newValue.isBold
            isItalic = newValue.isItalic
        }
    }

    static func defaultTextFormatting(
        for style: ScreenplayElementStyleDefinition,
        format: StoryProjectFormat = .standard
    ) -> ScreenplayElementStyleDefinition? {
        let presets = defaultStyles(for: format)
        return presets.first { $0.id == style.id }
            ?? presets.first { $0.baseType == style.baseType }
    }

    func hasSameTextFormatting(
        as other: ScreenplayElementStyleDefinition
    ) -> Bool {
        fontName == other.fontName
            && abs(fontSize - other.fontSize) < 0.01
            && fontStyle == other.fontStyle
            && isUppercase == other.isUppercase
            && alignment == other.alignment
            && customColorHex == other.customColorHex
    }

    mutating func applyTextFormatting(
        from other: ScreenplayElementStyleDefinition
    ) {
        fontName = other.fontName
        fontSize = other.fontSize
        fontStyle = other.fontStyle
        isUppercase = other.isUppercase
        alignment = other.alignment
        customColorHex = other.customColorHex
    }

    /// A persisted custom style may temporarily have an empty editable name.
    /// Editor chrome must still expose a useful element type at all times.
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return Self.defaultStyle(id: id)?.name ?? baseType.rawValue
    }

    var shortcutHint: String {
        let key = shortcutKey
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        guard !key.isEmpty else { return "未设置" }

        var parts: [String] = []
        if shortcutUsesControl { parts.append("⌃") }
        if shortcutUsesOption { parts.append("⌥") }
        if shortcutUsesShift { parts.append("⇧") }
        if shortcutUsesCommand { parts.append("⌘") }
        parts.append(key)
        return parts.joined()
    }

    static let defaultStyles: [ScreenplayElementStyleDefinition] = [
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.general,
            name: "常规",
            baseTypeRawValue: FountainElementType.general.rawValue,
            spacingAfter: 0,
            nextStyleID: ScreenplayElementStyleID.general,
            isBuiltIn: true,
            shortcutKey: "0"
        ),
        // 缩进和段距沿用 Final Draft：距离从纸张左缘起算，单位英寸。
        // 段前空白按 12 磅一行：场景标题 2 行，动作／人物／转场／镜头 1 行。
        // 中文没有大写效果，场景、人物、转场用粗体和字号区分，正文用宋体，比界面用的苹方更适合长读。
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.sceneHeading,
            name: "场景标题",
            baseTypeRawValue: FountainElementType.sceneHeading.rawValue,
            fontSize: 16,
            isBold: true,
            isUppercase: true,
            spacingBefore: 24,
            spacingAfter: 0,
            nextStyleID: ScreenplayElementStyleID.action,
            startsNewPage: false,
            isBuiltIn: true,
            shortcutKey: "1"
        ),
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.action,
            name: "动作",
            baseTypeRawValue: FountainElementType.action.rawValue,
            spacingBefore: 12,
            spacingAfter: 0,
            nextStyleID: ScreenplayElementStyleID.action,
            isBuiltIn: true,
            shortcutKey: "2"
        ),
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.character,
            name: "人物",
            baseTypeRawValue: FountainElementType.character.rawValue,
            fontSize: 14,
            isBold: true,
            isUppercase: true,
            leftIndentInches: 3.5,
            rightBoundaryInches: 7.25,
            spacingBefore: 12,
            spacingAfter: 0,
            nextStyleID: ScreenplayElementStyleID.dialogue,
            isBuiltIn: true,
            shortcutKey: "3"
        ),
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.parenthetical,
            name: "括注",
            baseTypeRawValue: FountainElementType.parenthetical.rawValue,
            fontSize: 11,
            leftIndentInches: 3.1,
            rightBoundaryInches: 5.5,
            spacingBefore: 0,
            spacingAfter: 0,
            nextStyleID: ScreenplayElementStyleID.dialogue,
            isBuiltIn: true,
            shortcutKey: "4"
        ),
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.dialogue,
            name: "对白",
            baseTypeRawValue: FountainElementType.dialogue.rawValue,
            leftIndentInches: 2.5,
            rightBoundaryInches: 6,
            spacingBefore: 0,
            spacingAfter: 0,
            nextStyleID: ScreenplayElementStyleID.action,
            isBuiltIn: true,
            shortcutKey: "5"
        ),
        // FD 的双人对白是左右并排分栏，单段模型无法表达，取人物同款缩进近似。
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.dualDialogue,
            name: "双人对白",
            baseTypeRawValue: FountainElementType.dualDialogue.rawValue,
            fontSize: 14,
            isBold: true,
            isUppercase: true,
            leftIndentInches: 3.5,
            rightBoundaryInches: 7.25,
            spacingBefore: 12,
            spacingAfter: 0,
            nextStyleID: ScreenplayElementStyleID.dialogue,
            isBuiltIn: true,
            shortcutKey: "D"
        ),
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.transition,
            name: "转场",
            baseTypeRawValue: FountainElementType.transition.rawValue,
            isBold: true,
            isUppercase: true,
            alignment: .right,
            leftIndentInches: 5.5,
            rightBoundaryInches: 7.1,
            spacingBefore: 12,
            spacingAfter: 0,
            nextStyleID: ScreenplayElementStyleID.sceneHeading,
            isBuiltIn: true,
            shortcutKey: "6"
        ),
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.shot,
            name: "镜头",
            baseTypeRawValue: FountainElementType.shot.rawValue,
            isBold: true,
            isUppercase: true,
            spacingBefore: 12,
            spacingAfter: 0,
            nextStyleID: ScreenplayElementStyleID.action,
            isBuiltIn: true,
            shortcutKey: "7"
        ),
        // 歌词与对白同缩进，用斜体区分（Fountain 扩展，FD 无此元素）。
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.lyrics,
            name: "歌词",
            baseTypeRawValue: FountainElementType.lyrics.rawValue,
            isItalic: true,
            leftIndentInches: 2.5,
            rightBoundaryInches: 6,
            spacingBefore: 2,
            spacingAfter: 8,
            nextStyleID: ScreenplayElementStyleID.lyrics,
            isBuiltIn: true,
            shortcutKey: ""
        ),
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.section,
            name: "段落标题",
            baseTypeRawValue: FountainElementType.section.rawValue,
            fontSize: 18,
            isBold: true,
            spacingBefore: 16,
            spacingAfter: 8,
            nextStyleID: ScreenplayElementStyleID.action,
            isBuiltIn: true
        ),
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.synopsis,
            name: "梗概",
            baseTypeRawValue: FountainElementType.synopsis.rawValue,
            fontSize: 12,
            isItalic: true,
            spacingBefore: 6,
            spacingAfter: 6,
            nextStyleID: ScreenplayElementStyleID.action,
            isBuiltIn: true,
            shortcutKey: "0",
            shortcutUsesControl: true
        ),
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.note,
            name: "注释",
            baseTypeRawValue: FountainElementType.note.rawValue,
            fontSize: 10,
            isItalic: true,
            spacingBefore: 3,
            spacingAfter: 3,
            nextStyleID: ScreenplayElementStyleID.note,
            isBuiltIn: true,
            shortcutKey: "4",
            shortcutUsesControl: true
        ),
        ScreenplayElementStyleDefinition(
            id: ScreenplayElementStyleID.pageBreak,
            name: "强制分页",
            baseTypeRawValue: FountainElementType.pageBreak.rawValue,
            spacingBefore: 0,
            spacingAfter: 0,
            nextStyleID: ScreenplayElementStyleID.action,
            isBuiltIn: true
        )
    ]

    static func defaultStyle(
        id: String
    ) -> ScreenplayElementStyleDefinition? {
        defaultStyles.first { $0.id == id }
    }

    static func defaultStyles(for format: StoryProjectFormat) -> [ScreenplayElementStyleDefinition] {
        format == .shortDrama ? ScreenplayProjectFormatStore.shortDramaStyles : defaultStyles
    }

    /// Final Draft puts Summary on ⌘⌃0 and Note on ⌘⌃4. Earlier builds had
    /// 注释 on ⌘⌃0 and 梗概 on nothing; a shortcut the author set stays.
    static func migratingToFinalDraftOutlineShortcuts(
        _ styles: [ScreenplayElementStyleDefinition]
    ) -> [ScreenplayElementStyleDefinition] {
        func isControlCommand(_ style: ScreenplayElementStyleDefinition, _ key: String) -> Bool {
            style.shortcutKey == key && style.shortcutUsesCommand && style.shortcutUsesControl
                && !style.shortcutUsesOption && !style.shortcutUsesShift
        }
        var migrated = styles
        if let note = migrated.firstIndex(where: { $0.id == ScreenplayElementStyleID.note && $0.isBuiltIn }),
           isControlCommand(migrated[note], "0"),
           !migrated.contains(where: { isControlCommand($0, "4") }) {
            migrated[note].shortcutKey = "4"
        }
        if let synopsis = migrated.firstIndex(where: { $0.id == ScreenplayElementStyleID.synopsis && $0.isBuiltIn }),
           migrated[synopsis].shortcutKey.trimmingCharacters(in: .whitespaces).isEmpty,
           !migrated.contains(where: { isControlCommand($0, "0") }) {
            migrated[synopsis].shortcutKey = "0"
            migrated[synopsis].shortcutUsesCommand = true
            migrated[synopsis].shortcutUsesControl = true
            migrated[synopsis].shortcutUsesOption = false
            migrated[synopsis].shortcutUsesShift = false
        }
        return migrated
    }

    static func migratingLegacyDefaults(
        in styles: [ScreenplayElementStyleDefinition]
    ) -> [ScreenplayElementStyleDefinition] {
        styles.map { style in
            var migrated = style
            // v6：Final Draft 的 Return 默认是 Action -> Action。只修复
            // 旧版未自定义的动作签名，作者改过排版的样式保持原样。
            if migrated.isBuiltIn,
               migrated.id == ScreenplayElementStyleID.action,
               migrated.nextStyleID == ScreenplayElementStyleID.character,
               migrated.fontName == "Courier Final Draft",
               migrated.fontSize == 12,
               !migrated.isBold,
               !migrated.isItalic,
               !migrated.isUppercase,
               migrated.alignment == .left,
               migrated.leftIndentInches == 1.5,
               migrated.rightBoundaryInches == 7.5,
               ((migrated.spacingBefore == 12 && migrated.spacingAfter == 0) ||
                (migrated.spacingBefore == 8 && migrated.spacingAfter == 8)) {
                migrated.nextStyleID = ScreenplayElementStyleID.action
            }
            // v5：全量对齐 Final Draft 国际标准。凡命中任一历史默认签名的
            // 内置样式，整体重置为 FD 值；作者真正改过的字段全部保留。
            if migrated.isBuiltIn {
                migrated = migratingToFDStandardTypography(migrated)
            }
            return migrated
        }
    }

    private static func isClose(_ lhs: Double, _ rhs: Double) -> Bool {
        abs(lhs - rhs) < 0.001
    }

    private struct FDTypographySignature: Hashable {
        var alignment: ScreenplayElementTextAlignment
        var left: Double
        var right: Double
        var isBold: Bool
        var isItalic: Bool
        var before: Double
        var after: Double
    }

    private static func signature(
        of style: ScreenplayElementStyleDefinition
    ) -> FDTypographySignature {
        FDTypographySignature(
            alignment: style.alignment,
            left: style.leftIndentInches,
            right: style.rightBoundaryInches,
            isBold: style.isBold,
            isItalic: style.isItalic,
            before: style.spacingBefore,
            after: style.spacingAfter
        )
    }

    /// 历史默认签名、上一版段距，以及短剧苹方预设 → 当前 Final Draft 标准。
    /// 未命中的即视为作者自定义，原样保留。预设字体才改回 Courier。
    static func migratingToFDStandardTypography(
        _ style: ScreenplayElementStyleDefinition
    ) -> ScreenplayElementStyleDefinition {
        guard let fdTarget = defaultStyle(id: style.id) else { return style }
        let current = signature(of: style)
        let known: Set<FDTypographySignature>
        switch style.id {
        case ScreenplayElementStyleID.sceneHeading:
            known = [
                .init(alignment: .left, left: 1.5, right: 7.5, isBold: false, isItalic: false, before: 24, after: 0),
                .init(alignment: .left, left: 1.5, right: 7.5, isBold: false, isItalic: false, before: 12, after: 6),
                .init(alignment: .left, left: 1.5, right: 7.5, isBold: true, isItalic: false, before: 24, after: 0),
                .init(alignment: .left, left: 1.5, right: 7.5, isBold: true, isItalic: false, before: 20, after: 10),
            ]
        case ScreenplayElementStyleID.action:
            known = [
                .init(alignment: .left, left: 1.5, right: 7.5, isBold: false, isItalic: false, before: 12, after: 0),
                .init(alignment: .left, left: 1.5, right: 7.5, isBold: false, isItalic: false, before: 6, after: 6),
                .init(alignment: .left, left: 1.5, right: 7.5, isBold: false, isItalic: false, before: 8, after: 8),
            ]
        case ScreenplayElementStyleID.character, ScreenplayElementStyleID.dualDialogue:
            known = [
                .init(alignment: .left, left: 3.5, right: 7.25, isBold: false, isItalic: false, before: 12, after: 0),
                .init(alignment: .left, left: 3.5, right: 7.25, isBold: false, isItalic: false, before: 6, after: 0),
                .init(alignment: .left, left: 3.5, right: 7.25, isBold: true, isItalic: false, before: 12, after: 0),
                .init(alignment: .center, left: 3.2, right: 5.3, isBold: true, isItalic: false, before: 10, after: 2),
                .init(alignment: .center, left: 3.5, right: 7.25, isBold: true, isItalic: false, before: 10, after: 2),
            ]
        case ScreenplayElementStyleID.parenthetical:
            known = [
                .init(alignment: .left, left: 3.0, right: 5.5, isBold: false, isItalic: false, before: 0, after: 0),
                .init(alignment: .left, left: 3.1, right: 5.4, isBold: false, isItalic: false, before: 2, after: 2),
                .init(alignment: .center, left: 3.3, right: 5.2, isBold: false, isItalic: false, before: 2, after: 2),
            ]
        case ScreenplayElementStyleID.dialogue:
            known = [
                .init(alignment: .left, left: 2.5, right: 6.0, isBold: false, isItalic: false, before: 0, after: 6),
                .init(alignment: .center, left: 2.5, right: 6.0, isBold: false, isItalic: false, before: 0, after: 6),
                .init(alignment: .left, left: 2.5, right: 6.0, isBold: false, isItalic: false, before: 0, after: 10),
                .init(alignment: .center, left: 2.5, right: 6.0, isBold: false, isItalic: false, before: 0, after: 10),
                .init(alignment: .center, left: 3.0, right: 5.5, isBold: false, isItalic: false, before: 0, after: 10),
            ]
        case ScreenplayElementStyleID.transition:
            known = [
                .init(alignment: .right, left: 5.5, right: 7.1, isBold: false, isItalic: false, before: 12, after: 0),
                .init(alignment: .right, left: 5.5, right: 7.1, isBold: false, isItalic: false, before: 6, after: 6),
                .init(alignment: .right, left: 5.5, right: 7.1, isBold: true, isItalic: false, before: 12, after: 0),
                .init(alignment: .right, left: 5.0, right: 7.5, isBold: true, isItalic: false, before: 12, after: 10),
            ]
        case ScreenplayElementStyleID.shot:
            known = [
                .init(alignment: .left, left: 1.5, right: 7.5, isBold: false, isItalic: false, before: 12, after: 0),
                .init(alignment: .left, left: 1.5, right: 7.5, isBold: false, isItalic: false, before: 6, after: 6),
                .init(alignment: .left, left: 1.5, right: 7.5, isBold: true, isItalic: false, before: 12, after: 0),
                .init(alignment: .left, left: 1.5, right: 7.5, isBold: true, isItalic: false, before: 12, after: 6),
            ]
        case ScreenplayElementStyleID.lyrics:
            known = [
                .init(alignment: .left, left: 2.5, right: 6.0, isBold: false, isItalic: false, before: 0, after: 6),
                .init(alignment: .left, left: 2.5, right: 6.0, isBold: false, isItalic: true, before: 2, after: 8),
                .init(alignment: .center, left: 3.0, right: 5.5, isBold: false, isItalic: true, before: 2, after: 8),
            ]
        default:
            known = []
        }
        let matchesKnown = known.contains {
            $0.alignment == current.alignment
                && isClose($0.left, current.left)
                && isClose($0.right, current.right)
                && $0.isBold == current.isBold
                && $0.isItalic == current.isItalic
                && isClose($0.before, current.before)
                && isClose($0.after, current.after)
        }
        guard matchesKnown || isShortDramaPreset(style) else { return style }
        return applyingFDTypography(fdTarget, onto: style)
    }

    /// 短剧预设：苹方 12、行距 1.35、左边 48 磅（对白／括注 60 磅），
    /// 右边贴着 A4 页边。命中后整段回到 Final Draft。
    private static func isShortDramaPreset(
        _ style: ScreenplayElementStyleDefinition
    ) -> Bool {
        guard style.fontName == "PingFang SC",
              isClose(style.fontSize, 12),
              isClose(style.lineSpacing, 1.35),
              !style.isItalic,
              !style.isUppercase
        else { return false }
        let pageRight = (595.28 - 48) / 72
        let inset = 48.0 / 72
        let dialogueInset = 60.0 / 72
        guard isClose(style.rightBoundaryInches, pageRight) else { return false }
        switch style.baseType {
        case .sceneHeading, .section:
            return style.isBold
                && style.alignment == .left
                && isClose(style.leftIndentInches, inset)
                && isClose(style.spacingBefore, 8)
                && isClose(style.spacingAfter, 6)
        case .character, .dualDialogue:
            return style.isBold
                && style.alignment == .left
                && isClose(style.leftIndentInches, inset)
                && isClose(style.spacingBefore, 4)
                && isClose(style.spacingAfter, 0)
        case .dialogue:
            return !style.isBold
                && style.alignment == .left
                && isClose(style.leftIndentInches, dialogueInset)
                && isClose(style.spacingBefore, 0)
                && isClose(style.spacingAfter, 4)
        case .parenthetical:
            return !style.isBold
                && style.alignment == .left
                && isClose(style.leftIndentInches, dialogueInset)
                && isClose(style.spacingBefore, 0)
                && isClose(style.spacingAfter, 0)
        case .transition:
            return !style.isBold
                && style.alignment == .right
                && isClose(style.leftIndentInches, inset)
                && isClose(style.spacingBefore, 0)
                && isClose(style.spacingAfter, 4)
        default:
            return !style.isBold
                && style.alignment == .left
                && isClose(style.leftIndentInches, inset)
                && isClose(style.spacingBefore, 0)
                && isClose(style.spacingAfter, 4)
        }
    }

    private static func applyingFDTypography(
        _ target: ScreenplayElementStyleDefinition,
        onto style: ScreenplayElementStyleDefinition
    ) -> ScreenplayElementStyleDefinition {
        var migrated = style
        migrated.alignment = target.alignment
        migrated.leftIndentInches = target.leftIndentInches
        migrated.rightBoundaryInches = target.rightBoundaryInches
        migrated.isBold = target.isBold
        migrated.isItalic = target.isItalic
        migrated.isUppercase = target.isUppercase
        migrated.spacingBefore = target.spacingBefore
        migrated.spacingAfter = target.spacingAfter
        let presetFaces: Set<String> = [
            "Courier Final Draft", "Courier Prime", "Courier", "PingFang SC", "Songti SC"
        ]
        if presetFaces.contains(style.fontName) {
            migrated.fontName = target.fontName
            migrated.fontSize = target.fontSize
            migrated.lineSpacing = target.lineSpacing
        }
        return migrated
    }

    /// Existing workspaces keep every author customization while gaining any
    /// built-in element introduced by a newer app version.
    /// PingFang is a UI face. Reading faces that are still on it move to Songti,
    /// which keeps a real bold and stays sharp at script sizes.
    static func migratingPingFangBodyToSongti(
        _ styles: [ScreenplayElementStyleDefinition]
    ) -> [ScreenplayElementStyleDefinition] {
        styles.map { style in
            guard style.fontName == "PingFang SC" else { return style }
            var copy = style
            copy.fontName = "Songti SC"
            return copy
        }
    }

    static func mergingMissingBuiltInStyles(
        into styles: [ScreenplayElementStyleDefinition],
        format: StoryProjectFormat = .standard
    ) -> [ScreenplayElementStyleDefinition] {
        let existingIDs = Set(styles.map(\.id))
        let removed = ScreenplayElementCatalog.removedIDs
        return styles + defaultStyles(for: format).filter { !existingIDs.contains($0.id) && !removed.contains($0.id) }
    }

    func customCopy(named customName: String? = nil) -> ScreenplayElementStyleDefinition {
        var copy = self
        copy.id = "custom.\(UUID().uuidString.lowercased())"
        copy.name = customName ?? "\(name) 副本"
        copy.isBuiltIn = false
        copy.shortcutKey = ""
        copy.shortcutUsesCommand = true
        copy.shortcutUsesControl = false
        copy.shortcutUsesOption = false
        copy.shortcutUsesShift = false
        return copy
    }
}

struct ScreenplayParagraphElementAssignment: Codable, Hashable, Identifiable {
    var id: UUID
    var paragraphIndex: Int
    var elementStyleID: String
    var textFingerprint: String

    init(
        id: UUID = UUID(),
        paragraphIndex: Int,
        elementStyleID: String,
        textFingerprint: String
    ) {
        self.id = id
        self.paragraphIndex = paragraphIndex
        self.elementStyleID = elementStyleID
        self.textFingerprint = textFingerprint
    }
}

/// Reconciles explicit element choices with TextKit attributes after edits.
/// The persisted assignment is the source of truth; attributed-string markers
/// only carry that identity across paragraph insertion and deletion.
enum ScreenplayParagraphAssignmentReconciler {
    /// Removes a known legacy corruption where a document-wide scene-heading
    /// assignment was copied onto nearly every physical line.  This is kept
    /// deliberately narrow: it needs a substantial assignment set and at
    /// least two Fountain action/character markers that conflict with the
    /// persisted heading style.  Non-heading assignments, including custom
    /// styles, are retained so an author's explicit choices survive cleanup.
    static func migratingLegacyBlanketSceneHeadingAssignments(
        _ assignments: [ScreenplayParagraphElementAssignment],
        paragraphs: [FountainParagraphSnapshot]
    ) -> [ScreenplayParagraphElementAssignment] {
        guard assignments.count >= 20,
              !paragraphs.isEmpty,
              Set(assignments.map(\.paragraphIndex)).count == assignments.count,
              Double(assignments.count) / Double(paragraphs.count) >= 0.9
        else { return assignments }

        let paragraphsByIndex = Dictionary(
            uniqueKeysWithValues: paragraphs.map { ($0.index, $0) }
        )
        guard assignments.allSatisfy({ assignment in
            guard let paragraph = paragraphsByIndex[assignment.paragraphIndex]
            else { return false }
            return assignment.textFingerprint == paragraph.trimmedText
        }) else { return assignments }

        let headingAssignments = assignments.filter {
            $0.elementStyleID == ScreenplayElementStyleID.sceneHeading
        }
        guard Double(headingAssignments.count) / Double(assignments.count) >= 0.9
        else { return assignments }

        let headingByIndex = Dictionary(
            uniqueKeysWithValues: headingAssignments.map { ($0.paragraphIndex, $0) }
        )
        let conflictingMarkers = paragraphs.filter { paragraph in
            let text = paragraph.trimmedText
            let hasFountainMarker = text.hasPrefix("!") || text.hasPrefix("@")
            return hasFountainMarker && headingByIndex[paragraph.index] != nil
        }
        guard conflictingMarkers.count >= 2 else { return assignments }

        return assignments.filter {
            $0.elementStyleID != ScreenplayElementStyleID.sceneHeading
        }
    }

    static func migratingLegacyBlanketActionAssignments(
        _ assignments: [ScreenplayParagraphElementAssignment],
        paragraphs: [FountainParagraphSnapshot]
    ) -> [ScreenplayParagraphElementAssignment] {
        guard !paragraphs.isEmpty,
              assignments.count == paragraphs.count,
              Set(assignments.map(\.paragraphIndex)).count == assignments.count,
              assignments.allSatisfy({
                  $0.elementStyleID == ScreenplayElementStyleID.action
              }) else {
            return assignments
        }

        let assignmentsByIndex = Dictionary(
            uniqueKeysWithValues: assignments.map { ($0.paragraphIndex, $0) }
        )
        guard paragraphs.allSatisfy({
            assignmentsByIndex[$0.index]?.textFingerprint
                == fingerprint($0.trimmedText)
        }), paragraphs.contains(where: {
            $0.inferredType != .action
        }) else {
            return assignments
        }
        return []
    }

    /// One index for a whole document. Matching used to filter the full
    /// assignment array once per paragraph, which froze the editor when a
    /// complete episode (hundreds of paragraphs, one assignment each) was
    /// pasted or imported.
    struct AssignmentLookup {
        let validStyleIDs: Set<String>
        let prefixWindow: Int
        /// 文档里现在仍整段存在的文字。按前缀把旧样式沿用到正在输入的段落，只用于
        /// “原来那段文字已经不在了”的情况；“管事”这个人物名还在，就不能把它的样式
        /// 套到旁边的“管事笑了一下。”上。
        let liveFingerprints: Set<String>
        private let byIndex: [Int: [ScreenplayParagraphElementAssignment]]
        private let exact: [String: [ScreenplayParagraphElementAssignment]]

        init(
            assignments: [ScreenplayParagraphElementAssignment],
            validStyleIDs: Set<String>,
            prefixWindow: Int,
            liveFingerprints: Set<String> = []
        ) {
            self.validStyleIDs = validStyleIDs
            self.prefixWindow = prefixWindow
            self.liveFingerprints = liveFingerprints
            var byIndex: [Int: [ScreenplayParagraphElementAssignment]] = [:]
            var exact: [String: [ScreenplayParagraphElementAssignment]] = [:]
            byIndex.reserveCapacity(assignments.count)
            for assignment in assignments where validStyleIDs.contains(assignment.elementStyleID) {
                byIndex[assignment.paragraphIndex, default: []].append(assignment)
                if !assignment.textFingerprint.isEmpty {
                    exact[assignment.textFingerprint, default: []].append(assignment)
                }
            }
            self.byIndex = byIndex
            self.exact = exact
        }

        func explicitStyleID(
            for paragraph: FountainParagraphSnapshot,
            attributedStyleID: String?,
            excluding used: Set<UUID> = []
        ) -> String? {
            if let assignment = match(paragraph, excluding: used) {
                return assignment.elementStyleID
            }
            if paragraph.inferredType == .sceneHeading
                || paragraph.inferredType == .transition
                || paragraph.inferredType == .shot {
                return nil
            }
            return attributedStyleID.flatMap {
                validStyleIDs.contains($0) ? $0 : nil
            }
        }

        func match(
            _ paragraph: FountainParagraphSnapshot,
            excluding used: Set<UUID> = []
        ) -> ScreenplayParagraphElementAssignment? {
            let paragraphFingerprint = ScreenplayParagraphAssignmentReconciler.fingerprint(paragraph.trimmedText)
            if paragraphFingerprint.isEmpty {
                return byIndex[paragraph.index]?.first { !used.contains($0.id) }
            }
            if let positional = byIndex[paragraph.index]?.first(where: {
                !used.contains($0.id)
                    && $0.textFingerprint == paragraphFingerprint
            }) {
                return positional
            }
            if let exactMatches = exact[paragraphFingerprint]?.filter({ !used.contains($0.id) }) {
                if exactMatches.count == 1 { return exactMatches[0] }
                if exactMatches.count > 1 { return nil }
            }
            guard prefixWindow > 0 else { return nil }
            var hit: ScreenplayParagraphElementAssignment?
            let lower = paragraph.index - prefixWindow
            let upper = paragraph.index + prefixWindow
            guard lower <= upper else { return nil }
            for index in lower...upper {
                guard let bucket = byIndex[index] else { continue }
                for assignment in bucket where !used.contains(assignment.id) && !assignment.textFingerprint.isEmpty {
                    let stored = assignment.textFingerprint
                    guard !liveFingerprints.contains(stored) else { continue }
                    guard paragraphFingerprint.hasPrefix(stored) || stored.hasPrefix(paragraphFingerprint) else { continue }
                    if hit != nil { return nil }
                    hit = assignment
                }
            }
            return hit
        }

        func first(
            at paragraphIndex: Int,
            styleID: String,
            excluding used: Set<UUID>
        ) -> ScreenplayParagraphElementAssignment? {
            byIndex[paragraphIndex]?.first {
                !used.contains($0.id) && $0.elementStyleID == styleID
            }
        }
    }

    static func reconcile(
        paragraphs: [FountainParagraphSnapshot],
        previous: [ScreenplayParagraphElementAssignment],
        attributedStyleIDs: [Int: String],
        validStyleIDs: Set<String>
    ) -> [ScreenplayParagraphElementAssignment] {
        let lookup = AssignmentLookup(
            assignments: previous,
            validStyleIDs: validStyleIDs,
            prefixWindow: 2,
            liveFingerprints: Set(paragraphs.map { fingerprint($0.trimmedText) })
        )
        var usedAssignmentIDs = Set<UUID>()
        var result: [ScreenplayParagraphElementAssignment] = []
        result.reserveCapacity(paragraphs.count)

        for paragraph in paragraphs {
            let attributedStyleID = attributedStyleIDs[paragraph.index]
                .flatMap { validStyleIDs.contains($0) ? $0 : nil }
            let previousAssignment = lookup.match(paragraph, excluding: usedAssignmentIDs)
            let styleID = previousAssignment?.elementStyleID ?? attributedStyleID
            guard let styleID else { continue }

            let reusable = previousAssignment.flatMap {
                $0.elementStyleID == styleID ? $0 : nil
            } ?? lookup.first(at: paragraph.index, styleID: styleID, excluding: usedAssignmentIDs)
            if let reusable {
                usedAssignmentIDs.insert(reusable.id)
            }
            result.append(
                ScreenplayParagraphElementAssignment(
                    id: reusable?.id ?? UUID(),
                    paragraphIndex: paragraph.index,
                    elementStyleID: styleID,
                    textFingerprint: fingerprint(paragraph.trimmedText)
                )
            )
        }

        return result
    }

    fileprivate static func fingerprint(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
