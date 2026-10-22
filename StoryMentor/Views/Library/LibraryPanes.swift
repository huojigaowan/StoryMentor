import Foundation
import Observation
import SwiftUI

/// What a tab shows, after Obsidian's views.
enum LibraryTabContent: Hashable {
    /// 新标签页: nothing open yet.
    case empty
    /// One sheet, or several written one after another (Ulysses' 接合 and
    /// a choice of several sheets in the list).
    case sheets([UUID])
    /// 关系图: the sheets and the `[[链接]]` between them.
    case graph
    /// 局部关系图: what links near the sheet being written.
    case localGraph
    /// 大纲: the headings of the sheet being written.
    case outline

    var sheetIDs: [UUID] {
        if case .sheets(let ids) = self { return ids }
        return []
    }

    var showsSheets: Bool { !sheetIDs.isEmpty }

    /// 大纲 and 局部关系图 follow the editor the author last wrote in.
    var followsEditor: Bool { self == .localGraph || self == .outline }

    var storageKey: String {
        switch self {
        case .empty: "empty"
        case .sheets(let ids): "sheets:" + ids.map(\.uuidString).joined(separator: ",")
        case .graph: "graph"
        case .localGraph: "localGraph"
        case .outline: "outline"
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "empty": self = .empty
        case "graph": self = .graph
        case "localGraph": self = .localGraph
        case "outline": self = .outline
        default:
            guard storageKey.hasPrefix("sheets:") else { return nil }
            let ids = storageKey.dropFirst("sheets:".count).split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            guard !ids.isEmpty else { return nil }
            self = .sheets(ids)
        }
    }
}

/// Side by side (左右分屏) or one above the other (上下分屏).
enum LibrarySplitAxis: String, Codable {
    case horizontal, vertical
}

/// Where a sheet opens: in the tab being used, a new tab (⌘↩), or a new
/// pane beside it (⌘⌥↩).
enum LibraryOpenPlacement: Equatable {
    case current, newTab, split(LibrarySplitAxis)
}

/// One tab: what it shows, its own history, and the
/// editor session that its text view reports to.
@MainActor
@Observable
final class LibraryTab: Identifiable {
    let id: UUID
    private(set) var content: LibraryTabContent
    /// 锁定: what the tab shows stays; other sheets open beside it.
    var isPinned = false
    /// Tabs sharing a link follow each other, sheet and scroll.
    var linkID: UUID?
    /// 局部关系图: how many links out from the sheet.
    var graphDepth = 1
    let session = LibraryEditorSession()
    private(set) var back: [LibraryTabContent] = []
    private(set) var forward: [LibraryTabContent] = []

    init(id: UUID = UUID(), content: LibraryTabContent = .empty) {
        self.id = id
        self.content = content
        session.sheetIDs = content.sheetIDs
    }

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    /// Sheets 后退 and 前进 would lead to.
    var historySheetIDs: [UUID] { (back + forward).flatMap(\.sheetIDs) }

    /// Shows `next`, remembering what was shown for 后退.
    func show(_ next: LibraryTabContent, recordsHistory: Bool = true) {
        guard next != content else { return }
        // The editor writes what it holds before it goes.
        session.publishNow(force: true)
        if recordsHistory, content != .empty {
            back.append(content)
            if back.count > 100 { back.removeFirst(back.count - 100) }
            forward.removeAll()
        }
        set(next)
    }

    /// 后退: the last thing shown that `valid` still allows (sheets in the
    /// trash or erased are skipped).
    @discardableResult
    func goBack(valid: (LibraryTabContent) -> LibraryTabContent?) -> Bool {
        while let previous = back.popLast() {
            guard let shown = valid(previous) else { continue }
            session.publishNow(force: true)
            if content != .empty { forward.append(content) }
            set(shown)
            return true
        }
        return false
    }

    @discardableResult
    func goForward(valid: (LibraryTabContent) -> LibraryTabContent?) -> Bool {
        while let next = forward.popLast() {
            guard let shown = valid(next) else { continue }
            session.publishNow(force: true)
            if content != .empty { back.append(content) }
            set(shown)
            return true
        }
        return false
    }

    /// Sheets gone for good leave the tab and its history.
    func forget(_ ids: Set<UUID>) {
        func kept(_ content: LibraryTabContent) -> LibraryTabContent? {
            guard case .sheets(let list) = content else { return content }
            let left = list.filter { !ids.contains($0) }
            return left.isEmpty ? nil : .sheets(left)
        }
        back = back.compactMap(kept)
        forward = forward.compactMap(kept)
        let now = kept(content) ?? .empty
        if now != content { set(now) }
    }

    private func set(_ next: LibraryTabContent) {
        content = next
        session.sheetIDs = next.sheetIDs
    }
}

/// A pane of tabs (Obsidian's tab group). In 堆叠 mode its tabs sit side by
/// side as cards, each with its title down its spine.
@MainActor
@Observable
final class LibraryTabGroup: Identifiable {
    let id: UUID
    private(set) var tabs: [LibraryTab]
    var selectedID: UUID
    var isStacked = false

    init(id: UUID = UUID(), tabs: [LibraryTab], selectedID: UUID? = nil) {
        precondition(!tabs.isEmpty)
        self.id = id
        self.tabs = tabs
        self.selectedID = selectedID.flatMap { id in tabs.contains { $0.id == id } ? id : nil } ?? tabs[0].id
    }

    var selected: LibraryTab { tabs.first { $0.id == selectedID } ?? tabs[0] }

    func insert(_ tab: LibraryTab, at index: Int? = nil) {
        let position = min(max(0, index ?? tabs.count), tabs.count)
        tabs.insert(tab, at: position)
    }

    /// Takes a tab out; the one beside it is chosen. A pane is never left
    /// empty: its last tab goes with the pane, which a view may still draw
    /// once while it is being taken away.
    func remove(_ tab: LibraryTab) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs.remove(at: index)
        if selectedID == tab.id { selectedID = tabs[min(index, tabs.count - 1)].id }
    }

    func move(_ tab: LibraryTab, to index: Int) {
        guard let from = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs.remove(at: from)
        tabs.insert(tab, at: min(max(0, from < index ? index - 1 : index), tabs.count))
    }
}

/// Panes side by side or one above the other, each with its share of the room.
@MainActor
@Observable
final class LibraryPaneSplit: Identifiable {
    let id = UUID()
    var axis: LibrarySplitAxis
    var children: [LibraryPaneNode]
    /// Each child's share; they add up to 1.
    var fractions: [CGFloat]

    init(axis: LibrarySplitAxis, children: [LibraryPaneNode], fractions: [CGFloat]? = nil) {
        self.axis = axis
        self.children = children
        let even = Array(repeating: 1 / CGFloat(max(children.count, 1)), count: children.count)
        if let fractions, fractions.count == children.count, fractions.allSatisfy({ $0 > 0 }) {
            let total = fractions.reduce(0, +)
            self.fractions = fractions.map { $0 / total }
        } else {
            self.fractions = even
        }
    }
}

enum LibraryPaneNode: Identifiable {
    case group(LibraryTabGroup)
    case split(LibraryPaneSplit)

    @MainActor var id: UUID {
        switch self {
        case .group(let group): group.id
        case .split(let split): split.id
        }
    }
}

/// The 文库's editor area, as Obsidian arranges it: panes split left and
/// right or up and down, nested as deep as the author likes, each pane a
/// row of tabs. Closing a pane lets its neighbours take the room.
@MainActor
@Observable
final class LibraryPaneLayout {
    @ObservationIgnored var beforeClosing: (([LibraryTab]) -> Bool)?
    private(set) var root: LibraryPaneNode
    private(set) var activeGroupID: UUID
    /// The last tab that showed sheets; 大纲 and 局部关系图 follow it.
    private(set) var editorTabID: UUID?
    /// Bumped by every change worth keeping between launches.
    private(set) var revision = 0

    init(content: LibraryTabContent = .empty) {
        let tab = LibraryTab(content: content)
        let group = LibraryTabGroup(tabs: [tab])
        root = .group(group)
        activeGroupID = group.id
        if content.showsSheets { editorTabID = tab.id }
    }

    init(root: LibraryPaneNode, activeGroupID: UUID?) {
        self.root = root
        let groups = Self.groups(in: root)
        self.activeGroupID = activeGroupID.flatMap { id in groups.contains { $0.id == id } ? id : nil } ?? groups[0].id
        editorTabID = groups.first { $0.id == self.activeGroupID }.map(\.selected).flatMap { $0.content.showsSheets ? $0.id : nil }
    }

    // MARK: Looking things up

    var groups: [LibraryTabGroup] { Self.groups(in: root) }

    static func groups(in node: LibraryPaneNode) -> [LibraryTabGroup] {
        switch node {
        case .group(let group): [group]
        case .split(let split): split.children.flatMap { groups(in: $0) }
        }
    }

    var tabs: [LibraryTab] { groups.flatMap(\.tabs) }

    var activeGroup: LibraryTabGroup { groups.first { $0.id == activeGroupID } ?? groups[0] }

    var activeTab: LibraryTab { activeGroup.selected }

    /// More than one pane: the panes not in use dim, as Ulysses' second editor does.
    var hasSeveralPanes: Bool { groups.count > 1 }

    /// The tab bars show once there is more than one tab or pane; one sheet
    /// alone reads as Ulysses shows it.
    var showsTabBars: Bool { groups.count > 1 || groups.contains { $0.tabs.count > 1 } }

    /// The tab whose sheet 大纲, 局部关系图 and the 操作面板 follow.
    var editorTab: LibraryTab? {
        if activeTab.content.showsSheets { return activeTab }
        if let id = editorTabID, let tab = tab(id), tab.content.showsSheets { return tab }
        return tabs.first { $0.content.showsSheets }
    }

    func tab(_ id: UUID) -> LibraryTab? { tabs.first { $0.id == id } }

    func group(of tab: LibraryTab) -> LibraryTabGroup? {
        groups.first { group in group.tabs.contains { $0.id == tab.id } }
    }

    func group(_ id: UUID) -> LibraryTabGroup? { groups.first { $0.id == id } }

    /// Every tab with these sheets in it.
    func tabs(showing sheetID: UUID) -> [LibraryTab] {
        tabs.filter { $0.content.sheetIDs.contains(sheetID) }
    }

    // MARK: Choosing

    func activate(_ tab: LibraryTab) {
        guard let group = group(of: tab) else { return }
        if group.selectedID != tab.id {
            group.selectedID = tab.id
            changed()
        }
        if activeGroupID != group.id { activeGroupID = group.id }
        if tab.content.showsSheets, editorTabID != tab.id { editorTabID = tab.id }
    }

    func activate(_ group: LibraryTabGroup) {
        activate(group.selected)
    }

    // MARK: Opening

    /// Opens `content` as asked. In the tab being used, unless it is 锁定 or
    /// shows a graph: then beside it, in a new tab.
    @discardableResult
    func open(_ content: LibraryTabContent, placement: LibraryOpenPlacement = .current) -> LibraryTab {
        switch placement {
        case .current:
            var target = activeTab
            if content.showsSheets, !target.content.showsSheets, target.content != .empty, let editor = editorTab {
                target = editor
            }
            let takesSheets = target.content.showsSheets || target.content == .empty
            if target.isPinned && target.content != content || (content.showsSheets && !takesSheets) {
                return newTab(content, in: group(of: target) ?? activeGroup)
            }
            target.show(content)
            activate(target)
            followLinks(from: target)
            changed()
            return target
        case .newTab:
            return newTab(content, in: activeGroup)
        case .split(let axis):
            return split(activeGroup, axis: axis, content: content)
        }
    }

    /// 新标签页 (⌘T), after the one in use.
    @discardableResult
    func newTab(_ content: LibraryTabContent = .empty, in group: LibraryTabGroup? = nil) -> LibraryTab {
        let target = group ?? activeGroup
        let tab = LibraryTab(content: content)
        let index = (target.tabs.firstIndex { $0.id == target.selectedID } ?? target.tabs.count - 1) + 1
        target.insert(tab, at: index)
        activate(tab)
        changed()
        return tab
    }

    /// 左右分屏 / 上下分屏: a new pane beside `group`, showing `content`, or
    /// what `group` shows (the same sheet in two editors, kept in step).
    @discardableResult
    func split(_ group: LibraryTabGroup, axis: LibrarySplitAxis, content: LibraryTabContent? = nil) -> LibraryTab {
        let tab = LibraryTab(content: content ?? group.selected.content)
        let added = LibraryTabGroup(tabs: [tab])
        insert(.group(added), beside: group.id, axis: axis)
        activate(tab)
        changed()
        return tab
    }

    private func insert(_ node: LibraryPaneNode, beside id: UUID, axis: LibrarySplitAxis, before: Bool = false) {
        guard let (parent, index) = parent(of: id, in: root) else {
            root = .split(LibraryPaneSplit(axis: axis, children: before ? [node, root] : [root, node]))
            return
        }
        if parent.axis == axis {
            let share = parent.fractions[index] / 2
            parent.fractions[index] = share
            let at = before ? index : index + 1
            parent.children.insert(node, at: at)
            parent.fractions.insert(share, at: at)
        } else {
            let pair = before ? [node, parent.children[index]] : [parent.children[index], node]
            parent.children[index] = .split(LibraryPaneSplit(axis: axis, children: pair))
        }
    }

    private func parent(of id: UUID, in node: LibraryPaneNode) -> (LibraryPaneSplit, Int)? {
        guard case .split(let split) = node else { return nil }
        for (index, child) in split.children.enumerated() {
            if child.id == id { return (split, index) }
            if let found = parent(of: id, in: child) { return found }
        }
        return nil
    }

    // MARK: Closing

    /// Closes a tab; a pane left empty goes and its neighbours take the room.
    func close(_ tab: LibraryTab) {
        closeTabs([tab])
    }

    private func closeTabs(_ requested: [LibraryTab]) {
        let closing = requested.filter { group(of: $0) != nil }
        guard !closing.isEmpty, beforeClosing?(closing) ?? true else { return }
        for tab in closing { closePrepared(tab) }
    }

    private func closePrepared(_ tab: LibraryTab) {
        guard let group = group(of: tab) else { return }
        tab.session.publishNow(force: true)
        if group.tabs.count > 1 {
            group.remove(tab)
        } else if !detach(group) {
            // The last pane stays, an empty tab in place of the closed one.
            let empty = LibraryTab()
            group.insert(empty)
            group.selectedID = empty.id
            group.remove(tab)
        }
        if editorTabID == tab.id { editorTabID = editorTab?.id }
        dissolveLonelyLinks()
        changed()
    }

    /// 关闭其他标签页: the 锁定 ones stay.
    func closeOthers(than tab: LibraryTab) {
        guard let group = group(of: tab) else { return }
        closeTabs(group.tabs.filter { $0.id != tab.id && !$0.isPinned })
    }

    /// 关闭这个窗格: all of its tabs.
    func close(_ group: LibraryTabGroup) {
        closeTabs(group.tabs)
    }

    /// Only one pane left with all its tabs: 关闭其他窗格.
    func closeOtherPanes(than group: LibraryTabGroup) {
        closeTabs(groups.filter { $0.id != group.id }.flatMap(\.tabs))
    }

    /// Takes a pane out whole, its tabs left in it; its neighbours take the
    /// room. The last pane stays: false.
    @discardableResult
    private func detach(_ group: LibraryTabGroup) -> Bool {
        guard let (parent, index) = parent(of: group.id, in: root) else { return false }
        let freed = parent.fractions[index]
        parent.children.remove(at: index)
        parent.fractions.remove(at: index)
        let total = parent.fractions.reduce(0, +)
        parent.fractions = parent.fractions.map { $0 + freed * ($0 / max(total, 0.0001)) }
        if parent.children.count == 1 { replace(parent.id, with: parent.children[0]) }
        if activeGroupID == group.id {
            let neighbour = parent.children[max(0, min(index, parent.children.count - 1))]
            activeGroupID = Self.groups(in: neighbour).first?.id ?? groups[0].id
        }
        return true
    }

    /// A tab leaving `source` for another pane: the pane goes with it when
    /// that was its last tab.
    private func take(_ tab: LibraryTab, outOf source: LibraryTabGroup) {
        if source.tabs.count > 1 { source.remove(tab) } else { detach(source) }
    }

    private func replace(_ id: UUID, with node: LibraryPaneNode) {
        if root.id == id {
            root = node
        } else if let (parent, index) = parent(of: id, in: root) {
            parent.children[index] = node
        }
    }

    // MARK: Moving tabs

    /// A tab dragged onto another pane's tab bar, or along its own.
    func move(_ tab: LibraryTab, to target: LibraryTabGroup, at index: Int? = nil) {
        guard let source = group(of: tab) else { return }
        if source.id == target.id {
            source.move(tab, to: index ?? source.tabs.count)
        } else {
            target.insert(tab, at: index)
            take(tab, outOf: source)
        }
        activate(tab)
        changed()
    }

    /// 移到新窗格: the tab leaves for a pane of its own beside its old one.
    func moveToNewPane(_ tab: LibraryTab, axis: LibrarySplitAxis) {
        guard let source = group(of: tab), source.tabs.count > 1 else { return }
        source.remove(tab)
        let added = LibraryTabGroup(tabs: [tab])
        insert(.group(added), beside: source.id, axis: axis)
        activate(tab)
        changed()
    }

    /// A tab dropped on the edge of a pane: a new pane there, after it
    /// (right, below) or before it (left, above).
    func move(_ tab: LibraryTab, beside target: LibraryTabGroup, axis: LibrarySplitAxis, before: Bool) {
        guard let source = group(of: tab), source.id != target.id || source.tabs.count > 1 else { return }
        let added = LibraryTabGroup(tabs: [tab])
        take(tab, outOf: source)
        insert(.group(added), beside: target.id, axis: axis, before: before)
        activate(tab)
        changed()
    }

    /// ⌃⇥ and ⌃⇧⇥: the next or previous tab of the pane in use.
    func selectTab(offset: Int) {
        let group = activeGroup
        guard group.tabs.count > 1, let index = group.tabs.firstIndex(where: { $0.id == group.selectedID }) else { return }
        let next = (index + offset + group.tabs.count) % group.tabs.count
        activate(group.tabs[next])
    }

    /// 堆叠标签页: the pane's tabs side by side as cards.
    func toggleStacked(_ group: LibraryTabGroup) {
        group.isStacked.toggle()
        changed()
    }

    func togglePinned(_ tab: LibraryTab) {
        tab.isPinned.toggle()
        changed()
    }

    // MARK: 第二编辑器

    /// Ulysses' 第二编辑器 read off the panes: none, or the top split's direction.
    var secondEditor: LibrarySecondEditor {
        guard case .split(let split) = root else { return .off }
        return split.axis == .horizontal ? .sideBySide : .stacked
    }

    func setSecondEditor(_ mode: LibrarySecondEditor) {
        switch mode {
        case .off:
            closeOtherPanes(than: activeGroup)
        case .sideBySide, .stacked:
            let axis: LibrarySplitAxis = mode == .sideBySide ? .horizontal : .vertical
            if case .split(let split) = root {
                split.axis = axis
                changed()
            } else {
                split(activeGroup, axis: axis)
            }
        }
    }

    // MARK: Links

    /// 链接: the two tabs follow each other from now on.
    func link(_ tab: LibraryTab, with other: LibraryTab) {
        let id = other.linkID ?? tab.linkID ?? UUID()
        for member in tabs where member.linkID != nil && (member.linkID == tab.linkID || member.linkID == other.linkID) {
            member.linkID = id
        }
        tab.linkID = id
        other.linkID = id
        changed()
    }

    func unlink(_ tab: LibraryTab) {
        tab.linkID = nil
        dissolveLonelyLinks()
        changed()
    }

    /// The tabs linked with `tab`.
    func linked(with tab: LibraryTab) -> [LibraryTab] {
        guard let link = tab.linkID else { return [] }
        return tabs.filter { $0.id != tab.id && $0.linkID == link }
    }

    private func followLinks(from tab: LibraryTab) {
        guard tab.content.showsSheets else { return }
        for other in linked(with: tab) where !other.isPinned && other.content != tab.content {
            other.show(tab.content)
        }
    }

    private func dissolveLonelyLinks() {
        var counts: [UUID: Int] = [:]
        for tab in tabs { if let link = tab.linkID { counts[link, default: 0] += 1 } }
        for tab in tabs where tab.linkID.map({ counts[$0] ?? 0 }) == 1 { tab.linkID = nil }
    }

    // MARK: History

    func goBack(valid: (LibraryTabContent) -> LibraryTabContent?) {
        if activeTab.goBack(valid: valid) {
            activate(activeTab)
            followLinks(from: activeTab)
            changed()
        }
    }

    func goForward(valid: (LibraryTabContent) -> LibraryTabContent?) {
        if activeTab.goForward(valid: valid) {
            activate(activeTab)
            followLinks(from: activeTab)
            changed()
        }
    }

    /// Sheets gone for good leave every tab.
    func forget(_ ids: Set<UUID>) {
        for tab in tabs { tab.forget(ids) }
        changed()
    }

    func setFractions(_ fractions: [CGFloat], of split: LibraryPaneSplit) {
        guard fractions.count == split.children.count else { return }
        split.fractions = fractions
    }

    /// Something worth keeping changed; the workspace stores the layout.
    func changed() {
        revision &+= 1
    }

    // MARK: Keeping the layout

    struct Snapshot: Codable {
        indirect enum Node: Codable {
            case group(Group)
            case split(axis: LibrarySplitAxis, children: [Node], fractions: [Double])
        }

        struct Group: Codable {
            var tabs: [Tab]
            var selected: Int
            var stacked: Bool
            var active: Bool
        }

        struct Tab: Codable {
            var content: String
            var pinned: Bool
            var link: UUID?
            var depth: Int?
        }

        var root: Node
    }

    var snapshot: Snapshot { Snapshot(root: snapshot(of: root)) }

    private func snapshot(of node: LibraryPaneNode) -> Snapshot.Node {
        switch node {
        case .group(let group):
            .group(Snapshot.Group(
                tabs: group.tabs.map { tab in
                    Snapshot.Tab(content: tab.content.storageKey, pinned: tab.isPinned,
                                 link: tab.linkID, depth: tab.graphDepth)
                },
                selected: group.tabs.firstIndex { $0.id == group.selectedID } ?? 0,
                stacked: group.isStacked, active: group.id == activeGroupID))
        case .split(let split):
            .split(axis: split.axis, children: split.children.map { snapshot(of: $0) },
                   fractions: split.fractions.map(Double.init))
        }
    }

    /// The layout as it was kept; sheets that are gone drop out.
    static func restore(_ snapshot: Snapshot, keeping exists: (UUID) -> Bool) -> LibraryPaneLayout {
        var active: UUID?
        func build(_ node: Snapshot.Node) -> LibraryPaneNode? {
            switch node {
            case .group(let stored):
                let tabs = stored.tabs.map { stored -> LibraryTab in
                    var content = LibraryTabContent(storageKey: stored.content) ?? .empty
                    if case .sheets(let ids) = content {
                        let kept = ids.filter(exists)
                        content = kept.isEmpty ? .empty : .sheets(kept)
                    }
                    let tab = LibraryTab(content: content)
                    tab.isPinned = stored.pinned
                    tab.linkID = stored.link
                    tab.graphDepth = min(3, max(1, stored.depth ?? 1))
                    return tab
                }
                guard !tabs.isEmpty else { return nil }
                let group = LibraryTabGroup(tabs: tabs, selectedID: tabs[min(max(0, stored.selected), tabs.count - 1)].id)
                group.isStacked = stored.stacked
                if stored.active { active = group.id }
                return .group(group)
            case .split(let axis, let children, let fractions):
                var nodes: [LibraryPaneNode] = []
                var shares: [CGFloat] = []
                for (index, child) in children.enumerated() {
                    guard let built = build(child) else { continue }
                    nodes.append(built)
                    shares.append(index < fractions.count ? CGFloat(fractions[index]) : 0)
                }
                if nodes.isEmpty { return nil }
                if nodes.count == 1 { return nodes[0] }
                return .split(LibraryPaneSplit(axis: axis, children: nodes, fractions: shares))
            }
        }
        guard let root = build(snapshot.root) else { return LibraryPaneLayout() }
        let layout = LibraryPaneLayout(root: root, activeGroupID: active)
        layout.dissolveLonelyLinks()
        return layout
    }
}
