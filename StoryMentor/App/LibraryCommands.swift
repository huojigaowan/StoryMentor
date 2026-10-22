import SwiftUI

/// What the 文库 does from its menus, toolbars and 命令面板.
enum LibraryCommand: Hashable {
    case newSheet, newGroup, newProject, newScreenplay, newFilter
    case quickOpen, commandPalette
    case export, print
    case markup(LibraryMarkup)
    case find
    case back, forward
    case secondEditor(LibrarySecondEditor)
    case newTab, closeTab, closeWindow, nextTab, previousTab
    case splitRight, splitDown
    case graph, localGraph, outlinePane
    case typewriter
    case scrolling(LibraryFixedScrolling)
    case focus(LibraryFocusHighlight)
    case paragraphNumbers, pageBackground, counter, markupBar
    case listPreview(Int), listDates
    case hideLibrary, hideInterface, hideToolbar
    case inspector
    case inspectorTab(LibraryInspectorTab)
    case theme(String), manageThemes
    case appearance(EditorAppearanceMode)
    case alwaysLightTheme
    case convertMarkup(from: String)
    case biggerText, smallerText, actualSize
    case sheetGoal
    case statistics
    case keywords
    case favorite
    case duplicate
    case trash
    case glue, unglue, merge, split
    case attachImage, attachNote
    case showScreenplay

    var title: String {
        switch self {
        case .newSheet: "新建文稿"
        case .newGroup: "新建文件夹"
        case .newProject: "新建小说项目…"
        case .newScreenplay: "新建剧本项目…"
        case .newFilter: "新建过滤器…"
        case .quickOpen: "快速打开…"
        case .commandPalette: "命令面板…"
        case .export: "导出…"
        case .print: "打印…"
        case .markup(let markup): markup.title
        case .find: "查找…"
        case .back: "后退"
        case .forward: "前进"
        case .secondEditor(let mode): mode == .off ? "关闭第二编辑器" : "第二编辑器：\(mode.title)"
        case .newTab: "新建标签页"
        case .closeTab: "关闭标签页"
        case .closeWindow: "关闭窗口"
        case .nextTab: "下一个标签页"
        case .previousTab: "上一个标签页"
        case .splitRight: "左右分屏"
        case .splitDown: "上下分屏"
        case .graph: "打开关系图"
        case .localGraph: "打开局部关系图"
        case .outlinePane: "在标签页中打开大纲"
        case .typewriter: "打字机模式"
        case .scrolling(let mode): "固定滚动：\(mode.title)"
        case .focus(let mode): "突出显示：\(mode.title)"
        case .paragraphNumbers: "显示或隐藏段落号"
        case .pageBackground: "显示或隐藏页面背景"
        case .counter: "显示或隐藏计数器"
        case .markupBar: "显示或隐藏标记栏"
        case .listPreview(let lines): "文稿列表预览：\(lines) 行"
        case .listDates: "文稿列表：显示或隐藏日期"
        case .hideLibrary: "显示或隐藏文库"
        case .hideInterface: "隐藏界面"
        case .hideToolbar: "显示或隐藏工具栏"
        case .inspector: "操作面板"
        case .inspectorTab(let tab): "操作面板：\(tab.title)"
        case .theme(let id): "主题：\(EditorThemeStore.shared.theme(id).title)"
        case .manageThemes: "管理主题…"
        case .appearance(let mode): "外观：\(mode.title)"
        case .alwaysLightTheme: "总是使用浅色主题"
        case .convertMarkup(let id): "转换标记：从 \(LibraryMarkupStore.shared.markup(id).title)"
        case .biggerText: "放大"
        case .smallerText: "缩小"
        case .actualSize: "默认大小"
        case .sheetGoal: "文稿目标…"
        case .statistics: "统计…"
        case .keywords: "关键字…"
        case .favorite: "加入或移出最爱"
        case .duplicate: "复制文稿"
        case .trash: "移到废纸篓"
        case .glue: "接合文稿"
        case .unglue: "取消接合"
        case .merge: "合并文稿…"
        case .split: "选择时分断"
        case .attachImage: "附加图片…"
        case .attachNote: "附加笔记…"
        case .showScreenplay: "回到剧本"
        }
    }

    var symbol: String {
        switch self {
        case .newSheet: "square.and.pencil"
        case .newGroup: "folder.badge.plus"
        case .newProject: "book.closed"
        case .newScreenplay: "film"
        case .newFilter: "line.3.horizontal.decrease.circle"
        case .quickOpen: "magnifyingglass"
        case .commandPalette: "command"
        case .export: "square.and.arrow.up"
        case .print: "printer"
        case .markup: "number"
        case .find: "text.magnifyingglass"
        case .back: "chevron.left"
        case .forward: "chevron.right"
        case .secondEditor: "rectangle.split.2x1"
        case .newTab: "plus.square.on.square"
        case .closeTab: "xmark.square"
        case .closeWindow: "xmark.rectangle"
        case .nextTab: "arrow.right.square"
        case .previousTab: "arrow.left.square"
        case .splitRight: "rectangle.split.2x1"
        case .splitDown: "rectangle.split.1x2"
        case .graph: "point.3.connected.trianglepath.dotted"
        case .localGraph: "point.3.filled.connected.trianglepath.dotted"
        case .outlinePane: "list.bullet.indent"
        case .typewriter, .scrolling: "character.cursor.ibeam"
        case .focus: "highlighter"
        case .paragraphNumbers: "list.number"
        case .pageBackground: "doc.plaintext"
        case .counter: "textformat.123"
        case .markupBar: "rectangle.bottomthird.inset.filled"
        case .listPreview, .listDates: "list.bullet.rectangle"
        case .hideLibrary: "sidebar.left"
        case .hideInterface: "rectangle.dashed"
        case .hideToolbar: "menubar.rectangle"
        case .inspector, .inspectorTab: "sidebar.right"
        case .theme, .manageThemes, .appearance, .alwaysLightTheme: "paintpalette"
        case .convertMarkup: "arrow.triangle.2.circlepath"
        case .biggerText: "textformat.size.larger"
        case .smallerText: "textformat.size.smaller"
        case .actualSize: "textformat.size"
        case .sheetGoal: "target"
        case .statistics: "chart.bar"
        case .keywords: "tag"
        case .favorite: "heart"
        case .duplicate: "plus.square.on.square"
        case .trash: "trash"
        case .glue: "link"
        case .unglue: "personalhotspot.slash"
        case .merge: "arrow.triangle.merge"
        case .split: "scissors"
        case .attachImage: "photo.badge.plus"
        case .attachNote: "text.bubble"
        case .showScreenplay: "film"
        }
    }
}

/// The 文库 window's state and actions for the menus. Present only while
/// the 文库 is in front, so the screenplay's menus step aside.
struct LibraryActions {
    let hasSheet: Bool
    let canEdit: Bool
    let canGoBack: Bool
    let canGoForward: Bool
    let hasSelection: Bool
    let canGlue: Bool
    let canUnglue: Bool
    let canMerge: Bool
    let secondEditor: LibrarySecondEditor
    /// The tab in use shows sheets.
    let showsSheets: Bool
    let hasSeveralTabs: Bool
    let scrolling: LibraryFixedScrolling
    let focus: LibraryFocusHighlight
    let paragraphNumbers: Bool
    let pageBackground: Bool
    let showsCounter: Bool
    let showsMarkupBar: Bool
    let listPreviewLines: Int
    let listShowsDates: Bool
    let hidesLibrary: Bool
    let hidesInterface: Bool
    let hidesToolbar: Bool
    let showsInspector: Bool
    let inspectorTab: LibraryInspectorTab
    let theme: String
    let appearance: EditorAppearanceMode
    let alwaysLightTheme: Bool
    let perform: (LibraryCommand) -> Void
}

/// Moves the window between the screenplay workspace and the 文库.
struct StudioLocationActions {
    let inLibrary: Bool
    let showLibrary: () -> Void
    let showScreenplay: () -> Void
}

private struct LibraryActionsKey: FocusedValueKey {
    typealias Value = LibraryActions
}

private struct StudioLocationKey: FocusedValueKey {
    typealias Value = StudioLocationActions
}

extension FocusedValues {
    var libraryActions: LibraryActions? {
        get { self[LibraryActionsKey.self] }
        set { self[LibraryActionsKey.self] = newValue }
    }

    var studioLocation: StudioLocationActions? {
        get { self[StudioLocationKey.self] }
        set { self[StudioLocationKey.self] = newValue }
    }
}

/// Menu-only operations for the focused library window. Actions already
/// present on the page stay there; WritingKeyboardShortcuts retains their keys.
struct LibraryCommands: Commands {
    @FocusedValue(\.libraryActions) private var library

    var body: some Commands {
        if let library {
            CommandGroup(before: .windowList) {
                Button("下一个标签页") { library.perform(.nextTab) }
                    .keyboardShortcut(.tab, modifiers: .control)
                    .disabled(!library.hasSeveralTabs)
                Button("上一个标签页") { library.perform(.previousTab) }
                    .keyboardShortcut(.tab, modifiers: [.control, .shift])
                    .disabled(!library.hasSeveralTabs)
            }
            CommandGroup(replacing: .newItem) {
                Button("接合文稿") { library.perform(.glue) }
                    .keyboardShortcut("j", modifiers: .command)
                    .disabled(!library.canGlue)
                Button("取消接合") { library.perform(.unglue) }
                    .disabled(!library.canUnglue)
                Button("合并文稿…") { library.perform(.merge) }
                    .disabled(!library.canMerge)
            }
            CommandGroup(replacing: .saveItem) {}
            CommandGroup(replacing: .printItem) {
                Button("打印…") { library.perform(.print) }
                    .keyboardShortcut("p", modifiers: .command)
                    .disabled(!library.hasSheet)
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("选择时分断") { library.perform(.split) }
                    .disabled(!library.canEdit)
            }
            CommandMenu("标记") { markupMenu(library) }
            CommandGroup(before: .toolbar) { viewMenu(library) }
            // 用同一入口更新文库的持久化状态，避免系统另加一组工具栏开关。
            CommandGroup(replacing: .toolbar) {
                Button(library.hidesToolbar ? "显示工具栏" : "隐藏工具栏") {
                    library.perform(.hideToolbar)
                }
            }
        }
    }

    @ViewBuilder
    private func markupMenu(_ library: LibraryActions) -> some View {
        Group {
            markupButton(.raiseHeading, library)
            markupButton(.lowerHeading, library)
            Divider()
            Menu("转换标记") {
                ForEach(LibraryMarkupStore.shared.all.filter { $0.id != LibraryMarkupStore.shared.activeID }) { set in
                    Button("从“\(set.title)”转换为“\(LibraryMarkupStore.shared.active.title)”") {
                        library.perform(.convertMarkup(from: set.id))
                    }
                }
            }
        }
        .disabled(!library.canEdit)
    }

    @ViewBuilder
    private func markupButton(_ markup: LibraryMarkup, _ library: LibraryActions,
                              key: KeyEquivalent? = nil) -> some View {
        if let key {
            Button(markup.title) { library.perform(.markup(markup)) }
                .keyboardShortcut(key, modifiers: .command)
                .disabled(!markup.isAvailable)
        } else {
            Button(markup.title) { library.perform(.markup(markup)) }
                .disabled(!markup.isAvailable)
        }
    }

    private func toggle(_ title: String, _ isOn: Bool, _ command: LibraryCommand,
                        _ library: LibraryActions) -> Toggle<Text> {
        Toggle(title, isOn: Binding(get: { isOn }, set: { _ in library.perform(command) }))
    }

    @ViewBuilder
    private func viewMenu(_ library: LibraryActions) -> some View {
        Button(library.hidesLibrary ? "显示文库" : "隐藏文库") { library.perform(.hideLibrary) }
        Button(library.showsCounter ? "隐藏计数器" : "显示计数器") { library.perform(.counter) }
        Button(library.showsMarkupBar ? "隐藏标记栏" : "显示标记栏") { library.perform(.markupBar) }
        toggle("显示段落号", library.paragraphNumbers, .paragraphNumbers, library)
        Menu("文稿列表") {
            Section("预览") {
                ForEach(1...6, id: \.self) { lines in
                    Toggle("\(lines) 行", isOn: Binding(get: { library.listPreviewLines == lines },
                                                        set: { if $0 { library.perform(.listPreview(lines)) } }))
                }
            }
            Divider()
            toggle("显示日期", library.listShowsDates, .listDates, library)
        }
        Divider()
        Button("放大") { library.perform(.biggerText) }
            .keyboardShortcut("+", modifiers: .command)
        Button("缩小") { library.perform(.smallerText) }
            .keyboardShortcut("-", modifiers: .command)
        Button("默认大小") { library.perform(.actualSize) }
            .keyboardShortcut("0", modifiers: .command)
        Divider()
        Menu("突出显示") {
            ForEach(LibraryFocusHighlight.allCases) { mode in
                Toggle(mode.title, isOn: Binding(get: { library.focus == mode },
                                                 set: { if $0 { library.perform(.focus(mode)) } }))
            }
        }
        Menu("打字机模式") {
            toggle("启用", library.scrolling.isOn, .typewriter, library)
                .keyboardShortcut("t", modifiers: [.command, .option])
            Divider()
            ForEach(LibraryFixedScrolling.allCases.filter { $0 != .off }) { mode in
                Toggle(mode.title, isOn: Binding(get: { library.scrolling == mode },
                                                 set: { if $0 { library.perform(.scrolling(mode)) } }))
            }
        }
        Menu("外观") {
            ForEach(EditorAppearanceMode.allCases) { mode in
                Toggle(mode.title, isOn: Binding(get: { library.appearance == mode },
                                                 set: { if $0 { library.perform(.appearance(mode)) } }))
            }
            Divider()
            toggle("总是使用浅色主题", library.alwaysLightTheme, .alwaysLightTheme, library)
            toggle("显示页面背景", library.pageBackground, .pageBackground, library)
        }
        Menu("主题") {
            ForEach(EditorThemeStore.shared.all) { theme in
                Toggle(theme.title, isOn: Binding(get: { library.theme == theme.id },
                                                  set: { if $0 { library.perform(.theme(theme.id)) } }))
            }
            Divider()
            Button("管理主题…") { library.perform(.manageThemes) }
        }
        Divider()
        Button("局部关系图") { library.perform(.localGraph) }
        Button("在标签页中打开大纲") { library.perform(.outlinePane) }
        Divider()
        Toggle("隐藏界面", isOn: Binding(get: { library.hidesInterface }, set: { _ in library.perform(.hideInterface) }))
            .keyboardShortcut("f", modifiers: [.command, .shift])
        Divider()
        Button("关键字…") { library.perform(.keywords) }
        Divider()
    }
}
