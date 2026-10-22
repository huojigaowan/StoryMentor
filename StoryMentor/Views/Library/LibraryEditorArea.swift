import AppKit
import SwiftData
import SwiftUI

/// What every pane needs from the workspace.
struct LibraryPaneContext {
    let model: LibraryWorkspaceModel
    let sheetsByID: [UUID: LibrarySheet]
    let style: LibraryTextStyle
    let options: LibraryEditorOptions
    let showsCounter: Bool
    let showsMarkupBar: Bool
    let attachments: LibraryAttachmentSource
    let linkTitles: (String) -> [String]
    let onOpenLink: (LibraryLinkTarget) -> Void
    /// A sheet chosen in a graph, the 大纲 or a tab: shown where asked.
    let onOpenSheet: (UUID, LibraryOpenPlacement) -> Void
    let onCommand: (LibraryCommand) -> Void

    var palette: EditorTheme.Palette { style.palette }
    var layout: LibraryPaneLayout { model.layout }

    /// The room around the page when 显示页面背景 is on, else the page.
    var surround: NSColor {
        guard options.pageBackground else { return palette.background }
        return palette.isDark
            ? palette.background.blended(withFraction: 0.3, of: .black) ?? palette.background
            : palette.background.blended(withFraction: 0.05, of: palette.text) ?? palette.background
    }

    func sheets(_ ids: [UUID]) -> [LibrarySheet] { ids.compactMap { sheetsByID[$0] } }

    /// A tab's name in its bar: the sheet's title, a graph's, the 大纲's.
    func title(of tab: LibraryTab) -> String {
        switch tab.content {
        case .empty: return "新标签页"
        case .sheets(let ids):
            let found = sheets(ids)
            guard let first = found.first else { return "没有已选的文稿" }
            let title = first.title.isEmpty ? "空白文稿" : first.title
            return found.count > 1 ? "\(title) 等 \(found.count) 篇" : title
        case .graph: return "关系图"
        case .localGraph:
            let title = layout.editorTab.flatMap { $0.content.sheetIDs.first }.flatMap { sheetsByID[$0] }?.title
            return title.map { $0.isEmpty ? "局部关系图" : "\($0) 的局部关系图" } ?? "局部关系图"
        case .outline:
            let title = layout.editorTab.flatMap { $0.content.sheetIDs.first }.flatMap { sheetsByID[$0] }?.title
            return title.map { $0.isEmpty ? "大纲" : "\($0) 的大纲" } ?? "大纲"
        }
    }

    func symbol(of tab: LibraryTab) -> String {
        switch tab.content {
        case .empty: "plus.square.dashed"
        case .sheets(let ids): ids.count > 1 ? "doc.on.doc" : "doc.text"
        case .graph: "point.3.connected.trianglepath.dotted"
        case .localGraph: "point.3.filled.connected.trianglepath.dotted"
        case .outline: "list.bullet.indent"
        }
    }
}

/// What a dragged tab carries.
enum LibraryTabDrag {
    static let prefix = "storymentor-tab:"

    static func payload(_ tab: LibraryTab) -> String { prefix + tab.id.uuidString }

    static func id(in strings: [String]) -> UUID? {
        strings.lazy.compactMap { string -> UUID? in
            guard string.hasPrefix(prefix) else { return nil }
            return UUID(uuidString: String(string.dropFirst(prefix.count)))
        }.first
    }
}

/// Pane geometry follows the split tree, but pane views stay siblings keyed by
/// group ID. Nesting the views like the tree recreates surviving editors whenever
/// a split collapses, reentering their shared sessions during SwiftUI teardown.
struct LibraryEditorArea: View {
    let context: LibraryPaneContext

    var body: some View {
        GeometryReader { proxy in
            let geometry = LibraryPaneGeometry(root: context.layout.root, size: proxy.size)
            ZStack(alignment: .topLeading) {
                ForEach(geometry.panes) { pane in
                    LibraryTabGroupView(group: pane.group, context: context)
                        .frame(width: pane.frame.width, height: pane.frame.height)
                        .clipped()
                        .offset(x: pane.frame.minX, y: pane.frame.minY)
                }
                ForEach(geometry.dividers) { divider in
                    LibraryPaneDivider(split: divider.split, index: divider.index,
                                       room: divider.room, context: context)
                        .frame(width: divider.frame.width, height: divider.frame.height)
                        .offset(x: divider.frame.minX, y: divider.frame.minY)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .background(Color(nsColor: context.surround).ignoresSafeArea())
    }
}

/// A value snapshot of the current split geometry; no editor lifecycle work is
/// performed while traversing it. Divider room excludes the one-point separators.
@MainActor
struct LibraryPaneGeometry {
    struct Pane: Identifiable {
        let group: LibraryTabGroup
        let frame: CGRect
        var id: UUID { group.id }
    }

    struct Divider: Identifiable {
        struct ID: Hashable {
            let splitID: UUID
            let leadingID: UUID
            let trailingID: UUID
        }

        let id: ID
        let split: LibraryPaneSplit
        let index: Int
        let room: CGFloat
        let frame: CGRect
    }

    private(set) var panes: [Pane] = []
    private(set) var dividers: [Divider] = []

    init(root: LibraryPaneNode, size: CGSize) {
        append(root, in: CGRect(origin: .zero, size: size))
    }

    private mutating func append(_ node: LibraryPaneNode, in frame: CGRect) {
        switch node {
        case .group(let group):
            panes.append(Pane(group: group, frame: frame))
        case .split(let split):
            let horizontal = split.axis == .horizontal
            let length = horizontal ? frame.width : frame.height
            let room = max(0, length - CGFloat(max(0, split.children.count - 1)))
            var offset: CGFloat = 0
            for (index, child) in split.children.enumerated() {
                let extent = room * split.fractions[index]
                let childFrame = horizontal
                    ? CGRect(x: frame.minX + offset, y: frame.minY, width: extent, height: frame.height)
                    : CGRect(x: frame.minX, y: frame.minY + offset, width: frame.width, height: extent)
                append(child, in: childFrame)
                offset += extent
                if index < split.children.count - 1 {
                    let dividerFrame = horizontal
                        ? CGRect(x: frame.minX + offset, y: frame.minY, width: 1, height: frame.height)
                        : CGRect(x: frame.minX, y: frame.minY + offset, width: frame.width, height: 1)
                    dividers.append(Divider(
                        id: Divider.ID(splitID: split.id, leadingID: child.id,
                                       trailingID: split.children[index + 1].id),
                        split: split, index: index, room: max(1, room), frame: dividerFrame))
                    offset += 1
                }
            }
        }
    }
}

/// The line between two panes. Dragging it moves the room from one to the other.
struct LibraryPaneDivider: View {
    let split: LibraryPaneSplit
    let index: Int
    let room: CGFloat
    let context: LibraryPaneContext

    @State private var start: [CGFloat]?

    var body: some View {
        let horizontal = split.axis == .horizontal
        Rectangle()
            .fill(Color(nsColor: context.palette.text).opacity(0.12))
            .frame(width: horizontal ? 1 : nil, height: horizontal ? nil : 1)
            .overlay {
                Color.clear
                    .frame(width: horizontal ? 9 : nil, height: horizontal ? nil : 9)
                    .contentShape(Rectangle())
                    .pointerStyle(horizontal ? .columnResize : .rowResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                            let begin = start ?? split.fractions
                            if start == nil { start = begin }
                            let moved = (horizontal ? value.translation.width : value.translation.height) / room
                            let least = min(0.45, 200 / room)
                            let pair = begin[index] + begin[index + 1]
                            let first = min(max(least, begin[index] + moved), pair - least)
                            var fractions = begin
                            fractions[index] = first
                            fractions[index + 1] = pair - first
                            context.layout.setFractions(fractions, of: split)
                        }
                        .onEnded { _ in
                            start = nil
                            context.layout.changed()
                        })
            }
            .zIndex(1)
            .accessibilityLabel("窗格分隔线")
    }
}

/// One pane: its tab bar when there is more than one tab or pane, and the
/// tab in use, or every tab side by side when 堆叠.
struct LibraryTabGroupView: View {
    let group: LibraryTabGroup
    let context: LibraryPaneContext

    @State private var isTargeted = false

    var body: some View {
        let layout = context.layout
        let isActive = layout.activeGroupID == group.id
        VStack(spacing: 0) {
            if layout.showsTabBars {
                LibraryTabBar(group: group, context: context, isActive: isActive)
            }
            if group.isStacked, group.tabs.count > 1 {
                LibraryStackedTabs(group: group, context: context)
            } else {
                LibraryTabContentView(tab: group.selected, context: context)
            }
        }
        .overlay {
            if layout.hasSeveralPanes, !isActive {
                // The pane not in use steps back, as Ulysses dims its second editor.
                Color(nsColor: context.palette.background).opacity(0.4)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The row of tabs above a pane, as Obsidian draws it.
struct LibraryTabBar: View {
    let group: LibraryTabGroup
    let context: LibraryPaneContext
    let isActive: Bool

    var body: some View {
        let palette = context.palette
        let layout = context.layout
        HStack(spacing: 4) {
            if !group.isStacked {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(group.tabs) { tab in
                            LibraryTabButton(tab: tab, group: group, context: context,
                                             isSelected: tab.id == group.selectedID, isActivePane: isActive)
                        }
                    }
                    .padding(.horizontal, 6)
                }
            } else {
                Text("\(group.tabs.count) 个标签页（堆叠）")
                    .interfaceFont(.system(size: 11))
                    .foregroundStyle(Color(nsColor: palette.secondaryText))
                    .padding(.leading, 10)
                Spacer()
            }
            Button {
                layout.newTab(in: group)
            } label: {
                Label("新建标签页", systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("新建标签页（⌘T）")
            .accessibilityLabel("新建标签页")
            LibraryPaneMenu(group: group, context: context)
                .padding(.trailing, 6)
        }
        .interfaceFont(.system(size: 12))
        .foregroundStyle(Color(nsColor: palette.text).opacity(0.8))
        .interfaceMinHeight(32)
        .background(Color(nsColor: palette.text).opacity(isActive ? 0.045 : 0.025))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(nsColor: palette.text).opacity(0.1)).frame(height: 1)
        }
        .dropDestination(for: String.self) { items, _ in
            _ = drop(items, at: nil)
        }
    }

    /// A tab dragged here moves into this pane; sheet cards open as new tabs.
    private func drop(_ items: [String], at index: Int?) -> Bool {
        let layout = context.layout
        if let id = LibraryTabDrag.id(in: items), let tab = layout.tab(id) {
            layout.move(tab, to: group, at: index)
            return true
        }
        let sheets = LibrarySheetDrag.ids(in: items)
        guard !sheets.isEmpty else { return false }
        layout.activate(group)
        for id in sheets { context.onOpenSheet(id, .newTab) }
        return true
    }
}

/// One tab: its icon and title, a close button, and its menu.
struct LibraryTabButton: View {
    let tab: LibraryTab
    let group: LibraryTabGroup
    let context: LibraryPaneContext
    let isSelected: Bool
    let isActivePane: Bool

    @State private var isHovering = false

    var body: some View {
        let palette = context.palette
        let layout = context.layout
        HStack(spacing: 5) {
            if tab.isPinned {
                Image(systemName: "pin.fill").interfaceFont(.system(size: 9))
            } else {
                Image(systemName: context.symbol(of: tab)).interfaceFont(.system(size: 10))
            }
            Text(context.title(of: tab))
                .lineLimit(1)
                .truncationMode(.tail)
            if tab.linkID != nil {
                Image(systemName: "link").interfaceFont(.system(size: 9))
                    .help("已链接：与另一个标签页一起切换文稿和滚动")
            }
            if !tab.isPinned {
                Button {
                    layout.close(tab)
                } label: {
                    Label("关闭标签页", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .interfaceFont(.system(size: 8, weight: .bold))
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(isHovering || isSelected ? 1 : 0)
                .help("关闭标签页")
                .accessibilityLabel("关闭标签页")
            }
        }
        .padding(.horizontal, 9)
        .interfaceMinHeight(24)
        .frame(minWidth: 70, maxWidth: 200)
        .background(isSelected ? Color(nsColor: palette.background) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color(nsColor: palette.text).opacity(isActivePane ? 0.16 : 0.08))
            }
        }
        .foregroundStyle(Color(nsColor: palette.text).opacity(isSelected ? 0.95 : 0.6))
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture { layout.activate(tab) }
        .draggable(LibraryTabDrag.payload(tab))
        .dropDestination(for: String.self) { items, _ in
            guard let id = LibraryTabDrag.id(in: items), let moving = layout.tab(id), moving.id != tab.id else { return false }
            layout.move(moving, to: group, at: group.tabs.firstIndex { $0.id == tab.id })
            return true
        }
        .contextMenu { LibraryTabMenu(tab: tab, group: group, context: context) }
        .help(context.title(of: tab))
    }
}

/// What a tab's menu offers, as Obsidian's tab menu does.
struct LibraryTabMenu: View {
    let tab: LibraryTab
    let group: LibraryTabGroup
    let context: LibraryPaneContext

    var body: some View {
        let layout = context.layout
        Button("关闭") { layout.close(tab) }
        Button("关闭其他标签页") { layout.closeOthers(than: tab) }
            .disabled(group.tabs.count < 2)
        Divider()
        Button(tab.isPinned ? "取消锁定" : "锁定") { layout.togglePinned(tab) }
        Divider()
        Button("左右分屏") {
            layout.activate(tab)
            layout.split(group, axis: .horizontal)
        }
        Button("上下分屏") {
            layout.activate(tab)
            layout.split(group, axis: .vertical)
        }
        if group.tabs.count > 1 {
            Button("移到右侧新窗格") { layout.moveToNewPane(tab, axis: .horizontal) }
            Button("移到下方新窗格") { layout.moveToNewPane(tab, axis: .vertical) }
        }
        let others = layout.tabs.filter { $0.id != tab.id && !(tab.linkID != nil && $0.linkID == tab.linkID) }
        if !others.isEmpty {
            Divider()
            Menu("链接到") {
                ForEach(others) { other in
                    Button(context.title(of: other)) { layout.link(tab, with: other) }
                }
            }
        }
        if tab.linkID != nil {
            Button("取消链接") { layout.unlink(tab) }
        }
    }
}

/// The pane's own menu at the end of its tab bar.
struct LibraryPaneMenu: View {
    let group: LibraryTabGroup
    let context: LibraryPaneContext

    var body: some View {
        let layout = context.layout
        Menu {
            Button("左右分屏") {
                layout.activate(group)
                layout.split(group, axis: .horizontal)
            }
            Button("上下分屏") {
                layout.activate(group)
                layout.split(group, axis: .vertical)
            }
            Divider()
            Toggle("堆叠标签页", isOn: Binding(get: { group.isStacked }, set: { _ in layout.toggleStacked(group) }))
                .disabled(group.tabs.count < 2 && !group.isStacked)
            Divider()
            Button("关闭其他标签页") { layout.closeOthers(than: group.selected) }
                .disabled(group.tabs.count < 2)
            if layout.hasSeveralPanes {
                Button("关闭这个窗格") { layout.close(group) }
                Button("关闭其他窗格") { layout.closeOtherPanes(than: group) }
            }
        } label: {
            Label("窗格操作", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("窗格操作：分屏、堆叠与关闭")
        .accessibilityLabel("窗格操作")
    }
}

/// 堆叠标签页: the tab in use open, the others folded to their spines.
struct LibraryStackedTabs: View {
    let group: LibraryTabGroup
    let context: LibraryPaneContext

    var body: some View {
        HStack(spacing: 0) {
            ForEach(group.tabs) { tab in
                spine(tab)
                if tab.id == group.selectedID {
                    LibraryTabContentView(tab: tab, context: context)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func spine(_ tab: LibraryTab) -> some View {
        let palette = context.palette
        let selected = tab.id == group.selectedID
        return VStack(spacing: 8) {
            Image(systemName: context.symbol(of: tab))
                .interfaceFont(.system(size: 10))
            Text(context.title(of: tab))
                .interfaceFont(.system(size: 11, weight: selected ? .semibold : .regular))
                .lineLimit(1)
                .fixedSize()
                .rotationEffect(.degrees(90))
                .frame(width: 18, height: 140, alignment: .top)
            Spacer(minLength: 0)
        }
        .padding(.top, 10)
        .frame(width: 28)
        .frame(maxHeight: .infinity)
        .foregroundStyle(Color(nsColor: palette.text).opacity(selected ? 0.9 : 0.55))
        .background(Color(nsColor: palette.text).opacity(selected ? 0.06 : 0.03))
        .overlay(alignment: .trailing) {
            Rectangle().fill(Color(nsColor: palette.text).opacity(0.1)).frame(width: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture { context.layout.activate(tab) }
        .contextMenu { LibraryTabMenu(tab: tab, group: group, context: context) }
        .help(context.title(of: tab))
    }
}

/// What a tab shows.
struct LibraryTabContentView: View {
    let tab: LibraryTab
    let context: LibraryPaneContext

    var body: some View {
        Group {
            switch tab.content {
            case .empty:
                LibraryEmptyTab(tab: tab, context: context)
            case .sheets(let ids):
                let found = context.sheets(ids)
                if found.isEmpty {
                    LibraryEmptyTab(tab: tab, context: context)
                } else if let film = found.shownFilm {
                    // A film is only ever its 拉片 form, never its Markdown.
                    FilmStudyPane(session: tab.session, tab: tab, sheet: film, context: context)
                        .id(film.id)
                } else {
                    LibraryEditorPane(session: tab.session, tab: tab, sheets: found, context: context)
                }
            case .graph, .localGraph:
                LibraryGraphPane(tab: tab, context: context)
            case .outline:
                LibraryOutlinePane(tab: tab, context: context)
            }
        }
        .frame(minWidth: 200, maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
        .task(id: tab.linkID) {
            // Linked tabs scroll together.
            let layout = context.layout
            let id = tab.id
            tab.session.onScroll = { fraction in
                guard let tab = layout.tab(id) else { return }
                for other in layout.linked(with: tab) where other.content == tab.content {
                    other.session.follow(scrollFraction: fraction)
                }
            }
        }
    }
}

/// 新标签页: nothing open yet, and the ways to open something.
struct LibraryEmptyTab: View {
    let tab: LibraryTab
    let context: LibraryPaneContext

    var body: some View {
        let palette = context.palette
        VStack(spacing: 24) {
            QuillIcon()
                .frame(width: 42, height: 42)
                .foregroundStyle(Color(nsColor: palette.text).opacity(0.32))
            HStack(spacing: 18) {
                action("新建文稿", symbol: "square.and.pencil", shortcut: "⌘N") { context.onCommand(.newSheet) }
                action("快速打开", symbol: "magnifyingglass", shortcut: "⌘O") { context.onCommand(.quickOpen) }
                action("打开关系图", symbol: "point.3.connected.trianglepath.dotted", shortcut: "⌥⌘G") { context.layout.open(.graph) }
                if context.layout.tabs.count > 1 {
                    action("关闭标签页", symbol: "xmark", shortcut: "⌘W") { context.layout.close(tab) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: context.surround))
        .contentShape(Rectangle())
        .onTapGesture { context.layout.activate(tab) }
        .dropDestination(for: String.self) { items, _ in
            let ids = LibrarySheetDrag.ids(in: items)
            guard !ids.isEmpty else { return false }
            context.layout.activate(tab)
            context.onOpenSheet(ids[0], .current)
            return true
        }
    }

    private func action(_ title: String, symbol: String, shortcut: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .interfaceFont(.system(size: 18))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("\(title)（\(shortcut)）")
        .accessibilityLabel(title)
    }
}

/// One editor: the sheets' text in the theme's colours, the counter at the
/// top right, and the markup bar along the bottom.
struct LibraryEditorPane: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var session: LibraryEditorSession
    let tab: LibraryTab
    let sheets: [LibrarySheet]
    let context: LibraryPaneContext

    @AppStorage(EditorPreferences.counterUnitKey) private var counterUnitRaw = TextStatisticUnit.words.rawValue

    private var palette: EditorTheme.Palette { context.palette }
    private var model: LibraryWorkspaceModel { context.model }

    var body: some View {
        let editable = !sheets.contains(where: LibraryStore.isInTrash)
        let ids = sheets.map(\.id)
        let changes = Dictionary(uniqueKeysWithValues: ids.compactMap { id in model.sync.latest(for: id).map { (id, $0) } })
        VStack(spacing: 0) {
            LibraryTextEditor(
                segments: sheets.map { LibraryTextEditor.Segment(sheetID: $0.id, text: $0.text, statistics: $0.statistics) },
                style: context.style, options: context.options, isEditable: editable, externalChanges: changes,
                session: session, sync: model.sync, attachments: context.attachments, linkTitles: context.linkTitles,
                onPublish: { sheetID, text, statistics in
                    model.publish(text, statistics: statistics, sheetID: sheetID, context: modelContext,
                                  sheet: sheets.first { $0.id == sheetID })
                },
                onFocus: {
                    model.layout.activate(tab)
                    model.chooseInList(tab.content)
                },
                onOpenLink: context.onOpenLink,
                onCount: { sheetID, text, statistics in
                    model.recount(text, statistics: statistics, sheetID: sheetID, context: modelContext,
                                  sheet: sheets.first { $0.id == sheetID })
                })
            .id(tab.id.uuidString + ids.map(\.uuidString).joined())
            if editable, context.showsMarkupBar {
                LibraryMarkupBar(session: session, palette: palette, width: context.style.columnWidth + context.style.gutter * 2,
                                 background: context.surround)
            }
        }
        .overlay(alignment: .topTrailing) {
            if context.showsCounter { counter }
        }
        .overlay(alignment: .top) {
            if !editable {
                Text(sheets.count > 1 ? "有文稿在废纸篓里。恢复后才能编辑。" : "这篇文稿在废纸篓里。恢复后才能编辑。")
                    .interfaceFont(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 12)
            }
        }
        .popover(item: $session.objectRequest,
                 attachmentAnchor: .rect(.rect(session.objectRequest?.anchor ?? .zero)),
                 arrowEdge: .bottom) { request in
            LibraryObjectPopover(object: request.object,
                onSave: { session.completeObject(request, draft: $0) },
                onDelete: { session.completeObject(request, draft: nil) },
                onCancel: { session.objectRequest = nil; session.focus() },
                onRemoveLink: { session.completeObject(request, draft: nil, keepingLabel: true) },
                onChooseImage: { session.chooseObjectImage(request, draft: $0) },
                linkTitles: context.linkTitles)
                .id(request.id)
        }
        .alert("无法应用这次修改", isPresented: Binding(get: { session.objectEditError != nil },
                                                     set: { if !$0 { session.objectEditError = nil } })) {
            Button("好") { session.objectEditError = nil }
        } message: { Text(session.objectEditError ?? "") }
    }

    // MARK: Counter

    private var counterUnit: TextStatisticUnit {
        TextStatisticUnit(rawValue: counterUnitRaw) ?? .words
    }

    /// The sheet the caret is in: its goal is the one shown.
    private var caretSheet: LibrarySheet? {
        sheets.first { $0.id == session.sheetID } ?? sheets.first
    }

    private var counter: some View {
        let statistics = session.statistics
        let selection = session.selectionStatistics
        let sheet = caretSheet
        return Menu {
            Section(sheets.count > 1 ? "计数器（\(sheets.count) 篇合计）" : "计数器") {
                ForEach(TextStatisticUnit.allCases) { unit in
                    Toggle("\(unit.goalTitle)：\(statistics.display(unit))", isOn: Binding(
                        get: { counterUnit == unit },
                        set: { if $0 { counterUnitRaw = unit.rawValue } }))
                }
            }
            Divider()
            Button(sheet?.goal == nil ? "设定文稿目标…" : "编辑文稿目标…") {
                model.layout.activate(tab)
                model.showsSheetGoal = true
            }
            .disabled(sheet == nil)
        } label: {
            HStack(spacing: 6) {
                Text(Self.label(selection, total: statistics, unit: counterUnit))
                    .monospacedDigit()
                if let sheet, let goal = sheet.goal {
                    let value = (session.statistics(of: sheet.id) ?? sheet.statistics).value(goal.unit)
                    LibraryGoalRing(progress: goal.progress(value), state: goal.state(value), lineWidth: 2.5)
                        .frame(width: 13, height: 13)
                }
            }
            .interfaceFont(.system(size: 12, weight: .medium))
            .foregroundStyle(Color(nsColor: palette.text).opacity(0.75))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Color(nsColor: palette.text).opacity(0.07), in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("计数器：点按选择单位，或设定文稿目标")
        .padding(.top, 14)
        .padding(.trailing, 18)
        .popover(isPresented: Binding(get: { model.showsSheetGoal && model.activeSession === session },
                                      set: { if !$0 { model.showsSheetGoal = false } }),
                 arrowEdge: .bottom) {
            if let sheet {
                LibrarySheetGoalEditor(sheet: sheet, statistics: session.statistics(of: sheet.id) ?? sheet.statistics) {
                    model.showsSheetGoal = false
                    model.save(modelContext)
                }
            }
        }
    }

    /// “118 字”; with a selection, “12 / 118 字”.
    static func label(_ selection: TextStatistics?, total: TextStatistics, unit: TextStatisticUnit) -> String {
        let suffix: String
        switch unit {
        case .characters, .charactersExcludingSpaces: suffix = " 字符"
        case .words: suffix = " 字"
        case .sentences: suffix = " 句"
        case .paragraphs: suffix = " 段"
        case .lines: suffix = " 行"
        case .pages: suffix = " 页"
        case .slowReading, .averageReading, .fastReading, .speaking: suffix = ""
        }
        let whole = total.display(unit) + suffix
        guard let selection else { return whole }
        return selection.display(unit) + " / " + whole
    }
}

/// 大纲 as a pane of its own: the headings of the sheets last written in,
/// the one the caret is under marked; a click goes there and lights it up.
struct LibraryOutlinePane: View {
    let tab: LibraryTab
    let context: LibraryPaneContext

    var body: some View {
        let palette = context.palette
        let editor = context.layout.editorTab
        let sheets = context.sheets(editor?.content.sheetIDs ?? [])
        ScrollView {
            // Lazy: a long sheet has hundreds of headings, redrawn as the caret moves.
            LazyVStack(alignment: .leading, spacing: 2) {
                if sheets.isEmpty {
                    Text("打开一篇文稿，它的标题会列在这里。")
                        .interfaceFont(.callout)
                        .foregroundStyle(Color(nsColor: palette.secondaryText))
                        .padding(.top, 20)
                }
                ForEach(sheets) { sheet in
                    if sheets.count > 1 {
                        Text(sheet.title.isEmpty ? "空白文稿" : sheet.title)
                            .interfaceFont(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color(nsColor: palette.secondaryText))
                            .padding(.top, 12)
                            .padding(.bottom, 2)
                    }
                    let headings = LibrarySheetDigests.shared.digest(for: sheet).outline
                    let current = editor.flatMap { editor -> Int? in
                        guard editor.session.sheetID == sheet.id else { return nil }
                        return headings.last { $0.location <= editor.session.caretLocation }?.location
                    }
                    if headings.isEmpty, sheets.count == 1 {
                        Text("用 # 写下标题，大纲就会列在这里。")
                            .interfaceFont(.callout)
                            .foregroundStyle(Color(nsColor: palette.secondaryText))
                            .padding(.top, 20)
                    }
                    ForEach(headings) { heading in
                        Button {
                            guard let editor else { return }
                            context.layout.activate(editor)
                            editor.session.reveal(heading.location, in: sheet.id, flashes: true)
                        } label: {
                            Text(heading.title.isEmpty ? "无标题" : heading.title)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .interfaceFont(.system(size: 13, weight: heading.level <= 2 ? .medium : .regular))
                                .padding(.leading, CGFloat(min(heading.level, 6) - 1) * 14)
                                .padding(.vertical, 4)
                                .padding(.horizontal, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(current == heading.location
                                            ? Color(nsColor: palette.text).opacity(0.08) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 5))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(nsColor: palette.text))
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: palette.background))
        .contentShape(Rectangle())
        .onTapGesture { context.layout.activate(tab) }
    }
}

/// The bar under the text: three marks that fit where the caret is, and
/// every other mark behind “⋯”.
struct LibraryMarkupBar: View {
    let session: LibraryEditorSession
    let palette: EditorTheme.Palette
    let width: CGFloat
    var background: NSColor?

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color(nsColor: palette.text).opacity(0.1))
                .frame(height: 1)
                .frame(maxWidth: width)
                .padding(.horizontal, 24)
            HStack(spacing: 24) {
                ForEach(session.context.suggestions) { markup in
                    Button {
                        session.apply(markup)
                        session.focus()
                    } label: {
                        HStack(spacing: 4) {
                            Text(markup.glyph)
                                .foregroundStyle(Color(nsColor: palette.marker))
                            Text(markup.barTitle)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(markup.title)
                    .disabled(!markup.isAvailable)
                }
                Menu {
                    ForEach(Self.menuGroups, id: \.self) { group in
                        Section {
                            ForEach(group) { markup in
                                Button(markup.title) {
                                    session.apply(markup)
                                    session.focus()
                                }
                                .disabled(!markup.isAvailable)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 22, height: 18)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("全部标记")
            }
            .interfaceFont(.system(size: 12, weight: .medium))
            .foregroundStyle(Color(nsColor: palette.text).opacity(0.8))
            .interfaceMinHeight(42)
        }
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: background ?? palette.background))
    }

    static let menuGroups: [[LibraryMarkup]] = [
        [.heading(1), .heading(2), .heading(3), .heading(4), .heading(5), .heading(6)],
        [.strong, .emphasis, .link, .image, .code, .highlight, .delete, .comment, .footnote],
        [.unorderedList, .orderedList, .task, .quote, .commentBlock, .codeBlock, .divider, .table],
        [.clear],
    ]
}
