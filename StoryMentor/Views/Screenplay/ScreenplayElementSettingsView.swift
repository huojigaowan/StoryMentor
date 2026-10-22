import SwiftUI
import AppKit

/// Edits a local draft. The current project supplies ready-to-save defaults;
/// unfinished numeric input falls back to the previous value on save.
struct ScreenplayElementSettingsView: View {
    let initialStyles: [ScreenplayElementStyleDefinition]
    let initialSelectedStyleID: String
    let projectFormat: StoryProjectFormat
    let onSave: ([ScreenplayElementStyleDefinition]) -> Void
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var draft: [ScreenplayElementStyleDefinition]
    @State private var selectedID: String

    init(
        styles: [ScreenplayElementStyleDefinition],
        selectedStyleID: String,
        projectFormat: StoryProjectFormat = .standard,
        onSave: @escaping ([ScreenplayElementStyleDefinition]) -> Void,
        onCancel: @escaping () -> Void = {}
    ) {
        let prepared = ScreenplayElementStyleEditingPolicy.prepare(
            styles, format: projectFormat, restoreMissingBuiltIns: styles.isEmpty)
        initialStyles = prepared
        initialSelectedStyleID = selectedStyleID
        self.projectFormat = projectFormat
        self.onSave = onSave
        self.onCancel = onCancel
        _draft = State(initialValue: prepared)
        _selectedID = State(initialValue: prepared.contains { $0.id == selectedStyleID } ? selectedStyleID : prepared.first?.id ?? "")
    }

    private var selectedIndex: Int? { draft.firstIndex { $0.id == selectedID } }
    private var selected: ScreenplayElementStyleDefinition? { selectedIndex.map { draft[$0] } }

    var body: some View {
        NavigationSplitView {
            List(selection: $selectedID) {
                ForEach(draft) { style in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(ScreenplayElementPalette.swiftUIColor(for: style, isDark: colorScheme == .dark))
                            .frame(width: 8, height: 8)
                        Text(style.displayName)
                        Spacer()
                        if style.isBuiltIn {
                            Image(systemName: "checkmark.seal").foregroundStyle(.secondary)
                                .help("内置元素")
                        }
                    }
                    .tag(style.id)
                    .contextMenu {
                        Button("永久删除", role: .destructive) { deleteStyle(style.id) }
                            .disabled(draft.count <= 1)
                            .help("从所有项目删除，不能恢复")
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 260)
            .safeAreaInset(edge: .bottom) {
                Text("对所有项目生效。删除后不能恢复。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
        } detail: {
            ScrollView {
                if let index = selectedIndex {
                    editor(for: index)
                } else {
                    Text("选择一个元素开始编辑").foregroundStyle(.secondary).padding(30)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("剧本元素与字体")
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消", role: .cancel) { onCancel() }.keyboardShortcut(.cancelAction)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .frame(minWidth: 760, minHeight: 610)
    }

    @ViewBuilder
    private func editor(for index: Int) -> some View {
        let style = draft[index]
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                TextField("元素名称", text: binding(index, \.name))
                    .textFieldStyle(.roundedBorder)
                Button("复制为自定义") { duplicate(index) }
                if style.isBuiltIn {
                    Button("恢复默认") { restoreDefault(index) }
                }
            }
            GroupBox("文字") {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    GridRow {
                        Text("元素类型")
                        Picker("", selection: binding(index, \.baseTypeRawValue)) {
                            ForEach(FountainElementType.allCases) { Text($0.rawValue).tag($0.rawValue) }
                        }.labelsHidden().frame(width: 150)
                    }
                    GridRow {
                        Text("字体")
                        Picker("", selection: binding(index, \.fontName)) {
                            ForEach(fontFamilies, id: \.self) { Text($0).tag($0) }
                        }.labelsHidden().frame(width: 220)
                        Text("字号")
                        TextField("12", value: binding(index, \.fontSize), format: .number).frame(width: 70)
                    }
                    GridRow {
                        Text("字形")
                        Picker("", selection: fontStyleBinding(index)) {
                            ForEach(ScreenplayElementFontStyle.allCases) { Text($0.displayName).tag($0) }
                        }.labelsHidden().frame(width: 130)
                        Toggle("大写", isOn: binding(index, \.isUppercase))
                    }
                    GridRow {
                        Text("对齐")
                        Picker("", selection: binding(index, \.alignment)) {
                            ForEach(ScreenplayElementTextAlignment.allCases) { Text($0.displayName).tag($0) }
                        }.labelsHidden().frame(width: 130)
                    }
                    GridRow {
                        Text("颜色")
                        HStack(spacing: 10) {
                            let currentColor = ScreenplayElementPalette.swiftUIColor(for: style, isDark: colorScheme == .dark)
                            Circle()
                                .fill(currentColor)
                                .frame(width: 12, height: 12)
                                .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))

                            if style.customColorHex != nil {
                                Text("自定义")
                                    .foregroundStyle(.secondary)
                                    .font(.caption)
                                Button("恢复默认") {
                                    draft[index].customColorHex = nil
                                }
                                .buttonStyle(.borderless)
                                .font(.caption)
                            } else {
                                Text("智能语义配色")
                                    .foregroundStyle(.secondary)
                                    .font(.caption)
                            }

                            ColorPicker("", selection: Binding(
                                get: { currentColor },
                                set: { newColor in
                                    if let paper = ScreenplayPaperColor(NSColor(newColor)) {
                                        draft[index].customColorHex = paper.hex
                                    }
                                }
                            ), supportsOpacity: false)
                            .labelsHidden()
                        }
                    }
                }.padding(8)
            }
            GroupBox("版式（英寸 / 点）") {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    GridRow { Text("左边界"); numberField(index, \.leftIndentInches); Text("右边界"); numberField(index, \.rightBoundaryInches) }
                    GridRow { Text("段前"); numberField(index, \.spacingBefore); Text("段后"); numberField(index, \.spacingAfter) }
                    GridRow { Text("行距"); numberField(index, \.lineSpacing); Toggle("从新页开始", isOn: binding(index, \.startsNewPage)) }
                    GridRow {
                        Text("下一元素")
                        Picker("", selection: binding(index, \.nextStyleID)) {
                            Text("保持当前元素").tag(style.id)
                            ForEach(draft.filter { $0.id != style.id }) { Text($0.displayName).tag($0.id) }
                        }.labelsHidden().frame(width: 190)
                    }
                }.padding(8)
            }
            GroupBox("快捷键（可选）") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        TextField("键，如 A", text: binding(index, \.shortcutKey)).frame(width: 90)
                        Toggle("⌘", isOn: binding(index, \.shortcutUsesCommand))
                        Toggle("⌃", isOn: binding(index, \.shortcutUsesControl))
                        Toggle("⌥", isOn: binding(index, \.shortcutUsesOption))
                        Toggle("⇧", isOn: binding(index, \.shortcutUsesShift))
                    }
                    if let hint = ScreenplayElementStyleEditingPolicy.shortcutIssue(for: style, in: draft) {
                        Text(hint).interfaceFont(.caption).foregroundStyle(.secondary)
                    }
                }.padding(8)
            }
            GroupBox("预览") {
                previewTextView(for: style)
            }
        }.padding(20)
    }

    private var fontFamilies: [String] {
        // Font selection intentionally exposes the full NSFontManager catalog,
        // including CJK families; FD defaults remain unchanged until saved.
        let catalog = NSFontManager.shared.availableFontFamilies.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        let current = selected?.fontName ?? ""
        return Array(Set(catalog + (current.isEmpty ? [] : [current]))).sorted()
    }

    private func binding<T>(_ index: Int, _ keyPath: WritableKeyPath<ScreenplayElementStyleDefinition, T>) -> Binding<T> {
        Binding(get: { draft[index][keyPath: keyPath] }, set: { draft[index][keyPath: keyPath] = $0 })
    }

    private func numberField(_ index: Int, _ keyPath: WritableKeyPath<ScreenplayElementStyleDefinition, Double>) -> some View {
        TextField("0", value: binding(index, keyPath), format: .number).frame(width: 70)
    }

    private func fontStyleBinding(_ index: Int) -> Binding<ScreenplayElementFontStyle> {
        Binding(get: { draft[index].fontStyle }, set: { draft[index].fontStyle = $0 })
    }

    private func deleteStyle(_ id: String) {
        guard draft.count > 1, let index = draft.firstIndex(where: { $0.id == id }) else { return }
        draft.remove(at: index)
        for i in draft.indices where draft[i].nextStyleID == id {
            draft[i].nextStyleID = draft[i].id
        }
        if selectedID == id {
            selectedID = draft[min(index, draft.count - 1)].id
        }
        // Commit immediately. Cancel and other projects cannot bring it back.
        ScreenplayElementCatalog.removeForever(id)
        ScreenplayElementCatalog.replace(draft)
    }

    private func duplicate(_ index: Int) {
        let copy = draft[index].customCopy(named: "\(draft[index].displayName) 副本")
        draft.insert(copy, at: index + 1); selectedID = copy.id
    }

    private func restoreDefault(_ index: Int) {
        guard let defaults = ScreenplayElementStyleDefinition.defaultTextFormatting(for: draft[index], format: projectFormat) else { return }
        draft[index].applyTextFormatting(from: defaults)
        draft[index].alignment = defaults.alignment
        draft[index].leftIndentInches = defaults.leftIndentInches
        draft[index].rightBoundaryInches = defaults.rightBoundaryInches
        draft[index].spacingBefore = defaults.spacingBefore
        draft[index].spacingAfter = defaults.spacingAfter
        draft[index].lineSpacing = defaults.lineSpacing
        draft[index].startsNewPage = defaults.startsNewPage
    }

    private func save() {
        // Commit the active native number field before reading the draft.
        NSApp.keyWindow?.makeFirstResponder(nil)
        onSave(ScreenplayElementStyleEditingPolicy.prepare(
            draft, fallbackStyles: initialStyles, format: projectFormat,
            restoreMissingBuiltIns: false
        ))
    }

    @ViewBuilder
    private func previewTextView(for style: ScreenplayElementStyleDefinition) -> some View {
        let size = style.fontSize.isFinite && style.fontSize > 0 ? style.fontSize : 12
        let face = ScreenplayElementFontFace.resolve(style, size: size)
        let sample = Text(previewText(for: style))
            .font(Font(face.font))
            .foregroundStyle(ScreenplayElementPalette.swiftUIColor(for: style, isDark: colorScheme == .dark))
            .textCase(style.isUppercase ? .uppercase : nil)
        Group {
            if face.obliqueness != nil {
                sample.italic()
            } else {
                sample
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment(for: style))
    }

    private func previewText(for style: ScreenplayElementStyleDefinition) -> String {
        switch style.baseType {
        case .sceneHeading: return "内. 咖啡馆 - 夜"
        case .character: return "林夏"
        case .dialogue: return "我知道你会来。"
        case .parenthetical: return "（低声）"
        case .transition: return "切至："
        default: return "一个具体、可见的动作。"
        }
    }

    private func alignment(for style: ScreenplayElementStyleDefinition) -> Alignment {
        switch style.alignment { case .left: .leading; case .center: .center; case .right: .trailing }
    }
}
