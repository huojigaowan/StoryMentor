import AppKit
import SwiftUI

/// 设置 › 样式, as Ulysses lays it out: the export styles by format, each
/// shown set in itself. Built-in styles are locked; 添加样式… copies the
/// chosen one into a style the author can change.
struct ExportStyleSettings: View {
    @State private var store = LibraryExportStyleStore.shared
    @State private var selection = LibraryExportStyle.swissKnife.id
    @State private var editing: LibraryExportStyle?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(LibraryExportStyle.Kind.allCases) { kind in
                        Section {
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(196), spacing: 12), count: 3),
                                      alignment: .leading, spacing: 12) {
                                ForEach(store.styles(kind)) { style in
                                    card(style)
                                }
                            }
                            .padding(12)
                        } header: {
                            Text(kind.title)
                                .interfaceFont(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.bar)
                        }
                    }
                }
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor))
            }
            .padding([.horizontal, .top], 20)
            HStack {
                Spacer()
                Button("添加样式…", action: addStyle)
                    .help("复制选中的样式，作为可以修改的新样式")
            }
            .padding(20)
        }
        .frame(width: 690, height: 600)
        .sheet(item: $editing) { style in
            ExportStyleEditor(style: style) { store.update($0) }
        }
    }

    private func card(_ style: LibraryExportStyle) -> some View {
        let selected = selection == style.id
        return VStack(spacing: 6) {
            ExportStyleThumbnail(style: style)
                .frame(width: 180, height: 105)
            ZStack {
                Text(style.name)
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                if style.isBuiltIn {
                    HStack {
                        Spacer()
                        Image(systemName: "lock.fill")
                            .interfaceFont(.caption2)
                            .foregroundStyle(selected ? .white.opacity(0.8) : .secondary)
                    }
                }
            }
        }
        .padding(8)
        .foregroundStyle(selected ? .white : .primary)
        .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            selection = style.id
            if !style.isBuiltIn { editing = style }
        }
        .simultaneousGesture(TapGesture().onEnded { selection = style.id })
        .contextMenu {
            Button("复制") { selection = store.addCopy(of: style).id }
            if !style.isBuiltIn {
                Button("编辑…") { editing = style }
                Divider()
                Button("删除", role: .destructive) { delete(style) }
            }
        }
        .help(style.isBuiltIn ? "\(style.kind.title)。这是内置样式，无法修改。" : "\(style.kind.title)。连按两次编辑。")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(style.name)
        .accessibilityHint(style.isBuiltIn ? "\(style.kind.title)。这是内置样式，无法修改。" : style.kind.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func addStyle() {
        let base = store.all.first { $0.id == selection } ?? .swissKnife
        let copy = store.addCopy(of: base)
        selection = copy.id
        editing = copy
    }

    private func delete(_ style: LibraryExportStyle) {
        store.delete(style.id)
        if selection == style.id { selection = LibraryExportStyle.defaultStyle(for: style.kind).id }
    }
}

/// A style's name and a line of text, set in it.
struct ExportStyleThumbnail: View {
    let style: LibraryExportStyle

    var body: some View {
        Group {
            if let image = ExportStyleThumbnails.shared.image(for: style) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                Color.white
            }
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Color.black.opacity(0.12))
        }
    }
}

/// Thumbnails set once per look of a style.
@MainActor
final class ExportStyleThumbnails {
    static let shared = ExportStyleThumbnails()
    private var images: [LibraryExportStyle: NSImage] = [:]

    func image(for style: LibraryExportStyle) -> NSImage? {
        if let image = images[style] { return image }
        guard let picture = LibraryExport.thumbnail(for: style, scale: 2) else { return nil }
        if images.count > 80 { images.removeAll() }
        let image = NSImage(cgImage: picture, size: NSSize(width: picture.width / 2, height: picture.height / 2))
        images[style] = image
        return image
    }
}

/// Changing one of the author's styles: its type, spacing and page, with
/// the thumbnail following.
struct ExportStyleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var style: LibraryExportStyle
    let onSave: (LibraryExportStyle) -> Void

    private var hasPages: Bool { style.kind == .pages }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 18) {
                ExportStyleThumbnail(style: style)
                    .frame(width: 240, height: 140)
                VStack(alignment: .leading, spacing: 8) {
                    Text("编辑样式")
                        .interfaceFont(.title3.weight(.bold))
                    TextField("名称", text: $style.name)
                        .textFieldStyle(.roundedBorder)
                    Text(style.kind.title)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                    section("正文")
                    GridRow {
                        label("字体：")
                        fontButton(title: fontTitle(style.fontName, size: style.kind == .epub ? nil : style.fontSize)) {
                            LibraryFontPanel.shared.open(current: style.textFont()) { picked in
                                style.fontName = picked.fontName.hasPrefix(".") ? "" : picked.fontName
                                if style.kind != .epub { style.fontSize = Double(picked.pointSize) }
                            }
                        }
                    }
                    GridRow {
                        label("中文字体：")
                        HStack {
                            fontButton(title: style.cjkFontName.isEmpty ? "\(chineseName(style.cjkFamily))（自动）"
                                       : fontTitle(style.cjkFontName, size: nil)) {
                                let current = NSFont(name: style.cjkFontName, size: 13)
                                    ?? NSFont(descriptor: NSFontDescriptor(fontAttributes: [.family: style.cjkFamily]), size: 13)
                                    ?? .systemFont(ofSize: 13)
                                LibraryFontPanel.shared.open(current: current) { picked in
                                    style.cjkFontName = picked.fontName.hasPrefix(".") ? "" : picked.fontName
                                }
                            }
                            if !style.cjkFontName.isEmpty {
                                Button("自动") { style.cjkFontName = "" }
                                    .buttonStyle(.link)
                                    .help("宋体配衬线字体，苹方配无衬线字体")
                            }
                        }
                    }
                    stepper("行高：", value: $style.lineHeight, range: 1...3, step: 0.05, digits: 2)
                    stepper("段落间距：", value: $style.paragraphSpacing, range: 0...3, step: 0.1, digits: 1, unit: "（行）")
                    stepper("首行缩进：", value: $style.firstLineIndent, range: 0...6, step: 0.5, digits: 1, unit: "（字符）")
                    GridRow {
                        label("对齐：")
                        Picker("对齐", selection: $style.justified) {
                            Text("左对齐").tag(false)
                            Text("两端对齐").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }

                    section("标题")
                    GridRow {
                        label("字体：")
                        HStack {
                            fontButton(title: style.headingFontName.isEmpty ? "与正文相同" : fontTitle(style.headingFontName, size: nil)) {
                                LibraryFontPanel.shared.open(current: style.headingFont()) { picked in
                                    style.headingFontName = picked.fontName.hasPrefix(".") ? "" : picked.fontName
                                }
                            }
                            if !style.headingFontName.isEmpty {
                                Button("与正文相同") { style.headingFontName = "" }
                                    .buttonStyle(.link)
                            }
                        }
                    }
                    stepper("一级标题：", value: $style.headingScale, range: 1...3.5, step: 0.05, digits: 2, unit: "（倍正文字号）")
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        HStack(spacing: 16) {
                            Toggle("粗体", isOn: $style.boldHeadings)
                            Toggle("居中", isOn: $style.centeredHeadings)
                            Toggle("一级标题大写", isOn: $style.uppercaseTitles)
                                .help("一级标题里的西文字母用大写")
                        }
                    }
                    if style.kind == .epub {
                        GridRow {
                            label("书名装饰：")
                            Picker("书名装饰", selection: $style.titleFlourish) {
                                ForEach(LibraryExportStyle.TitleFlourish.allCases) { item in
                                    Text(item.title).tag(item)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }

                    if hasPages {
                        section("页面")
                        GridRow {
                            label("页边距：")
                            HStack(spacing: 12) {
                                margin("上", $style.marginTop)
                                margin("下", $style.marginBottom)
                                margin("左", $style.marginLeft)
                                margin("右", $style.marginRight)
                                Text("（厘米）").foregroundStyle(.secondary)
                            }
                        }
                        GridRow {
                            label("分栏：")
                            Picker("分栏", selection: $style.columns) {
                                Text("一栏").tag(1)
                                Text("两栏").tag(2)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                        }
                        GridRow {
                            label("页码：")
                            Picker("页码", selection: $style.pageNumbers) {
                                ForEach(LibraryExportStyle.PageNumbers.allCases) { item in
                                    Text(item.title).tag(item)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }

                    section("文稿")
                    GridRow {
                        label("文稿之间：")
                        Picker("文稿之间", selection: $style.sheetBreak) {
                            ForEach(LibrarySheetBreak.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    if style.kind != .epub {
                        GridRow {
                            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            Toggle("一级标题另起一页", isOn: $style.headingsStartPage)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(height: 380)
            Divider()
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("完成") {
                    if style.name.trimmingCharacters(in: .whitespaces).isEmpty { style.name = "未命名样式" }
                    onSave(style)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 600)
        .onDisappear { LibraryFontPanel.shared.close() }
    }

    private func section(_ title: String) -> some View {
        GridRow {
            Text(title)
                .interfaceFont(.headline)
                .padding(.top, 6)
                .gridCellColumns(2)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).gridColumnAlignment(.trailing)
    }

    private func fontButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .lineLimit(1)
                Image(systemName: "textformat")
                    .foregroundStyle(.secondary)
            }
        }
        .help("用系统字体面板选择")
    }

    private func fontTitle(_ name: String, size: Double?) -> String {
        let font = LibraryExportFonts.font(name, size: 12)
        let title = name.isEmpty ? "系统字体" : (font.displayName ?? name)
        guard let size else { return title }
        return "\(title) \(size.formatted()) \(style.kind == .html ? "像素" : "磅")"
    }

    private func chineseName(_ family: String) -> String {
        switch family {
        case "Songti SC": "宋体"
        case "PingFang SC": "苹方"
        case "Kaiti SC": "楷体"
        default: family
        }
    }

    private func stepper(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                         digits: Int, unit: String = "") -> some View {
        GridRow {
            label(title)
            HStack(spacing: 6) {
                TextField(title, value: value, format: .number.precision(.fractionLength(digits)))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 64)
                    .labelsHidden()
                Stepper(title, value: value, in: range, step: step)
                    .labelsHidden()
                Text(unit).foregroundStyle(.secondary)
            }
        }
    }

    /// A margin in centimetres; the style keeps points.
    private func margin(_ title: String, _ points: Binding<Double>) -> some View {
        let centimetres = Binding<Double>(
            get: { (points.wrappedValue / 72 * 2.54 * 10).rounded() / 10 },
            set: { points.wrappedValue = min(max($0, 0), 8) / 2.54 * 72 })
        return HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            TextField(title, value: centimetres, format: .number.precision(.fractionLength(1)))
                .textFieldStyle(.roundedBorder)
                .frame(width: 48)
                .labelsHidden()
            Stepper(title, value: centimetres, in: 0...8, step: 0.1)
                .labelsHidden()
        }
    }
}
