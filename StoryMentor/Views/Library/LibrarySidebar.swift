import SwiftData
import SwiftUI

/// What a dragged sheet card carries: its id, marked so no other text is
/// mistaken for it.
enum LibrarySheetDrag {
    static let prefix = "storymentor-sheet:"

    static func payload(_ ids: [UUID]) -> String {
        ids.map { prefix + $0.uuidString }.joined(separator: "\n")
    }

    static func ids(in strings: [String]) -> [UUID] {
        strings.flatMap { $0.components(separatedBy: "\n") }.compactMap { line in
            guard line.hasPrefix(prefix) else { return nil }
            return UUID(uuidString: String(line.dropFirst(prefix.count)))
        }
    }
}

/// What a dragged sidebar group carries.
enum LibraryGroupDrag {
    static let prefix = "storymentor-group:"

    static func payload(_ group: LibraryGroup) -> String { prefix + group.id.uuidString }

    static func ids(in strings: [String]) -> [UUID] {
        strings.compactMap { string in
            guard string.hasPrefix(prefix) else { return nil }
            return UUID(uuidString: String(string.dropFirst(prefix.count)))
        }
    }
}

/// User-named folders under the feather pen, followed by projects and tags.
/// Built-in destinations use icons; the author's names remain readable.
struct LibrarySidebar: View {
    struct Actions {
        let newSheet: (LibraryGroup?) -> Void
        let newGroup: (LibraryGroup?, Bool) -> Void
        let newFilter: (LibraryGroup?) -> Void
        let newProject: () -> Void
        let newScreenplay: () -> Void
        let edit: (LibraryGroup) -> Void
        let rename: (LibraryGroup) -> Void
        let export: (LibraryGroup) -> Void
        let statistics: (LibraryGroup) -> Void
        let closeProject: () -> Void
        let openScreenplay: (UUID) -> Void
        let deleteScreenplay: (UUID) -> Void
        let showKeywords: () -> Void
        /// After a change: close the editors on these sheets, then save.
        let afterChange: (Set<UUID>) -> Void
        let erase: (LibraryEraseRequest) -> Void
    }

    @Environment(\.modelContext) private var context
    @Bindable var model: LibraryWorkspaceModel
    let groups: [LibraryGroup]
    let sheets: [LibrarySheet]
    let actions: Actions

    @AppStorage("storymentor.library.showsKeywords") private var showsKeywords = true
    @State private var keywordCounts: [(keyword: String, count: Int)] = []

    private var openProject: LibraryGroup? {
        guard let id = model.openProjectID else { return nil }
        return groups.first { $0.id == id && $0.kind == .project && !$0.isTrashed }
    }

    var body: some View {
        Group {
            if let project = openProject {
                projectScope(project)
            } else {
                libraryScope
            }
        }
        .toolbar {
            if openProject != nil {
                ToolbarItem {
                    Button("关闭项目", systemImage: "chevron.left.2") { actions.closeProject() }
                        .labelStyle(.iconOnly)
                        .help("回到文库")
                        .accessibilityLabel("关闭项目，回到文库")
                }
            } else {
                ToolbarItem {
                    Button("新建文件夹", systemImage: "folder.badge.plus") { actions.newGroup(nil, false) }
                        .labelStyle(.iconOnly)
                        .help("新建文件夹（⇧⌘N）")
                        .accessibilityLabel("新建文件夹")
                }
            }
        }
        .task(id: keywordToken) {
            // Tags are read from every sheet's text: once typing pauses, not per key.
            if !keywordCounts.isEmpty { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            let counts = LibraryStore.keywordCounts(among: sheets)
            // Typing rarely changes them: the sidebar is drawn again only when they do.
            if !counts.elementsEqual(keywordCounts, by: { $0.keyword == $1.keyword && $0.count == $1.count }) {
                keywordCounts = counts
            }
        }
    }

    /// Changes when a sheet is added, removed or written.
    private var keywordToken: String {
        let latest = sheets.map(\.updatedAt).max() ?? .distantPast
        return "\(sheets.count)|\(latest.timeIntervalSinceReferenceDate)"
    }

    private func tree(_ shown: [LibraryGroup], filters: [LibraryGroup], parent: LibraryGroup?,
                      place: LibraryGroupPlace) -> LibrarySidebarGroupTree {
        LibrarySidebarGroupTree(model: model, groups: shown, filters: filters, parent: parent, place: place,
                                sheets: sheets, actions: actions)
    }

    // MARK: The whole 文库

    private var libraryScope: some View {
        let noteRoots = groups.filter { $0.parent == nil && $0.kind == .notes && !$0.isTrashed }
            .sorted(by: LibraryOrdering.groups)
        let filters = groups.filter { $0.parent == nil && $0.kind == .filter && !$0.isTrashed }
            .sorted(by: LibraryOrdering.groups)
        let projects = groups.filter { $0.parent == nil && $0.kind.isProject && !$0.isTrashed }
            .sorted(by: LibraryOrdering.groups)
        let filmStudies = groups.first { $0.parent == nil && $0.kind == .filmStudy && !$0.isTrashed }
        let hasFavorites = sheets.contains { $0.isFavorite && !LibraryStore.isInTrash($0) }
        let hasTrash = sheets.contains(where: \.isTrashed) || groups.contains(where: \.isTrashed)
        return List(selection: $model.sidebarSelection) {
            Section {
                if hasFavorites {
                    Label("最爱", systemImage: "heart")
                        .labelStyle(.iconOnly)
                        .help("最爱")
                        .tag(LibrarySidebarItem.favorites)
                }
                tree(noteRoots, filters: filters, parent: nil, place: .notes)
            }
            Section {
                // Fixed above the projects, as 收件箱 is above the notes.
                if let filmStudies {
                    LibrarySidebarGroupRow(group: filmStudies, model: model, sheets: sheets, actions: actions)
                        .help("拉片：一部片一篇，对照影片逐场填写")
                }
                ForEach(projects) { project in
                    if project.kind == .screenplay {
                        screenplayRow(project)
                    } else {
                        LibrarySidebarGroupRow(group: project, model: model, sheets: sheets, actions: actions)
                    }
                }
                .onMove { from, to in moveProjects(projects, from: from, to: to) }
            } header: {
                HStack {
                    Label("项目", systemImage: "books.vertical")
                        .labelStyle(.iconOnly)
                        .help("项目")
                    Spacer()
                    Menu {
                        Button("新建小说项目…", action: actions.newProject)
                        Button("新建剧本项目…", action: actions.newScreenplay)
                    } label: {
                        Label("新建项目", systemImage: "plus")
                            .labelStyle(.iconOnly)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("新建项目")
                    .accessibilityLabel("新建项目")
                }
            }
            if !keywordCounts.isEmpty {
                Section(isExpanded: $showsKeywords) {
                    ForEach(keywordCounts.prefix(40), id: \.keyword) { item in
                        Label(item.keyword, systemImage: "number")
                            .badge(item.count)
                            .tag(LibrarySidebarItem.keyword(item.keyword))
                            .contextMenu {
                                Button("管理关键字…", action: actions.showKeywords)
                            }
                    }
                } header: {
                    Label("关键字", systemImage: "number")
                        .labelStyle(.iconOnly)
                        .help("关键字")
                }
            }
            if hasTrash {
                Section {
                    Label("废纸篓", systemImage: "trash")
                        .labelStyle(.iconOnly)
                        .help("废纸篓")
                        .tag(LibrarySidebarItem.trash)
                        .contextMenu {
                            Button("清空废纸篓…", role: .destructive) { actions.erase(.emptyTrash) }
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) { writingHeader }
    }

    /// Keep these controls outside List's section header so macOS exposes
    /// the two buttons individually to keyboard and accessibility navigation.
    private var writingHeader: some View {
        HStack {
            Button {
                model.sidebarSelection = .allNotes
            } label: {
                QuillIcon()
                    .frame(width: 20, height: 20)
                    .foregroundStyle(model.sidebarSelection == .allNotes ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("文稿")
            .accessibilityIdentifier("library.writing-home")
            .accessibilityAddTraits(model.sidebarSelection == .allNotes ? .isSelected : [])
            .help("文稿")
            Spacer()
            Button("新建文件夹", systemImage: "plus") { actions.newGroup(nil, false) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("新建文件夹（⇧⌘N）")
                .accessibilityLabel("新建文件夹")
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 2)
    }

    /// Projects and screenplays keep the order they are dragged into.
    private func moveProjects(_ projects: [LibraryGroup], from source: IndexSet, to destination: Int) {
        let moving = source.map { projects[$0] }
        var at = destination - source.filter { $0 < destination }.count
        for project in moving {
            LibraryStore.move(project, to: nil, at: at, in: context)
            at += 1
        }
        actions.afterChange([])
    }

    // MARK: One project

    private func projectScope(_ project: LibraryGroup) -> some View {
        let content = project.orderedChildren.filter { !$0.isMaterial }
        let material = project.orderedChildren.filter(\.isMaterial)
        return List(selection: $model.sidebarSelection) {
            Section {
                tree(content, filters: project.orderedFilters, parent: project, place: .content)
            }
            Section {
                tree(material, filters: [], parent: project, place: .material)
                if material.isEmpty {
                    Button("新建素材文件夹", systemImage: "folder.badge.plus") { actions.newGroup(project, true) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("新建素材文件夹")
                        .accessibilityLabel("新建素材文件夹")
                }
            } header: {
                Label("素材", systemImage: "paperclip")
                    .labelStyle(.iconOnly)
                    .help("素材")
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) { projectHeader(project) }
    }

    private func projectHeader(_ project: LibraryGroup) -> some View {
        let isChosen = model.sidebarSelection == .group(project.id)
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                model.sidebarSelection = .group(project.id)
            } label: {
                Text(project.title.isEmpty ? "无标题" : project.title)
                    .interfaceFont(.title2.weight(.bold))
                    .foregroundStyle(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("显示整个项目的文稿")
            .contextMenu {
                Button("重命名…", systemImage: "pencil") { actions.rename(project) }
                Button("编辑项目…") { actions.edit(project) }
            }
            if let goal = project.goal {
                let value = project.statistics.value(goal.unit)
                HStack(spacing: 6) {
                    Image(systemName: "scope")
                    Text("\(goal.target.formatted()) \(goal.unit.goalTitle)")
                    Spacer()
                    LibraryGoalRing(progress: goal.progress(value), state: goal.state(value), lineWidth: 2)
                        .frame(width: 12, height: 12)
                }
                .interfaceFont(.callout)
                .foregroundStyle(.secondary)
                .help(goal.summary)
            }
            HStack(spacing: 16) {
                Button("统计", systemImage: "chart.line.uptrend.xyaxis") { actions.statistics(project) }
                    .help("项目统计")
                    .accessibilityLabel("项目统计")
                Button("新建文件夹", systemImage: "folder.badge.plus") {
                    var parent = project
                    if case .group(let id) = model.sidebarSelection,
                       let chosen = groups.first(where: { $0.id == id }), chosen.root.id == project.id,
                       chosen.kind != .filter {
                        parent = chosen
                    }
                    actions.newGroup(parent, parent.id == project.id ? false : parent.isWithinMaterial)
                }
                .help("在项目中新建文件夹（⇧⌘N）")
                .accessibilityLabel("新建文件夹")
                Menu {
                    Button("重命名…", systemImage: "pencil") { actions.rename(project) }
                    Button("编辑项目…") { actions.edit(project) }
                    Button("新建过滤器…") { actions.newFilter(project) }
                    Button("导出…") { actions.export(project) }
                    Divider()
                    Button("移到废纸篓", role: .destructive) {
                        LibrarySidebarGroupRow.trash(project, model: model, actions: actions)
                    }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("项目操作")
                .accessibilityLabel("项目操作")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .menuStyle(.button)
            .foregroundStyle(.secondary)
            Divider()
                .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    // MARK: Rows

    private func screenplayRow(_ row: LibraryGroup) -> some View {
        Label {
            Text(row.title.isEmpty ? "无标题剧本" : row.title)
        } icon: {
            Image(systemName: row.displaySymbol)
                .foregroundStyle(row.tint == .standard ? AnyShapeStyle(.orange) : AnyShapeStyle(row.tint.color))
        }
        .tag(LibrarySidebarItem.screenplay(row.screenplayProjectID ?? row.id))
        .help("剧本项目：在剧本工作区打开")
        .contextMenu {
            if let id = row.screenplayProjectID {
                Button("打开剧本") { actions.openScreenplay(id) }
                Button("重命名…", systemImage: "pencil") { actions.rename(row) }
                Divider()
                Button("删除剧本项目…", role: .destructive) { actions.deleteScreenplay(id) }
            }
        }
    }
}

/// Where a level of groups sits: under 笔记, in a project's manuscript, or
/// in its 其他.
enum LibraryGroupPlace: Equatable {
    case notes, content, material
}

/// One level of groups and the 过滤器 after them. Dragging reorders them;
/// a group dragged here from another level moves to this one.
struct LibrarySidebarGroupTree: View {
    @Environment(\.modelContext) private var context
    let model: LibraryWorkspaceModel
    let groups: [LibraryGroup]
    let filters: [LibraryGroup]
    /// The group these are in; nil at the top of 笔记.
    let parent: LibraryGroup?
    let place: LibraryGroupPlace
    let sheets: [LibrarySheet]
    let actions: LibrarySidebar.Actions

    var body: some View {
        ForEach(groups) { group in
            LibrarySidebarGroupNode(group: group, model: model, sheets: sheets, actions: actions)
        }
        .onMove { from, to in move(from, to: to, filters: false) }
        .dropDestination(for: String.self) { items, index in
            place(LibraryGroupDrag.ids(in: items), at: index, filters: false)
        }
        ForEach(filters) { filter in
            LibrarySidebarGroupRow(group: filter, model: model, sheets: sheets, actions: actions)
        }
        .onMove { from, to in move(from, to: to, filters: true) }
        .dropDestination(for: String.self) { items, index in
            place(LibraryGroupDrag.ids(in: items), at: index, filters: true)
        }
    }

    private func move(_ source: IndexSet, to destination: Int, filters: Bool) {
        let shown = filters ? self.filters : groups
        place(source.map { shown[$0].id }, at: destination, filters: filters)
    }

    /// Puts the groups before the one shown at `index` here (after the last
    /// when `index` is past the end), keeping 内容 and 其他 apart in a project.
    private func place(_ ids: [UUID], at index: Int, filters: Bool) {
        let shown = filters ? self.filters : groups
        let moving = ids.compactMap { LibraryStore.group($0, in: context) }.filter { group in
            guard (group.kind == .filter) == filters, group.kind != .inbox else { return false }
            return place != .notes || !group.kind.isProject
        }
        guard !moving.isEmpty else { return }
        let movingIDs = Set(moving.map(\.id))
        let position = index - shown.prefix(max(0, index)).filter { movingIDs.contains($0.id) }.count
        let remaining = shown.filter { !movingIDs.contains($0.id) }
        let all: [LibraryGroup]
        if filters {
            all = parent?.orderedFilters ?? LibraryStore.roots([.filter], in: context)
        } else {
            all = parent?.orderedChildren ?? LibraryStore.roots([.notes], in: context)
        }
        let others = all.filter { !movingIDs.contains($0.id) }
        var at: Int
        if position < remaining.count, let anchor = others.firstIndex(where: { $0.id == remaining[position].id }) {
            at = anchor
        } else if let last = remaining.last, let found = others.firstIndex(where: { $0.id == last.id }) {
            at = found + 1
        } else {
            at = others.count
        }
        for group in moving {
            LibraryStore.move(group, to: parent, at: at, in: context)
            guard group.parent?.id == parent?.id else { continue }
            if parent?.kind == .project, place != .notes, !filters { group.isMaterial = place == .material }
            at += 1
        }
        model.expand(toShow: parent)
        actions.afterChange([])
    }
}

/// A group with groups inside: a row that opens to show them.
struct LibrarySidebarGroupNode: View {
    let group: LibraryGroup
    let model: LibraryWorkspaceModel
    let sheets: [LibrarySheet]
    let actions: LibrarySidebar.Actions

    var body: some View {
        let children = group.orderedChildren
        let filters = group.orderedFilters
        if children.isEmpty && filters.isEmpty {
            LibrarySidebarGroupRow(group: group, model: model, sheets: sheets, actions: actions)
        } else {
            DisclosureGroup(isExpanded: Binding(
                get: { model.expandedGroups.contains(group.id) },
                set: { open in
                    if open { model.expandedGroups.insert(group.id) } else { model.expandedGroups.remove(group.id) }
                })) {
                LibrarySidebarGroupTree(model: model, groups: children, filters: filters, parent: group,
                                        place: group.root.kind != .project ? .notes
                                            : (group.isWithinMaterial ? .material : .content),
                                        sheets: sheets, actions: actions)
            } label: {
                LibrarySidebarGroupRow(group: group, model: model, sheets: sheets, actions: actions)
            }
        }
    }
}

/// One group, project or 过滤器 in the sidebar: dragged to move it, with
/// sheet cards and other groups dropped on it going in.
struct LibrarySidebarGroupRow: View {
    @Environment(\.modelContext) private var context
    let group: LibraryGroup
    let model: LibraryWorkspaceModel
    let sheets: [LibrarySheet]
    let actions: LibrarySidebar.Actions

    var body: some View {
        Label {
            Text(group.title.isEmpty ? (group.kind == .filter ? "未命名过滤器" : "未命名组") : group.title)
        } icon: {
            Image(systemName: group.displaySymbol)
                .foregroundStyle(group.tint.color)
        }
        .badge(LibraryStore.isFixed(group) ? group.orderedSheets.count : 0)
        .tag(LibrarySidebarItem.group(group.id))
        .contextMenu { menu }
        .itemProvider(LibraryStore.isFixed(group) ? nil : {
            NSItemProvider(object: LibraryGroupDrag.payload(group) as NSString)
        })
        .dropDestination(for: String.self) { items, _ in
            _ = drop(items)
        }
    }

    @ViewBuilder
    private var menu: some View {
        if group.kind == .filmStudy {
            Button("新建拉片") { actions.newSheet(group) }
            sortPicker
            Divider()
            Button("导出…") { actions.export(group) }
            Button("统计…") { actions.statistics(group) }
        } else if group.kind == .filter {
            Button("重命名…", systemImage: "pencil") { actions.rename(group) }
            Button("编辑过滤器…") { actions.edit(group) }
            Button("复制") {
                LibraryStore.createFilter(title: "\(group.title) 副本", in: group.parent, filter: group.filter,
                                          tint: group.tint, symbolName: group.symbolName, in: context)
                actions.afterChange([])
            }
            Divider()
            Button("导出…") { actions.export(group) }
            Button("统计…") { actions.statistics(group) }
            Divider()
            Button("删除过滤器…", role: .destructive) { actions.erase(.group(group.id)) }
        } else {
            if group.kind != .inbox {
                Button("重命名…", systemImage: "pencil") { actions.rename(group) }
                Divider()
            }
            Button("新建文稿") { actions.newSheet(group) }
            if group.kind != .inbox {
                Button("新建文件夹") { actions.newGroup(group, group.kind == .group ? group.isWithinMaterial : false) }
                Button("新建过滤器…") { actions.newFilter(group) }
            }
            Divider()
            Button(group.kind == .project ? "编辑项目…" : "编辑组…") { actions.edit(group) }
            if group.kind != .inbox {
                Button("复制") {
                    LibraryStore.duplicate(group, in: context)
                    actions.afterChange([])
                }
            }
            if group.kind == .group, group.parent?.kind == .project {
                Button(group.isMaterial ? "移到内容" : "移到“其他”") {
                    group.isMaterial.toggle()
                    group.touch()
                    actions.afterChange([])
                }
            }
            sortPicker
            Divider()
            Button("导出…") { actions.export(group) }
            Button("统计…") { actions.statistics(group) }
            if group.kind != .inbox {
                Divider()
                Button("移到废纸篓", role: .destructive) { Self.trash(group, model: model, actions: actions) }
            }
        }
    }

    private var sortPicker: some View {
        Picker("排序", selection: Binding(get: { group.sortOrder }, set: {
            group.sortOrder = $0
            actions.afterChange([])
        })) {
            ForEach(LibrarySortOrder.allCases) { order in
                Text(order.title).tag(order)
            }
        }
    }

    static func trash(_ group: LibraryGroup, model: LibraryWorkspaceModel, actions: LibrarySidebar.Actions) {
        let inside = Set(group.subtree.flatMap(\.sheets).map(\.id))
        model.publishAll()
        LibraryStore.trash(group)
        if model.openProjectID == group.id { model.openProjectID = nil }
        if case .group(let id) = model.sidebarSelection, group.subtree.contains(where: { $0.id == id }) {
            model.sidebarSelection = .allNotes
        }
        actions.afterChange(inside)
    }

    /// Cards dropped here move in (out of the trash, they come back); a group
    /// dropped here goes inside this one.
    private func drop(_ items: [String]) -> Bool {
        guard group.kind != .screenplay, group.kind != .filter, !LibraryStore.isInTrash(group) else { return false }
        let groupIDs = LibraryGroupDrag.ids(in: items)
        if !groupIDs.isEmpty {
            guard !LibraryStore.isFixed(group) else { return false }
            var moved = false
            for id in groupIDs where id != group.id {
                guard let dragged = LibraryStore.group(id, in: context) else { continue }
                LibraryStore.move(dragged, to: group, in: context)
                moved = moved || dragged.parent?.id == group.id
            }
            guard moved else { return false }
            model.expand(toShow: group)
            actions.afterChange([])
            return true
        }
        let ids = Set(LibrarySheetDrag.ids(in: items))
        let moving = LibraryOrdering.sheets(sheets.filter { ids.contains($0.id) }, by: .manual)
        guard !moving.isEmpty else { return false }
        model.publishAll()
        LibraryStore.move(moving, to: group)
        for sheet in moving {
            sheet.trashedAt = nil
            if group.root.kind != .project { sheet.isMaterial = false }
        }
        actions.afterChange([])
        return true
    }
}

/// A goal's ring: blue while under way, green when reached, red when over.
struct LibraryGoalRing: View {
    let progress: Double
    let state: WritingGoal.State
    var lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            Circle()
                .stroke(.quaternary, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .accessibilityElement()
        .accessibilityLabel("目标进度")
        .accessibilityValue("\(Int((min(1, progress) * 100).rounded()))%")
    }

    private var color: Color {
        switch state {
        case .underway: .blue
        case .reached: .green
        case .exceeded: .red
        }
    }
}
