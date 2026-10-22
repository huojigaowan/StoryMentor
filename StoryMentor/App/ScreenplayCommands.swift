import Foundation
import SwiftUI

struct ScreenplayDocumentReference: Identifiable, Hashable {
    let id: UUID
    let title: String
}

/// The screenplay paper owns no visible chrome. All document, element and
/// quiet-assistance operations enter through native macOS commands instead.
struct ScreenplayFocusedActions {
    let canEdit: Bool
    let canPolishSelection: Bool
    let canFormatCurrentElement: Bool
    let applyElement: (String) -> Void
    let showElementMenu: () -> Void
    let documents: [ScreenplayDocumentReference]
    let activeDocumentID: UUID?
    let newDocument: () -> Void
    let newProject: () -> Void
    let selectDocument: (UUID) -> Void
    let deleteDocument: (UUID) -> Void
    let renameDocument: () -> Void
    let saveDocument: () -> Void
    let importScreenplay: () -> Void
    let pasteConvert: () -> Void
    let tidyEpisodeElements: () -> Void
    let exportFountain: () -> Void
    let exportFinalDraft: () -> Void
    let exportMarkdown: () -> Void
    let exportPDF: () -> Void
    let exportProjectPDF: () -> Void
    let exportDOCX: () -> Void
    let currentElementName: String
    let currentElementFontName: String
    let currentElementFontStyle: ScreenplayElementFontStyle
    let currentElementAlignment: ScreenplayElementTextAlignment
    let currentElementFontSize: Double
    let currentElementIsUppercase: Bool
    let isCurrentElementTypographyDefault: Bool
    let availableFontNames: [String]
    let setCurrentElementFont: (String) -> Void
    let setCurrentElementFontStyle: (ScreenplayElementFontStyle) -> Void
    let setCurrentElementAlignment: (ScreenplayElementTextAlignment) -> Void
    let setCurrentElementFontSize: (Double) -> Void
    let toggleCurrentElementUppercase: () -> Void
    let resetCurrentElementTypography: () -> Void
    let customizeElements: () -> Void
    let polishSelection: () -> Void
    let polishHistory: () -> Void
    /// 文档工具（查找、打印、报告……）的统一入口。
    let perform: (ScreenplayCommand) -> Void
    let macros: [ScreenplayMacro]

    init(
        canEdit: Bool,
        canFormatCurrentElement: Bool = false,
        canPolishSelection: Bool = false,
        applyElement: @escaping (String) -> Void,
        showElementMenu: @escaping () -> Void,
        documents: [ScreenplayDocumentReference] = [],
        activeDocumentID: UUID? = nil,
        newDocument: @escaping () -> Void = {},
        newProject: @escaping () -> Void = {},
        selectDocument: @escaping (UUID) -> Void = { _ in },
        deleteDocument: @escaping (UUID) -> Void = { _ in },
        renameDocument: @escaping () -> Void = {},
        saveDocument: @escaping () -> Void = {},
        importScreenplay: @escaping () -> Void = {},
        pasteConvert: @escaping () -> Void = {},
        tidyEpisodeElements: @escaping () -> Void = {},
        exportFountain: @escaping () -> Void = {},
        exportFinalDraft: @escaping () -> Void = {},
        exportMarkdown: @escaping () -> Void = {},
        exportPDF: @escaping () -> Void = {},
        exportProjectPDF: @escaping () -> Void = {},
        exportDOCX: @escaping () -> Void = {},
        currentElementName: String = "动作",
        currentElementFontName: String = "Courier Final Draft",
        currentElementFontStyle: ScreenplayElementFontStyle = .regular,
        currentElementAlignment: ScreenplayElementTextAlignment = .left,
        currentElementFontSize: Double = 12,
        currentElementIsUppercase: Bool = false,
        isCurrentElementTypographyDefault: Bool = true,
        availableFontNames: [String] = [],
        setCurrentElementFont: @escaping (String) -> Void = { _ in },
        setCurrentElementFontStyle: @escaping (ScreenplayElementFontStyle) -> Void = { _ in },
        setCurrentElementAlignment: @escaping (ScreenplayElementTextAlignment) -> Void = { _ in },
        setCurrentElementFontSize: @escaping (Double) -> Void = { _ in },
        toggleCurrentElementUppercase: @escaping () -> Void = {},
        resetCurrentElementTypography: @escaping () -> Void = {},
        customizeElements: @escaping () -> Void = {},
        polishSelection: @escaping () -> Void = {}, polishHistory: @escaping () -> Void = {},
        perform: @escaping (ScreenplayCommand) -> Void = { _ in },
        macros: [ScreenplayMacro] = []
    ) {
        self.canEdit = canEdit
        self.canPolishSelection = canPolishSelection
        self.canFormatCurrentElement = canFormatCurrentElement
        self.applyElement = applyElement
        self.showElementMenu = showElementMenu
        self.documents = documents
        self.activeDocumentID = activeDocumentID
        self.newDocument = newDocument
        self.newProject = newProject
        self.selectDocument = selectDocument
        self.deleteDocument = deleteDocument
        self.renameDocument = renameDocument
        self.saveDocument = saveDocument
        self.importScreenplay = importScreenplay
        self.pasteConvert = pasteConvert
        self.tidyEpisodeElements = tidyEpisodeElements
        self.exportFountain = exportFountain
        self.exportFinalDraft = exportFinalDraft
        self.exportMarkdown = exportMarkdown
        self.exportPDF = exportPDF
        self.exportProjectPDF = exportProjectPDF
        self.exportDOCX = exportDOCX
        self.currentElementName = currentElementName
        self.currentElementFontName = currentElementFontName
        self.currentElementFontStyle = currentElementFontStyle
        self.currentElementAlignment = currentElementAlignment
        self.currentElementFontSize = currentElementFontSize
        self.currentElementIsUppercase = currentElementIsUppercase
        self.isCurrentElementTypographyDefault = isCurrentElementTypographyDefault
        self.availableFontNames = availableFontNames
        self.setCurrentElementFont = setCurrentElementFont
        self.setCurrentElementFontStyle = setCurrentElementFontStyle
        self.setCurrentElementAlignment = setCurrentElementAlignment
        self.setCurrentElementFontSize = setCurrentElementFontSize
        self.toggleCurrentElementUppercase = toggleCurrentElementUppercase
        self.resetCurrentElementTypography = resetCurrentElementTypography
        self.customizeElements = customizeElements
        self.polishSelection = polishSelection
        self.polishHistory = polishHistory
        self.perform = perform
        self.macros = macros
    }
}

private struct ScreenplayFocusedActionsKey: FocusedValueKey {
    typealias Value = ScreenplayFocusedActions
}

extension FocusedValues {
    var screenplayActions: ScreenplayFocusedActions? {
        get { self[ScreenplayFocusedActionsKey.self] }
        set { self[ScreenplayFocusedActionsKey.self] = newValue }
    }
}

struct ScreenplayCommands: Commands {
    @FocusedValue(\.screenplayActions) private var actions
    @FocusedValue(\.screenplayEditorActions) private var editor

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新建项目") { actions?.newProject() }
                .keyboardShortcut("n", modifiers: [.command])
                .disabled(actions == nil)

            Menu("打开剧本") {
                ForEach(actions?.documents ?? []) { document in
                    Button {
                        actions?.selectDocument(document.id)
                    } label: {
                        if actions?.activeDocumentID == document.id {
                            Label(document.title, systemImage: "checkmark")
                                .labelStyle(.titleAndIcon)
                        } else {
                            Text(document.title)
                        }
                    }
                }
            }
            .disabled(actions?.documents.isEmpty != false)

            // The last project stays: the app always has one open.
            Menu("删除剧本") {
                ForEach(actions?.documents ?? []) { document in
                    Button(document.title) { actions?.deleteDocument(document.id) }
                }
            }
            .disabled((actions?.documents.count ?? 0) < 2)

            Button("重新命名…") { actions?.renameDocument() }
                .disabled(actions == nil)
        }

        CommandGroup(replacing: .saveItem) {
            Button("保存") { actions?.saveDocument() }
                .keyboardShortcut("s", modifiers: [.command])
                .disabled(actions?.canEdit != true)

            Divider()
            Button("导入文本…") { actions?.importScreenplay() }
                .disabled(actions == nil)
            Button("导入稿拆解…") { NotificationCenter.default.post(name: .storyMentorScriptAnalysis, object: nil) }
                .disabled(actions == nil)
            Button("粘贴转换…") { actions?.pasteConvert() }
                .disabled(actions == nil)
            Button("导出本集 PDF…") { actions?.exportPDF() }
                .disabled(actions == nil)
            Button("导出整剧 PDF 交付…") { actions?.exportProjectPDF() }
                .disabled(actions == nil)

            Divider()
            Button("打印选项与预览…") { actions?.perform(.print) }
                .keyboardShortcut("p", modifiers: [.command])
                .disabled(actions == nil)
            Button("标题页…") { actions?.perform(.titlePage) }
                .disabled(actions == nil)
            Button("水印…") { actions?.perform(.watermark) }
                .disabled(actions == nil)
            Divider()
            Button("存为版本快照…") { actions?.perform(.saveVersion) }
                .disabled(actions == nil)
            Button("稿件比较…") { actions?.perform(.compareVersion) }
                .disabled(actions == nil)
        }

        // 编辑：查找、跳转、选场、改名、跟踪、书签、宏。
        CommandGroup(after: .textEditing) {
            Button("查找与替换…") { actions?.perform(.find) }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(actions == nil)
            Button("跳转到…") { actions?.perform(.goTo) }
                .keyboardShortcut("g", modifiers: [.command])
                .disabled(actions == nil)
            Button("选择这一场") { actions?.perform(.selectScene) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Divider()
            Button("角色全局改名…") { actions?.perform(.renameCharacter) }
                .disabled(actions == nil)
            Button("跟踪更改…") { actions?.perform(.trackChanges) }
                .disabled(actions == nil)
            Button("添加书签") { actions?.perform(.addBookmark) }
                .keyboardShortcut("b", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("书签…") { actions?.perform(.bookmarks) }
                .disabled(actions == nil)
            Menu("宏") {
                ForEach(actions?.macros ?? []) { macro in
                    Button(macro.name) { actions?.perform(.insertMacro(macro.id)) }
                }
                Divider()
                Button("管理宏…") { actions?.perform(.macros) }
                    .disabled(actions == nil)
            }
            .disabled(actions == nil)
        }

        // 插入：注释、替代台词、无对白人物、文档标签。
        CommandMenu("插入") {
            Button("剧本注释") { actions?.perform(.insertNote) }
                .disabled(actions == nil)
            Button("替代台词") { actions?.perform(.insertAlternateDialogue) }
                .disabled(actions == nil)
            Divider()
            Button("无对白人物…") { actions?.perform(.nonSpeaking) }
                .disabled(actions == nil)
            Button("文档标签…") { actions?.perform(.documentLabel) }
                .disabled(actions == nil)
        }

        // 工具：报告、检查、长度、人名库、分场打印、标签与智能输入。
        CommandMenu("工具") {
            Menu("报告") {
                ForEach(ScreenplayReportKind.allCases) { kind in
                    Button(kind.title) { actions?.perform(.report(kind)) }
                }
            }
            .disabled(actions == nil)
            Button("格式助手…") { actions?.perform(.formatAssistant) }
                .disabled(actions == nil)
            Button("拼写检查…") { actions?.perform(.spelling) }
                .disabled(actions == nil)
            Button("目标长度…") { actions?.perform(.targetLength) }
                .disabled(actions == nil)
            Button("中文人名库…") { actions?.perform(.nameDatabase) }
                .disabled(actions == nil)
            Divider()
            Button("角色分场打印…") { actions?.perform(.characterBreakdown) }
                .disabled(actions == nil)
            Button("全部人物标签") { actions?.perform(.tagAllCharacters) }
                .disabled(actions == nil)
            Button("重建智能输入列表") { actions?.perform(.rebuildSmartType) }
                .disabled(actions == nil)
        }

        CommandMenu("格式") {
            Button("自定义元素与排版…") { editor?.customizeElements() }
                .keyboardShortcut("e", modifiers: [.command])
                .disabled(editor?.canEdit != true)
            Menu("更改元素为") {
                elementButton("常规", styleID: ScreenplayElementStyleID.general, key: "0")
                elementButton("场景标题", styleID: ScreenplayElementStyleID.sceneHeading, key: "1")
                elementButton("动作", styleID: ScreenplayElementStyleID.action, key: "2")
                elementButton("人物", styleID: ScreenplayElementStyleID.character, key: "3")
                elementButton("括注", styleID: ScreenplayElementStyleID.parenthetical, key: "4")
                elementButton("对白", styleID: ScreenplayElementStyleID.dialogue, key: "5")
                elementButton("转场", styleID: ScreenplayElementStyleID.transition, key: "6")
                elementButton("镜头", styleID: ScreenplayElementStyleID.shot, key: "7")
                Divider()
                elementButtonWithoutShortcut("双人对白", styleID: ScreenplayElementStyleID.dualDialogue)
                elementButtonWithoutShortcut("歌词", styleID: ScreenplayElementStyleID.lyrics)
                elementButtonWithoutShortcut("段落标题", styleID: ScreenplayElementStyleID.section)
                elementButton("梗概", styleID: ScreenplayElementStyleID.synopsis, key: "0", modifiers: [.command, .control])
                elementButton("注释", styleID: ScreenplayElementStyleID.note, key: "4", modifiers: [.command, .control])
                elementButtonWithoutShortcut("强制分页", styleID: ScreenplayElementStyleID.pageBreak)
                Divider()
                Button("选择剧本元素…") { editor?.showElementMenu() }
                    .disabled(editor?.canEdit != true)
            }
            Divider()
            Text("当前元素 · \(editor?.currentElementName ?? "动作")")

            Divider()

            Menu("字体类型 · \(editor?.currentElementFontName ?? "Courier Final Draft")") {
                ForEach(editor?.availableFontNames ?? [], id: \.self) { fontName in
                    Button {
                        editor?.setCurrentElementFont(fontName)
                    } label: {
                        checkedLabel(
                            fontName,
                            isSelected: editor?.currentElementFontName == fontName
                        )
                    }
                }
            }
            .disabled(editor?.canFormatCurrentElement != true)

            Menu("字体样式 · \(editor?.currentElementFontStyle.displayName ?? "常规")") {
                ForEach(ScreenplayElementFontStyle.allCases) { fontStyle in
                    Button {
                        editor?.setCurrentElementFontStyle(fontStyle)
                    } label: {
                        checkedLabel(
                            fontStyle.displayName,
                            isSelected: editor?.currentElementFontStyle == fontStyle
                        )
                    }
                }
            }
            .disabled(editor?.canFormatCurrentElement != true)

            Menu("对齐方式 · \(editor?.currentElementAlignment.displayName ?? "左对齐")") {
                ForEach(ScreenplayElementTextAlignment.allCases) { alignment in
                    Button {
                        editor?.setCurrentElementAlignment(alignment)
                    } label: {
                        checkedLabel(
                            alignment.displayName,
                            isSelected: editor?.currentElementAlignment == alignment
                        )
                    }
                }
            }
            .disabled(editor?.canFormatCurrentElement != true)

            Menu("字体大小 · \(formattedFontSize(editor?.currentElementFontSize ?? 12)) 磅") {
                ForEach(
                    fontSizeChoices(including: editor?.currentElementFontSize ?? 12),
                    id: \.self
                ) { size in
                    Button {
                        editor?.setCurrentElementFontSize(size)
                    } label: {
                        checkedLabel(
                            "\(formattedFontSize(size)) 磅",
                            isSelected: abs((editor?.currentElementFontSize ?? 12) - size) < 0.01
                        )
                    }
                }
            }
            .disabled(editor?.canFormatCurrentElement != true)

            Button {
                editor?.toggleCurrentElementUppercase()
            } label: {
                checkedLabel(
                    "拉丁字母自动大写",
                    isSelected: editor?.currentElementIsUppercase == true
                )
            }
            .disabled(editor?.canFormatCurrentElement != true)

            Divider()

            Menu("大小写") {
                ForEach(ScreenplayCaseTransform.allCases) { mode in
                    Button(mode.title) { actions?.perform(.caseChange(mode)) }
                }
            }
            .disabled(actions == nil)
            Menu("文字颜色") {
                ForEach(ScreenplayColorChoice.text, id: \.hex) { choice in
                    Button(choice.name) { actions?.perform(.setTextColor(choice.hex)) }
                }
                Divider()
                Button("清除文字颜色") { actions?.perform(.setTextColor(nil)) }
            }
            .disabled(actions == nil)
            Menu("高亮色") {
                ForEach(ScreenplayColorChoice.highlight, id: \.hex) { choice in
                    Button(choice.name) { actions?.perform(.setHighlight(choice.hex)) }
                }
                Divider()
                Button("清除高亮色") { actions?.perform(.setHighlight(nil)) }
            }
            .disabled(actions == nil)
            Button("人物高亮…") { actions?.perform(.highlightCharacters) }
                .disabled(actions == nil)

            Divider()

            Button("恢复“\(editor?.currentElementName ?? "动作")”默认文本格式") {
                editor?.resetCurrentElementTypography()
            }
            .disabled(
                editor?.canFormatCurrentElement != true
                    || editor?.isCurrentElementTypographyDefault != false
            )
        }
    }

    @ViewBuilder
    private func checkedLabel(_ title: String, isSelected: Bool) -> some View {
        if isSelected {
            // macOS 27 默认隐藏菜单项符号图；选中态 checkmark 必须常显。
            Label(title, systemImage: "checkmark")
                .labelStyle(.titleAndIcon)
        } else {
            Text(title)
        }
    }

    private func formattedFontSize(_ value: Double) -> String {
        value.rounded() == value
            ? String(Int(value))
            : String(format: "%.1f", value)
    }

    private func fontSizeChoices(including currentValue: Double) -> [Double] {
        let standardSizes: [Double] = [8, 9, 10, 11, 12, 13, 14, 15, 16, 18, 20, 24]
        guard !standardSizes.contains(where: { abs($0 - currentValue) < 0.01 }) else {
            return standardSizes
        }
        return (standardSizes + [currentValue]).sorted()
    }

    private func elementButton(
        _ title: String,
        styleID: String,
        key: KeyEquivalent,
        modifiers: EventModifiers = [.command]
    ) -> some View {
        Button { editor?.applyElement(styleID) } label: {
            checkedLabel(title, isSelected: editor?.currentElementName == title)
        }
            .keyboardShortcut(key, modifiers: modifiers)
            .disabled(editor?.canEdit != true)
    }

    private func elementButtonWithoutShortcut(
        _ title: String,
        styleID: String
    ) -> some View {
        Button { editor?.applyElement(styleID) } label: {
            checkedLabel(title, isSelected: editor?.currentElementName == title)
        }
            .disabled(editor?.canEdit != true)
    }
}
