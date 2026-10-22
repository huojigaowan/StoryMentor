import AppKit
import SwiftUI

/// An object's fields are a local draft until 完成. Native text controls keep
/// selection, marked text, and their own undo separate from the document edit.
struct LibraryObjectPopover: View {
    let object: LibraryTextObject
    let onSave: (LibraryTextObject) -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void
    var onRemoveLink: (() -> Void)?
    var onChooseImage: ((LibraryTextObject) -> Void)?
    var linkTitles: ((String) -> [String])?

    @State private var draft: LibraryTextObject
    @State private var showsImageAddress: Bool
    @State private var rowIDs: [UUID]
    @State private var columnIDs: [UUID]
    @State private var inputFocus = LibraryObjectInputFocus()
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case label, destination, body
        case cell(UUID, UUID)
    }

    init(
        object: LibraryTextObject,
        onSave: @escaping (LibraryTextObject) -> Void,
        onDelete: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onRemoveLink: (() -> Void)? = nil,
        onChooseImage: ((LibraryTextObject) -> Void)? = nil,
        linkTitles: ((String) -> [String])? = nil
    ) {
        self.object = object
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
        self.onRemoveLink = onRemoveLink
        self.onChooseImage = onChooseImage
        self.linkTitles = linkTitles

        var initial = object
        if object.kind == .table {
            let columnCount = max(1, object.rows.map(\.count).max() ?? 2)
            initial.rows = object.rows.isEmpty
                ? [Array(repeating: "", count: columnCount), Array(repeating: "", count: columnCount)]
                : object.rows.map { $0 + Array(repeating: "", count: columnCount - $0.count) }
            if initial.rows.count == 1 { initial.rows.append(Array(repeating: "", count: columnCount)) }
            initial.alignments = Array(object.alignments.prefix(columnCount))
                + Array(repeating: .unspecified, count: max(0, columnCount - object.alignments.count))
        }
        _draft = State(initialValue: initial)
        _showsImageAddress = State(initialValue: !object.destination.hasPrefix("attachment:") && !object.destination.hasPrefix("file:"))
        _rowIDs = State(initialValue: initial.rows.map { _ in UUID() })
        _columnIDs = State(initialValue: (initial.rows.first ?? []).map { _ in UUID() })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: symbol)
                .interfaceFont(.headline)
            objectFields
            Divider()
            HStack(spacing: 10) {
                if !object.source.isEmpty {
                    Button("删除\(title)", role: .destructive, action: onDelete)
                }
                if let onRemoveLink, draft.kind == .link || draft.kind == .wikiLink {
                    Button("取消链接", action: onRemoveLink)
                        .help("保留文字，移除链接")
                }
                Spacer(minLength: 12)
                Button("取消", action: onCancel)
                Button("完成", action: save)
                    .buttonStyle(.borderedProminent)
                    // Return belongs to the input method and multiline editor.
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canSave)
            }
        }
        .padding(18)
        .frame(width: draft.kind == .table ? 680 : 420)
        .background(LibraryObjectInputAnchor(focus: inputFocus).frame(width: 0, height: 0))
        .onAppear {
            switch draft.kind {
            case .footnote: focusedField = .body
            case .table: focusCell(row: 0, column: 0)
            case .link, .wikiLink, .image: focusedField = .label
            }
        }
    }

    @ViewBuilder
    private var objectFields: some View {
        switch draft.kind {
        case .link, .wikiLink:
            linkFields
        case .image:
            imageFields
        case .footnote:
            footnoteFields
        case .table:
            tableFields
        }
    }

    private var title: String {
        switch draft.kind {
        case .link: "链接"
        case .wikiLink: "文稿链接"
        case .image: "图片"
        case .footnote: "脚注"
        case .table: "表格"
        }
    }

    private var symbol: String {
        switch draft.kind {
        case .link: "link"
        case .wikiLink: "doc.text"
        case .image: "photo"
        case .footnote: "text.bubble"
        case .table: "tablecells"
        }
    }

    private var canSave: Bool {
        switch draft.kind {
        case .link, .wikiLink, .image:
            !draft.destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .footnote, .table:
            true
        }
    }

    private func save() {
        guard canSave, inputFocus.finishEditing() else { return }
        onSave(draft)
    }

    private var linkFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("链接类型", selection: $draft.kind) {
                Text("网页链接").tag(LibraryTextObject.Kind.link)
                Text("文稿链接").tag(LibraryTextObject.Kind.wikiLink)
            }
            .pickerStyle(.segmented)
            field("显示文字", text: $draft.label, focus: .label)
            field(draft.kind == .wikiLink ? "文稿标题" : "地址",
                  text: $draft.destination, focus: .destination)
            if let linkTitles {
                let matches = Array(linkTitles(draft.destination).prefix(6))
                if !matches.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(matches, id: \.self) { title in
                                Button {
                                    draft.kind = .wikiLink
                                    draft.destination = title
                                    if draft.label.isEmpty { draft.label = title }
                                } label: {
                                    Label(title, systemImage: "doc.text")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 5)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("链接到文稿：\(title)")
                            }
                        }
                    }
                    .frame(maxHeight: 160)
                }
            }
        }
    }

    private var imageFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("图片说明", text: $draft.label, focus: .label)
            if showsImageAddress {
                field("图片网址", text: $draft.destination, focus: .destination)
            } else {
                Label(draft.destination.hasPrefix("file:") ? "完成后将图片保存在文稿中" : "图片已保存在文稿中", systemImage: "checkmark.circle")
                    .interfaceFont(.callout)
                    .foregroundStyle(.secondary)
            }
            HStack {
                if let onChooseImage {
                    Button("选择图片…") {
                        guard inputFocus.finishEditing() else { return }
                        onChooseImage(draft)
                    }
                }
                if !showsImageAddress {
                    Button("使用图片网址…") {
                        draft.destination = ""
                        showsImageAddress = true
                        focusedField = .destination
                    }
                }
            }
        }
    }

    private var footnoteFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("脚注内容")
                .interfaceFont(.callout)
                .foregroundStyle(.secondary)
            TextEditor(text: $draft.label)
                .interfaceFont(.body)
                .focused($focusedField, equals: .body)
                .scrollContentBackground(.hidden)
                .padding(7)
                .frame(height: 180)
                .background(.background, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                .accessibilityLabel("脚注内容")
        }
    }

    private func field(_ title: String, text: Binding<String>, focus: Field) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .interfaceFont(.callout)
                .foregroundStyle(.secondary)
            TextField(title, text: text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: focus)
                .accessibilityLabel(title)
        }
    }

    private var columnCount: Int { draft.rows.first?.count ?? 0 }

    private var tableFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("点击单元格编辑，Tab 移到下一格。")
                    .interfaceFont(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(max(0, draft.rows.count - 1)) 行 · \(columnCount) 列")
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
            }
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Color.clear.frame(width: 54, height: 24)
                            ForEach(Array(columnIDs.enumerated()), id: \.element) { column, _ in
                                columnMenu(column)
                                    .frame(width: 152)
                            }
                        }
                        ForEach(Array(rowIDs.enumerated()), id: \.element) { row, rowID in
                            HStack(alignment: .center, spacing: 4) {
                                rowMenu(row)
                                    .frame(width: 54)
                                ForEach(Array(columnIDs.enumerated()), id: \.element) { column, columnID in
                                    tableCell(row: row, column: column)
                                        .id(Field.cell(rowID, columnID))
                                }
                            }
                        }
                    }
                    .padding(2)
                }
                .onChange(of: focusedField) { _, field in
                    if let field, case .cell = field {
                        proxy.scrollTo(field, anchor: .center)
                    }
                }
            }
            .frame(height: min(300, max(130, CGFloat(draft.rows.count + 1) * 38)))
            HStack {
                Button("添加行", systemImage: "plus") { insertRow(after: draft.rows.count - 1) }
                Button("添加列", systemImage: "plus") { insertColumn(after: columnCount - 1) }
            }
        }
    }

    private func tableCell(row: Int, column: Int) -> some View {
        TextField("", text: cellBinding(row: row, column: column))
            .textFieldStyle(.plain)
            .interfaceFont(row == 0 ? .body.weight(.semibold) : .body)
            .focused($focusedField, equals: .cell(rowIDs[row], columnIDs[column]))
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(width: 152, alignment: .leading)
            .background(row == 0 ? Color.primary.opacity(0.05) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.quaternary))
            .accessibilityLabel(row == 0 ? "表头，第 \(column + 1) 列" : "第 \(row) 行，第 \(column + 1) 列")
            .accessibilityIdentifier("library.object.cell.\(row).\(column)")
    }

    private func columnMenu(_ column: Int) -> some View {
        Menu {
            Button("左侧插入一列") { insertColumn(after: column - 1) }
            Button("右侧插入一列") { insertColumn(after: column) }
            Divider()
            Button("删除这一列", role: .destructive) { removeColumn(column) }
                .disabled(columnCount <= 1)
        } label: {
            Text("第 \(column + 1) 列")
                .interfaceFont(.caption)
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("第 \(column + 1) 列操作")
    }

    private func rowMenu(_ row: Int) -> some View {
        Menu {
            if row > 0 {
                Button("上方插入一行") { insertRow(after: row - 1) }
            }
            Button("下方插入一行") { insertRow(after: row) }
            if row > 0 {
                Divider()
                Button("删除这一行", role: .destructive) { removeRow(row) }
                    .disabled(draft.rows.count <= 2)
            }
        } label: {
            Text(row == 0 ? "表头" : "\(row)")
                .interfaceFont(.caption)
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel(row == 0 ? "表头操作" : "第 \(row) 行操作")
    }

    private func cellBinding(row: Int, column: Int) -> Binding<String> {
        let rowID = rowIDs[row]
        let columnID = columnIDs[column]
        // The field editor may finish an edit while a menu removes a row.
        // Resolve stable identities again so that late delivery cannot write
        // the removed cell's value into the row or column that moved into it.
        return Binding {
            guard let row = rowIDs.firstIndex(of: rowID),
                  let column = columnIDs.firstIndex(of: columnID) else { return "" }
            return draft.rows[row][column]
        } set: { value in
            guard let row = rowIDs.firstIndex(of: rowID),
                  let column = columnIDs.firstIndex(of: columnID) else { return }
            draft.rows[row][column] = value
        }
    }

    private func insertRow(after row: Int) {
        let insertion = min(draft.rows.count, max(1, row + 1))
        draft.rows.insert(Array(repeating: "", count: columnCount), at: insertion)
        rowIDs.insert(UUID(), at: insertion)
        focusCell(row: insertion, column: 0)
    }

    private func removeRow(_ row: Int) {
        guard row > 0, draft.rows.count > 2, draft.rows.indices.contains(row) else { return }
        draft.rows.remove(at: row)
        rowIDs.remove(at: row)
        focusCell(row: min(row, draft.rows.count - 1), column: 0)
    }

    private func insertColumn(after column: Int) {
        let insertion = min(columnCount, max(0, column + 1))
        for row in draft.rows.indices { draft.rows[row].insert("", at: insertion) }
        draft.alignments.insert(.unspecified, at: insertion)
        columnIDs.insert(UUID(), at: insertion)
        focusCell(row: 0, column: insertion)
    }

    private func removeColumn(_ column: Int) {
        guard columnCount > 1, (0..<columnCount).contains(column) else { return }
        for row in draft.rows.indices { draft.rows[row].remove(at: column) }
        draft.alignments.remove(at: column)
        columnIDs.remove(at: column)
        focusCell(row: 0, column: min(column, columnCount - 1))
    }

    private func focusCell(row: Int, column: Int) {
        guard rowIDs.indices.contains(row), columnIDs.indices.contains(column) else { return }
        focusedField = .cell(rowIDs[row], columnIDs[column])
    }
}

/// A narrow bridge to this popover's native input client. SwiftUI keeps the
/// draft; AppKit only tells us whether the input method owns marked text and
/// ends field editing so its last committed value reaches the binding.
@MainActor
private final class LibraryObjectInputFocus {
    weak var anchor: NSView?

    func finishEditing() -> Bool {
        guard let window = anchor?.window else { return false }
        if let input = window.firstResponder as? any NSTextInputClient, input.hasMarkedText() {
            return false
        }
        return window.makeFirstResponder(nil)
    }
}

private struct LibraryObjectInputAnchor: NSViewRepresentable {
    let focus: LibraryObjectInputFocus

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        focus.anchor = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        focus.anchor = nsView
    }
}
