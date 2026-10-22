import AppKit
import SwiftData
import SwiftUI

/// What the sheet list shows for a sidebar choice: a heading, sections of
/// sheets (one per group when a group has groups inside), and in the trash
/// the groups thrown away whole.
@MainActor
struct LibraryListContent {
    struct Section: Identifiable {
        let id: String
        let title: String?
        let group: LibraryGroup?
        let sheets: [LibrarySheet]

        /// One card per sheet; glued sheets share one, where the first of
        /// them stands, in the order they read.
        var cards: [Card] {
            var seen = Set<UUID>()
            var cards: [Card] = []
            for sheet in sheets {
                guard let glue = sheet.glueID else {
                    cards.append(Card(sheets: [sheet]))
                    continue
                }
                guard seen.insert(glue).inserted else { continue }
                let members = sheets.filter { $0.glueID == glue }
                cards.append(Card(sheets: LibraryOrdering.sheets(members, by: .manual)))
            }
            return cards
        }
    }

    /// A card in the list: one sheet, or sheets glued together.
    struct Card: Identifiable {
        let sheets: [LibrarySheet]
        var id: UUID { sheets[0].id }
        var first: LibrarySheet { sheets[0] }
    }

    enum FilterScope: String, CaseIterable, Identifiable {
        case anywhere, title, keywords
        var id: String { rawValue }
        var title: String {
            switch self {
            case .anywhere: "任意位置"
            case .title: "标题"
            case .keywords: "关键字"
            }
        }
    }

    var title = ""
    var showsQuill = false
    var symbol: String?
    var sections: [Section] = []
    var trashedGroups: [LibraryGroup] = []
    /// Sheets keep the order the author gave them; dragging can change it.
    var canReorder = false

    var isEmpty: Bool { sections.allSatisfy(\.sheets.isEmpty) && trashedGroups.isEmpty }

    var sheetCount: Int { sections.reduce(0) { $0 + $1.sheets.count } }

    init(selection: LibrarySidebarItem?, groups: [LibraryGroup], sheets: [LibrarySheet],
         query: String, scope: FilterScope, keywords: Set<String>, in context: ModelContext,
         matchedTextIDs: Set<UUID>? = nil) {
        let live = sheets.filter { !LibraryStore.isInTrash($0) }
        switch selection {
        case .allNotes, nil:
            title = "文稿"
            showsQuill = true
            sections = [Section(id: "all", title: nil, group: nil, sheets: LibraryStore.noteSheets(among: sheets))]
        case .favorites:
            title = "最爱"
            symbol = "heart"
            sections = [Section(id: "favorites", title: nil, group: nil,
                                sheets: live.filter(\.isFavorite).sorted { $0.updatedAt > $1.updatedAt })]
        case .keyword(let keyword):
            title = "#" + keyword
            sections = [Section(id: "keyword", title: nil, group: nil,
                                sheets: live.filter { LibraryStore.sheet($0, has: keyword) }
                                    .sorted { $0.updatedAt > $1.updatedAt })]
        case .trash:
            title = "废纸篓"
            symbol = "trash"
            let contents = LibraryStore.trashContents(in: context)
            trashedGroups = contents.groups
            sections = [Section(id: "trash", title: contents.groups.isEmpty ? nil : "文稿", group: nil,
                                sheets: contents.sheets)]
        case .screenplay:
            title = ""
        case .group(let id):
            guard let group = groups.first(where: { $0.id == id }) else { break }
            if group.kind == .inbox {
                title = "文稿"
                showsQuill = true
                sections = [Section(id: "all", title: nil, group: nil, sheets: LibraryStore.noteSheets(among: sheets))]
                break
            }
            if group.kind == .filter {
                title = group.title.isEmpty ? "未命名过滤器" : group.title
                sections = [Section(id: group.id.uuidString, title: nil, group: nil,
                                    sheets: LibraryStore.sheets(matching: group, among: sheets))]
                break
            }
            let inside = group.subtree.dropFirst()
            title = inside.isEmpty ? (group.title.isEmpty ? "未命名组" : group.title) : "\(inside.count) 个组"
            if !group.orderedSheets.isEmpty || inside.isEmpty {
                sections.append(Section(id: group.id.uuidString, title: inside.isEmpty ? nil : group.title,
                                        group: group, sheets: group.orderedSheets))
            }
            for child in inside {
                sections.append(Section(id: child.id.uuidString, title: child.title.isEmpty ? "未命名组" : child.title,
                                        group: child, sheets: child.orderedSheets))
            }
            canReorder = true
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty || !keywords.isEmpty else { return }
        canReorder = false
        sections = sections.map { section in
            Section(id: section.id, title: section.title, group: section.group, sheets: section.sheets.filter { sheet in
                guard keywords.allSatisfy({ LibraryStore.sheet(sheet, has: $0) }) else { return false }
                guard !needle.isEmpty else { return true }
                switch scope {
                case .anywhere:
                    return (matchedTextIDs?.contains(sheet.id) ?? sheet.text.localizedCaseInsensitiveContains(needle))
                        || sheet.keywords.contains { $0.localizedCaseInsensitiveContains(needle) }
                        || sheet.notes.contains { $0.text.localizedCaseInsensitiveContains(needle) }
                case .title:
                    return sheet.title.localizedCaseInsensitiveContains(needle)
                case .keywords:
                    return (sheet.keywords + LibrarySheetDigests.shared.digest(for: sheet).tags)
                        .contains { $0.localizedCaseInsensitiveContains(needle) }
                }
            })
        }
        .filter { !$0.sheets.isEmpty }
    }
}

/// The middle column: the chosen group's sheets as cards, title over the
/// opening lines, as Ulysses lists them.
struct LibrarySheetList: View {
    struct Actions {
        let newSheet: () -> Void
        /// The list's choice, in the order the list shows it.
        let open: ([UUID]) -> Void
        /// 在新标签页中打开, 在新标签组中打开.
        let openIn: (UUID, LibraryOpenPlacement) -> Void
        let trash: () -> Void
        let duplicate: () -> Void
        let favorite: () -> Void
        let glue: () -> Void
        let unglue: () -> Void
        let merge: () -> Void
        let export: ([UUID]) -> Void
        let statistics: ([UUID]) -> Void
        /// After a change: close the editors on these sheets, then save.
        let afterChange: (Set<UUID>) -> Void
        let erase: (LibraryEraseRequest) -> Void
    }

    @Environment(\.modelContext) private var context
    @Bindable var model: LibraryWorkspaceModel
    let groups: [LibraryGroup]
    let sheets: [LibrarySheet]
    let actions: Actions

    @AppStorage("storymentor.library.filterScope") private var scopeRaw = LibraryListContent.FilterScope.anywhere.rawValue
    @AppStorage(EditorPreferences.listPreviewLinesKey) private var previewLines = EditorPreferences.defaultListPreviewLines
    @AppStorage(EditorPreferences.listShowsDatesKey) private var showsDates = false
    @FocusState private var filterFocused: Bool
    @State private var textIndex = LibrarySearchIndex()
    @State private var matchedTextIDs = Set<UUID>()
    @State private var completedSearchKey = ""

    private var scope: LibraryListContent.FilterScope {
        LibraryListContent.FilterScope(rawValue: scopeRaw) ?? .anywhere
    }

    private var usesTextIndex: Bool { model.showsFilter && scope == .anywhere && !model.filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var textSearchKey: String {
        guard usesTextIndex else { return "" }
        return model.filterQuery + "|" + sheets.map { "\($0.id)@\($0.updatedAt.timeIntervalSinceReferenceDate)" }.joined(separator: "|")
    }

    private func searchText() async {
        let key = textSearchKey
        guard !key.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(120))
            try Task.checkCancellation()
            let query = model.filterQuery
            let documents = sheets.map { LibrarySearchDocument(id: $0.id, title: $0.title, text: $0.text, updatedAt: $0.updatedAt) }
            let hits = try await textIndex.search(query, documents: documents, limit: Int.max)
            try Task.checkCancellation()
            matchedTextIDs = Set(hits.map(\.id))
            completedSearchKey = key
        } catch { /* A new query supersedes this result; the editor stays responsive. */ }
    }

    var body: some View {
        let content = LibraryListContent(
            selection: model.sidebarSelection, groups: groups, sheets: sheets,
            query: model.showsFilter ? model.filterQuery : "", scope: scope,
            keywords: model.showsFilter ? model.filterKeywords : [], in: context,
            matchedTextIDs: usesTextIndex ? (completedSearchKey == textSearchKey ? matchedTextIDs : []) : nil)
        List(selection: $model.sheetSelection) {
            if !content.trashedGroups.isEmpty {
                SwiftUI.Section("组") {
                    ForEach(content.trashedGroups) { group in
                        trashedGroupRow(group)
                    }
                }
            }
            ForEach(content.sections) { section in
                let cards = section.cards
                SwiftUI.Section {
                    ForEach(cards) { card in
                        LibrarySheetRow(sheet: card.first, gluedCount: card.sheets.count, previewLines: previewLines,
                                        showsDate: showsDates)
                            .tag(card.id)
                            .contextMenu { sheetMenu(card.first) }
                            .itemProvider { dragProvider(for: card.first) }
                    }
                    .onMove(perform: content.canReorder && section.group?.sortOrder == .manual
                            ? { from, to in move(section, cards: cards, from: from, to: to) } : nil)
                } header: {
                    if let title = section.title {
                        Text(title)
                            .interfaceFont(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .safeAreaInset(edge: .top, spacing: 0) { header(content) }
        .overlay {
            if content.isEmpty, model.sidebarSelection != nil {
                Text(usesTextIndex && completedSearchKey != textSearchKey ? "正在检索…" : model.showsFilter && (!model.filterQuery.isEmpty || !model.filterKeywords.isEmpty)
                     ? "没有符合的文稿" : "没有文稿")
                    .interfaceFont(.title3)
                    .foregroundStyle(.tertiary)
                    .allowsHitTesting(false)
            }
        }
        .onDeleteCommand(perform: actions.trash)
        .task(id: textSearchKey) { await searchText() }
        .onChange(of: model.sheetSelection) { _, ids in
            // Opened in the order the list shows them.
            let order = content.sections.flatMap { $0.sheets.map(\.id) }
            let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            actions.open(ids.sorted { (rank[$0] ?? .max, $0.uuidString) < (rank[$1] ?? .max, $1.uuidString) })
        }
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: Binding(get: { model.showsFilter }, set: { showsFilter($0) })) {
                    Label("筛选", systemImage: "line.3.horizontal.decrease")
                }
                .labelStyle(.iconOnly)
                .help("在这个组里按文字或关键字筛选")
                .accessibilityLabel("筛选文稿")
                Button("新建文稿", systemImage: "square.and.pencil", action: actions.newSheet)
                    .labelStyle(.iconOnly)
                    .help("新建文稿（⌘N）")
                    .accessibilityLabel("新建文稿")
            }
        }
    }

    // MARK: Header

    private func header(_ content: LibraryListContent) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.showsFilter { filterBar }
            if content.showsQuill {
                QuillIcon()
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(false)
                    .accessibilityLabel(content.title)
                    .help(content.title)
            } else if let symbol = content.symbol {
                Image(systemName: symbol)
                    .interfaceFont(.title2)
                    .accessibilityLabel(content.title)
                    .help(content.title)
            } else {
                Text(content.title)
                    .interfaceFont(.title2.weight(.bold))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background)
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Picker("范围", selection: $scopeRaw) {
                    ForEach(LibraryListContent.FilterScope.allCases) { scope in
                        Text(scope.title).tag(scope.rawValue)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                TextField("搜索", text: $model.filterQuery)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($filterFocused)
                    .onExitCommand { showsFilter(false) }
                Menu {
                    let counts = LibraryStore.keywordCounts(among: sheets)
                    if counts.isEmpty { Text("还没有关键字") }
                    ForEach(counts, id: \.keyword) { item in
                        Toggle("\(item.keyword)（\(item.count)）", isOn: Binding(
                            get: { model.filterKeywords.contains(item.keyword) },
                            set: { on in
                                if on { model.filterKeywords.insert(item.keyword) }
                                else { model.filterKeywords.remove(item.keyword) }
                            }))
                    }
                } label: {
                    Image(systemName: model.filterKeywords.isEmpty ? "tag" : "tag.fill")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("按关键字筛选")
            }
            if !model.filterKeywords.isEmpty {
                HStack(spacing: 4) {
                    ForEach(model.filterKeywords.sorted(), id: \.self) { keyword in
                        Button {
                            model.filterKeywords.remove(keyword)
                        } label: {
                            LibraryKeywordChip(text: keyword, removable: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .onAppear { filterFocused = true }
    }

    private func showsFilter(_ shown: Bool) {
        model.showsFilter = shown
        if !shown {
            model.filterQuery = ""
            model.filterKeywords = []
        }
    }

    // MARK: Rows

    private func trashedGroupRow(_ group: LibraryGroup) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(group.title.isEmpty ? "未命名组" : group.title)
                    .interfaceFont(.system(size: 13, weight: .semibold))
                Text("\(group.allSheets.count) 篇文稿")
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: group.displaySymbol)
                .foregroundStyle(group.tint.color)
        }
        .padding(.vertical, 6)
        .tag(group.id)
        .contextMenu {
            Button("恢复") {
                LibraryStore.restore(group)
                actions.afterChange([])
            }
            Divider()
            Button("抹掉…", role: .destructive) { actions.erase(.group(group.id)) }
        }
    }

    /// The menu acts on the chosen cards when this card is one of them, and
    /// on every sheet glued to them.
    private func targets(for sheet: LibrarySheet) -> [LibrarySheet] {
        guard model.sheetSelection.contains(sheet.id), model.sheetSelection.count > 1 else {
            return LibraryStore.glued(with: sheet)
        }
        return LibraryStore.expandingGlue(
            LibraryOrdering.sheets(sheets.filter { model.sheetSelection.contains($0.id) }, by: .manual))
    }

    @ViewBuilder
    private func sheetMenu(_ sheet: LibrarySheet) -> some View {
        let chosen = targets(for: sheet)
        let ids = chosen.map(\.id)
        if LibraryStore.isInTrash(sheet) {
            Button("恢复") {
                chosen.forEach { LibraryStore.restore($0, in: context) }
                actions.afterChange([])
            }
            Divider()
            Button("抹掉…", role: .destructive) { actions.erase(.sheets(ids)) }
        } else {
            if chosen.count == 1 || chosen.allSatisfy({ $0.glueID != nil && $0.glueID == sheet.glueID }) {
                Button("在新标签页中打开") { actions.openIn(sheet.id, .newTab) }
                Button("在新标签组中打开") { actions.openIn(sheet.id, .split(.horizontal)) }
                Button("复制固定文稿链接") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(LibraryDocumentLink.markdown(for: sheet.id, title: sheet.title), forType: .string)
                }
                Divider()
            }
            Button(chosen.allSatisfy(\.isFavorite) ? "移出最爱" : "加入最爱") {
                choose(ids)
                actions.favorite()
            }
            Menu("关系图颜色") {
                ForEach(LibraryTint.allCases) { tint in
                    Button {
                        chosen.forEach { $0.graphTint = tint }
                        actions.afterChange([])
                    } label: {
                        Label {
                            Text(tint == .standard ? "自动（跟随项目）" : tint.title)
                        } icon: {
                            Image(systemName: chosen.allSatisfy { $0.graphTint == tint } ? "checkmark.circle.fill" : "circle.fill")
                                .foregroundStyle(tint.swatch)
                        }
                    }
                }
            }
            Button("复制") {
                choose(ids)
                actions.duplicate()
            }
            Menu("移动到") { moveMenu(chosen) }
            if sheet.group?.root.kind == .project {
                Button(chosen.allSatisfy(\.isMaterial) ? "移回正文" : "标为素材") {
                    let value = !chosen.allSatisfy(\.isMaterial)
                    chosen.forEach { $0.isMaterial = value; $0.touch() }
                    actions.afterChange([])
                }
            }
            Divider()
            let home = chosen.first?.group?.id
            if chosen.count > 1, chosen.allSatisfy({ $0.group?.id == home }),
               Set(chosen.map(\.glueID)).count > 1 || chosen.first?.glueID == nil {
                Button("接合文稿") {
                    choose(ids)
                    actions.glue()
                }
            }
            if chosen.contains(where: { $0.glueID != nil }) {
                Button("取消接合") {
                    choose(ids)
                    actions.unglue()
                }
            }
            if chosen.count > 1 {
                Button("合并文稿…") {
                    choose(ids)
                    actions.merge()
                }
            }
            Divider()
            Button("导出…") { actions.export(ids) }
            Button("统计…") { actions.statistics(ids) }
            Divider()
            Button("移到废纸篓", role: .destructive) {
                choose(ids)
                actions.trash()
            }
        }
    }

    private func choose(_ ids: [UUID]) {
        if model.sheetSelection != Set(ids) { model.sheetSelection = Set(ids) }
    }

    @ViewBuilder
    private func moveMenu(_ chosen: [LibrarySheet]) -> some View {
        Button("文稿", systemImage: "square.and.pencil") {
            move(chosen, to: LibraryStore.inbox(in: context))
        }
        let roots = groups.filter { $0.parent == nil && !$0.isTrashed && $0.kind != .screenplay && $0.kind != .inbox }
            .sorted { lhs, rhs in
                let order: [LibraryGroupKind] = [.inbox, .notes, .filmStudy, .project]
                let left = order.firstIndex(of: lhs.kind) ?? 9, right = order.firstIndex(of: rhs.kind) ?? 9
                return left != right ? left < right : LibraryOrdering.groups(lhs, rhs)
            }
        ForEach(roots) { root in
            if root.orderedChildren.isEmpty {
                Button(root.title) { move(chosen, to: root) }
            } else {
                Menu(root.title) {
                    ForEach(root.subtree) { group in
                        Button(String(repeating: "    ", count: depth(of: group, under: root)) + group.title) {
                            move(chosen, to: group)
                        }
                    }
                }
            }
        }
    }

    private func depth(of group: LibraryGroup, under root: LibraryGroup) -> Int {
        var depth = 0
        var node = group
        while let parent = node.parent, node.id != root.id {
            depth += 1
            node = parent
        }
        return depth
    }

    private func move(_ chosen: [LibrarySheet], to group: LibraryGroup) {
        LibraryStore.move(chosen, to: group)
        if group.root.kind != .project { chosen.forEach { $0.isMaterial = false } }
        actions.afterChange([])
    }

    private func move(_ section: LibraryListContent.Section, cards: [LibraryListContent.Card],
                      from source: IndexSet, to destination: Int) {
        guard let group = section.group else { return }
        var order = cards
        order.move(fromOffsets: source, toOffset: destination)
        for (offset, sheet) in order.flatMap(\.sheets).enumerated() where sheet.ordinal != offset {
            sheet.ordinal = offset
        }
        group.touch()
        actions.afterChange([])
    }

    /// A card carries the chosen cards when it is one of them; glued sheets go together.
    private func dragProvider(for sheet: LibrarySheet) -> NSItemProvider {
        let ids = model.sheetSelection.contains(sheet.id) ? targets(for: sheet).map(\.id)
            : LibraryStore.glued(with: sheet).map(\.id)
        return NSItemProvider(object: LibrarySheetDrag.payload(ids) as NSString)
    }
}

/// A card: the title, the opening lines (文稿列表 › 预览), and what the
/// sheet carries; glued sheets read as one card.
struct LibrarySheetRow: View {
    let sheet: LibrarySheet
    var gluedCount = 1
    var previewLines = EditorPreferences.defaultListPreviewLines
    var showsDate = false

    var body: some View {
        let title = sheet.title
        let excerpt = previewLines > 0 ? MarkdownXL.excerpt(of: sheet.text, limit: 60 * previewLines) : ""
        let keywords = sheet.keywords
        let hasAttachments = !sheet.attachments.isEmpty
        VStack(alignment: .leading, spacing: 3) {
            Text(title.isEmpty ? "空白文稿" : title)
                .interfaceFont(.system(size: 13, weight: .semibold))
                .foregroundStyle(title.isEmpty ? .secondary : .primary)
                .lineLimit(2)
            if !excerpt.isEmpty {
                Text(excerpt)
                    .interfaceFont(.system(size: 12.5))
                    .lineLimit(previewLines)
            }
            if gluedCount > 1 || sheet.goal != nil || !keywords.isEmpty || sheet.isFavorite || !sheet.notes.isEmpty
                || sheet.isMaterial || hasAttachments || showsDate {
                HStack(spacing: 5) {
                    if gluedCount > 1 {
                        Label("\(gluedCount) 篇已接合", systemImage: "link")
                            .labelStyle(.titleAndIcon)
                            .interfaceFont(.system(size: 10, weight: .medium))
                            .help("接合的文稿在编辑器里连在一起；“取消接合”把它们分开")
                    }
                    if let goal = sheet.goal {
                        let value = sheet.statistics.value(goal.unit)
                        LibraryGoalRing(progress: goal.progress(value), state: goal.state(value), lineWidth: 2)
                            .frame(width: 11, height: 11)
                    }
                    if sheet.isFavorite {
                        Image(systemName: "heart.fill").interfaceFont(.system(size: 9))
                    }
                    if !sheet.notes.isEmpty {
                        Image(systemName: "text.bubble").interfaceFont(.system(size: 10))
                    }
                    if hasAttachments {
                        Image(systemName: "paperclip").interfaceFont(.system(size: 10))
                            .accessibilityLabel("有附件")
                    }
                    if sheet.isMaterial {
                        Text("素材").interfaceFont(.system(size: 10, weight: .medium))
                    }
                    ForEach(keywords.prefix(4), id: \.self) { keyword in
                        LibraryKeywordChip(text: keyword)
                    }
                    if showsDate {
                        Spacer(minLength: 4)
                        Text(sheet.updatedAt, format: .dateTime.year().month().day().hour().minute())
                            .interfaceFont(.system(size: 10))
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, minHeight: previewLines > 1 ? 56 : 36, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

/// A 关键字 as a small grey capsule.
struct LibraryKeywordChip: View {
    let text: String
    var removable = false

    var body: some View {
        HStack(spacing: 3) {
            Text(text)
            if removable { Image(systemName: "xmark").interfaceFont(.system(size: 8, weight: .bold)) }
        }
        .interfaceFont(.system(size: 10.5, weight: .medium))
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(.quaternary, in: Capsule())
    }
}
