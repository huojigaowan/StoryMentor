import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 设置 › 标记, after Ulysses' pane: the 标记 in use (Markdown XL, Markdown
/// or the author's own), the table of what each mark looks like in the
/// chosen theme, light and dark, and the themes. Built-in themes and
/// markups are locked; 添加主题 and 新建标记 make copies the author can change.
struct LibraryMarkupSettings: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(EditorPreferences.themeKey) private var themeID = EditorTheme.fallbackID
    @AppStorage(EditorPreferences.appearanceKey) private var appearanceRaw = EditorAppearanceMode.system.rawValue
    @State private var renaming: Renaming?
    @State private var newTitle = ""
    @State private var problem: String?

    private enum Renaming: Identifiable {
        case theme(String), markup(String)
        var id: String {
            switch self {
            case .theme(let id): "theme-" + id
            case .markup(let id): "markup-" + id
            }
        }
    }

    private var themes: EditorThemeStore { EditorThemeStore.shared }
    private var markups: LibraryMarkupStore { LibraryMarkupStore.shared }
    private var theme: EditorTheme { themes.theme(themeID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                markupMenu
                if !markups.active.isBuiltIn {
                    Text("在“定义”一栏改这个标记的写法，空格分开多个写法。")
                        .interfaceFont(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Picker("外观", selection: Binding(get: { appearanceRaw }, set: {
                    appearanceRaw = $0
                    EditorPreferences.applyAppearance($0)
                })) {
                    ForEach(EditorAppearanceMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            ThemeDefinitionTable(theme: theme, markup: markups.active, problem: $problem)
                .frame(height: 300)
            if let problem {
                Text(problem)
                    .interfaceFont(.caption)
                    .foregroundStyle(.red)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(themes.all) { item in
                        themeCard(item)
                    }
                }
                .padding(.vertical, 4)
            }
            HStack(spacing: 10) {
                if theme.isBuiltIn {
                    Label("这是内置主题，无法修改。用“添加主题”复制一份再改。", systemImage: "lock")
                        .interfaceFont(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("导出“\(theme.title)”…") { exportTheme(theme) }
                    Button("导入主题…") { importTheme() }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .menuStyle(.borderedButton)
                .fixedSize()
                .help("把主题存成文件，或从文件导入主题")
                Button("添加主题…") { addTheme(copying: theme) }
                    .help("复制选中的主题，得到一份可以修改的主题")
            }
        }
        .padding(20)
        .frame(width: 740)
        .alert(renameTitle, isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("名称", text: $newTitle)
            Button("取消", role: .cancel) { renaming = nil }
            Button("完成") { finishRenaming() }
        }
    }

    // MARK: Markup

    private var markupMenu: some View {
        Menu {
            ForEach(markups.all) { set in
                Toggle(set.title, isOn: Binding(get: { markups.activeID == set.id },
                                                set: { if $0 { markups.activate(set.id) } }))
            }
            Divider()
            Button("新建标记…") { markups.addCopy(of: markups.active) }
            if !markups.active.isBuiltIn {
                Button("重命名标记…") {
                    newTitle = markups.active.title
                    renaming = .markup(markups.activeID)
                }
                Button("删除标记", role: .destructive) { markups.delete(markups.activeID) }
            }
        } label: {
            Text(markups.active.title)
        }
        .fixedSize()
        .help("标记决定写哪些符号表示粗体、重点、注释……；换标记后，文库按新的写法重新计数。")
    }

    // MARK: Themes

    private func themeCard(_ item: EditorTheme) -> some View {
        let palette = item.palette(dark: colorScheme == .dark)
        let chosen = item.id == theme.id
        return Button {
            themeID = item.id
        } label: {
            VStack(spacing: 5) {
                ThemeSample(palette: palette, title: item.title)
                HStack(spacing: 4) {
                    Text(item.title)
                        .interfaceFont(.callout.weight(chosen ? .semibold : .regular))
                        .lineLimit(1)
                    if item.isBuiltIn {
                        Image(systemName: "lock.fill")
                            .interfaceFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(6)
            .background(chosen ? AnyShapeStyle(.tint.opacity(0.22)) : AnyShapeStyle(.clear),
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("主题 \(item.title)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .contextMenu {
            Button("复制") { addTheme(copying: item) }
            Button("导出…") { exportTheme(item) }
            if !item.isBuiltIn {
                Button("重命名…") {
                    newTitle = item.title
                    renaming = .theme(item.id)
                }
                Divider()
                Button("删除", role: .destructive) { deleteTheme(item) }
            }
        }
    }

    private func addTheme(copying source: EditorTheme) {
        let copy = themes.addCopy(of: source)
        themeID = copy.id
    }

    private func deleteTheme(_ item: EditorTheme) {
        if themeID == item.id { themeID = EditorTheme.fallbackID }
        themes.delete(item.id)
    }

    private var renameTitle: String {
        switch renaming {
        case .theme: "重命名主题"
        case .markup: "重命名标记"
        case nil: ""
        }
    }

    private func finishRenaming() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { renaming = nil }
        guard !title.isEmpty else { return }
        switch renaming {
        case .theme(let id):
            var item = themes.theme(id)
            guard !item.isBuiltIn else { return }
            item.title = title
            themes.update(item)
        case .markup(let id):
            var set = markups.markup(id)
            guard !set.isBuiltIn else { return }
            set.title = title
            markups.update(set)
        case nil:
            break
        }
    }

    private func exportTheme(_ item: EditorTheme) {
        guard let data = try? themes.fileData(item) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = item.title + " 主题.json"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                problem = "主题没有存下来：\(error.localizedDescription)"
            }
        }
    }

    private func importTheme() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let imported = try themes.importTheme(try Data(contentsOf: url))
                themeID = imported.id
                problem = nil
            } catch {
                problem = "这个文件不是剧本工作室的主题。"
            }
        }
    }
}

/// The few lines a theme card shows, in the theme's own colours.
struct ThemeSample: View {
    let palette: EditorTheme.Palette
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Self.run([("# ", palette.headingMarker, .regular, false), (title, palette.heading, .bold, false)],
                          size: 11))
            Text(Self.run([("Lorem ", palette.text, .regular, false), ("_", palette.marker, .regular, false),
                           ("ipsum", palette.text, .regular, true), ("_ dolor", palette.text, .regular, false)],
                          size: 10))
            Text(Self.run([("**", palette.strongMarker, .regular, false), ("consetetur", palette.strong, .bold, false),
                           ("** ", palette.strongMarker, .regular, false), ("sadipscing", palette.link, .regular, false)],
                          size: 10))
            Text(Self.run([("> ", palette.quoteMarker, .regular, false), ("elitr, sed diam", palette.quote, .regular, false)],
                          size: 10))
        }
        .lineLimit(1)
        .padding(10)
        .frame(width: 136, height: 78, alignment: .topLeading)
        .background(Color(nsColor: palette.background), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.12)))
    }

    /// A line of the sample, each run in its own colour.
    static func run(_ parts: [(String, NSColor, Font.Weight, Bool)], size: CGFloat) -> AttributedString {
        var result = AttributedString()
        for (text, color, weight, italic) in parts {
            var piece = AttributedString(text)
            piece.foregroundColor = Color(nsColor: color)
            piece.font = italic ? .system(size: size, weight: weight).italic() : .system(size: size, weight: weight)
            result += piece
        }
        return result
    }
}

/// Ulysses' 标记 table: each definition with its tag, the three colours in
/// light and in dark (标签颜色、文本颜色、突出显示颜色), B I U S and the size.
/// Editable for the author's own themes; the tags for the author's own 标记.
struct ThemeDefinitionTable: View {
    let theme: EditorTheme
    let markup: LibraryMarkupSet
    @Binding var problem: String?

    private static let nameWidth: CGFloat = 112
    private static let tagWidth: CGFloat = 92
    private static let colorsWidth: CGFloat = 124
    private static let styleWidth: CGFloat = 112
    private static let sizeWidth: CGFloat = 70

    private var isEditable: Bool { !theme.isBuiltIn }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    editorRow("背景", \.background)
                    editorRow("文本", \.text)
                    Color.clear.frame(height: 10)
                    ForEach(ThemeDefinition.sections.indices, id: \.self) { index in
                        ForEach(ThemeDefinition.sections[index]) { definition in
                            row(definition)
                        }
                        Color.clear.frame(height: 10)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("定义").frame(width: Self.nameWidth + Self.tagWidth, alignment: .leading)
                .padding(.leading, 10)
            Text("明亮").frame(width: Self.colorsWidth)
            Text("黑暗").frame(width: Self.colorsWidth)
            Text("样式").frame(width: Self.styleWidth)
            Text("大小").frame(width: Self.sizeWidth)
            Spacer(minLength: 0)
        }
        .interfaceFont(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.vertical, 6)
    }

    // MARK: Rows

    private func editorRow(_ title: String, _ path: WritableKeyPath<EditorTheme, ThemeColorPair>) -> some View {
        HStack(spacing: 0) {
            Text(title)
                .fontWeight(.semibold)
                .frame(width: Self.nameWidth + Self.tagWidth, alignment: .leading)
                .padding(.leading, 10)
            ForEach([false, true], id: \.self) { dark in
                HStack(spacing: 4) {
                    ThemeSwatch(hex: theme[keyPath: path].hex(dark: dark), isEditable: isEditable,
                                help: "\(title)（\(dark ? "黑暗" : "明亮")）") { hex in
                        var changed = theme
                        if dark { changed[keyPath: path].dark = hex } else { changed[keyPath: path].light = hex }
                        EditorThemeStore.shared.update(changed)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 8)
                .frame(width: Self.colorsWidth)
            }
            Spacer(minLength: 0)
        }
        .interfaceMinHeight(28)
    }

    private func row(_ definition: ThemeDefinition) -> some View {
        let style = theme.style(definition)
        return HStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(definition.title)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(definition.shortcut)
                    .interfaceFont(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(width: Self.nameWidth, alignment: .leading)
            .padding(.leading, 10)
            tagCell(definition)
                .frame(width: Self.tagWidth, alignment: .leading)
            colors(definition, style: style, dark: false)
            colors(definition, style: style, dark: true)
            styleButtons(definition, style: style)
                .frame(width: Self.styleWidth)
            sizeCell(definition, style: style)
                .frame(width: Self.sizeWidth)
            Spacer(minLength: 0)
        }
        .interfaceMinHeight(28)
    }

    // MARK: Tags

    /// The markup's tag for a mark, or the fixed syntax of a block.
    @ViewBuilder
    private func tagCell(_ definition: ThemeDefinition) -> some View {
        if let mark = Self.mark(for: definition), !markup.isBuiltIn {
            ThemeTagField(markup: markup, mark: mark, problem: $problem)
        } else {
            Text(tag(for: definition))
                .interfaceFont(.system(.callout, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.leading, 6)
        }
    }

    static func mark(for definition: ThemeDefinition) -> LibraryMarkupSet.Mark? {
        switch definition {
        case .strong: .strong
        case .emphasis: .emphasis
        case .highlight: .highlight
        case .delete: .delete
        case .comment: .comment
        case .code: .code
        case .commentBlock: .commentBlock
        default: nil
        }
    }

    private func tag(for definition: ThemeDefinition) -> String {
        if let mark = Self.mark(for: definition) {
            guard let tag = markup.primary(mark) else { return "无" }
            return mark.isLine ? tag : "\(tag)…\(tag)"
        }
        switch definition {
        case .heading1, .heading2, .heading3, .heading4, .heading5, .heading6:
            let level = (ThemeDefinition.allCases.firstIndex(of: definition) ?? 0) + 1
            return String(repeating: "#", count: level)
        case .divider: return "----"
        case .unorderedList: return "-"
        case .orderedList: return "1."
        case .task: return "- [ ]"
        case .quote: return ">"
        case .link: return "[…](…) [[…]]"
        case .image: return "![…](…)"
        case .footnote: return "[^…]"
        case .tag: return "#标签"
        case .codeBlock: return "```"
        default: return ""
        }
    }

    // MARK: Colours

    private func colors(_ definition: ThemeDefinition, style: ThemeStyle, dark: Bool) -> some View {
        HStack(spacing: 4) {
            swatch(definition, \.mark, style: style, dark: dark, help: "标签颜色")
            swatch(definition, \.text, style: style, dark: dark, help: "文本颜色")
            swatch(definition, \.highlight, style: style, dark: dark, help: "突出显示颜色")
        }
        .frame(width: Self.colorsWidth)
    }

    private func swatch(_ definition: ThemeDefinition, _ path: WritableKeyPath<ThemeStyle, ThemeColorPair>,
                        style: ThemeStyle, dark: Bool, help: String) -> some View {
        ThemeSwatch(hex: style[keyPath: path].hex(dark: dark), isEditable: isEditable,
                    help: "\(definition.title)：\(help)（\(dark ? "黑暗" : "明亮")）") { hex in
            update(definition) { style in
                if dark { style[keyPath: path].dark = hex } else { style[keyPath: path].light = hex }
            }
        }
    }

    // MARK: Style and size

    private func styleButtons(_ definition: ThemeDefinition, style: ThemeStyle) -> some View {
        HStack(spacing: 2) {
            StyleToggle(letter: "B", isOn: style.bold, font: .callout.bold(), help: "粗体") {
                update(definition) { $0.bold.toggle() }
            }
            .disabled(!isEditable)
            StyleToggle(letter: "I", isOn: style.italic, font: .callout.italic(), help: "斜体") {
                update(definition) { $0.italic.toggle() }
            }
            .disabled(!isEditable)
            StyleToggle(letter: "U", isOn: style.underline, font: .callout, underline: true, help: "下划线") {
                update(definition) { $0.underline.toggle() }
            }
            .disabled(!isEditable || !definition.takesLineStyles)
            StyleToggle(letter: "S", isOn: style.strikethrough, font: .callout, strike: true, help: "删除线") {
                update(definition) { $0.strikethrough.toggle() }
            }
            .disabled(!isEditable || !definition.takesLineStyles)
        }
    }

    @ViewBuilder
    private func sizeCell(_ definition: ThemeDefinition, style: ThemeStyle) -> some View {
        if definition.hasSize {
            if isEditable {
                Picker("大小", selection: Binding(get: { style.size }, set: { size in
                    update(definition) { $0.size = size }
                })) {
                    ForEach(ThemeSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            } else {
                Text(style.size.title)
                    .interfaceFont(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func update(_ definition: ThemeDefinition, _ change: (inout ThemeStyle) -> Void) {
        guard isEditable else { return }
        var changed = theme
        var style = changed.style(definition)
        change(&style)
        changed.styles[definition] = style
        EditorThemeStore.shared.update(changed)
    }
}

/// One of B I U S, lit when on.
private struct StyleToggle: View {
    @Environment(\.isEnabled) private var isEnabled
    let letter: String
    let isOn: Bool
    let font: InterfaceTextStyle
    var underline = false
    var strike = false
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(letter)
                .interfaceFont(font)
                .underline(underline)
                .strikethrough(strike)
                .frame(minWidth: 22, minHeight: 20)
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary.opacity(0.6)),
                            in: RoundedRectangle(cornerRadius: 4))
                .opacity(isEnabled ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A colour of a theme: the system colour well when it can change, a
/// plain swatch when the theme is locked. 无颜色 leaves it to the text.
struct ThemeSwatch: View {
    let hex: String?
    let isEditable: Bool
    let help: String
    let set: (String?) -> Void

    private var color: Color {
        hex.flatMap(ThemeColorPair.color(hex:)).map { Color(nsColor: $0) } ?? .clear
    }

    var body: some View {
        if isEditable {
            ColorPicker(help, selection: Binding(get: { color }, set: { picked in
                guard let hex = ThemeColorPair.hex(NSColor(picked)), hex != self.hex else { return }
                set(hex)
            }), supportsOpacity: true)
            .labelsHidden()
            .controlSize(.small)
            .help(help + "。右键选“无颜色”")
            .contextMenu {
                Button("无颜色") { set(nil) }
                    .disabled(hex == nil)
            }
        } else {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.primary.opacity(0.25)))
                .frame(width: 30, height: 16)
                .help(hex == nil ? help + "：无" : help)
                .accessibilityLabel(hex == nil ? help + "：无" : help)
        }
    }
}

/// The tags of one mark in the author's own 标记, space separated. A tag
/// that cannot be used is refused with the reason.
private struct ThemeTagField: View {
    let markup: LibraryMarkupSet
    let mark: LibraryMarkupSet.Mark
    @Binding var problem: String?
    @State private var text = ""

    var body: some View {
        TextField(mark.title, text: $text)
            .interfaceFont(.system(.callout, design: .monospaced))
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .controlSize(.small)
            .padding(.trailing, 6)
            .onAppear { text = markup.tags(mark).joined(separator: " ") }
            .onChange(of: markup) { _, set in text = set.tags(mark).joined(separator: " ") }
            .onSubmit(commit)
            .help("\(mark.title)的写法；多个写法用空格分开，第一个是菜单写入的")
    }

    private func commit() {
        let tags = text.split(separator: " ").map(String.init)
        var checked = markup
        checked.tags[mark] = []
        for tag in tags {
            if let reason = checked.problem(with: tag, for: mark) {
                problem = "“\(tag)”不能用作\(mark.title)：\(reason.message)"
                text = markup.tags(mark).joined(separator: " ")
                return
            }
            checked.tags[mark, default: []].append(tag)
        }
        problem = nil
        LibraryMarkupStore.shared.update(checked)
    }
}
