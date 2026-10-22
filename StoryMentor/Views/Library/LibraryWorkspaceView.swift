import AppKit
import PDFKit
import SwiftData
import SwiftUI

/// Counts for the 统计 panel: a group's manuscript, or chosen sheets.
struct LibraryStatisticsRequest: Identifiable {
    let id = UUID()
    let title: String
    let sheetIDs: [UUID]
}

/// The 文库, after Ulysses: groups on the left, the group's sheets in the
/// middle, the editor's panes and tabs (as Obsidian arranges them), and the
/// 操作面板 on the right. The 文库 is the author's own and stays local: no
/// AI works here, and the system's Writing Tools are off.

struct LibraryWorkspaceView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Bindable var model: LibraryWorkspaceModel
    let screenplayProjects: [StoryProject]
    let onOpenScreenplay: (UUID) -> Void
    let onNewScreenplay: () -> Void
    let onDeleteScreenplay: (UUID) -> Void
    let onShowScreenplay: () -> Void

    @Query private var groups: [LibraryGroup]
    @Query private var sheets: [LibrarySheet]

    @AppStorage("storymentor.library.inspector") private var showsInspector = false
    @AppStorage("storymentor.library.inspectorTab") private var inspectorTabRaw = LibraryInspectorTab.overview.rawValue
    @AppStorage(StudioSettingsTab.storageKey) private var settingsTabRaw = StudioSettingsTab.general.rawValue
    @AppStorage(EditorPreferences.themeKey) private var themeID = EditorTheme.fallbackID
    @AppStorage(EditorPreferences.alwaysLightThemeKey) private var alwaysLightTheme = false
    @AppStorage(EditorPreferences.caretKey) private var caretUsesTextColor = false
    @AppStorage(EditorPreferences.appearanceKey) private var appearanceRaw = EditorAppearanceMode.system.rawValue
    @AppStorage(EditorPreferences.fontNameKey) private var fontName = ""
    @AppStorage(EditorPreferences.fontSizeKey) private var fontSize = EditorPreferences.defaultFontSize
    @AppStorage(EditorPreferences.lineHeightKey) private var lineHeight = EditorPreferences.defaultLineHeight
    @AppStorage(EditorPreferences.paragraphSpacingKey) private var paragraphSpacing = 0.0
    @AppStorage(EditorPreferences.firstLineIndentKey) private var firstLineIndent = 0.0
    @AppStorage(EditorPreferences.lineWidthKey) private var lineWidth = EditorPreferences.defaultLineWidth
    @AppStorage(EditorPreferences.showsCounterKey) private var showsCounter = true
    @AppStorage(EditorPreferences.showsMarkupBarKey) private var showsMarkupBar = true
    @AppStorage(EditorPreferences.paragraphNumbersKey) private var paragraphNumbers = false
    @AppStorage(EditorPreferences.focusKey) private var focusRaw = LibraryFocusHighlight.none.rawValue
    @AppStorage(EditorPreferences.fixedScrollingKey) private var scrollingRaw = LibraryFixedScrolling.off.rawValue
    @AppStorage(EditorPreferences.lastFixedScrollingKey) private var lastScrollingRaw = LibraryFixedScrolling.middle.rawValue
    @AppStorage(EditorPreferences.pageBackgroundKey) private var pageBackground = false
    @AppStorage(EditorPreferences.hidesToolbarKey) private var hidesToolbar = false
    @AppStorage(EditorPreferences.imagePreviewKey) private var imagePreview = true
    @AppStorage(EditorPreferences.imagePreviewLinesKey) private var imagePreviewLines = EditorPreferences.defaultImagePreviewLines
    @AppStorage(EditorPreferences.imagePreviewFullColorKey) private var imagePreviewFullColor = false
    @AppStorage(EditorPreferences.listPreviewLinesKey) private var listPreviewLines = EditorPreferences.defaultListPreviewLines
    @AppStorage(EditorPreferences.listShowsDatesKey) private var listShowsDates = false

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var visibilityBeforeHiding: NavigationSplitViewVisibility = .all
    @State private var statistics: LibraryStatisticsRequest?
    @State private var renamingGroup: LibraryGroup?
    @State private var selectionOutsideProject: LibrarySidebarItem?
    @State private var didPrepare = false
    @State private var showsDocumentHistory = false
    @State private var showsReviewNotes = false

    private var scrolling: LibraryFixedScrolling { LibraryFixedScrolling(rawValue: scrollingRaw) ?? .off }
    private var focusHighlight: LibraryFocusHighlight { LibraryFocusHighlight(rawValue: focusRaw) ?? .none }

    private var style: LibraryTextStyle {
        LibraryTextStyle(theme: EditorThemeStore.shared.theme(themeID),
                         isDark: EditorPreferences.usesDarkTheme(colorScheme: colorScheme, alwaysLight: alwaysLightTheme),
                         fontName: fontName, fontSize: CGFloat(fontSize), lineHeight: CGFloat(lineHeight),
                         paragraphSpacing: CGFloat(paragraphSpacing), firstLineIndent: CGFloat(firstLineIndent),
                         lineWidth: CGFloat(lineWidth), markup: LibraryMarkupStore.shared.active,
                         caretUsesTextColor: caretUsesTextColor,
                         imagePreviewLines: imagePreview ? EditorPreferences.clampedImagePreviewLines(imagePreviewLines) : 0)
    }

    private var options: LibraryEditorOptions {
        LibraryEditorOptions(scrolling: scrolling, focus: focusHighlight, paragraphNumbers: paragraphNumbers,
                             pageBackground: pageBackground, imagesInFullColor: imagePreviewFullColor)
    }

    var body: some View {
        if let problem = LibraryStore.openProblem {
            ContentUnavailableView {
                Label("文库没有打开", systemImage: "exclamationmark.triangle")
            } description: {
                Text("文库的数据文件读不出来，为了不覆盖它，文库这次没有打开。剧本不受影响。\n\(problem)")
            } actions: {
                Button("回到剧本") { onShowScreenplay() }
            }
            .frame(minWidth: 720, minHeight: 650)
        } else {
            workspace
        }
    }

    private var workspace: some View {
        columns
            .frame(minWidth: 720, minHeight: 650)
            .navigationTitle(windowTitle)
            .toolbar(removing: .title)
            .toolbarVisibility(model.hidesInterface || hidesToolbar ? .hidden : .automatic, for: .windowToolbar)
            .focusedSceneValue(\.libraryActions, libraryActions)
            .overlay(alignment: .top) { quickOpen }
            .modifier(LibraryWorkspaceSheets(model: model, statistics: $statistics, onGroupMade: select,
                                             onFilterMade: select, onKeyword: showKeyword))
            .sheet(isPresented: $showsDocumentHistory) {
                if let sheet = currentSheet {
                    LibraryDocumentHistoryView(sheet: sheet, editor: model.activeSession, model: model, context: context)
                }
            }
            .sheet(isPresented: $showsReviewNotes) {
                if let sheet = currentSheet {
                    WritingReviewNotesView(sheet: sheet, editor: model.activeSession, model: model, context: context)
                }
            }
            .sheet(item: $renamingGroup) { group in
                LibraryRenameForm(group: group) { title in
                    do {
                        model.publishAll()
                        guard try LibraryStore.rename(group, to: title, in: context) else { return false }
                        model.save(context)
                        return true
                    } catch {
                        model.errorMessage = "重命名失败：\(error.localizedDescription)"
                        return false
                    }
                }
            }
            .alert(eraseTitle, isPresented: eraseBinding, presenting: model.eraseRequest) { request in
                Button("取消", role: .cancel) { model.eraseRequest = nil }
                Button(isFilter(request) ? "删除" : "抹掉", role: .destructive) { erase(request) }
            } message: { request in
                Text(isFilter(request) ? "过滤器列出的文稿不受影响。" : "抹掉后不能恢复，也不能用 ⌘Z 撤销。")
            }
            .alert(mergeTitle, isPresented: mergeBinding, presenting: model.mergeRequest) { request in
                Button("取消", role: .cancel) { model.mergeRequest = nil }
                Button("合并") { merge(request) }
            } message: { _ in
                Text("合并后的文稿放在第一篇的位置；原来的文稿移到废纸篓，可以从那里恢复。")
            }
            .alert("文库", isPresented: Binding(get: { model.errorMessage != nil },
                                               set: { if !$0 { model.errorMessage = nil } })) {
                Button("好", role: .cancel) { model.errorMessage = nil }
            } message: {
                Text(model.errorMessage ?? "")
            }
            .task { prepare() }
            .onChange(of: screenplayProjects.map { "\($0.id)|\($0.title)" }) { _, _ in
                if LibraryStore.syncScreenplayRows(projects: screenplayProjects, in: context) { model.save(context) }
            }
            .onChange(of: model.sidebarSelection) { old, new in sidebarChanged(from: old, to: new) }
            .onChange(of: LibraryMarkupStore.shared.revision) { _, _ in
                // Another 标记 reads the same text differently: count again.
                model.flush(context)
                if LibraryStore.recountAll(in: context) { model.save(context) }
            }
            .onChange(of: model.layout.revision) { _, _ in model.saveLayout() }
            .onDisappear { model.flush(context) }
    }

    private var columns: some View {
        let byID = Dictionary(sheets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return NavigationSplitView(columnVisibility: $columnVisibility) {
            LibrarySidebar(model: model, groups: groups, sheets: sheets, actions: sidebarActions)
                .navigationSplitViewColumnWidth(min: 200, ideal: 236, max: 340)
        } content: {
            LibrarySheetList(model: model, groups: groups, sheets: sheets, actions: listActions)
                .navigationSplitViewColumnWidth(min: 240, ideal: 290, max: 440)
        } detail: {
            LibraryEditorArea(context: paneContext(byID))
                .toolbar { editorToolbar }
                .inspector(isPresented: inspectorBinding) {
                    // SwiftUI evaluates the inspector's content while it is hidden too.
                    Group {
                        if inspectorBinding.wrappedValue {
                            LibraryInspector(model: model, sheets: sheets, tab: inspectorTab, onOpenLink: openLink,
                                             onReveal: { reveal($0) })
                        }
                    }
                    .inspectorColumnWidth(min: 230, ideal: 270, max: 380)
                }
        }
    }

    private func paneContext(_ byID: [UUID: LibrarySheet]) -> LibraryPaneContext {
        LibraryPaneContext(model: model, sheetsByID: byID, style: style, options: options,
                           showsCounter: showsCounter, showsMarkupBar: showsMarkupBar,
                           attachments: attachmentSource, linkTitles: linkTitles, onOpenLink: openLink,
                           onOpenSheet: { id, placement in openSheet(id, placement: placement) },
                           onCommand: perform)
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var editorToolbar: some ToolbarContent {
        // Mirrors the screenplay's 文库 button; the 前往 menu no longer exists.
        ToolbarItem(placement: .navigation) {
            Button("回到剧本", systemImage: "film") { perform(.showScreenplay) }
                .labelStyle(.iconOnly)
                .help("回到剧本（⇧⌘L）")
                .accessibilityLabel("回到剧本")
        }
        ToolbarItem(placement: .navigation) {
            ControlGroup {
                Button("后退", systemImage: "chevron.left") { perform(.back) }
                    .disabled(!model.canGoBack)
                    .help("后退（⌘[）")
                    .accessibilityLabel("后退")
                Button("前进", systemImage: "chevron.right") { perform(.forward) }
                    .disabled(!model.canGoForward)
                    .help("前进（⌘]）")
                    .accessibilityLabel("前进")
            }
            .labelStyle(.iconOnly)
            .help("后退 ⌘[ · 前进 ⌘]")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("在独立窗口打开") {
                    guard let sheet = currentSheet else { return }
                    model.flush(context)
                    openWindow(id: "library-document", value: sheet.id)
                }
                .disabled(currentSheet == nil)
                Button("中文校对与批注") { showsReviewNotes = true }
                    .disabled(!canUseSheetTools)
            } label: { Label("写作工具", systemImage: "ellipsis.circle") }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .help("写作工具：独立窗口、中文校对与批注")
            .accessibilityLabel("写作工具")
            Button("正文历史", systemImage: "clock.arrow.circlepath") { showsDocumentHistory = true }
                .labelStyle(.iconOnly).disabled(!canUseSheetTools)
                .help("浏览正文历史、恢复整篇或选段")
                .accessibilityLabel("正文历史")
            Button("导出", systemImage: "square.and.arrow.up") { perform(.export) }
                .labelStyle(.iconOnly)
                .help("导出为 PDF、DOCX、ePub、HTML、Markdown 或纯文本（⇧⌘E）")
                .accessibilityLabel("导出")
                .disabled(exportTarget == nil)
            Button("查找", systemImage: "magnifyingglass") { perform(.find) }
                .labelStyle(.iconOnly)
                .help("在文稿中查找与替换（⌘F）")
                .accessibilityLabel("查找与替换")
                .disabled(currentSheet == nil || showsFilmForm)
            Button("操作面板", systemImage: "sidebar.right") { showsInspector.toggle() }
                .labelStyle(.iconOnly)
                .help("操作面板：概览、进度、大纲、附件、笔记与链接（⌥⌘0）")
                .accessibilityLabel("操作面板")
        }
    }

    private var inspectorBinding: Binding<Bool> {
        Binding(get: { showsInspector && !model.hidesInterface }, set: { showsInspector = $0 })
    }

    private var inspectorTabValue: LibraryInspectorTab { LibraryInspectorTab(rawValue: inspectorTabRaw) ?? .overview }

    private var inspectorTab: Binding<LibraryInspectorTab> {
        Binding(get: { inspectorTabValue }, set: { inspectorTabRaw = $0.rawValue })
    }

    private var windowTitle: String {
        if let sheet = currentSheet, !sheet.title.isEmpty { return sheet.title }
        return "文库"
    }

    // MARK: Quick open

    @ViewBuilder
    private var quickOpen: some View {
        if let mode = model.quickOpenMode {
            ZStack(alignment: .top) {
                Color.black.opacity(0.08)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { model.quickOpenMode = nil }
                LibraryQuickOpen(mode: mode, sheets: sheets, groups: groups, commands: paletteCommands,
                                 onOpenSheet: { sheet, placement in
                                     model.quickOpenMode = nil
                                     reveal(sheet, placement: placement).session.wantsFocus = true
                                 },
                                 onOpenGroup: { group in
                                     model.quickOpenMode = nil
                                     select(group)
                                 },
                                 onCommand: { command in
                                     model.quickOpenMode = nil
                                     perform(command)
                                 },
                                 onClose: { model.quickOpenMode = nil },
                                 onOpenMatch: { sheet, placement, location in
                                     model.quickOpenMode = nil
                                     reveal(sheet, placement: placement).session.reveal(location, in: sheet.id, flashes: true)
                                 })
                    .padding(.top, 70)
            }
        }
    }

    /// What the 命令面板 offers, in the order a writer reaches for them.
    private var paletteCommands: [LibraryCommand] {
        let layout = model.layout
        let chosen = chosenSheets
        var commands: [LibraryCommand] = [.newSheet, .newGroup, .newFilter, .newProject, .newScreenplay, .newTab,
                                          .quickOpen, .export]
        if currentSheet != nil {
            commands += [.print] + (showsFilmForm ? [] : [.find]) + [.sheetGoal, .favorite, .duplicate, .trash, .attachNote]
        }
        if canEdit {
            commands += [.attachImage, .split]
            let marks: [LibraryMarkup] = [.heading(1), .heading(2), .heading(3), .strong, .emphasis, .link,
                                          .highlight, .comment, .unorderedList, .orderedList, .task, .quote,
                                          .codeBlock, .divider, .table, .footnote, .clear]
            commands += marks.map { LibraryCommand.markup($0) }
        }
        if canGlue(chosen) { commands.append(.glue) }
        if chosen.contains(where: { $0.glueID != nil }) { commands.append(.unglue) }
        if canMerge(chosen) { commands.append(.merge) }
        commands += [.splitRight, .splitDown, .graph, .localGraph, .outlinePane]
        if layout.tabs.count > 1 { commands += [.closeTab, .nextTab, .previousTab] }
        commands += LibrarySecondEditor.allCases.map { .secondEditor($0) }
        commands.append(.typewriter)
        commands += LibraryFixedScrolling.allCases.map { .scrolling($0) }
        commands += LibraryFocusHighlight.allCases.map { .focus($0) }
        commands += [.paragraphNumbers, .pageBackground, .counter, .markupBar, .hideLibrary, .hideInterface,
                     .hideToolbar, .inspector]
        commands += LibraryInspectorTab.allCases.map { .inspectorTab($0) }
        commands += EditorThemeStore.shared.all.map { .theme($0.id) }
        commands.append(.manageThemes)
        commands += EditorAppearanceMode.allCases.map { .appearance($0) }
        commands.append(.alwaysLightTheme)
        commands += [.biggerText, .smallerText, .actualSize, .statistics, .keywords, .showScreenplay]
        return commands
    }

    // MARK: Menus

    private var libraryActions: LibraryActions {
        let layout = model.layout
        let chosen = chosenSheets
        return LibraryActions(
            hasSheet: currentSheet != nil, canEdit: canEdit,
            canGoBack: model.canGoBack, canGoForward: model.canGoForward,
            hasSelection: !model.sheetSelection.isEmpty,
            canGlue: canGlue(chosen), canUnglue: chosen.contains { $0.glueID != nil }, canMerge: canMerge(chosen),
            secondEditor: layout.secondEditor,
            showsSheets: editorTab != nil,
            hasSeveralTabs: layout.activeGroup.tabs.count > 1,
            scrolling: scrolling, focus: focusHighlight, paragraphNumbers: paragraphNumbers,
            pageBackground: pageBackground, showsCounter: showsCounter, showsMarkupBar: showsMarkupBar,
            listPreviewLines: listPreviewLines, listShowsDates: listShowsDates,
            hidesLibrary: hidesLibrary, hidesInterface: model.hidesInterface, hidesToolbar: hidesToolbar,
            showsInspector: showsInspector, inspectorTab: inspectorTabValue, theme: themeID,
            appearance: EditorAppearanceMode(rawValue: appearanceRaw) ?? .system,
            alwaysLightTheme: alwaysLightTheme, perform: perform)
    }

    private func perform(_ command: LibraryCommand) {
        let layout = model.layout
        switch command {
        case .newSheet: newSheet()
        case .newGroup: newGroup()
        case .newProject: model.groupForm = LibraryGroupFormRequest(kind: .newProject)
        case .newScreenplay: onNewScreenplay()
        case .newFilter: newFilter()
        case .quickOpen: model.quickOpenMode = .sheets
        case .commandPalette: model.quickOpenMode = .commands
        case .export:
            openExport(exportTarget)
        case .print: printDocument()
        case .markup(let markup):
            model.activeSession.apply(markup)
            model.activeSession.focus()
        case .find: model.activeSession.showFind()
        case .back: model.goBack(validating: isOpenable)
        case .forward: model.goForward(validating: isOpenable)
        case .secondEditor(let mode): layout.setSecondEditor(mode)
        case .newTab: layout.newTab()
        case .closeTab: closeTab()
        case .closeWindow: NSApp.keyWindow?.performClose(nil)
        case .nextTab: selectTab(offset: 1)
        case .previousTab: selectTab(offset: -1)
        case .splitRight: layout.split(layout.activeGroup, axis: .horizontal)
        case .splitDown: layout.split(layout.activeGroup, axis: .vertical)
        case .graph: openView(.graph)
        case .localGraph: openView(.localGraph)
        case .outlinePane: openView(.outline)
        case .typewriter: setScrolling(scrolling.isOn ? .off : lastScrolling)
        case .scrolling(let mode): setScrolling(mode)
        case .focus(let mode): focusRaw = mode.rawValue
        case .paragraphNumbers: paragraphNumbers.toggle()
        case .pageBackground: pageBackground.toggle()
        case .counter: showsCounter.toggle()
        case .markupBar: showsMarkupBar.toggle()
        case .listPreview(let lines): listPreviewLines = lines
        case .listDates: listShowsDates.toggle()
        case .hideLibrary: toggleLibrary()
        case .hideInterface: toggleHidesInterface()
        case .hideToolbar: hidesToolbar.toggle()
        case .inspector: showsInspector.toggle()
        case .inspectorTab(let tab):
            inspectorTabRaw = tab.rawValue
            showsInspector = true
        case .theme(let id): themeID = id
        case .manageThemes:
            settingsTabRaw = StudioSettingsTab.markup.rawValue
            openSettings()
        case .appearance(let mode):
            appearanceRaw = mode.rawValue
            EditorPreferences.applyAppearance(mode.rawValue)
        case .alwaysLightTheme: alwaysLightTheme.toggle()
        case .convertMarkup(let id):
            model.activeSession.convertMarkup(from: LibraryMarkupStore.shared.markup(id))
        case .biggerText: fontSize = min(36, fontSize + 1)
        case .smallerText: fontSize = max(10, fontSize - 1)
        case .actualSize: fontSize = EditorPreferences.defaultFontSize
        case .sheetGoal: showSheetGoal()
        case .statistics: showStatistics()
        case .keywords: model.showsKeywordManager = true
        case .favorite: toggleFavorite()
        case .duplicate: duplicateSelection()
        case .trash: trashSelection()
        case .glue: glueSelection()
        case .unglue: unglueSelection()
        case .merge: requestMerge()
        case .split: splitAtSelection()
        case .attachImage: attachImage()
        case .attachNote: attachNote()
        case .showScreenplay: onShowScreenplay()
        }
    }

    /// 正文历史 and 中文校对 work on the sheet in the editor.
    private var canUseSheetTools: Bool {
        model.activeTab.content.showsSheets && currentSheet.map { !LibraryStore.isInTrash($0) } == true && !showsFilmForm
    }

    // MARK: Lookups

    private func sheet(_ id: UUID?) -> LibrarySheet? {
        guard let id else { return nil }
        return sheets.first { $0.id == id }
    }

    private func group(_ id: UUID?) -> LibraryGroup? {
        guard let id else { return nil }
        return groups.first { $0.id == id }
    }

    /// The tab whose sheets the menus act on: the one in use, or the last
    /// one written in while a graph or the 大纲 is in front.
    private var editorTab: LibraryTab? { model.layout.editorTab }

    private var currentSheet: LibrarySheet? { sheet(model.activeSession.sheetID) }

    /// Marks, images and 分断 need the editor and a sheet out of the trash.
    private var canEdit: Bool {
        guard let sheet = currentSheet, !LibraryStore.isInTrash(sheet), !showsFilmForm else { return false }
        return editorTab != nil
    }

    /// A film shows as its 拉片 form: there is no text for marks, find,
    /// 正文历史 or 中文校对 to work on.
    private var showsFilmForm: Bool { currentSheet?.isFilmStudy == true }

    private func isOpenable(_ id: UUID) -> Bool {
        sheet(id).map { !LibraryStore.isInTrash($0) } ?? false
    }

    /// Sheets the list has chosen, with the sheets glued to them; else the
    /// sheets in the editor.
    private var chosenSheets: [LibrarySheet] {
        let chosen = sheets.filter { model.sheetSelection.contains($0.id) }
        if !chosen.isEmpty { return LibraryStore.expandingGlue(LibraryOrdering.sheets(chosen, by: .manual)) }
        return editorTab.map { $0.content.sheetIDs.compactMap(sheet) } ?? []
    }

    private func canGlue(_ chosen: [LibrarySheet]) -> Bool {
        guard chosen.count > 1, let home = chosen.first?.group else { return false }
        guard chosen.allSatisfy({ $0.group?.id == home.id && !LibraryStore.isInTrash($0) && !$0.isFilmStudy }) else { return false }
        let glue = chosen.first?.glueID
        return glue == nil || chosen.contains { $0.glueID != glue }
    }

    private func canMerge(_ chosen: [LibrarySheet]) -> Bool {
        chosen.filter { !LibraryStore.isInTrash($0) }.count > 1 && !chosen.contains { $0.isFilmStudy }
    }

    private var hidesLibrary: Bool { columnVisibility == .doubleColumn || columnVisibility == .detailOnly }

    private var lastScrolling: LibraryFixedScrolling {
        let last = LibraryFixedScrolling(rawValue: lastScrollingRaw) ?? .middle
        return last.isOn ? last : .middle
    }

    // MARK: Opening

    /// The list's choice, in the list's order: the sheets (with what is
    /// glued to them) in the tab in use, unless it shows them already.
    private func openChosen(_ ids: [UUID]) {
        let chosen = LibraryStore.expandingGlue(ids.compactMap(sheet))
        guard !chosen.isEmpty else { return }
        let wanted = chosen.map(\.id)
        let active = model.activeTab
        let shown = active.content == .empty || active.content.showsSheets ? active : (editorTab ?? active)
        if Set(shown.content.sheetIDs) == Set(wanted) { return }
        model.open(.sheets(wanted))
    }

    /// A sheet chosen in a graph, the 大纲 or dropped on a tab bar, shown
    /// where asked, with what is glued to it.
    private func openSheet(_ id: UUID, placement: LibraryOpenPlacement) {
        guard let found = sheet(id) else { return }
        let ids = LibraryStore.glued(with: found).map(\.id)
        let tab = model.open(.sheets(ids), placement: placement)
        if ids.first != id { tab.session.reveal(0, in: id) }
        model.chooseInList(tab.content)
    }

    /// Shows a sheet where it lives: its project opens, its group is chosen,
    /// and it is chosen in the list and opened where asked.
    @discardableResult
    private func reveal(_ sheet: LibrarySheet, placement: LibraryOpenPlacement = .current) -> LibraryTab {
        let ids = LibraryStore.glued(with: sheet).map(\.id)
        let tab = model.open(.sheets(ids), placement: placement)
        if ids.first != sheet.id { tab.session.reveal(0, in: sheet.id) }
        let groupItem = sheet.group.map { LibrarySidebarItem.destination(for: $0) }
        let projectID = sheet.group.map(\.root).flatMap { $0.kind == .project ? $0.id : nil }
        if model.openProjectID != projectID { model.openProjectID = projectID }
        if model.sidebarSelection != groupItem && !listShows(sheet) {
            model.revealOnSidebarChange = sheet.id
            model.sidebarSelection = groupItem ?? .allNotes
        } else {
            model.sheetSelection = Set(ids)
        }
        model.expand(toShow: sheet.group)
        return tab
    }

    /// The list as chosen already shows this sheet (全部 shows every note).
    private func listShows(_ sheet: LibrarySheet) -> Bool {
        switch model.sidebarSelection {
        case .allNotes:
            let root = sheet.group?.root.kind
            return root == .inbox || root == .notes
        case .favorites:
            return sheet.isFavorite && !LibraryStore.isInTrash(sheet)
        case .keyword(let keyword):
            return LibraryStore.sheet(sheet, has: keyword)
        case .group(let id):
            if let chosen = group(id), chosen.kind == .filter {
                return LibraryStore.sheets(matching: chosen, in: context).contains { $0.id == sheet.id }
            }
            var node = sheet.group
            while let current = node {
                if current.id == id { return true }
                node = current.parent
            }
            return false
        default:
            return false
        }
    }

    private func select(_ group: LibraryGroup?) {
        guard let group else { return }
        let projectID = group.root.kind == .project ? group.root.id : nil
        if model.openProjectID != projectID { model.openProjectID = projectID }
        model.expand(toShow: group.parent)
        model.sidebarSelection = .destination(for: group)
    }

    private func showKeyword(_ keyword: String) {
        model.showsKeywordManager = false
        model.openProjectID = nil
        model.sidebarSelection = .keyword(keyword)
    }

    private func sidebarChanged(from old: LibrarySidebarItem?, to new: LibrarySidebarItem?) {
        if case .screenplay(let projectID) = new {
            model.sidebarSelection = old
            model.flush(context)
            onOpenScreenplay(projectID)
            return
        }
        if case .group(let id) = new, let chosen = group(id), chosen.kind == .project, chosen.parent == nil,
           model.openProjectID != id {
            if model.openProjectID == nil, let old, old != new { selectionOutsideProject = old }
            model.openProjectID = id
        }
        model.sheetSelection = model.revealOnSidebarChange.map { [$0] } ?? []
        model.revealOnSidebarChange = nil
    }

    private func closeProject() {
        model.openProjectID = nil
        model.sidebarSelection = selectionOutsideProject ?? .allNotes
    }

    private func linkTitles(_ partial: String) -> [String] {
        let needle = partial.trimmingCharacters(in: .whitespaces).lowercased()
        var seen = Set<String>()
        let titles = sheets.lazy.filter { !LibraryStore.isInTrash($0) }.map(\.title)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        let matching = needle.isEmpty ? Array(titles) : titles.filter { $0.lowercased().contains(needle) }
        return matching.sorted { lhs, rhs in
            let left = lhs.lowercased().hasPrefix(needle), right = rhs.lowercased().hasPrefix(needle)
            if left != right { return left }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        .prefix(30).map { $0 }
    }

    /// ⌘-click: a `[[标题]]` opens that sheet, or makes it beside this one
    /// when there is none yet; an attachment opens in its app, an address in
    /// the browser; a #标签 lists its sheets.
    private func openLink(_ target: LibraryLinkTarget) {
        switch target {
        case .sheet(let raw):
            let link = LibraryDocumentLink(raw)
            if raw.lowercased().hasPrefix("storymentor:"), link.reference == nil {
                model.errorMessage = "文稿引用地址不完整或无效，请重新复制固定链接。"
                return
            }
            if let reference = link.reference, reference.kind != .librarySheet {
                openDocumentReference(reference)
                return
            }
            let origin = currentSheet
            // Publish the current editor before resolving renamed titles or heading anchors.
            do { try LibraryEditorSync.publishOpenEditors() }
            catch { model.errorMessage = "无法读取链接对应的最新正文：\(error.localizedDescription)"; return }
            let candidates = LibraryStore.linkCandidates(raw, near: origin, among: sheets)
            if candidates.count > 1 {
                chooseLinkedSheet(candidates, link: link)
            } else if let found = candidates.first {
                revealLinkedSheet(found, link: link)
            } else if link.reference != nil || link.title.isEmpty {
                model.errorMessage = "链接指向的文稿已经不在文库中。"
            } else {
                let home = origin?.group.flatMap { LibraryStore.isInTrash($0) ? nil : $0 } ?? LibraryStore.inbox(in: context)
                let made = LibraryStore.createSheet(in: home, text: "# \(link.title)\n\n",
                                                   after: origin?.group?.id == home.id ? origin : nil, in: context)
                model.save(context)
                reveal(made).session.wantsFocus = true
            }
        case .address(let address):
            if let reference = UnifiedDocumentReference(url: address) {
                if reference.kind == .librarySheet { openLink(.sheet(address)) }
                else { openDocumentReference(reference) }
            } else if address.lowercased().hasPrefix("storymentor:") {
                model.errorMessage = "文稿引用地址不完整或无效，请重新复制固定链接。"
            } else if let attachment = LibraryStore.attachment(at: address, in: context) {
                do {
                    try LibraryStore.open(attachment)
                } catch {
                    model.errorMessage = "没能打开附件：\(error.localizedDescription)"
                }
            } else if let url = URL(string: address), url.scheme != nil {
                NSWorkspace.shared.open(url)
            } else {
                let relative = LibraryDocumentLink(address)
                if (relative.title.isEmpty && relative.anchor != nil)
                    || !LibraryStore.linkCandidates(address, near: currentSheet, among: sheets).isEmpty {
                    openLink(.sheet(address))
                }
            }
        case .tag(let name):
            model.openProjectID = nil
            model.sidebarSelection = .keyword(name)
        }
    }

    private func revealLinkedSheet(_ sheet: LibrarySheet, link: LibraryDocumentLink) {
        guard !sheet.isDeleted, !LibraryStore.isInTrash(sheet) else {
            model.errorMessage = "链接指向的文稿已删除或移入废纸篓。"
            return
        }
        let tab = reveal(sheet)
        if let anchor = link.anchor, !anchor.isEmpty {
            guard let location = LibraryDocumentLink.location(of: anchor, in: sheet.text) else {
                model.errorMessage = "已打开“\(sheet.title)”，但找不到小节或段落“\(anchor)”。原文没有改变。"
                return
            }
            tab.session.reveal(location, in: sheet.id, flashes: true)
        } else { tab.session.wantsFocus = true }
    }

    private func chooseLinkedSheet(_ candidates: [LibrarySheet], link: LibraryDocumentLink) {
        guard let window = NSApp.keyWindow else { return }
        let chooser = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 420, height: 28), pullsDown: false)
        for sheet in candidates {
            chooser.addItem(withTitle: (UnifiedDocumentCatalog.groupPath(sheet.group) + [sheet.title]).joined(separator: " › ")
                            + " · " + sheet.id.uuidString.prefix(8))
        }
        let alert = NSAlert()
        alert.messageText = "选择链接目标"
        alert.informativeText = "有多个文稿符合“\(link.title)”。可在快速打开的文稿右键菜单中复制固定链接，避免重名。"
        alert.accessoryView = chooser
        alert.addButton(withTitle: "打开")
        alert.addButton(withTitle: "取消")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn, candidates.indices.contains(chooser.indexOfSelectedItem) else { return }
            revealLinkedSheet(candidates[chooser.indexOfSelectedItem], link: link)
        }
    }

    private func openDocumentReference(_ reference: UnifiedDocumentReference) {
        guard let project = screenplayProjects.first(where: {
            if let owner = reference.projectID { return $0.id == owner }
            return $0.id == reference.documentID || $0.episodes.contains { $0.id == reference.documentID }
        }) else {
            model.errorMessage = "链接指向的剧本或资料项目已经不在工作区中。"
            return
        }
        if reference.kind == .screenplayEpisode || reference.kind == .screenplayScene {
            let hasEpisode = project.episodes.contains { $0.id == reference.documentID }
            let isLegacyDocument = project.episodes.isEmpty && reference.documentID == project.id
            guard hasEpisode || isLegacyDocument else {
                UnifiedDocumentNavigation.shared.finish(reference)
                model.errorMessage = "链接指向的分集已经删除或不再属于这个项目，未打开其他分集。"
                return
            }
        }
        do {
            model.flush(context)
            try LibraryStore.save(context)
            if reference.kind == .screenplayEpisode || reference.kind == .screenplayScene,
               project.episodes.contains(where: { $0.id == reference.documentID }) {
                _ = try StoryEpisodeStore.activate(episodeID: reference.documentID, project: project, in: context)
            }
            UnifiedDocumentNavigation.shared.request(reference)
            onOpenScreenplay(project.id)
        } catch { model.errorMessage = "打开引用失败：\(error.localizedDescription)" }
    }

    // MARK: Tabs and panes

    private func selectTab(offset: Int) {
        let layout = model.layout
        layout.selectTab(offset: offset)
        let tab = layout.activeTab
        tab.session.wantsFocus = true
        tab.session.focus()
        model.chooseInList(tab.content)
    }

    /// ⌘W closes the tab; with nothing left open, the window.
    private func closeTab() {
        let layout = model.layout
        let tab = layout.activeTab
        if layout.tabs.count == 1, tab.content == .empty {
            NSApp.keyWindow?.performClose(nil)
            return
        }
        layout.close(tab)
        let next = layout.activeTab.content
        if next.showsSheets {
            model.chooseInList(next)
        } else if next == .empty, !model.sheetSelection.isEmpty {
            model.sheetSelection = []
        }
    }

    /// 关系图 opens in a tab of its own; 局部关系图 and the 大纲 beside the
    /// editor they follow. One that is open already comes to the front.
    private func openView(_ content: LibraryTabContent) {
        let layout = model.layout
        if let open = layout.tabs.first(where: { $0.content == content }) {
            layout.activate(open)
        } else if layout.activeTab.content == .empty {
            model.open(content)
        } else {
            model.open(content, placement: content.followsEditor ? .split(.horizontal) : .newTab)
        }
    }

    private func setScrolling(_ mode: LibraryFixedScrolling) {
        scrollingRaw = mode.rawValue
        if mode.isOn { lastScrollingRaw = mode.rawValue }
    }

    /// 隐藏文库: the groups' column goes; the list and the editor stay.
    private func toggleLibrary() {
        if model.hidesInterface { toggleHidesInterface() }
        withAnimation { columnVisibility = hidesLibrary ? .all : .doubleColumn }
    }

    private func toggleHidesInterface() {
        if model.hidesInterface {
            columnVisibility = visibilityBeforeHiding
            model.hidesInterface = false
        } else {
            visibilityBeforeHiding = columnVisibility
            columnVisibility = .detailOnly
            model.hidesInterface = true
        }
        model.activeSession.focus()
    }

    // MARK: Making things

    /// Where ⌘N writes: beside the chosen sheet, else in the chosen group,
    /// else in 收件箱.
    private func newSheet(in target: LibraryGroup? = nil) {
        var group = target
        var after: LibrarySheet?
        if group == nil, model.sheetSelection.count == 1, let chosen = sheet(model.sheetSelection.first),
           let home = chosen.group, !LibraryStore.isInTrash(home), home.kind != .screenplay {
            group = home
            after = LibraryStore.glued(with: chosen).last ?? chosen
        }
        if group == nil, case .group(let id) = model.sidebarSelection, let chosen = self.group(id),
           !LibraryStore.isInTrash(chosen), chosen.kind != .screenplay {
            group = chosen.kind == .filter ? chosen.parent : chosen
        }
        let home = group ?? LibraryStore.inbox(in: context)
        let made = LibraryStore.createSheet(in: home, after: after, isMaterial: false, in: context)
        switch model.sidebarSelection {
        case .keyword(let keyword): made.keywords = [keyword]
        case .favorites: made.isFavorite = true
        case .trash: model.sidebarSelection = .destination(for: home)
        default: break
        }
        // A film made from the sidebar's 拉片 row is listed with the other films.
        if home.root.kind == .filmStudy, !listShows(made) {
            if model.openProjectID != nil { model.openProjectID = nil }
            model.revealOnSidebarChange = made.id
            model.sidebarSelection = .destination(for: home)
        }
        model.save(context)
        let tab = model.open(.sheets([made.id]))
        tab.session.wantsFocus = true
        model.sheetSelection = [made.id]
        tab.session.focus()
    }

    /// ⇧⌘N: a group inside the chosen one (in a project), else a new notes group.
    private func newGroup() {
        if let projectID = model.openProjectID {
            var parent = projectID
            var material = false
            if case .group(let id) = model.sidebarSelection, let chosen = group(id), chosen.root.id == projectID,
               chosen.kind != .filter {
                parent = chosen.id
                material = chosen.isWithinMaterial
            }
            model.groupForm = LibraryGroupFormRequest(kind: .newGroup(parent: parent, isMaterial: material))
        } else {
            model.groupForm = LibraryGroupFormRequest(kind: .newGroup(parent: nil, isMaterial: false))
        }
    }

    /// 新建过滤器…: inside the chosen group (it then searches only there),
    /// else at the top of 笔记, searching the whole 文库.
    private func newFilter() {
        var parent: UUID?
        if case .group(let id) = model.sidebarSelection, let chosen = group(id), !LibraryStore.isInTrash(chosen) {
            switch chosen.kind {
            case .filter: parent = chosen.parent?.id
            case .inbox, .screenplay: parent = nil
            default: parent = chosen.id
            }
        }
        model.filterForm = LibraryFilterFormRequest(kind: .new(parent: parent))
    }

    // MARK: Sheets

    private func toggleFavorite() {
        let chosen = chosenSheets
        guard !chosen.isEmpty else { return }
        let value = !chosen.allSatisfy(\.isFavorite)
        chosen.forEach { $0.isFavorite = value }
        model.save(context)
    }

    private func duplicateSelection() {
        var copies: [UUID] = []
        model.publishAll()
        for item in chosenSheets where !LibraryStore.isInTrash(item) {
            if let copy = LibraryStore.duplicate(item, in: context) { copies.append(copy.id) }
        }
        guard !copies.isEmpty else { return }
        model.save(context)
        model.sheetSelection = Set(copies)
    }

    private func trashSelection() {
        let chosen = chosenSheets
        guard !chosen.isEmpty else { return }
        if chosen.allSatisfy(LibraryStore.isInTrash) {
            model.eraseRequest = .sheets(chosen.map(\.id))
            return
        }
        // Editors write what they hold before the sheets leave.
        model.publishAll()
        LibraryStore.trash(chosen)
        model.forget(Set(chosen.map(\.id)))
        model.save(context)
    }

    /// 接合文稿 (⌘J): the chosen sheets read as one, in the list and the editor.
    private func glueSelection() {
        let chosen = chosenSheets
        guard canGlue(chosen) else { return }
        model.publishAll()
        guard LibraryStore.glue(chosen) else { return }
        model.save(context)
        let ids = LibraryStore.expandingGlue(chosen).map(\.id)
        model.open(.sheets(ids))
        model.sheetSelection = Set(ids)
    }

    private func unglueSelection() {
        let glued = chosenSheets.filter { $0.glueID != nil }
        guard !glued.isEmpty else { return }
        LibraryStore.unglue(glued)
        model.save(context)
    }

    private func requestMerge() {
        let chosen = chosenSheets.filter { !LibraryStore.isInTrash($0) }
        guard chosen.count > 1 else { return }
        model.mergeRequest = LibraryMergeRequest(sheetIDs: chosen.map(\.id))
    }

    private var mergeTitle: String {
        "把这 \(model.mergeRequest?.sheetIDs.count ?? 0) 篇文稿合并为一篇？"
    }

    private var mergeBinding: Binding<Bool> {
        Binding(get: { model.mergeRequest != nil }, set: { if !$0 { model.mergeRequest = nil } })
    }

    /// 合并文稿: one new sheet where the first stood; the others go to the trash.
    private func merge(_ request: LibraryMergeRequest) {
        model.mergeRequest = nil
        let chosen = request.sheetIDs.compactMap(sheet)
        guard chosen.count > 1 else { return }
        model.publishAll()
        guard let merged = LibraryStore.merge(chosen, in: context) else { return }
        model.forget(Set(chosen.map(\.id)))
        model.save(context)
        model.open(.sheets([merged.id]))
        model.sheetSelection = [merged.id]
    }

    /// 选择时分断: the text from the caret on, or the selection, becomes a
    /// sheet of its own; the tab shows the pieces where the sheet was.
    private func splitAtSelection() {
        guard let tab = editorTab else { return }
        let session = tab.session
        guard let place = session.selectionInSheet(), let sheet = sheet(place.sheetID),
              !LibraryStore.isInTrash(sheet) else { return }
        session.publishNow(force: true)
        let made = LibraryStore.split(sheet, at: place.range, in: context)
        guard !made.isEmpty else {
            NSSound.beep()
            return
        }
        model.push(sheet.text, to: sheet.id)
        model.save(context)
        var ids = tab.content.sheetIDs
        if let index = ids.firstIndex(of: sheet.id) {
            ids.insert(contentsOf: made.map(\.id), at: index + 1)
        } else {
            ids = [sheet.id] + made.map(\.id)
        }
        model.layout.activate(tab)
        model.open(.sheets(ids))
        model.sheetSelection = Set(ids)
        if let first = made.first { tab.session.reveal(0, in: first.id) }
    }

    /// 附加图片…: the images go with the sheet, and in at the caret.
    private func attachImage() {
        guard canEdit, let sheet = currentSheet else { return }
        let session = model.activeSession
        let urls = LibraryAttachmentPanel.chooseFiles(imagesOnly: true)
        guard !urls.isEmpty else { return }
        var lines: [String] = []
        var problems: [String] = []
        for url in urls {
            do {
                lines.append(LibraryStore.markdown(for: try LibraryStore.attach(fileAt: url, to: sheet, in: context)))
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        if !lines.isEmpty {
            session.insert(lines.joined(separator: "\n"), action: "附加图片")
            session.focus()
            model.scheduleSave(context)
        }
        if !problems.isEmpty { model.errorMessage = problems.joined(separator: "\n") }
    }

    /// 附加笔记…: the 操作面板's 笔记, with a new note open.
    private func attachNote() {
        guard currentSheet != nil else { return }
        inspectorTabRaw = LibraryInspectorTab.notes.rawValue
        showsInspector = true
        model.noteRequest = UUID()
    }

    /// The goal's popover hangs from the counter; it shows while the popover does.
    private func showSheetGoal() {
        guard currentSheet != nil else { return }
        if showsCounter {
            model.showsSheetGoal = true
        } else {
            showsCounter = true
            Task { @MainActor in model.showsSheetGoal = true }
        }
    }

    private var attachmentSource: LibraryAttachmentSource {
        LibraryAttachmentSource(
            imageData: { address in LibraryStore.imageData(at: address, in: context) },
            importItems: { pasteboard, sheetID in importItems(pasteboard, into: sheetID) },
            linkToSheet: { id in
                guard let found = sheet(id), !found.title.isEmpty else { return nil }
                return "[[\(found.title)]]"
            })
    }

    /// Pasted or dropped files and pictures, kept with the sheet.
    private func importItems(_ pasteboard: NSPasteboard, into sheetID: UUID) -> String? {
        guard let target = sheet(sheetID), !LibraryStore.isInTrash(target) else { return nil }
        let result = LibraryStore.importItems(from: pasteboard, to: target, in: context)
        if result.markdown != nil { model.scheduleSave(context) }
        if !result.problems.isEmpty {
            model.errorMessage = result.problems.joined(separator: "\n")
            return result.markdown ?? ""
        }
        return result.markdown
    }

    // MARK: Erasing

    private func isFilter(_ request: LibraryEraseRequest) -> Bool {
        if case .group(let id) = request { return group(id)?.kind == .filter }
        return false
    }

    private var eraseTitle: String {
        switch model.eraseRequest {
        case .sheets(let ids): ids.count == 1 ? "抹掉这篇文稿？" : "抹掉这 \(ids.count) 篇文稿？"
        case .group(let id): group(id)?.kind == .filter ? "删除这个过滤器？" : "抹掉这个组和其中的文稿？"
        case .emptyTrash: "清空废纸篓？"
        case nil: ""
        }
    }

    private var eraseBinding: Binding<Bool> {
        Binding(get: { model.eraseRequest != nil }, set: { if !$0 { model.eraseRequest = nil } })
    }

    private func erase(_ request: LibraryEraseRequest) {
        model.eraseRequest = nil
        switch request {
        case .sheets(let ids):
            let targets = sheets.filter { ids.contains($0.id) }
            model.forget(Set(ids))
            LibraryStore.erase(targets, in: context)
        case .group(let id):
            guard let target = group(id) else { return }
            model.forget(Set(target.subtree.flatMap(\.sheets).map(\.id)))
            if model.openProjectID == id { model.openProjectID = nil }
            if model.sidebarSelection == .group(id) { model.sidebarSelection = .allNotes }
            LibraryStore.erase(target, in: context)
        case .emptyTrash:
            let contents = LibraryStore.trashContents(in: context)
            let ids = contents.sheets.map(\.id) + contents.groups.flatMap { $0.subtree.flatMap(\.sheets) }.map(\.id)
            model.forget(Set(ids))
            LibraryStore.emptyTrash(in: context)
        }
        model.save(context)
    }

    // MARK: Export and print

    private var exportTarget: LibraryExportTarget? {
        let chosen = chosenSheets
        if chosen.count > 1 { return .sheets(chosen.map(\.id)) }
        if let sheet = currentSheet {
            let shown = editorTab?.content.sheetIDs ?? []
            return .sheets(shown.count > 1 ? shown : [sheet.id])
        }
        if let only = chosen.first { return .sheets([only.id]) }
        if case .group(let id) = model.sidebarSelection { return .group(id) }
        return nil
    }

    /// 导出…: what the editor or the list shows, in the 导出 window.
    private func openExport(_ target: LibraryExportTarget?) {
        guard let target else { return }
        model.publishAll()
        model.save(context)
        LibraryExportCenter.shared.show(target)
        openWindow(id: LibraryExportView.windowID)
    }

    /// 打印…: pages in the PDF/DOCX style and paper 导出 last used.
    private func printDocument() {
        model.publishAll()
        let (style, paper) = LibraryExportSettings.pages()
        guard let target = exportTarget, let document = LibraryExport.document(for: target, in: context),
              let pdf = PDFDocument(data: LibraryExport.pdf(document, style: style, paper: paper).data) else { return }
        let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo.shared
        info.jobDisposition = .spool
        guard let operation = pdf.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: false) else { return }
        operation.jobTitle = document.title
        if let window = NSApp.keyWindow {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    // MARK: Statistics

    private func showStatistics() {
        let chosen = sheets.filter { model.sheetSelection.contains($0.id) }
        if chosen.count > 1 {
            statistics = LibraryStatisticsRequest(title: "\(chosen.count) 篇文稿", sheetIDs: chosen.map(\.id))
        } else if case .group(let id) = model.sidebarSelection, let chosenGroup = group(id) {
            let ids = chosenGroup.kind == .filter
                ? LibraryStore.sheets(matching: chosenGroup, in: context).map(\.id)
                : chosenGroup.manuscriptSheets.map(\.id)
            statistics = LibraryStatisticsRequest(title: chosenGroup.title, sheetIDs: ids)
        } else if let sheet = currentSheet {
            statistics = LibraryStatisticsRequest(title: sheet.title.isEmpty ? "空白文稿" : sheet.title,
                                                  sheetIDs: [sheet.id])
        }
    }

    // MARK: Start

    private func prepare() {
        model.configureClosePreflight(context)
        guard !didPrepare else { return }
        didPrepare = true
        EditorPreferences.migrateTypewriter()
        LibraryStore.syncScreenplayRows(projects: screenplayProjects, in: context)
        LibraryStore.filmStudies(in: context)
        if let id = model.openProjectID, LibraryStore.group(id, in: context)?.kind != .project {
            model.openProjectID = nil
        }
        switch model.sidebarSelection {
        case .group(let id):
            model.sidebarSelection = LibraryStore.group(id, in: context).map { .destination(for: $0) } ?? .allNotes
        case nil:
            model.sidebarSelection = .allNotes
        default:
            break
        }
        model.dropMissingSheets { LibraryStore.sheet($0, in: context) != nil }
        if model.sheetSelection.isEmpty { model.chooseInList(model.activeTab.content) }
        model.save(context)
    }

    // MARK: Actions for the columns

    private var sidebarActions: LibrarySidebar.Actions {
        LibrarySidebar.Actions(
            newSheet: { newSheet(in: $0) },
            newGroup: { parent, material in
                model.groupForm = LibraryGroupFormRequest(kind: .newGroup(parent: parent?.id, isMaterial: material))
            },
            newFilter: { parent in model.filterForm = LibraryFilterFormRequest(kind: .new(parent: parent?.id)) },
            newProject: { model.groupForm = LibraryGroupFormRequest(kind: .newProject) },
            newScreenplay: onNewScreenplay,
            edit: { group in
                if group.kind == .filter {
                    model.filterForm = LibraryFilterFormRequest(kind: .edit(group.id))
                } else {
                    model.groupForm = LibraryGroupFormRequest(kind: .edit(group.id))
                }
            },
            rename: { renamingGroup = $0 },
            export: { openExport(.group($0.id)) },
            statistics: { group in
                let ids = group.kind == .filter
                    ? LibraryStore.sheets(matching: group, in: context).map(\.id) : group.manuscriptSheets.map(\.id)
                statistics = LibraryStatisticsRequest(title: group.title, sheetIDs: ids)
            },
            closeProject: closeProject,
            openScreenplay: { id in
                model.flush(context)
                onOpenScreenplay(id)
            },
            deleteScreenplay: onDeleteScreenplay,
            showKeywords: { model.showsKeywordManager = true },
            afterChange: { forgotten in
                if !forgotten.isEmpty { model.forget(forgotten) }
                model.save(context)
            },
            erase: { model.eraseRequest = $0 })
    }

    private var listActions: LibrarySheetList.Actions {
        LibrarySheetList.Actions(
            newSheet: { newSheet() },
            open: openChosen,
            openIn: { id, placement in openSheet(id, placement: placement) },
            trash: trashSelection,
            duplicate: duplicateSelection,
            favorite: toggleFavorite,
            glue: glueSelection,
            unglue: unglueSelection,
            merge: requestMerge,
            export: { openExport(.sheets($0)) },
            statistics: { ids in
                statistics = LibraryStatisticsRequest(title: ids.count == 1 ? (sheet(ids.first)?.title ?? "文稿")
                                                      : "\(ids.count) 篇文稿", sheetIDs: ids)
            },
            afterChange: { forgotten in
                if !forgotten.isEmpty { model.forget(forgotten) }
                model.save(context)
            },
            erase: { model.eraseRequest = $0 })
    }
}

/// The 文库's forms and panels, kept apart so the window's modifiers stay
/// few enough for the compiler.
private struct LibraryWorkspaceSheets: ViewModifier {
    @Environment(\.modelContext) private var context
    @Bindable var model: LibraryWorkspaceModel
    @Binding var statistics: LibraryStatisticsRequest?
    let onGroupMade: (LibraryGroup?) -> Void
    let onFilterMade: (LibraryGroup?) -> Void
    let onKeyword: (String) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: $model.groupForm) { request in
                LibraryGroupForm(request: request) { group in
                    model.save(context)
                    onGroupMade(group)
                }
            }
            .sheet(item: $model.filterForm) { request in
                LibraryFilterForm(request: request) { filter in
                    model.save(context)
                    onFilterMade(filter)
                }
            }
            .sheet(item: $statistics) { request in
                LibraryStatisticsView(request: request)
            }
            .sheet(isPresented: $model.showsKeywordManager) {
                LibraryKeywordManager(onShow: onKeyword)
            }
    }
}
