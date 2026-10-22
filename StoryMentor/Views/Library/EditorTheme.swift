import AppKit
import Observation
import SwiftUI

/// A colour of a theme for the light and the dark window, as “#RRGGBB” or
/// “#RRGGBBAA”. nil leaves the definition to its default.
nonisolated struct ThemeColorPair: Codable, Hashable, Sendable {
    var light: String?
    var dark: String?

    init(light: String? = nil, dark: String? = nil) {
        self.light = light
        self.dark = dark
    }

    func hex(dark isDark: Bool) -> String? { isDark ? dark : light }

    func color(dark isDark: Bool) -> NSColor? { hex(dark: isDark).flatMap(Self.color(hex:)) }

    static func color(hex: String) -> NSColor? {
        var digits = Substring(hex.trimmingCharacters(in: .whitespaces))
        if digits.hasPrefix("#") { digits = digits.dropFirst() }
        guard digits.count == 6 || digits.count == 8, digits.allSatisfy(\.isHexDigit),
              let value = UInt64(digits, radix: 16) else { return nil }
        let rgb = digits.count == 8 ? value >> 8 : value
        let alpha = digits.count == 8 ? CGFloat(value & 0xFF) / 255 : 1
        return NSColor(srgbRed: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255,
                       blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
    }

    /// “#RRGGBB”, or “#RRGGBBAA” when the colour lets the page through.
    static func hex(_ color: NSColor) -> String? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        let alpha = byte(rgb.alphaComponent)
        let base = String(format: "#%02X%02X%02X", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent))
        return alpha == 255 ? base : base + String(format: "%02X", alpha)
    }
}

/// What Ulysses' 标记 table lists: each mark a theme gives colours and a
/// style. The text between marks takes the text colour, the marks the
/// mark colour (标签颜色), and the highlight colour sits behind it.
nonisolated enum ThemeDefinition: String, Codable, CaseIterable, Identifiable, CodingKeyRepresentable, Sendable {
    case heading1, heading2, heading3, heading4, heading5, heading6, divider
    case strong, emphasis, highlight, delete
    case unorderedList, orderedList, task, quote
    case link, image, footnote, tag
    case comment, commentBlock, code, codeBlock

    var id: String { rawValue }

    static func heading(_ level: Int) -> ThemeDefinition {
        [.heading1, .heading2, .heading3, .heading4, .heading5, .heading6][min(max(level, 1), 6) - 1]
    }

    var title: String {
        switch self {
        case .heading1: "标题"
        case .heading2: "小标题"
        case .heading3: "副标题"
        case .heading4: "二级副标题"
        case .heading5: "三级副标题"
        case .heading6: "四级副标题"
        case .divider: "分隔"
        case .strong: "粗体"
        case .emphasis: "重点"
        case .highlight: "突出显示"
        case .delete: "修正"
        case .unorderedList: "带虚线的列表"
        case .orderedList: "带数字的列表"
        case .task: "待办列表"
        case .quote: "引用块"
        case .link: "链接"
        case .image: "图片"
        case .footnote: "脚注"
        case .tag: "标签"
        case .comment: "注释"
        case .commentBlock: "注释块"
        case .code: "代码"
        case .codeBlock: "代码块"
        }
    }

    var shortcut: String {
        switch self {
        case .heading1: "⌘1"
        case .heading2: "⌘2"
        case .heading3: "⌘3"
        case .strong: "⌘B"
        case .emphasis: "⌘I"
        case .link: "⌘K"
        default: ""
        }
    }

    /// Rows of the table, a gap between each.
    static let sections: [[ThemeDefinition]] = [
        [.heading1, .heading2, .heading3, .heading4, .heading5, .heading6, .divider],
        [.strong, .emphasis, .highlight, .delete],
        [.unorderedList, .orderedList, .task, .quote],
        [.link, .image, .footnote, .tag],
        [.comment, .commentBlock, .code, .codeBlock],
    ]

    /// Headings and quotes can be set larger than the text.
    var hasSize: Bool {
        switch self {
        case .heading1, .heading2, .heading3, .heading4, .heading5, .heading6, .quote: true
        default: false
        }
    }

    /// Lines without words of their own take no underline or strike.
    var takesLineStyles: Bool {
        switch self {
        case .divider, .unorderedList, .orderedList, .task, .quote, .commentBlock: false
        default: true
        }
    }
}

/// Font sizes a definition can take, against the text (Ulysses' 大小).
nonisolated enum ThemeSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard, xs, s, m, l, xl, xxl, xxxl, xxxxl

    var id: String { rawValue }

    var scale: CGFloat {
        switch self {
        case .standard, .m: 1
        case .xs: 0.8
        case .s: 0.9
        case .l: 1.36
        case .xl: 1.93
        case .xxl: 2.3
        case .xxxl: 2.65
        case .xxxxl: 3
        }
    }

    var title: String {
        switch self {
        case .standard: "-"
        case .xs: "XS"
        case .s: "S"
        case .m: "M"
        case .l: "L"
        case .xl: "XL"
        case .xxl: "2XL"
        case .xxxl: "3XL"
        case .xxxxl: "4XL"
        }
    }
}

/// How a theme sets one definition.
nonisolated struct ThemeStyle: Codable, Hashable, Sendable {
    /// 标签颜色: the marks, “**” and “#”.
    var mark = ThemeColorPair()
    /// 文本颜色: the words between them.
    var text = ThemeColorPair()
    /// 突出显示颜色: behind the words, or behind the whole line of a block.
    var highlight = ThemeColorPair()
    var bold = false
    var italic = false
    var underline = false
    var strikethrough = false
    var size = ThemeSize.standard

    init(mark: ThemeColorPair = ThemeColorPair(), text: ThemeColorPair = ThemeColorPair(),
         highlight: ThemeColorPair = ThemeColorPair(), bold: Bool = false, italic: Bool = false,
         underline: Bool = false, strikethrough: Bool = false, size: ThemeSize = .standard) {
        self.mark = mark
        self.text = text
        self.highlight = highlight
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.strikethrough = strikethrough
        self.size = size
    }
}

/// A definition's style for one appearance, colours resolved.
nonisolated struct ResolvedThemeStyle {
    var mark: NSColor? = nil
    var text: NSColor? = nil
    var highlight: NSColor? = nil
    var bold: Bool
    var italic: Bool
    var underline: Bool
    var strikethrough: Bool
    var scale: CGFloat
}

/// The 文库 editor's 主题, after Ulysses' seven built-in themes: the page and
/// text colours of a light and a dark window, and how each mark is set. The
/// font, line height and line width stay the author's (设置 › 一般). Built-in
/// themes cannot be changed; 添加主题 copies one to edit. The screenplay page
/// takes its paper and ink from the same theme.
nonisolated struct EditorTheme: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var title: String
    var isBuiltIn: Bool
    var background: ThemeColorPair
    var text: ThemeColorPair
    var styles: [ThemeDefinition: ThemeStyle]

    func style(_ definition: ThemeDefinition) -> ThemeStyle { styles[definition] ?? ThemeStyle() }

    func palette(dark isDark: Bool) -> Palette { Palette(theme: self, isDark: isDark) }

    /// One appearance of a theme, its colours read once.
    nonisolated struct Palette: Equatable {
        let theme: EditorTheme
        let isDarkWindow: Bool
        let background: NSColor
        let text: NSColor
        private let styles: [ThemeDefinition: ResolvedThemeStyle]

        init(theme: EditorTheme, isDark: Bool) {
            self.theme = theme
            isDarkWindow = isDark
            background = theme.background.color(dark: isDark) ?? (isDark ? .black : .white)
            text = theme.text.color(dark: isDark) ?? (isDark ? .white : .black)
            var styles: [ThemeDefinition: ResolvedThemeStyle] = [:]
            for definition in ThemeDefinition.allCases {
                let style = theme.style(definition)
                styles[definition] = ResolvedThemeStyle(
                    mark: style.mark.color(dark: isDark), text: style.text.color(dark: isDark),
                    highlight: style.highlight.color(dark: isDark), bold: style.bold, italic: style.italic,
                    underline: style.underline, strikethrough: style.strikethrough, scale: style.size.scale)
            }
            self.styles = styles
        }

        func resolved(_ definition: ThemeDefinition) -> ResolvedThemeStyle {
            styles[definition] ?? ResolvedThemeStyle(bold: false, italic: false, underline: false,
                                                     strikethrough: false, scale: 1)
        }

        /// The counter and the markup bar sit in the editor in its own colours.
        var secondaryText: NSColor { text.withAlphaComponent(0.55) }
        var isDark: Bool { (background.usingColorSpace(.sRGB)?.brightnessComponent ?? 1) < 0.5 }

        /// Marks without a colour of their own, and the pipes of a table.
        var marker: NSColor { resolved(.emphasis).mark ?? text.withAlphaComponent(0.4) }
        var heading: NSColor { resolved(.heading1).text ?? text }
        var headingMarker: NSColor { resolved(.heading1).mark ?? marker }
        var strong: NSColor { resolved(.strong).text ?? text }
        var strongMarker: NSColor { resolved(.strong).mark ?? marker }
        var link: NSColor { resolved(.link).text ?? text }
        var quote: NSColor { resolved(.quote).text ?? text }
        var quoteMarker: NSColor { resolved(.quote).mark ?? marker }
        var comment: NSColor { resolved(.comment).text ?? secondaryText }
        var highlight: NSColor { resolved(.highlight).highlight ?? NSColor.systemYellow.withAlphaComponent(0.4) }

        static func == (lhs: Palette, rhs: Palette) -> Bool {
            lhs.isDarkWindow == rhs.isDarkWindow && lhs.theme == rhs.theme
        }
    }

    // MARK: Built-in themes

    static let fallbackID = "d26"

    /// Old preferences named the built-in themes by these ids; they stay.
    static let builtIn: [EditorTheme] = [d26, d26Mono, d22, freestraction, solarized, yosemite, simple]

    static func builtIn(_ id: String) -> EditorTheme? { builtIn.first { $0.id == id } }

    /// The colours of one appearance, as the first version listed them.
    nonisolated private struct Inks {
        var background: String, text: String, heading: String, headingMarker: String
        var strong: String, strongMarker: String, marker: String, listMarker: String
        var quote: String, quoteMarker: String, link: String, comment: String, highlight: String
        var quoteBand: String?
    }

    private static func make(_ id: String, _ title: String, light: Inks, dark: Inks, headings: [ThemeSize],
                             quote: ThemeSize = .standard, quoteBold: Bool = false,
                             adjust: (inout [ThemeDefinition: ThemeStyle]) -> Void = { _ in }) -> EditorTheme {
        func pair(_ path: KeyPath<Inks, String>, alpha: String = "") -> ThemeColorPair {
            ThemeColorPair(light: light[keyPath: path] + alpha, dark: dark[keyPath: path] + alpha)
        }
        var styles: [ThemeDefinition: ThemeStyle] = [:]
        for level in 1...6 {
            styles[.heading(level)] = ThemeStyle(mark: pair(\.headingMarker), text: pair(\.heading), bold: true,
                                                 size: headings[level - 1])
        }
        styles[.divider] = ThemeStyle(mark: pair(\.marker))
        styles[.strong] = ThemeStyle(mark: pair(\.strongMarker), text: pair(\.strong), bold: true)
        styles[.emphasis] = ThemeStyle(mark: pair(\.marker), italic: true)
        styles[.highlight] = ThemeStyle(mark: pair(\.marker), highlight: pair(\.highlight))
        styles[.delete] = ThemeStyle(mark: pair(\.marker), text: pair(\.comment), strikethrough: true)
        for list in [ThemeDefinition.unorderedList, .orderedList, .task] {
            styles[list] = ThemeStyle(mark: pair(\.listMarker))
        }
        styles[.quote] = ThemeStyle(mark: pair(\.quoteMarker), text: pair(\.quote),
                                    highlight: ThemeColorPair(light: light.quoteBand, dark: dark.quoteBand),
                                    bold: quoteBold, size: quote)
        styles[.link] = ThemeStyle(mark: pair(\.marker), text: pair(\.link), underline: true)
        styles[.image] = ThemeStyle(mark: pair(\.marker), text: pair(\.link))
        styles[.footnote] = ThemeStyle(mark: pair(\.marker))
        styles[.tag] = ThemeStyle(text: pair(\.link), highlight: pair(\.link, alpha: "1A"))
        styles[.comment] = ThemeStyle(mark: pair(\.comment), text: pair(\.comment), highlight: pair(\.comment, alpha: "1F"))
        styles[.commentBlock] = ThemeStyle(mark: pair(\.comment), text: pair(\.comment))
        styles[.code] = ThemeStyle(mark: pair(\.marker), highlight: pair(\.text, alpha: "12"))
        styles[.codeBlock] = ThemeStyle(mark: pair(\.marker))
        adjust(&styles)
        return EditorTheme(id: id, title: title, isBuiltIn: true,
                           background: ThemeColorPair(light: light.background, dark: dark.background),
                           text: ThemeColorPair(light: light.text, dark: dark.text), styles: styles)
    }

    private static let body: [ThemeSize] = Array(repeating: .standard, count: 6)

    /// Large headings, a blue quote set larger than the text, faint marks.
    static let d26 = make(
        "d26", "D26",
        light: Inks(background: "#FFFFFF", text: "#282828", heading: "#282828", headingMarker: "#D2D2D2",
                    strong: "#282828", strongMarker: "#D2D2D2", marker: "#C4C4C4", listMarker: "#5B5B5B",
                    quote: "#195E9B", quoteMarker: "#D2D2D2", link: "#195E9B", comment: "#8A8A8A",
                    highlight: "#FFE27A8C"),
        dark: Inks(background: "#202126", text: "#E9E8EA", heading: "#E9E8EA", headingMarker: "#46484C",
                   strong: "#E9E8EA", strongMarker: "#4C4E52", marker: "#5A5C60", listMarker: "#E5E7EA",
                   quote: "#3B8BD6", quoteMarker: "#4C4E52", link: "#3B8BD6", comment: "#8B8D91",
                   highlight: "#8A74248C"),
        headings: [.xxxxl, .xl, .standard, .standard, .standard, .standard], quote: .l)

    /// Monochrome on silver paper or pure black. The distinct paper also
    /// carries this theme into screenplay prose, which has no Markdown marks.
    static let d26Mono = make(
        "d26Mono", "D26 mono",
        light: Inks(background: "#E2E2E2", text: "#202020", heading: "#111111", headingMarker: "#777777",
                    strong: "#111111", strongMarker: "#777777", marker: "#777777", listMarker: "#505050",
                    quote: "#383838", quoteMarker: "#777777", link: "#202020", comment: "#606060",
                    highlight: "#C4C4C4"),
        dark: Inks(background: "#0A0A0A", text: "#E2E2E2", heading: "#FFFFFF", headingMarker: "#888888",
                   strong: "#FFFFFF", strongMarker: "#888888", marker: "#888888", listMarker: "#BDBDBD",
                   quote: "#C7C7C7", quoteMarker: "#888888", link: "#E2E2E2", comment: "#A0A0A0",
                   highlight: "#383838"),
        headings: body)

    /// Warm manuscript paper, brown ink and amber accents in both appearances.
    static let d22 = make(
        "d22", "D22",
        light: Inks(background: "#F3E5CD", text: "#46372B", heading: "#683E22", headingMarker: "#987B58",
                    strong: "#683E22", strongMarker: "#987B58", marker: "#987B58", listMarker: "#7C5B39",
                    quote: "#80512D", quoteMarker: "#987B58", link: "#80512D", comment: "#7C6954",
                    highlight: "#E7C987"),
        dark: Inks(background: "#352820", text: "#EAD8BB", heading: "#F3C88B", headingMarker: "#A38A6D",
                   strong: "#F3C88B", strongMarker: "#A38A6D", marker: "#A38A6D", listMarker: "#CEAE82",
                   quote: "#DBB57D", quoteMarker: "#A38A6D", link: "#DBB57D", comment: "#B8A187",
                   highlight: "#674D2D"),
        headings: [.xxxl, .xl, .standard, .standard, .standard, .standard])

    /// Grey text, cyan headings and quotes, magenta bold; a band behind quotes in light.
    static let freestraction = make(
        "freestraction", "Freestraction",
        light: Inks(background: "#F3F3F3", text: "#626262", heading: "#0697C5", headingMarker: "#1093BA",
                    strong: "#B9337A", strongMarker: "#E1C9D5", marker: "#B3B3B3", listMarker: "#0497B5",
                    quote: "#1993C1", quoteMarker: "#B1D3E0", link: "#0697C5", comment: "#9A9A9A",
                    highlight: "#FFE27A8C", quoteBand: "#ECF3F7"),
        dark: Inks(background: "#1A1A1A", text: "#959595", heading: "#0490C1", headingMarker: "#1394B9",
                   strong: "#BE317E", strongMarker: "#3D2F36", marker: "#4A4A4A", listMarker: "#0497B5",
                   quote: "#0D92C4", quoteMarker: "#2E383D", link: "#0490C1", comment: "#6E6E6E",
                   highlight: "#6E5F2299"),
        headings: body)

    /// Solarized: grey-blue text, quiet headings, blue (light) or yellow (dark)
    /// emphasis. As its 标记 table shows: 重点 bold and italic, the two
    /// smallest headings not bold.
    static let solarized = make(
        "solarized", "Solarized",
        light: Inks(background: "#FEF7E3", text: "#5D665F", heading: "#6A7572", headingMarker: "#6A7572",
                    strong: "#3B738E", strongMarker: "#DDD8C5", marker: "#C9C4B0", listMarker: "#638491",
                    quote: "#45707F", quoteMarker: "#7B837D", link: "#3B738E", comment: "#9A9C90",
                    highlight: "#EEE2B0"),
        dark: Inks(background: "#002B36", text: "#88A3AA", heading: "#8B9DA3", headingMarker: "#8B9DA3",
                   strong: "#9C945B", strongMarker: "#1F4550", marker: "#2C5561", listMarker: "#666B47",
                   quote: "#9C935D", quoteMarker: "#6B8991", link: "#5C9BB8", comment: "#56737A",
                   highlight: "#0F4A57"),
        headings: body, quoteBold: true) { styles in
            styles[.heading5]?.bold = false
            styles[.heading6]?.bold = false
            styles[.emphasis]?.bold = true
        }

    /// Like Freestraction with darker text in light and a lighter grey in dark.
    static let yosemite = make(
        "yosemite", "Yosemite",
        light: Inks(background: "#FFFFFF", text: "#262626", heading: "#0696C8", headingMarker: "#1F8BAE",
                    strong: "#B53A7C", strongMarker: "#E1C9D5", marker: "#C4C4C4", listMarker: "#129EBF",
                    quote: "#1993C1", quoteMarker: "#BADDEA", link: "#0696C8", comment: "#8A8A8A",
                    highlight: "#FFE27A8C", quoteBand: "#F9FFFF"),
        dark: Inks(background: "#282828", text: "#C7C7C7", heading: "#0D92C4", headingMarker: "#108FBC",
                   strong: "#BD347C", strongMarker: "#453840", marker: "#555555", listMarker: "#008EAD",
                   quote: "#0794C2", quoteMarker: "#1B464D", link: "#0D92C4", comment: "#7A7A7A",
                   highlight: "#6E5F2299"),
        headings: body)

    /// Warm greys and almost no colour.
    static let simple = make(
        "simple", "简单",
        light: Inks(background: "#F2F1ED", text: "#3D3A35", heading: "#3D3A35", headingMarker: "#3D3A35",
                    strong: "#3D3A35", strongMarker: "#DCDBD5", marker: "#C4C2BA", listMarker: "#92918B",
                    quote: "#3D3A35", quoteMarker: "#CBD7DC", link: "#3D3A35", comment: "#92918B",
                    highlight: "#E6E0C6"),
        dark: Inks(background: "#3F3B36", text: "#F2EFEB", heading: "#F2EFEB", headingMarker: "#F2EFEB",
                   strong: "#F2EFEB", strongMarker: "#504D47", marker: "#625E58", listMarker: "#9C9994",
                   quote: "#F2EFEB", quoteMarker: "#4E5050", link: "#F2EFEB", comment: "#9C9994",
                   highlight: "#57524A"),
        headings: body)

    /// A copy the author can change.
    func copy(titled title: String) -> EditorTheme {
        var copy = self
        copy.id = "custom-" + UUID().uuidString
        copy.title = title
        copy.isBuiltIn = false
        return copy
    }
}

/// The themes the author made (添加主题), kept per Mac beside the built-in
/// ones. Settings and the editors read the same store, so a change shows
/// in the editor while it is made.
@MainActor
@Observable
final class EditorThemeStore {
    static let shared = EditorThemeStore()
    static let customKey = "storymentor.library.customThemes"

    private(set) var custom: [EditorTheme] = []

    private init() {
        reload()
    }

    var all: [EditorTheme] { EditorTheme.builtIn + custom }

    func reload() {
        guard let data = EditorPreferences.defaults.data(forKey: Self.customKey),
              let themes = try? JSONDecoder().decode([EditorTheme].self, from: data) else {
            custom = []
            return
        }
        custom = themes.map { theme in
            var mine = theme
            mine.isBuiltIn = false
            return mine
        }
    }

    /// The theme with this id; the built-in D26 when it is gone.
    func theme(_ id: String) -> EditorTheme {
        EditorTheme.builtIn(id) ?? custom.first { $0.id == id } ?? EditorTheme.d26
    }

    func contains(_ id: String) -> Bool { EditorTheme.builtIn(id) != nil || custom.contains { $0.id == id } }

    /// 添加主题: a copy of `theme`, titled “D26 副本”, “D26 副本 2”…
    @discardableResult
    func addCopy(of theme: EditorTheme) -> EditorTheme {
        let base = theme.title + " 副本"
        var title = base
        var number = 2
        while all.contains(where: { $0.title == title }) {
            title = "\(base) \(number)"
            number += 1
        }
        let copy = theme.copy(titled: title)
        custom.append(copy)
        persist()
        return copy
    }

    func update(_ theme: EditorTheme) {
        guard !theme.isBuiltIn, let index = custom.firstIndex(where: { $0.id == theme.id }),
              custom[index] != theme else { return }
        custom[index] = theme
        persist()
    }

    func delete(_ id: String) {
        custom.removeAll { $0.id == id }
        persist()
    }

    /// A theme file (共享) for another Mac.
    func fileData(_ theme: EditorTheme) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(theme)
    }

    /// Takes in a theme file as a new theme of the author's.
    @discardableResult
    func importTheme(_ data: Data) throws -> EditorTheme {
        let theme = try JSONDecoder().decode(EditorTheme.self, from: data)
        var title = theme.title.isEmpty ? "导入的主题" : theme.title
        if all.contains(where: { $0.title == title }) { title += "（导入）" }
        let copy = theme.copy(titled: title)
        custom.append(copy)
        persist()
        return copy
    }

    private func persist() {
        let defaults = EditorPreferences.defaults
        if custom.isEmpty {
            defaults.removeObject(forKey: Self.customKey)
        } else if let data = try? JSONEncoder().encode(custom) {
            defaults.set(data, forKey: Self.customKey)
        }
    }
}

/// 视图 › 外观: the window follows the system, or stays light or dark.
enum EditorAppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "匹配系统"
        case .light: "明亮"
        case .dark: "黑暗"
        }
    }

    /// What `NSApp.appearance` gets; nil follows the system.
    var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// The editor's 设置 (Ulysses' 一般 pane and 外观 menu), kept per Mac.
enum EditorPreferences {
    static let themeKey = "storymentor.library.theme"
    static let appearanceKey = "storymentor.appearance"
    static let alwaysLightThemeKey = "storymentor.library.alwaysLightTheme"
    static let fontNameKey = "storymentor.library.fontName"
    static let fontSizeKey = "storymentor.library.fontSize"
    static let lineHeightKey = "storymentor.library.lineHeight"
    static let paragraphSpacingKey = "storymentor.library.paragraphSpacing"
    static let firstLineIndentKey = "storymentor.library.firstLineIndent"
    static let lineWidthKey = "storymentor.library.lineWidth"
    /// 打字机模式 before 固定滚动 had its own modes; read once to migrate.
    static let typewriterKey = "storymentor.library.typewriter"
    static let counterUnitKey = "storymentor.library.counterUnit"
    static let showsCounterKey = "storymentor.library.showsCounter"
    /// 插入点: true for the text colour, false for the system accent.
    static let caretKey = "storymentor.library.caretUsesTextColor"
    static let showsMarkupBarKey = "storymentor.library.showsMarkupBar"
    static let paragraphNumbersKey = "storymentor.library.paragraphNumbers"
    static let focusKey = "storymentor.library.focusHighlight"
    static let fixedScrollingKey = "storymentor.library.fixedScrolling"
    /// 打字机模式 turns 固定滚动 on in the mode last used.
    static let lastFixedScrollingKey = "storymentor.library.lastFixedScrolling"
    static let pageBackgroundKey = "storymentor.library.pageBackground"
    static let hidesToolbarKey = "storymentor.library.hidesToolbar"
    static let imagePreviewKey = "storymentor.library.imagePreview"
    static let imagePreviewLinesKey = "storymentor.library.imagePreviewLines"
    static let imagePreviewFullColorKey = "storymentor.library.imagePreviewFullColor"
    /// 文稿列表 › 预览: lines of text under each card's title.
    static let listPreviewLinesKey = "storymentor.library.listPreviewLines"
    static let listShowsDatesKey = "storymentor.library.listShowsDates"

    static let defaultFontSize: Double = 15
    static let defaultLineHeight: Double = 1.6
    /// In characters: 64 × the width of “n”, as Ulysses measures it.
    static let defaultLineWidth: Double = 64
    /// 图片预览: lines of text a preview takes, as Ulysses counts them.
    static let defaultImagePreviewLines = 4
    static let imagePreviewLineRange = 1...12
    /// 文稿列表 › 预览: Ulysses shows three lines.
    static let defaultListPreviewLines = 3
    /// Where these settings live. The preview build and tests keep theirs
    /// apart from the author's.
    static var defaults: UserDefaults {
        AppRuntime.usesIsolatedData
            ? UserDefaults(suiteName: "com.liuyicheng.StoryMentor.menu-preview") ?? .standard
            : .standard
    }

    static func clampedImagePreviewLines(_ lines: Int) -> Int {
        min(imagePreviewLineRange.upperBound, max(imagePreviewLineRange.lowerBound, lines))
    }

    /// The text font: the system font unless the author picked one.
    static func font(named name: String, size: Double) -> NSFont {
        if !name.isEmpty, let font = NSFont(name: name, size: size) { return font }
        return .systemFont(ofSize: size)
    }

    /// Applies 视图 › 外观 to the whole app, as Ulysses does: the sidebar,
    /// toolbar and settings follow too.
    static func applyAppearance(_ raw: String) {
        NSApp.appearance = (EditorAppearanceMode(rawValue: raw) ?? .system).appearance
    }

    /// Whether the theme's dark colours apply: a dark window, unless 总是使用浅色主题.
    static func usesDarkTheme(colorScheme: ColorScheme, alwaysLight: Bool) -> Bool {
        colorScheme == .dark && !alwaysLight
    }

    /// The old 打字机模式 switch becomes 固定滚动 › 中间, once.
    static func migrateTypewriter(in defaults: UserDefaults = defaults) {
        guard defaults.object(forKey: typewriterKey) != nil else { return }
        if defaults.bool(forKey: typewriterKey), defaults.string(forKey: fixedScrollingKey) == nil {
            defaults.set(LibraryFixedScrolling.middle.rawValue, forKey: fixedScrollingKey)
        }
        defaults.removeObject(forKey: typewriterKey)
    }
}
