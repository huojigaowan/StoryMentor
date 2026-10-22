import SwiftData
import SwiftUI

/// 新建过滤器 and 编辑过滤器, as Ulysses lays the form out: a name, a colour
/// and an icon, then the sheets to list — those matching all, at least one,
/// or none of the conditions below.
struct LibraryFilterForm: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let request: LibraryFilterFormRequest
    /// The filter made, or nil after an edit.
    let onDone: (LibraryGroup?) -> Void

    @State private var title = "新建过滤器"
    @State private var tint: LibraryTint = .standard
    @State private var symbol = ""
    @State private var filter = LibraryFilter()
    @State private var loaded = false
    @FocusState private var titleFocused: Bool

    private var isNew: Bool {
        if case .new = request.kind { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(isNew ? "新建过滤器" : "编辑过滤器")
                .interfaceFont(.title3.weight(.bold))
            HStack {
                Text("名称：")
                TextField("新建过滤器", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .focused($titleFocused)
            }
            HStack(alignment: .top, spacing: 18) {
                LibraryTintPicker(tint: $tint)
                Spacer(minLength: 0)
                Divider().frame(height: 50)
                Spacer(minLength: 0)
                LibrarySymbolPicker(symbol: $symbol, choices: [LibraryGroupKind.filter.defaultSymbol, "gearshape"],
                                    defaultSymbol: LibraryGroupKind.filter.defaultSymbol)
            }
            Divider()
            HStack(spacing: 6) {
                Text("包含符合")
                Picker("包含符合", selection: $filter.match) {
                    ForEach(LibraryFilter.Match.allCases) { match in
                        Text(match.title).tag(match)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Text("以下条件的文稿：")
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach($filter.conditions) { $condition in
                    LibraryFilterConditionRow(condition: $condition, canRemove: filter.conditions.count > 1,
                                              onAdd: { add(after: condition.id) },
                                              onRemove: { remove(condition.id) })
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("完成", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 640)
        .onAppear(perform: load)
    }

    private func add(after id: UUID) {
        let index = filter.conditions.firstIndex { $0.id == id }.map { $0 + 1 } ?? filter.conditions.count
        filter.conditions.insert(LibraryFilter.Condition(field: .text), at: index)
    }

    private func remove(_ id: UUID) {
        guard filter.conditions.count > 1 else { return }
        filter.conditions.removeAll { $0.id == id }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if case .edit(let id) = request.kind, let group = LibraryStore.group(id, in: context) {
            title = group.title
            tint = group.tint
            symbol = group.symbolName
            filter = group.filter
            if filter.conditions.isEmpty { filter.conditions = [LibraryFilter.Condition(field: .text)] }
        }
        titleFocused = true
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = name.isEmpty ? "未命名过滤器" : name
        switch request.kind {
        case .new(let parentID):
            let parent = parentID.flatMap { LibraryStore.group($0, in: context) }
            let made = LibraryStore.createFilter(title: finalTitle, in: parent, filter: filter, tint: tint,
                                                 symbolName: symbol, in: context)
            dismiss()
            onDone(made)
        case .edit(let id):
            guard let group = LibraryStore.group(id, in: context) else { return dismiss() }
            group.title = finalTitle
            group.tint = tint
            group.symbolName = symbol
            group.filter = filter
            dismiss()
            onDone(nil)
        }
    }
}

/// One condition: what is looked at, how, and what for; − and + beside it.
struct LibraryFilterConditionRow: View {
    @Binding var condition: LibraryFilter.Condition
    let canRemove: Bool
    let onAdd: () -> Void
    let onRemove: () -> Void

    /// The first popup's width; the line under it starts where the second does.
    private static let fieldWidth: CGFloat = 128

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Picker("条件", selection: $condition.field) {
                    ForEach(LibraryFilter.Field.allCases) { field in
                        Label(field.title, systemImage: field.symbol).tag(field)
                    }
                }
                .labelsHidden()
                .frame(width: Self.fieldWidth)
                operators
                Spacer(minLength: 12)
                Button(action: onRemove) {
                    Image(systemName: "minus")
                        .frame(width: 22, height: 22)
                        .background(.quaternary.opacity(0.7), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canRemove)
                .help("移除条件")
                .accessibilityLabel("移除条件")
                Button(action: onAdd) {
                    Image(systemName: "plus")
                        .frame(width: 22, height: 22)
                        .background(.quaternary.opacity(0.7), in: Circle())
                }
                .buttonStyle(.plain)
                .help("添加条件")
                .accessibilityLabel("添加条件")
            }
            detail
                .padding(.leading, Self.fieldWidth + 8)
                .padding(.trailing, 60)
        }
    }

    @ViewBuilder
    private var operators: some View {
        switch condition.field {
        case .text, .keyword:
            Picker("比较", selection: $condition.textOperator) {
                ForEach(LibraryFilter.TextOperator.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .labelsHidden()
            .fixedSize()
            if condition.field == .text {
                Picker("范围", selection: $condition.scope) {
                    ForEach(LibraryFilter.TextScope.allCases) { scope in
                        Text(scope.title).tag(scope)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        case .modified, .created:
            Picker("日期", selection: $condition.dateOperator) {
                ForEach(LibraryFilter.DateOperator.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .labelsHidden()
            .fixedSize()
        case .goal, .material, .favorite, .notes, .attachments:
            Picker("是否", selection: $condition.isTrue) {
                Text("是").tag(true)
                Text("不是").tag(false)
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch condition.field {
        case .text:
            TextField("任何文本", text: $condition.text)
                .textFieldStyle(.roundedBorder)
        case .keyword:
            TextField("任何关键字", text: $condition.text)
                .textFieldStyle(.roundedBorder)
        case .modified, .created:
            if condition.dateOperator == .inLast {
                HStack(spacing: 6) {
                    TextField("天数", value: $condition.days, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 56)
                        .labelsHidden()
                    Stepper("天数", value: $condition.days, in: 1...3650)
                        .labelsHidden()
                    Text("天")
                }
            } else {
                DatePicker("日期", selection: $condition.date, displayedComponents: .date)
                    .labelsHidden()
                    .fixedSize()
            }
        case .goal, .material, .favorite, .notes, .attachments:
            EmptyView()
        }
    }
}
