import SwiftData
import SwiftUI

/// The goal controls shared by the project form and a sheet's goal:
/// 大约/最少/最多/每天, a number, a unit and an optional deadline.
struct LibraryGoalFields: View {
    @Binding var comparison: WritingGoal.Comparison
    @Binding var target: Int
    @Binding var unit: TextStatisticUnit
    @Binding var hasDeadline: Bool
    @Binding var deadline: Date
    var isEnabled = true
    var compact = false

    var body: some View {
        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                             : AnyLayout(HStackLayout(spacing: 8))
        VStack(alignment: .leading, spacing: 8) {
            layout {
                Picker("方式", selection: $comparison) {
                    ForEach(WritingGoal.Comparison.allCases) { comparison in
                        Text(comparison.title).tag(comparison)
                    }
                }
                .labelsHidden()
                .fixedSize()
                TextField("数量", value: $target, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.center)
                    .frame(width: compact ? nil : 96)
                Picker("单位", selection: $unit) {
                    ForEach(TextStatisticUnit.allCases) { unit in
                        Text(unit.goalTitle).tag(unit)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            HStack(spacing: 8) {
                Toggle("截止日期", isOn: $hasDeadline)
                    .disabled(comparison == .perDay)
                if hasDeadline, comparison != .perDay {
                    DatePicker("截止日期", selection: $deadline, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.field)
                }
            }
        }
        .disabled(!isEnabled)
    }
}

/// 新建项目、新建组 and 编辑: name, colour, icon and goal, as Ulysses' form.
struct LibraryGroupForm: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let request: LibraryGroupFormRequest
    /// The group made, or nil after an edit.
    let onDone: (LibraryGroup?) -> Void
    @Query private var screenplayProjects: [StoryProject]

    @State private var title = ""
    @State private var tint: LibraryTint = .standard
    @State private var symbol = ""
    @State private var hasGoal = false
    @State private var comparison: WritingGoal.Comparison = .about
    @State private var target = 80_000
    @State private var unit: TextStatisticUnit = .words
    @State private var hasDeadline = false
    @State private var deadline = Calendar.current.date(byAdding: .month, value: 3, to: .now) ?? .now
    @State private var loaded = false
    @State private var linkedScreenplayID: UUID?
    @State private var associationError = ""
    @FocusState private var titleFocused: Bool

    private var kind: LibraryGroupKind {
        switch request.kind {
        case .newProject: .project
        case .newGroup(let parent, _): parent == nil ? .notes : .group
        case .edit(let id): LibraryStore.group(id, in: context)?.kind ?? .group
        }
    }

    private var heading: String {
        switch request.kind {
        case .newProject: "新建项目"
        case .newGroup: "新建文件夹"
        case .edit: kind == .project ? "编辑项目" : "编辑组"
        }
    }

    private var symbolChoices: [String] {
        kind == .project ? ["book.closed", "newspaper", "text.book.closed"] : ["doc.text", "folder", "tray"]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(heading)
                .interfaceFont(.title3.weight(.bold))
            HStack {
                Text("名称：")
                TextField("输入名称", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .focused($titleFocused)
            }
            HStack(alignment: .top, spacing: 18) {
                LibraryTintPicker(tint: $tint)
                Divider().frame(height: 50)
                LibrarySymbolPicker(symbol: $symbol, choices: symbolChoices, defaultSymbol: kind.defaultSymbol)
            }
            Divider()
            if kind == .project {
                VStack(alignment: .leading, spacing: 6) {
                    Picker("关联剧本", selection: $linkedScreenplayID) {
                        Text("无").tag(nil as UUID?)
                        ForEach(screenplayProjects.sorted { $0.title < $1.title }) { project in
                            Text(project.title).tag(Optional(project.id))
                        }
                    }
                    Text("关联后，项目参考与全书审阅可以读取双方的正文和资料。文稿仍保留在各自的位置。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Toggle("目标", isOn: $hasGoal)
                LibraryGoalFields(comparison: $comparison, target: $target, unit: $unit,
                                  hasDeadline: $hasDeadline, deadline: $deadline, isEnabled: hasGoal)
                    .padding(.leading, 20)
            }
            Divider()
            if !associationError.isEmpty { Text(associationError).foregroundStyle(.red).interfaceFont(.caption) }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("完成", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 540)
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch request.kind {
        case .newProject, .newGroup:
            title = ""
        case .edit(let id):
            guard let group = LibraryStore.group(id, in: context) else { return }
            title = group.title
            tint = group.tint
            symbol = group.symbolName
            linkedScreenplayID = group.screenplayProjectID
            if let goal = group.goal {
                hasGoal = true
                comparison = goal.comparison
                target = goal.target
                unit = goal.unit
            }
            if let date = group.goal?.deadline ?? group.deadline {
                hasDeadline = true
                deadline = date
            }
        }
        titleFocused = true
    }

    private func makeGoal(from existing: WritingGoal?) -> WritingGoal? {
        guard hasGoal else { return nil }
        var goal = existing ?? WritingGoal(target: target)
        if goal.comparison != comparison || goal.unit != unit {
            goal.dayStamp = nil
            goal.dayBaseline = nil
        }
        goal.comparison = comparison
        goal.target = max(1, target)
        goal.unit = unit
        goal.deadline = hasDeadline && comparison != .perDay ? deadline : nil
        return goal
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if kind == .project, let linkedScreenplayID,
           !screenplayProjects.contains(where: { $0.id == linkedScreenplayID && !$0.isDeleted }) {
            associationError = "关联的剧本已删除，请重新选择。"
            return
        }
        let finalTitle = name
        switch request.kind {
        case .newProject:
            let goal = makeGoal(from: nil)
            let project = LibraryStore.createProject(title: finalTitle, tint: tint, symbolName: symbol, goal: goal,
                                                     deadline: goal?.deadline, in: context)
            do { try LibraryStore.associateScreenplay(project, with: linkedScreenplayID, in: context) }
            catch {
                context.delete(project)
                associationError = error.localizedDescription
                return
            }
            dismiss()
            onDone(project)
        case .newGroup(let parentID, let material):
            let parent = parentID.flatMap { LibraryStore.group($0, in: context) }
            let group = LibraryStore.createGroup(title: finalTitle, in: parent, kind: parent == nil ? .notes : .group,
                                                 tint: tint, symbolName: symbol,
                                                 isMaterial: parent?.root.kind == .project ? material : false,
                                                 in: context)
            group.goal = makeGoal(from: nil)
            group.deadline = group.goal?.deadline
            dismiss()
            onDone(group)
        case .edit(let id):
            guard let group = LibraryStore.group(id, in: context) else { return dismiss() }
            if group.kind == .project {
                do { try LibraryStore.associateScreenplay(group, with: linkedScreenplayID, in: context) }
                catch { associationError = error.localizedDescription; return }
            }
            group.title = finalTitle
            group.tint = tint
            group.symbolName = symbol
            group.goal = makeGoal(from: group.goal)
            group.deadline = group.goal?.deadline
            group.touch()
            dismiss()
            onDone(nil)
        }
    }
}

/// 颜色: Ulysses' twelve colours for a project, a group or a 过滤器.
struct LibraryTintPicker: View {
    @Binding var tint: LibraryTint

    var body: some View {
        HStack(alignment: .top) {
            Text("颜色：")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(18), spacing: 10), count: 6), spacing: 10) {
                ForEach(LibraryTint.allCases) { choice in
                    Button {
                        tint = choice
                    } label: {
                        Circle()
                            .fill(choice.swatch)
                            .frame(width: 16, height: 16)
                            .overlay {
                                if tint == choice {
                                    Circle().fill(.white).frame(width: 6, height: 6)
                                }
                            }
                            .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    .help(choice.title)
                    .accessibilityLabel(choice.title)
                    .accessibilityAddTraits(tint == choice ? .isSelected : [])
                }
            }
            .fixedSize()
        }
    }
}

/// 图标: the kind's own icons, the one chosen, and more in a popover.
struct LibrarySymbolPicker: View {
    @Binding var symbol: String
    let choices: [String]
    let defaultSymbol: String

    @State private var showsSymbols = false

    static let allSymbols = [
        "book.closed", "text.book.closed", "books.vertical", "newspaper", "doc.text", "doc.richtext", "folder",
        "tray", "archivebox", "bookmark", "pencil.and.scribble", "highlighter", "lightbulb", "star", "heart",
        "flag", "person", "person.2", "theatermasks", "film", "map", "globe.asia.australia", "house", "leaf",
        "flame", "moon.stars", "sun.max", "cloud.rain", "music.note", "camera", "quote.bubble", "graduationcap",
        "briefcase", "puzzlepiece", "key", "hourglass", "calendar", "list.bullet.rectangle", "tag", "paperclip",
        "line.3.horizontal.decrease.circle", "gearshape", "clock", "magnifyingglass",
    ]

    private var shown: String { symbol.isEmpty ? defaultSymbol : symbol }

    var body: some View {
        HStack(alignment: .top) {
            Text("图标：")
            HStack(spacing: 10) {
                ForEach(choices, id: \.self) { name in
                    symbolButton(name)
                }
                if !symbol.isEmpty, !choices.contains(symbol) {
                    symbolButton(symbol)
                }
                Button {
                    showsSymbols = true
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 40, height: 40)
                        .background(.quaternary.opacity(0.6), in: Circle())
                }
                .buttonStyle(.plain)
                .help("选取自定义图标")
                .accessibilityLabel("选取自定义图标")
                .popover(isPresented: $showsSymbols) { symbolGrid }
            }
        }
    }

    private func symbolButton(_ name: String) -> some View {
        let chosen = shown == name
        return Button {
            symbol = name == defaultSymbol ? "" : name
        } label: {
            Image(systemName: name)
                .interfaceFont(.system(size: 16))
                .frame(width: 40, height: 40)
                .background(.quaternary.opacity(0.6), in: Circle())
                .overlay(Circle().strokeBorder(chosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear), lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var symbolGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 6), count: 8), spacing: 6) {
            ForEach(Self.allSymbols, id: \.self) { name in
                Button {
                    symbol = name == defaultSymbol ? "" : name
                    showsSymbols = false
                } label: {
                    Image(systemName: name)
                        .interfaceFont(.system(size: 15))
                        .frame(width: 34, height: 34)
                        .background(shown == name ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear),
                                    in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
    }
}

/// A sheet's goal, from the counter or the 操作面板.
struct LibrarySheetGoalEditor: View {
    let sheet: LibrarySheet
    let statistics: TextStatistics
    let onDone: () -> Void

    @State private var comparison: WritingGoal.Comparison = .about
    @State private var target = 1000
    @State private var unit: TextStatisticUnit = .words
    @State private var hasDeadline = false
    @State private var deadline = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
    @State private var loaded = false

    var body: some View {
        let preview = WritingGoal(comparison: comparison, target: target, unit: unit)
        let value = statistics.value(unit)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                LibraryGoalRing(progress: (sheet.goal ?? preview).progress(value), state: (sheet.goal ?? preview).state(value),
                                lineWidth: 5)
                    .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 1) {
                    Text("已经完成").interfaceFont(.caption)
                    Text(((sheet.goal ?? preview).measured(value)).formatted())
                        .interfaceFont(.title3.weight(.semibold))
                        .monospacedDigit()
                    Text(unit.goalTitle).interfaceFont(.caption)
                }
            }
            LibraryGoalFields(comparison: $comparison, target: $target, unit: $unit,
                              hasDeadline: $hasDeadline, deadline: $deadline, compact: true)
            HStack {
                if sheet.goal != nil {
                    Button("删除目标", role: .destructive) {
                        sheet.goal = nil
                        onDone()
                    }
                }
                Spacer()
                Button(sheet.goal == nil ? "新建目标" : "更新目标") {
                    var goal = sheet.goal ?? WritingGoal(target: target)
                    if goal.comparison != comparison || goal.unit != unit {
                        goal.dayStamp = nil
                        goal.dayBaseline = nil
                    }
                    goal.comparison = comparison
                    goal.target = max(1, target)
                    goal.unit = unit
                    goal.deadline = hasDeadline && comparison != .perDay ? deadline : nil
                    if goal.comparison == .perDay, goal.dayStamp == nil {
                        // Today starts from what is written now.
                        goal = goal.startingDay(with: statistics.value(unit)) ?? goal
                    }
                    sheet.goal = goal
                    onDone()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 260)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let goal = sheet.goal {
                comparison = goal.comparison
                target = goal.target
                unit = goal.unit
                if let date = goal.deadline {
                    hasDeadline = true
                    deadline = date
                }
            }
        }
    }
}

/// 统计: the counts of a group's manuscript or of chosen sheets.
struct LibraryStatisticsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let request: LibraryStatisticsRequest

    var body: some View {
        let chosen = request.sheetIDs.compactMap { LibraryStore.sheet($0, in: context) }
        let total = chosen.reduce(TextStatistics()) { $0 + $1.statistics }
        VStack(spacing: 14) {
            Text(request.title.isEmpty ? "统计" : request.title)
                .interfaceFont(.headline)
                .lineLimit(1)
            Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 5) {
                row("文稿", chosen.count.formatted())
                spacer
                row("字符", total.display(.characters))
                row("不计空格", total.display(.charactersExcludingSpaces))
                spacer
                row("字", total.display(.words))
                row("句", total.display(.sentences))
                row("段落", total.display(.paragraphs))
                row("页面", total.display(.pages))
                spacer
                row("慢", total.display(.slowReading))
                row("平均", total.display(.averageReading))
                row("快", total.display(.fastReading))
                row("朗读", total.display(.speaking))
            }
            Text("注释、标记和“其他”里的素材不计入。")
                .interfaceFont(.caption)
                .foregroundStyle(.secondary)
            Button("完成") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(20)
        .frame(width: 260)
    }

    private var spacer: some View {
        GridRow { Color.clear.frame(height: 4).gridCellColumns(2) }
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value)
                .monospacedDigit()
                .gridColumnAlignment(.leading)
                .fontWeight(.semibold)
        }
    }
}

/// 关键字: every keyword with how many sheets carry it. Renaming and
/// deleting change the sheets' 关键字; #标签 written in the text stay as
/// written.
struct LibraryKeywordManager: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let onShow: (String) -> Void

    @State private var counts: [(keyword: String, count: Int)] = []
    @State private var renaming: String?
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("关键字").interfaceFont(.title3.weight(.bold))
            if counts.isEmpty {
                Text("还没有关键字。在操作面板里给文稿加上关键字，或在正文里写 #标签。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                List {
                    ForEach(counts, id: \.keyword) { item in
                        HStack {
                            Label(item.keyword, systemImage: "tag")
                            Spacer()
                            Text("\(item.count) 篇")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { onShow(item.keyword) }
                        .contextMenu {
                            Button("显示这些文稿") { onShow(item.keyword) }
                            Button("重新命名…") {
                                draft = item.keyword
                                renaming = item.keyword
                            }
                            Button("从文稿中移除", role: .destructive) { remove(item.keyword) }
                        }
                    }
                }
                .frame(minHeight: 260)
            }
            Text("重新命名和移除只改动文稿的关键字；写在正文里的 #标签 请在正文中修改。")
                .interfaceFont(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear(perform: reload)
        .alert("重新命名关键字", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("关键字", text: $draft)
            Button("取消", role: .cancel) { renaming = nil }
            Button("好") {
                if let old = renaming { rename(old, to: draft) }
                renaming = nil
            }
        }
    }

    private func reload() {
        counts = LibraryStore.keywordCounts(in: context)
    }

    private func rename(_ old: String, to new: String) {
        let name = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != old else { return }
        for sheet in LibraryStore.sheets(in: context) where sheet.keywords.contains(old) {
            sheet.keywords = sheet.keywords.map { $0 == old ? name : $0 }
        }
        try? LibraryStore.save(context)
        reload()
    }

    private func remove(_ keyword: String) {
        for sheet in LibraryStore.sheets(in: context) where sheet.keywords.contains(keyword) {
            sheet.keywords.removeAll { $0 == keyword }
        }
        try? LibraryStore.save(context)
        reload()
    }
}
