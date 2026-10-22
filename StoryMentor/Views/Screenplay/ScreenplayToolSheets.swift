import AppKit
import PDFKit
import SwiftUI

/// 正文菜单里的命令。有的打开面板，有的直接作用于光标或选区。
enum ScreenplayCommand: Hashable, Identifiable {
    var id: Self { self }

    // 打开面板
    case find
    case goTo
    case renameCharacter
    case print
    case titlePage
    case watermark
    case report(ScreenplayReportKind)
    case formatAssistant
    case spelling
    case targetLength
    case nameDatabase
    case englishNameDatabase
    case macros
    case nonSpeaking
    case documentLabel
    case highlightCharacters
    case bookmarks
    case trackChanges
    case compareVersion
    case saveVersion
    case characterBreakdown

    // 直接执行
    case selectScene
    case caseChange(ScreenplayCaseTransform)
    case insertNote
    case insertAlternateDialogue
    case rebuildSmartType
    case tagAllCharacters
    case addBookmark
    case insertMacro(UUID)
    /// 颜色为 nil 时清除选区里的该类颜色。
    case setTextColor(String?)
    case setHighlight(String?)

    /// 是否以面板形式呈现。
    var isSheet: Bool {
        switch self {
        case .selectScene, .caseChange, .insertNote, .insertAlternateDialogue, .rebuildSmartType,
             .tagAllCharacters, .addBookmark, .insertMacro, .setTextColor, .setHighlight:
            false
        default:
            true
        }
    }
}

/// 格式菜单里的颜色。十六进制值与制片标签的配色同一套写法。
enum ScreenplayColorChoice {
    static let text: [(name: String, hex: String)] = [
        ("红色", "#C62828"), ("橙色", "#EF6C00"), ("绿色", "#2E7D32"),
        ("蓝色", "#1565C0"), ("紫色", "#6A1B9A"), ("黑色", "#000000")
    ]
    static let highlight: [(name: String, hex: String)] = [
        ("黄色", "#FFE066"), ("绿色", "#B8E986"), ("蓝色", "#9CC5FF"), ("粉色", "#FFB3C7")
    ]
}

/// 面板共用的文档数据。文字每次从编辑器取最新值，保证和纸面一致。
@MainActor
struct ScreenplayToolContext {
    let session: ScreenplayStudioSession
    let controller: FountainEditorController
    /// 当前这一集的译文；英文人名库读写其中的全剧译名。
    var translation: ScreenplayTranslationModel?

    var text: String { controller.flushEditing() ?? session.text }
    var styles: [ScreenplayElementStyleDefinition] { session.workspace.elementStyles }
    var paragraphs: [ScreenplayResolvedParagraph] {
        ScreenplayElementResolver.paragraphs(in: text, assignments: session.paragraphAssignments, styles: styles)
    }
    var options: ScreenplayDocumentOptions { session.documentOptions }
    var production: ScreenplayProductionOptions { session.productionOptions }
    var speakers: [String] { ScreenplayReports.speakers(in: paragraphs) }
    var selection: NSRange { controller.selectedRange }
    /// 打印版的分页，和导出的 PDF 同一次排版。要排整集，只在打开面板时取一次。
    var pagination: ScreenplayPrintRenderer.Pagination {
        ScreenplayPrintRenderer.pagination(text: text, assignments: session.paragraphAssignments, styles: styles,
                                           document: options, production: production)
    }

    func select(_ range: NSRange) {
        controller.selectRange(range)
    }

    /// 整篇替换会记一个版本快照，并且是一次原生撤销。
    func replaceAll(_ value: String, title: String) {
        session.replaceDocument(with: value, title: title)
    }

    /// 几处替换：记一个版本快照，一次原生撤销。
    @discardableResult
    func replace(_ edits: [ScreenplayTextReplacement], title: String) -> Bool {
        session.replace(edits, title: title)
    }

    func saveOptions(_ mutate: (inout ScreenplayDocumentOptions) -> Void) {
        var value = session.documentOptions
        mutate(&value)
        session.documentOptions = value
    }
}

/// 宿主：按命令挑出面板。
struct ScreenplayToolHost: View {
    let command: ScreenplayCommand
    let context: ScreenplayToolContext
    let dismiss: () -> Void

    var body: some View {
        switch command {
        case .find: ScreenplayFindSheet(context: context, dismiss: dismiss)
        case .goTo: ScreenplayGoToSheet(context: context, dismiss: dismiss)
        case .renameCharacter: ScreenplayRenameSheet(context: context, dismiss: dismiss)
        case .print: ScreenplayPrintSheet(context: context, initialScope: .all, dismiss: dismiss)
        case .titlePage: ScreenplayTitlePageSheet(context: context, dismiss: dismiss)
        case .watermark: ScreenplayWatermarkSheet(context: context, dismiss: dismiss)
        case .report(let kind): ScreenplayReportSheet(kind: kind, context: context, dismiss: dismiss)
        case .formatAssistant: ScreenplayFormatSheet(context: context, dismiss: dismiss)
        case .spelling: ScreenplaySpellingSheet(context: context, dismiss: dismiss)
        case .targetLength: ScreenplayTargetLengthSheet(context: context, dismiss: dismiss)
        case .nameDatabase: ScreenplayNameDatabaseSheet(context: context, dismiss: dismiss)
        case .englishNameDatabase: ScreenplayEnglishNameSheet(context: context, dismiss: dismiss)
        case .macros: ScreenplayMacroSheet(context: context, dismiss: dismiss)
        case .nonSpeaking: ScreenplayNonSpeakingSheet(context: context, dismiss: dismiss)
        case .documentLabel: ScreenplayDocumentLabelSheet(context: context, dismiss: dismiss)
        case .highlightCharacters: ScreenplayHighlightSheet(context: context, dismiss: dismiss)
        case .bookmarks: ScreenplayBookmarkSheet(context: context, dismiss: dismiss)
        case .trackChanges: ScreenplayTrackChangesSheet(context: context, dismiss: dismiss)
        case .compareVersion: ScreenplayCompareSheet(context: context, dismiss: dismiss)
        case .saveVersion: ScreenplaySaveVersionSheet(context: context, dismiss: dismiss)
        case .characterBreakdown: ScreenplayBreakdownSheet(context: context, dismiss: dismiss)
        default: EmptyView()
        }
    }
}

// MARK: - 共用控件

struct SheetFrame<Content: View>: View {
    let title: String
    let width: CGFloat
    let dismiss: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).interfaceFont(.headline)
                Spacer()
                Button("完成", action: dismiss)
                    .keyboardShortcut(.cancelAction)
            }
            content
        }
        .padding(20)
        .frame(width: width)
    }
}

private struct ScreenplayPDFPreview: NSViewRepresentable {
    let document: PDFDocument?

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .underPageBackgroundColor
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document {
            view.document = document
        }
    }
}

// MARK: - 查找替换

private struct ScreenplayFindSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var query = ScreenplayFindQuery()
    @State private var matches: [ScreenplayFindMatch] = []
    @State private var searched = false

    var body: some View {
        SheetFrame(title: "查找与替换", width: 520, dismiss: dismiss) {
            TextField("查找", text: $query.find)
                .onSubmit(search)
            TextField("替换为", text: $query.replacement)
            HStack {
                Toggle("区分大小写", isOn: $query.caseSensitive)
                Toggle("整词（英文）", isOn: $query.wholeWord)
            }
            DisclosureGroup("只在这些元素中查找（不选则全部）") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading) {
                    ForEach(FountainElementType.allCases.filter { $0 != .pageBreak }) { type in
                        Toggle(type.rawValue, isOn: Binding(
                            get: { query.elements.contains(type) },
                            set: { on in
                                if on { query.elements.insert(type) } else { query.elements.remove(type) }
                            }
                        ))
                    }
                }
            }
            HStack {
                Button("查找全部", action: search)
                    .disabled(query.find.isEmpty)
                Button("替换全部", action: replaceAll)
                    .disabled(query.find.isEmpty)
                Spacer()
                if searched {
                    Text("找到 \(matches.count) 处").foregroundStyle(.secondary)
                }
            }
            List(matches.prefix(300)) { match in
                Button {
                    context.select(match.range)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(match.type.rawValue).interfaceFont(.caption).foregroundStyle(.secondary)
                        Text(match.context).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 200)
        }
    }

    private func search() {
        matches = ScreenplayFinder.matches(in: context.text, query: query, paragraphs: context.paragraphs)
        searched = true
    }

    private func replaceAll() {
        let current = ScreenplayFinder.matches(in: context.text, query: query, paragraphs: context.paragraphs)
        guard !current.isEmpty else { return }
        guard context.replace(ScreenplayFinder.replacements(current, with: query.replacement),
                              title: "全部替换「\(query.find)」") else { return }
        dismiss()
    }
}

// MARK: - 跳转到

private struct ScreenplayGoToSheet: View {
    enum Target: String, CaseIterable, Identifiable {
        case scene = "场"
        case page = "页"
        case bookmark = "书签"
        var id: String { rawValue }
    }

    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var target: Target = .scene
    @State private var number = ""
    /// 打印版的页，和“打印 → 页范围”的页号一样。
    @State private var pages: [ScreenplayPrintRenderer.Pagination.Page] = []

    var body: some View {
        SheetFrame(title: "跳转到", width: 420, dismiss: dismiss) {
            Picker("类型", selection: $target) {
                ForEach(Target.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            if target != .bookmark {
                TextField(target == .scene ? "场号" : "页码", text: $number)
                    .onSubmit(jumpToNumber)
            }
            List {
                switch target {
                case .scene:
                    ForEach(scenes(), id: \.number) { scene in
                        row(scene.hasHeading ? "\(scene.title)　\(scene.heading)" : "\(scene.title)（未建立场景标题）") {
                            if let first = scene.paragraphs.first { context.select(NSRange(location: first.range.location, length: 0)) }
                        }
                    }
                case .page:
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                        row(page.number == index + 1 ? "第 \(index + 1) 页" : "第 \(index + 1) 页（页码 \(page.number)）") {
                            context.select(NSRange(location: page.range.location, length: 0))
                        }
                    }
                case .bookmark:
                    ForEach(context.options.bookmarks) { bookmark in
                        row(bookmark.name) { context.select(NSRange(location: bookmark.location, length: 0)) }
                    }
                }
            }
            .frame(minHeight: 260)
            if target != .bookmark {
                HStack {
                    if target == .page {
                        Text("按打印版分页，和打印的页范围一致；纸面上的分页线只是参照。")
                            .interfaceFont(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("前往", action: jumpToNumber)
                        .disabled(Int(number) == nil)
                }
            }
        }
        .onAppear { pages = context.pagination.pages }
    }

    private func scenes() -> [ScreenplaySceneSlice] {
        let all = ScreenplayScenes.split(context.paragraphs)
        guard let wanted = Int(number) else { return all }
        return all.filter { $0.number == wanted }
    }

    private func jumpToNumber() {
        guard let value = Int(number) else { return }
        switch target {
        case .scene:
            let scenes = ScreenplayScenes.split(context.paragraphs)
            if let scene = scenes.first(where: { $0.number == value }), let first = scene.paragraphs.first {
                context.select(NSRange(location: first.range.location, length: 0))
            }
        case .page:
            if pages.indices.contains(value - 1) {
                context.select(NSRange(location: pages[value - 1].range.location, length: 0))
            }
        case .bookmark:
            break
        }
    }

    private func row(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 角色改名

private struct ScreenplayRenameSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var oldName = ""
    @State private var newName = ""
    /// 打开时读一次全剧；读不出来时（已经告诉作者）只列这一集的人物。
    @State private var survey: ScreenplayCharacterRenameSurvey?
    /// 正文里读音相同的其他写法，勾上的一起改。
    @State private var soundAlikes: [ScreenplayCharacterRenameSurvey.SoundAlike] = []
    @State private var included: Set<String> = []
    @State private var count = ScreenplayCharacterRenameSurvey.Count()

    private var original: String { oldName.trimmingCharacters(in: .whitespaces) }
    private var target: String { newName.trimmingCharacters(in: .whitespaces) }
    /// 要改的写法；已经是新名字的那个不算（选“沈清烟”、勾上“沈清晏”，就是把后者并过来）。
    private var names: [String] {
        ([original] + soundAlikes.map(\.name).filter(included.contains)).filter { !$0.isEmpty && $0 != target }
    }

    var body: some View {
        SheetFrame(title: "角色全局改名", width: 440, dismiss: dismiss) {
            HStack {
                TextField("原名", text: $oldName)
                Menu("人物") {
                    ForEach(survey?.speakers ?? context.speakers, id: \.self) { name in
                        Button(name) { oldName = name }
                    }
                }
                .fixedSize()
            }
            TextField("新名字", text: $newName)
            if !soundAlikes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("正文里还有读音相同的写法，勾上的一起改：")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                    ForEach(soundAlikes) { alike in
                        Toggle(isOn: Binding(
                            get: { included.contains(alike.name) },
                            set: { if $0 { included.insert(alike.name) } else { included.remove(alike.name) } }
                        )) {
                            Text("\(alike.name)　全剧 \(alike.count) 处\(alike.isSpeaker ? "（也上过人物行，可能是另一个人物）" : "")")
                        }
                    }
                }
            }
            Text("原名可以从“人物”里选，也可以直接输入正文里的写法。整部剧所有分集一起改，人物行、对白、动作、场景标题里的这个名字都改；不拆开更长的人物名（改“李明”不碰“李明亮”），单字名只改人物行。改之前每一集各记一个版本快照，可从版本历史恢复；当前这一集一次 ⌘Z 撤回。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            HStack {
                Text(summary)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("改名", action: apply)
                    .disabled(target.isEmpty || names.isEmpty)
            }
        }
        .onAppear { survey = context.session.characterRenameSurvey() }
        .onChange(of: oldName) {
            soundAlikes = survey?.soundAlikes(of: original) ?? []
            included = Set(soundAlikes.filter { !$0.isSpeaker }.map(\.name))
            recount()
        }
        .onChange(of: included) { recount() }
        .onChange(of: newName) { recount() }
    }

    private func recount() {
        count = survey?.count(of: names) ?? .init()
    }

    private var summary: String {
        if count.others == 0 { return "全剧将改 \(count.total) 处" }
        return "全剧将改 \(count.total) 处：本集 \(count.current) 处，其他 \(count.otherEpisodes) 集 \(count.others) 处"
    }

    private func apply() {
        // 出错时会话已经弹出说明，面板留着，作者可以再试。
        guard context.session.renameCharacterEverywhere(names, to: target) != nil else { return }
        dismiss()
    }
}

// MARK: - 打印

private struct ScreenplayPrintSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var scopeKind: ScopeKind
    @State private var fromPage = "1"
    @State private var toPage = "1"
    @State private var selectedScenes: Set<Int> = []
    @State private var revisions: ScreenplayPrintRenderer.Settings.Revisions = .hidden
    @State private var pdf: PDFDocument?
    @State private var status = ""

    enum ScopeKind: String, CaseIterable, Identifiable {
        case all = "全部"
        case pages = "页范围"
        case scenes = "按场"
        var id: String { rawValue }
    }

    init(context: ScreenplayToolContext, initialScope: ScreenplayPrintRenderer.Settings.Scope, dismiss: @escaping () -> Void) {
        self.context = context
        self.dismiss = dismiss
        switch initialScope {
        case .all:
            _scopeKind = State(initialValue: .all)
        case .pages(let range):
            _scopeKind = State(initialValue: .pages)
            _fromPage = State(initialValue: "\(range.lowerBound)")
            _toPage = State(initialValue: "\(range.upperBound)")
        case .scenes(let numbers):
            _scopeKind = State(initialValue: .scenes)
            _selectedScenes = State(initialValue: numbers)
        }
    }

    var body: some View {
        SheetFrame(title: "打印选项与预览", width: 760, dismiss: dismiss) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("范围", selection: $scopeKind) {
                        ForEach(ScopeKind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if scopeKind == .pages {
                        HStack {
                            TextField("从", text: $fromPage).frame(width: 60)
                            Text("到")
                            TextField("到", text: $toPage).frame(width: 60)
                        }
                    }
                    if scopeKind == .scenes {
                        List(scenes(), id: \.number) { scene in
                            Toggle(scene.hasHeading ? "\(scene.title) \(scene.heading)" : scene.title, isOn: Binding(
                                get: { selectedScenes.contains(scene.number) },
                                set: { on in
                                    if on { selectedScenes.insert(scene.number) } else { selectedScenes.remove(scene.number) }
                                }
                            ))
                        }
                        .frame(height: 220)
                    }
                    Picker("修订", selection: $revisions) {
                        Text("不标修订").tag(ScreenplayPrintRenderer.Settings.Revisions.hidden)
                        Text("标出全部修订").tag(ScreenplayPrintRenderer.Settings.Revisions.marked)
                        Text("只标生效修订集").tag(ScreenplayPrintRenderer.Settings.Revisions.activeOnly)
                    }
                    Divider()
                    Button("生成预览", action: preview)
                    Button("存储 PDF…", action: save)
                        .disabled(pdf == nil)
                    Button("打印…", action: printPDF)
                        .disabled(pdf == nil)
                    if !status.isEmpty {
                        Text(status).interfaceFont(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 220, alignment: .leading)
                ScreenplayPDFPreview(document: pdf)
                    .frame(width: 480, height: 560)
            }
        }
        .onAppear(perform: preview)
    }

    private func scenes() -> [ScreenplaySceneSlice] {
        ScreenplayScenes.split(context.paragraphs)
    }

    private func settings() -> ScreenplayPrintRenderer.Settings {
        var settings = ScreenplayPrintRenderer.Settings()
        switch scopeKind {
        case .all:
            settings.scope = .all
        case .pages:
            let from = max(1, Int(fromPage) ?? 1)
            let to = max(from, Int(toPage) ?? from)
            settings.scope = .pages(from...to)
        case .scenes:
            settings.scope = .scenes(selectedScenes)
        }
        settings.revisions = revisions
        return settings
    }

    private func render() -> Data? {
        ScreenplayPrintRenderer.render(
            text: context.text,
            assignments: context.session.paragraphAssignments,
            styles: context.styles,
            document: context.options,
            production: context.production,
            settings: settings()
        )
    }

    private func preview() {
        guard let data = render(), let document = PDFDocument(data: data) else {
            status = "无法生成打印稿。"
            pdf = nil
            return
        }
        pdf = document
        status = "共 \(document.pageCount) 页"
    }

    private func save() {
        preview()
        guard let data = pdf?.dataRepresentation() else { return }
        let file = ManuscriptExport.File(
            name: ManuscriptExport.filename(context.session.project.title, "剧本打印版"),
            data: data,
            watermark: context.options.watermarkText
        )
        do {
            if let url = try ManuscriptExport.promptAndWrite(file) {
                status = "已写入 \(url.lastPathComponent)。"
            }
        } catch {
            status = error.localizedDescription
        }
    }

    private func printPDF() {
        preview()
        guard let pdf, let operation = pdf.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleToFit, autoRotate: true) else {
            status = "无法打印。"
            return
        }
        operation.run()
    }
}

// MARK: - 标题页与水印

private struct ScreenplayTitlePageSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var enabled = false
    @State private var lines = ""

    var body: some View {
        SheetFrame(title: "标题页", width: 420, dismiss: dismiss) {
            Toggle("打印时加标题页", isOn: $enabled)
            Text("每行一项，例如片名、作者、联系方式、日期。标题页不计页码。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            TextEditor(text: $lines)
                .interfaceFont(.body)
                .frame(height: 200)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            HStack {
                Spacer()
                Button("保存") {
                    context.saveOptions {
                        $0.titlePageEnabled = enabled
                        $0.titlePageText = lines
                    }
                    dismiss()
                }
            }
        }
        .onAppear {
            enabled = context.options.titlePageEnabled
            lines = context.options.titlePageText
        }
    }
}

private struct ScreenplayWatermarkSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var text = ""
    @State private var opacity = 0.18
    @State private var angle = -35.0
    @State private var size = 48.0

    var body: some View {
        SheetFrame(title: "水印", width: 420, dismiss: dismiss) {
            TextField("水印文字（留空则不加）", text: $text)
            LabeledContent("不透明度") {
                Slider(value: $opacity, in: 0.02...0.5)
            }
            LabeledContent("角度") {
                Slider(value: $angle, in: -90...90)
            }
            LabeledContent("字号") {
                Slider(value: $size, in: 12...96)
            }
            Text("只影响打印版 PDF。水印是可见文字，不保证无法去除。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("保存") {
                    context.saveOptions {
                        $0.watermarkText = text
                        $0.watermarkOpacity = opacity
                        $0.watermarkAngle = angle
                        $0.watermarkSize = size
                    }
                    dismiss()
                }
            }
        }
        .onAppear {
            let options = context.options
            text = options.watermarkText
            opacity = options.watermarkOpacity
            angle = options.watermarkAngle
            size = options.watermarkSize
        }
    }
}

// MARK: - 报告

private struct ScreenplayReportSheet: View {
    let kind: ScreenplayReportKind
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    /// 打开时排一次；场长和页数要排整集的打印版，不随每次重绘再排。
    @State private var table: ScreenplayReportTable?

    var body: some View {
        let shown = table ?? ScreenplayReportTable(title: kind.title, headers: [], rows: [])
        SheetFrame(title: kind.title, width: 620, dismiss: dismiss) {
            ScrollView {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        ForEach(shown.headers, id: \.self) { Text($0).interfaceFont(.caption.weight(.semibold)) }
                    }
                    Divider()
                    ForEach(Array(shown.rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(cell).frame(maxWidth: 220, alignment: .leading).textSelection(.enabled)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 360)
            HStack {
                Text("\(shown.rows.count) 条").foregroundStyle(.secondary)
                Spacer()
                Button("导出 PDF…") {
                    let file = ManuscriptExport.plainFile(
                        projectTitle: context.session.project.title,
                        part: kind.title,
                        markdown: shown.markdown,
                        lead: "由剧本工作室按当前正文生成。页数和场长按打印版分页计算，八分之一页为单位。"
                    )
                    _ = try? ManuscriptExport.promptAndWrite(file)
                }
            }
        }
        .onAppear {
            let usesPages = kind == .scenes || kind == .statistics
            self.table = ScreenplayReports.table(kind, inputs: ScreenplayReportInputs(
                paragraphs: context.paragraphs,
                pagination: usesPages ? context.pagination : nil,
                nonSpeakingCharacters: context.options.nonSpeakingCharacters,
                tags: context.production.tags,
                tagCategories: context.production.tagCategories
            ))
        }
    }
}

// MARK: - 格式助手、拼写、目标长度、人名库

private struct ScreenplayFormatSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void

    var body: some View {
        let paragraphs = context.paragraphs
        let issues = ScreenplayFormatAssistant.issues(in: context.text, paragraphs: paragraphs)
        let byIndex = Dictionary(paragraphs.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        SheetFrame(title: "格式助手", width: 520, dismiss: dismiss) {
            Text(issues.isEmpty ? "没有发现格式问题。" : "发现 \(issues.count) 处可能的格式问题。")
                .foregroundStyle(.secondary)
            List(issues) { issue in
                Button {
                    context.select(issue.range)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issue.message).foregroundStyle(.orange)
                        Text(byIndex[issue.paragraphIndex]?.text ?? "").interfaceFont(.caption).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 280)
        }
    }
}

private struct ScreenplaySpellingSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void

    var body: some View {
        let found = ScreenplaySpelling.misspellings(in: context.text)
        SheetFrame(title: "拼写检查", width: 420, dismiss: dismiss) {
            Text("只检查英文单词，中文不在检查范围内。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            Text(found.isEmpty ? "没有发现拼写问题。" : "发现 \(found.count) 处可能的拼写问题。")
            List(Array(found.enumerated()), id: \.offset) { _, item in
                Button(item.word) { context.select(item.range) }
                    .buttonStyle(.plain)
            }
            .frame(minHeight: 260)
        }
    }
}

private struct ScreenplayTargetLengthSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var target = 120
    @State private var pageCount: Int?

    var body: some View {
        let isShortDrama = context.session.project.projectFormat == .shortDrama
        SheetFrame(title: "目标长度", width: 380, dismiss: dismiss) {
            Stepper("目标页数：\(target)", value: $target, in: 1...400)
                .disabled(isShortDrama)
            Text(pageCount.map { "当前打印版 \($0) 页。" } ?? "正在排版…")
                .foregroundStyle(.secondary)
            if isShortDrama {
                Text("短剧按每集固定长度排版，不能修改。").interfaceFont(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("保存") {
                    context.saveOptions { $0.targetScriptLength = target }
                    dismiss()
                }
                .disabled(isShortDrama)
            }
        }
        .onAppear {
            target = context.options.targetScriptLength
            pageCount = context.pagination.pages.count
        }
    }
}

private struct ScreenplayNameDatabaseSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var search = ""

    /// 常见姓氏与名字，只用来提示，不代表任何真实人物。
    private static let surnames = "王李张刘陈杨黄赵吴周徐孙马朱胡郭何高林罗郑梁谢宋唐许韩冯邓曹彭曾萧田董袁潘于蒋蔡余杜叶程苏魏吕丁任沈姚卢姜崔钟谭陆汪范金石廖贾夏韦付方白邹孟熊秦邱江尹薛闫段雷侯龙史陶黎贺顾毛郝龚邵万钱严覃武戴莫孔向汤"
    private static let givenNames = ["伟", "芳", "娜", "敏", "静", "丽", "强", "磊", "军", "洋", "勇", "艳", "杰", "娟", "涛", "明", "超", "秀英", "霞", "平", "刚", "桂英", "华", "玉兰", "凤", "建华", "文", "辉", "健", "峰", "慧", "玲", "琳", "悦", "宁", "睿", "晨", "洁", "雪", "琪", "瑶", "薇", "彤", "璐"]

    var body: some View {
        let speakers = context.speakers
        let filtered = speakers.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
        let sampleSurnames = Self.surnames.map(String.init)
        let suggestions = sampleSurnames.prefix(12).flatMap { surname in
            Self.givenNames.prefix(4).map { surname + $0 }
        }
        SheetFrame(title: "中文人名库", width: 420, dismiss: dismiss) {
            TextField("搜索", text: $search)
            Text("本剧人物").interfaceFont(.caption).foregroundStyle(.secondary)
            List(filtered, id: \.self) { name in
                Button(name) { insert(name) }.buttonStyle(.plain)
            }
            .frame(height: 140)
            Text("常用名字建议（点击插入到光标处）").interfaceFont(.caption).foregroundStyle(.secondary)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), alignment: .leading)], alignment: .leading) {
                    ForEach(suggestions, id: \.self) { name in
                        Button(name) { insert(name) }.buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 120)
        }
    }

    private func insert(_ name: String) {
        context.controller.replaceRange(context.selection, with: name)
    }
}

// MARK: - 宏、无对白人物、文档标签、人物高亮、书签

private struct ScreenplayMacroSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var macros: [ScreenplayMacro] = []
    @State private var name = ""
    @State private var text = ""

    var body: some View {
        SheetFrame(title: "宏", width: 460, dismiss: dismiss) {
            List {
                ForEach(macros) { macro in
                    HStack {
                        Text(macro.name)
                        Spacer()
                        Button("插入") {
                            context.controller.replaceRange(context.selection, with: macro.text)
                            dismiss()
                        }
                        Button(role: .destructive) {
                            save(macros.filter { $0.id != macro.id })
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .frame(height: 160)
            TextField("名字", text: $name)
            TextEditor(text: $text)
                .frame(height: 90)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            HStack {
                Spacer()
                Button("添加") {
                    let trimmed = name.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return }
                    save(macros + [ScreenplayMacro(name: trimmed, text: text)])
                    name = ""
                    text = ""
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear { macros = context.options.macros }
    }

    private func save(_ value: [ScreenplayMacro]) {
        macros = value
        context.saveOptions { $0.macros = value }
    }
}

private struct ScreenplayNonSpeakingSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var names: [String] = []
    @State private var name = ""

    var body: some View {
        SheetFrame(title: "无对白人物", width: 380, dismiss: dismiss) {
            Text("只出场、不说话的人物。会出现在演员表和人物报告里。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            List {
                ForEach(names, id: \.self) { value in
                    HStack {
                        Text(value)
                        Spacer()
                        Button(role: .destructive) {
                            save(names.filter { $0 != value })
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .frame(height: 160)
            HStack {
                TextField("人物名", text: $name)
                Button("添加") {
                    let trimmed = name.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty, !names.contains(trimmed) else { return }
                    save(names + [trimmed])
                    name = ""
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear { names = context.options.nonSpeakingCharacters }
    }

    private func save(_ value: [String]) {
        names = value
        context.saveOptions { $0.nonSpeakingCharacters = value }
    }
}

private struct ScreenplayDocumentLabelSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var label = ""

    var body: some View {
        SheetFrame(title: "文档标签", width: 380, dismiss: dismiss) {
            TextField("例如：初稿、修订稿 A", text: $label)
            Text("打印时写在页眉中间。").interfaceFont(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("保存") {
                    context.saveOptions { $0.documentLabel = label.trimmingCharacters(in: .whitespaces) }
                    dismiss()
                }
            }
        }
        .onAppear { label = context.options.documentLabel }
    }
}

private struct ScreenplayHighlightSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var selected: Set<String> = []

    var body: some View {
        SheetFrame(title: "人物高亮", width: 380, dismiss: dismiss) {
            if context.speakers.isEmpty {
                Text("正文里还没有人物。").foregroundStyle(.secondary)
            }
            List(context.speakers, id: \.self) { name in
                Toggle(name, isOn: Binding(
                    get: { selected.contains(name) },
                    set: { on in
                        if on { selected.insert(name) } else { selected.remove(name) }
                    }
                ))
            }
            .frame(height: 240)
            HStack {
                Spacer()
                Button("保存") {
                    context.saveOptions { $0.highlightedCharacters = context.speakers.filter(selected.contains) }
                    dismiss()
                }
            }
        }
        .onAppear { selected = Set(context.options.highlightedCharacters) }
    }
}

private struct ScreenplayBookmarkSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var bookmarks: [ScreenplayBookmark] = []

    var body: some View {
        SheetFrame(title: "书签", width: 420, dismiss: dismiss) {
            Button("在光标处添加书签") {
                context.session.addBookmark()
                bookmarks = context.options.bookmarks
            }
            List {
                ForEach(bookmarks) { bookmark in
                    HStack {
                        Button(bookmark.name) {
                            context.select(NSRange(location: bookmark.location, length: 0))
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Button(role: .destructive) {
                            let remaining = bookmarks.filter { $0.id != bookmark.id }
                            context.saveOptions { $0.bookmarks = remaining }
                            bookmarks = remaining
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .frame(height: 260)
        }
        .onAppear { bookmarks = context.options.bookmarks }
    }
}

// MARK: - 跟踪更改与稿件比较

private struct ScreenplayTrackChangesSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void

    var body: some View {
        let options = context.options
        SheetFrame(title: "跟踪更改", width: 560, dismiss: dismiss) {
            if !options.trackChangesEnabled {
                Text("开始跟踪后，之后的改动会与开始时的正文对比，可以逐处接受或拒绝。")
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("开始跟踪") {
                        context.saveOptions {
                            $0.trackChangesEnabled = true
                            $0.trackBaseline = context.text
                        }
                    }
                }
            } else {
                let rows = ScreenplayLineDiff.rows(old: options.trackBaseline, new: context.text)
                let hunks = Set(rows.compactMap(\.hunk)).sorted()
                Text(hunks.isEmpty ? "没有未处理的更改。" : "共 \(hunks.count) 处更改")
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(hunks, id: \.self) { hunk in
                            hunkView(rows.filter { $0.hunk == hunk }, hunk: hunk, rows: rows)
                        }
                    }
                }
                .frame(height: 320)
                HStack {
                    Button("关闭跟踪") {
                        context.saveOptions {
                            $0.trackChangesEnabled = false
                            $0.trackBaseline = ""
                        }
                    }
                    Spacer()
                    Button("全部拒绝") {
                        context.replaceAll(options.trackBaseline, title: "拒绝全部更改")
                    }
                    .disabled(hunks.isEmpty)
                    Button("全部接受") {
                        let value = context.text
                        context.saveOptions { $0.trackBaseline = value }
                    }
                    .disabled(hunks.isEmpty)
                }
            }
        }
    }

    private func hunkView(_ lines: [ScreenplayLineRow], hunk: Int, rows: [ScreenplayLineRow]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(lines) { row in
                Text((row.kind == .removed ? "− " : "＋ ") + row.text)
                    .foregroundStyle(row.kind == .removed ? .red : .blue)
                    .strikethrough(row.kind == .removed)
                    .textSelection(.enabled)
            }
            HStack {
                Button("接受") {
                    let baseline = ScreenplayLineDiff.baseline(rows, accepting: [hunk])
                    context.saveOptions { $0.trackBaseline = baseline }
                }
                Button("拒绝") {
                    let value = ScreenplayLineDiff.current(rows, rejecting: [hunk])
                    context.replaceAll(value, title: "拒绝更改")
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.4)))
    }
}

private struct ScreenplayCompareSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var revisionID: UUID?

    var body: some View {
        let revisions = context.session.workspace.revisions.sorted { $0.createdAt > $1.createdAt }
        let chosen = revisions.first { $0.id == revisionID } ?? revisions.first
        SheetFrame(title: "稿件比较", width: 560, dismiss: dismiss) {
            if revisions.isEmpty {
                Text("还没有版本快照。先在“文件”里存为版本快照。").foregroundStyle(.secondary)
            } else {
                Picker("与此版本比较", selection: Binding(get: { chosen?.id ?? UUID() }, set: { revisionID = $0 })) {
                    ForEach(revisions) { revision in
                        Text("\(revision.title)　\(revision.createdAt.formatted(date: .abbreviated, time: .shortened))").tag(revision.id)
                    }
                }
                if let chosen {
                    let rows = ScreenplayLineDiff.rows(old: chosen.fountainText, new: context.text)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(rows) { row in
                                Text((row.kind == .removed ? "− " : row.kind == .added ? "＋ " : "   ") + row.text)
                                    .foregroundStyle(row.kind == .removed ? .red : row.kind == .added ? .blue : .primary)
                                    .strikethrough(row.kind == .removed)
                                    .textSelection(.enabled)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 340)
                }
            }
        }
    }
}

private struct ScreenplaySaveVersionSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var title = ""

    var body: some View {
        SheetFrame(title: "存为版本快照", width: 380, dismiss: dismiss) {
            TextField("版本名称", text: $title)
            Text("快照保存当前这一集的正文，之后可以在“稿件比较”里与它对照。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("保存") {
                    let name = title.trimmingCharacters(in: .whitespaces)
                    _ = context.session.checkpoint(name.isEmpty ? "手动快照" : name)
                    dismiss()
                }
            }
        }
    }
}

// MARK: - 角色分场

private struct ScreenplayBreakdownSheet: View {
    let context: ScreenplayToolContext
    let dismiss: () -> Void
    @State private var character = ""
    @State private var showsPrint = false

    var body: some View {
        let scenes = ScreenplayScenes.split(context.paragraphs)
        let appearing = scenes.filter { scene in
            scene.paragraphs.contains { paragraph in
                paragraph.type == .character && ScreenplayCueName.name(from: paragraph.text) == character
            }
        }
        SheetFrame(title: "角色分场", width: 460, dismiss: dismiss) {
            Picker("人物", selection: $character) {
                Text("选择人物").tag("")
                ForEach(context.speakers, id: \.self) { Text($0).tag($0) }
            }
            if !character.isEmpty {
                Text("\(character) 出现在 \(appearing.count) 场").foregroundStyle(.secondary)
                List(appearing) { scene in
                    Text(scene.hasHeading ? "\(scene.title)　\(scene.heading)" : scene.title)
                }
                .frame(height: 220)
            }
            HStack {
                Spacer()
                Button("打印这些场…") { showsPrint = true }
                    .disabled(appearing.isEmpty)
            }
        }
        .sheet(isPresented: $showsPrint) {
            ScreenplayPrintSheet(
                context: context,
                initialScope: .scenes(Set(appearing.map(\.number))),
                dismiss: { showsPrint = false }
            )
        }
    }
}
