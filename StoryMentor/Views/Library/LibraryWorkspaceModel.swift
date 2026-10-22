import AppKit
import Foundation
import Observation
import SwiftData
import SwiftUI

/// A row of the 文库 sidebar.
enum LibrarySidebarItem: Hashable {
    /// The feather pen's writing home; its storage key also restores older windows.
    case allNotes
    case favorites
    case trash
    /// The 收件箱, a notes group, a project, or a group inside one.
    case group(UUID)
    /// Sheets carrying a 关键字 or a written #标签.
    case keyword(String)
    /// A screenplay project; choosing it opens the screenplay workspace.
    case screenplay(UUID)

    var storageKey: String {
        switch self {
        case .allNotes: "all"
        case .favorites: "favorites"
        case .trash: "trash"
        case .group(let id): "group:\(id.uuidString)"
        case .keyword(let name): "keyword:\(name)"
        case .screenplay(let id): "screenplay:\(id.uuidString)"
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "all": self = .allNotes
        case "favorites": self = .favorites
        case "trash": self = .trash
        default:
            let parts = storageKey.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            switch parts[0] {
            case "group": guard let id = UUID(uuidString: parts[1]) else { return nil }; self = .group(id)
            case "keyword": self = .keyword(parts[1])
            default: return nil
            }
        }
    }

    var groupID: UUID? {
        if case .group(let id) = self { return id }
        return nil
    }

    /// The legacy inbox remains a storage detail, never a named UI category.
    static func destination(for group: LibraryGroup) -> Self {
        group.kind == .inbox ? .allNotes : .group(group.id)
    }
}

/// 视图 › 第二编辑器, as Ulysses names it: the panes, two at most, side by
/// side or one above the other.
enum LibrarySecondEditor: String, CaseIterable, Identifiable {
    case off, sideBySide, stacked

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "关闭"
        case .sideBySide: "左右排列"
        case .stacked: "上下排列"
        }
    }
}

/// The 操作面板's tabs.
enum LibraryInspectorTab: String, CaseIterable, Identifiable {
    case overview, progress, outline, attachments, notes, links

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "概览"
        case .progress: "进度"
        case .outline: "大纲"
        case .attachments: "附件"
        case .notes: "笔记"
        case .links: "链接"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .progress: "chart.line.uptrend.xyaxis"
        case .outline: "list.bullet.indent"
        case .attachments: "paperclip"
        case .notes: "text.bubble"
        case .links: "link"
        }
    }
}

/// 快速打开 lists sheets and groups; the 命令面板 lists commands.
enum LibraryQuickOpenMode: Equatable {
    case sheets, commands
}

/// A form for a project or a group, new or existing.
struct LibraryGroupFormRequest: Identifiable, Equatable {
    enum Kind: Equatable {
        case newProject
        case newGroup(parent: UUID?, isMaterial: Bool)
        case edit(UUID)
    }

    let id = UUID()
    let kind: Kind
}

/// 合并文稿: the sheets to write into one, waiting for the author to confirm.
struct LibraryMergeRequest: Identifiable, Equatable {
    let id = UUID()
    let sheetIDs: [UUID]
}

/// Something to erase for good, waiting for the author to confirm.
enum LibraryEraseRequest: Identifiable, Equatable {
    case sheets([UUID])
    case group(UUID)
    case emptyTrash

    var id: String {
        switch self {
        case .sheets(let ids): "sheets:" + ids.map(\.uuidString).joined(separator: ",")
        case .group(let id): "group:\(id.uuidString)"
        case .emptyTrash: "trash"
        }
    }
}

/// What the 文库 window shows and where its editors are. It lives as long
/// as the window, so a trip to a screenplay and back finds everything as left.
@MainActor
@Observable
final class LibraryWorkspaceModel {
    static let projectKey = "storymentor.library.project"
    static let selectionKey = "storymentor.library.selection"
    /// The sheet the one editor showed before there were panes; read once.
    static let sheetKey = "storymentor.library.sheet"
    /// The panes and their tabs, as the window last had them.
    static let panesKey = "storymentor.library.panes"
    /// Sidebar groups shown open.
    static let expandedKey = "storymentor.library.expandedGroups"
    private let persistenceNamespace: String?

    private static func namespaced(_ key: String, namespace: String?) -> String {
        namespace.map { key + ".window." + $0 } ?? key
    }

    private func persistenceKey(_ key: String) -> String {
        Self.namespaced(key, namespace: persistenceNamespace)
    }

    /// Where the 文库 keeps what it shows. The preview build and tests keep
    /// theirs apart from the author's.
    static var defaults: UserDefaults {
        AppRuntime.usesIsolatedData
            ? UserDefaults(suiteName: "com.liuyicheng.StoryMentor.menu-preview") ?? .standard
            : .standard
    }

    /// The project whose groups the sidebar shows; nil for the whole 文库.
    var openProjectID: UUID? {
        didSet { Self.defaults.set(openProjectID?.uuidString ?? "", forKey: persistenceKey(Self.projectKey)) }
    }
    var sidebarSelection: LibrarySidebarItem? = .allNotes {
        didSet {
            if let sidebarSelection, case .screenplay = sidebarSelection { return }
            Self.defaults.set(sidebarSelection?.storageKey ?? "", forKey: persistenceKey(Self.selectionKey))
        }
    }
    var sheetSelection: Set<UUID> = []
    /// Sidebar groups whose groups show beneath them.
    var expandedGroups: Set<UUID> = [] {
        didSet {
            guard expandedGroups != oldValue else { return }
            Self.defaults.set(expandedGroups.map(\.uuidString).sorted(), forKey: persistenceKey(Self.expandedKey))
        }
    }
    /// Chosen in the list once the sidebar's new choice has emptied it.
    @ObservationIgnored var revealOnSidebarChange: UUID?

    /// The panes, their tabs and what each shows.
    private(set) var layout: LibraryPaneLayout
    let sync: LibraryEditorSync
    let novelAI = LibraryAIWorkspace.shared
    /// Each sheet's links, read once per change, for 关系图.
    @ObservationIgnored let graphIndex = LibraryGraphIndex()

    var showsFilter = false
    var filterQuery = ""
    var filterKeywords: Set<String> = []

    var quickOpenMode: LibraryQuickOpenMode?
    var groupForm: LibraryGroupFormRequest?
    var filterForm: LibraryFilterFormRequest?
    var statisticsGroupID: UUID?
    var showsSheetGoal = false
    var eraseRequest: LibraryEraseRequest?
    var mergeRequest: LibraryMergeRequest?
    var showsKeywordManager = false
    /// 编辑 › 附加笔记…: the 操作面板 opens a new note for the sheet being written.
    var noteRequest: UUID?
    var hidesInterface = false
    var errorMessage: String?

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var saveDeadlineTask: Task<Void, Never>?
    @ObservationIgnored var maximumSaveDelay: Duration = .seconds(5)
    @ObservationIgnored private var reportedSaveFailure = false

    init(sync: LibraryEditorSync? = nil, persistenceNamespace: String? = nil) {
        self.sync = sync ?? (AppRuntime.usesIsolatedData ? LibraryEditorSync() : LibraryEditorSync.shared)
        let namespace = persistenceNamespace.flatMap { $0.isEmpty ? nil : $0 }
        self.persistenceNamespace = namespace
        let key = { (base: String) in Self.namespaced(base, namespace: namespace) }
        let defaults = Self.defaults
        openProjectID = UUID(uuidString: defaults.string(forKey: key(Self.projectKey)) ?? "")
        if let stored = defaults.string(forKey: key(Self.selectionKey)), let item = LibrarySidebarItem(storageKey: stored) {
            sidebarSelection = item
        }
        expandedGroups = Set((defaults.stringArray(forKey: key(Self.expandedKey)) ?? []).compactMap(UUID.init(uuidString:)))
        if let data = defaults.data(forKey: key(Self.panesKey)),
           let snapshot = try? JSONDecoder().decode(LibraryPaneLayout.Snapshot.self, from: data) {
            layout = LibraryPaneLayout.restore(snapshot) { _ in true }
        } else if let id = UUID(uuidString: defaults.string(forKey: key(Self.sheetKey)) ?? "") {
            layout = LibraryPaneLayout(content: .sheets([id]))
        } else {
            layout = LibraryPaneLayout()
        }
    }

    // MARK: The sidebar

    /// Opens every group above `group` and `group` itself, so a row inside
    /// it shows.
    func expand(toShow group: LibraryGroup?) {
        var opened = expandedGroups
        var node = group
        while let current = node {
            opened.insert(current.id)
            node = current.parent
        }
        if opened != expandedGroups { expandedGroups = opened }
    }

    // MARK: The editors

    /// The tab in use.
    var activeTab: LibraryTab { layout.activeTab }

    /// The editor the 操作面板, the counter's goal and the 标记 menu act on:
    /// the tab in use, or the editor last written in when that is a graph.
    var activeSession: LibraryEditorSession { (layout.editorTab ?? layout.activeTab).session }

    /// The sheet the 操作面板 shows: where the caret is.
    var currentSheetID: UUID? { activeSession.sheetID }

    /// Shows `content` where the author asked (the tab in use, a new tab,
    /// a new pane), remembering what the tab showed for 后退.
    @discardableResult
    func open(_ content: LibraryTabContent, placement: LibraryOpenPlacement = .current) -> LibraryTab {
        layout.open(content, placement: placement)
    }

    /// Shows one sheet in the tab in use.
    func show(_ sheetID: UUID?) {
        open(sheetID.map { .sheets([$0]) } ?? .empty)
    }

    var canGoBack: Bool { activeTab.canGoBack }
    var canGoForward: Bool { activeTab.canGoForward }

    func goBack(validating exists: (UUID) -> Bool) {
        layout.goBack { Self.kept($0, exists) }
        chooseInList(activeTab.content)
    }

    func goForward(validating exists: (UUID) -> Bool) {
        layout.goForward { Self.kept($0, exists) }
        chooseInList(activeTab.content)
    }

    private static func kept(_ content: LibraryTabContent, _ exists: (UUID) -> Bool) -> LibraryTabContent? {
        guard case .sheets(let ids) = content else { return content }
        let left = ids.filter(exists)
        return left.isEmpty ? nil : .sheets(left)
    }

    /// The list follows what the editor shows.
    func chooseInList(_ content: LibraryTabContent) {
        let ids = Set(content.sheetIDs)
        if !ids.isEmpty, sheetSelection != ids { sheetSelection = ids }
    }

    /// Editors showing a sheet that is gone close; history forgets it.
    func forget(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        sheetSelection.subtract(ids)
        layout.forget(ids)
        ids.forEach(sync.forget)
    }

    /// Sheets missing from the 文库 (erased elsewhere) leave the kept layout.
    func dropMissingSheets(_ exists: (UUID) -> Bool) {
        var missing = Set<UUID>()
        for tab in layout.tabs {
            for id in tab.content.sheetIDs + tab.historySheetIDs where !exists(id) { missing.insert(id) }
        }
        forget(missing)
    }

    func saveLayout() {
        guard let data = try? JSONEncoder().encode(layout.snapshot) else { return }
        Self.defaults.set(data, forKey: persistenceKey(Self.panesKey))
    }

    /// All tab/pane close actions use the same gate, before SwiftUI tears down
    /// their native editors. A failed save keeps the complete requested group.
    func configureClosePreflight(_ context: ModelContext) {
        layout.beforeClosing = { [weak self] tabs in
            guard let self else { return false }
            do {
                try self.prepareToClose(context, sessions: tabs.map(\.session))
                return true
            } catch {
                self.errorMessage = "尚未关闭文稿：" + error.localizedDescription
                return false
            }
        }
    }

    func prepareToClose(_ context: ModelContext, sessions: [LibraryEditorSession]? = nil) throws {
        let editors = sessions ?? layout.tabs.map(\.session)
        guard !editors.contains(where: { $0.textView?.hasMarkedText() == true }) else {
            throw WorkbenchError.message("请完成或取消当前输入法组字后再关闭，尚未确认的文字仍在编辑器中。")
        }
        let sheetIDs = Set(editors.flatMap(\.sheetIDs))
        try LibraryEditorSync.publishOpenEditors(sheetIDs: sheetIDs)
        for editor in editors {
            editor.publicationError = nil
            editor.publishNow(force: true)
            if let error = editor.publicationError { throw WorkbenchError.message(error) }
        }
        try LibraryStore.save(context)
        try LibraryDocumentHistory.shared.flush()
        saveTask?.cancel(); saveTask = nil
        saveDeadlineTask?.cancel(); saveDeadlineTask = nil
        reportedSaveFailure = false
        saveLayout()
    }

    // MARK: Writing to the model

    /// The editor's text goes into the sheet, with today's start for 每天 goals.
    /// `sheet`, when given, is the sheet the editor shows.
    func publish(_ text: String, statistics: TextStatistics, sheetID: UUID, context: ModelContext,
                 sheet shown: LibrarySheet? = nil) {
        guard let sheet = liveSheet(sheetID, shown: shown, in: context),
              !sheet.text.isSameText(as: text) else { return }
        LibraryDocumentHistory.shared.record(sheetID: sheet.id, title: sheet.title, before: sheet.text, text: text) { [weak self] failure in
            guard let failure else { return }
            Task { @MainActor [weak self] in
                self?.errorMessage = "正文恢复记录未保存：\(failure)。编辑器和自动保存仍保留正文，请检查磁盘空间。"
            }
        }
        LibraryGoals.noteDayStart(before: sheet)
        sheet.replaceText(with: text, statistics: statistics)
        scheduleSave(context)
    }

    /// Counts of a long sheet, counted in the background after its text was
    /// written: kept only while the sheet still holds that text.
    func recount(_ text: String, statistics: TextStatistics, sheetID: UUID, context: ModelContext,
                 sheet shown: LibrarySheet? = nil) {
        guard let sheet = liveSheet(sheetID, shown: shown, in: context),
              sheet.statistics != statistics, sheet.text.isSameText(as: text) else { return }
        sheet.updateCounts(statistics)
        scheduleSave(context)
    }

    /// The sheet an editor writes: the one it shows while that is still in
    /// `context`, else fetched. A fetch decodes every column again, a long
    /// sheet's whole text included.
    private func liveSheet(_ id: UUID, shown: LibrarySheet?, in context: ModelContext) -> LibrarySheet? {
        if let shown, shown.id == id, !shown.isDeleted, shown.modelContext === context { return shown }
        guard let sheet = LibraryStore.sheet(id, in: context), !sheet.isDeleted, sheet.modelContext != nil else { return nil }
        return sheet
    }

    /// Every editor writes what it holds now (before sheets move, merge or leave).
    func publishAll() {
        for tab in layout.tabs { tab.session.publishNow(force: true) }
    }

    /// Text the 文库 changed itself (分断): every editor on the sheet takes
    /// it now, so none writes its older text back when it closes.
    func push(_ text: String, to sheetID: UUID) {
        sync.publish(text, sheet: sheetID, origin: UUID())
        for tab in layout.tabs where tab.session.sheetIDs.contains(sheetID) { tab.session.adoptNow() }
    }

    /// Saves a moment after the last change; typing never waits for the disk.
    func scheduleSave(_ context: ModelContext, after delay: Duration = .seconds(1.5)) {
        saveTask?.cancel()
        if saveDeadlineTask == nil {
            let deadline = maximumSaveDelay
            saveDeadlineTask = Task { [weak self] in
                try? await Task.sleep(for: deadline)
                guard !Task.isCancelled else { return }
                self?.saveDeadlineTask = nil
                self?.save(context)
            }
        }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.save(context)
        }
    }

    func save(_ context: ModelContext) {
        saveTask?.cancel()
        saveTask = nil
        saveDeadlineTask?.cancel()
        saveDeadlineTask = nil
        do {
            try LibraryStore.save(context)
            reportedSaveFailure = false
        } catch {
            // Said once until a save gets through; the retries stay quiet.
            if !reportedSaveFailure {
                errorMessage = "文库没能保存：\(error.localizedDescription)。正文仍在编辑器里，稍后会再试。"
                reportedSaveFailure = true
            }
            scheduleSave(context, after: .seconds(10))
        }
    }

    /// Before leaving the 文库 or quitting: everything typed goes in and is
    /// saved, even text the model lost to another part of the app rolling back.
    func flush(_ context: ModelContext) {
        novelAI.flush()
        publishAll()
        save(context)
        do { try LibraryDocumentHistory.shared.flush() }
        catch { errorMessage = error.localizedDescription }
        saveLayout()
    }
}

/// 每天 goals count today's writing; the count when today began is kept on
/// the goal, set the first time the text changes on a new day.
@MainActor
enum LibraryGoals {
    static func noteDayStart(before sheet: LibrarySheet, on date: Date = .now) {
        if let goal = sheet.goal, let next = goal.startingDay(with: sheet.statistics.value(goal.unit), on: date) {
            sheet.goal = next
        }
        var node = sheet.group
        while let group = node {
            if let goal = group.goal, let next = goal.startingDay(with: group.statistics.value(goal.unit), on: date) {
                group.goal = next
            }
            node = group.parent
        }
    }
}
