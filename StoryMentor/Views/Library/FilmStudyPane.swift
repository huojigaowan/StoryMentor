import SwiftData
import SwiftUI

/// Where the 拉片 form keeps its choice.
enum FilmStudyPreferences {
    /// Scenes listed from the ending back (从结果倒退).
    static let backwardKey = "storymentor.library.filmStudy.backward"
}

typealias FilmStudyField<Value> = WritableKeyPath<FilmStudy, Value> & Sendable
typealias FilmStudySceneField<Value> = WritableKeyPath<FilmStudyScene, Value> & Sendable

/// The film a 拉片 form is filling in. Typing changes `study`; once it
/// pauses the Markdown goes into the sheet through the 文库's own publish
/// path (正文历史, goals, saving) and to any other editor on the sheet.
@MainActor
@Observable
final class FilmStudyDocument {
    let sheetID: UUID
    private(set) var study: FilmStudy
    /// Scene cards folded to their header.
    var collapsed: Set<UUID> = []
    /// The text `study` was read from, or last written as.
    @ObservationIgnored private(set) var source: String
    @ObservationIgnored private(set) var hasUnwrittenChanges = false
    /// The form wrote `source` itself; reading a sheet never rewrites it.
    @ObservationIgnored private var wroteSource = false
    @ObservationIgnored var write: ((String) -> Void)?
    @ObservationIgnored private var writeTask: Task<Void, Never>?
    /// Marks this form's changes in `LibraryEditorSync`.
    let origin = UUID()

    init(sheetID: UUID, text: String) {
        self.sheetID = sheetID
        source = text
        study = Self.read(text)
    }

    private static func read(_ text: String) -> FilmStudy {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .blank : FilmStudyMarkdown.parse(text)
    }

    // MARK: Fields

    func binding<Value: Equatable & Sendable>(_ field: FilmStudyField<Value>) -> Binding<Value> {
        Binding(get: { self.study[keyPath: field] }, set: { self.set(field, to: $0) })
    }

    func binding<Value: Equatable & Sendable>(_ field: FilmStudySceneField<Value>, of id: UUID,
                                              fallback: Value) -> Binding<Value> {
        Binding(get: { self.scene(id)?[keyPath: field] ?? fallback }, set: { self.set(field, of: id, to: $0) })
    }

    func scene(_ id: UUID) -> FilmStudyScene? { study.scenes.first { $0.id == id } }

    func index(of id: UUID) -> Int? { study.scenes.firstIndex { $0.id == id } }

    func set<Value: Equatable>(_ field: WritableKeyPath<FilmStudy, Value>, to value: Value) {
        guard study[keyPath: field] != value else { return }
        study[keyPath: field] = value
        changed()
    }

    func set<Value: Equatable>(_ field: WritableKeyPath<FilmStudyScene, Value>, of id: UUID, to value: Value) {
        guard let index = index(of: id), study.scenes[index][keyPath: field] != value else { return }
        study.scenes[index][keyPath: field] = value
        changed()
    }

    /// “1234” becomes 00:12:34 once the author leaves the field.
    func normalizeTimecodes(of id: UUID) {
        guard let scene = scene(id) else { return }
        set(\.start, of: id, to: FilmStudyTimecode.normalized(scene.start))
        set(\.end, of: id, to: FilmStudyTimecode.normalized(scene.end))
    }

    // MARK: Scenes

    /// A new scene after `id` (at the end when nil), starting where the one before it ends.
    @discardableResult
    func addScene(after id: UUID?, undoManager: UndoManager?) -> UUID {
        var scene = FilmStudyScene()
        change("添加一场", undoManager: undoManager) { study in
            let index = id.flatMap { id in study.scenes.firstIndex { $0.id == id } }.map { $0 + 1 } ?? study.scenes.count
            if index > 0 { scene.start = study.scenes[index - 1].end }
            study.scenes.insert(scene, at: index)
        }
        return scene.id
    }

    func duplicateScene(_ id: UUID, undoManager: UndoManager?) {
        change("复制一场", undoManager: undoManager) { study in
            guard let index = study.scenes.firstIndex(where: { $0.id == id }) else { return }
            var copy = study.scenes[index]
            copy.id = UUID()
            study.scenes.insert(copy, at: index + 1)
        }
    }

    func moveScene(_ id: UUID, by offset: Int, undoManager: UndoManager?) {
        change(offset < 0 ? "上移一场" : "下移一场", undoManager: undoManager) { study in
            guard let index = study.scenes.firstIndex(where: { $0.id == id }),
                  study.scenes.indices.contains(index + offset) else { return }
            study.scenes.swapAt(index, index + offset)
        }
    }

    func removeScene(_ id: UUID, undoManager: UndoManager?) {
        change("删除一场", undoManager: undoManager) { study in
            study.scenes.removeAll { $0.id == id }
        }
    }

    func toggleCollapsed(_ id: UUID) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
    }

    // MARK: Undo and writing

    /// One step ⌘Z takes back. Typing inside a field has the field's own undo.
    private func change(_ action: String, undoManager: UndoManager?, _ body: (inout FilmStudy) -> Void) {
        let before = study
        body(&study)
        guard study != before else { return }
        registerUndo(restoring: before, action: action, undoManager: undoManager)
        changed()
    }

    private func registerUndo(restoring previous: FilmStudy, action: String, undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { document in
            let current = document.study
            document.study = previous
            document.registerUndo(restoring: current, action: action, undoManager: undoManager)
            document.changed()
        }
        undoManager.setActionName(action)
    }

    private func changed() {
        hasUnwrittenChanges = true
        writeTask?.cancel()
        writeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.publish()
        }
    }

    /// Writes the form into the sheet now. `force` writes again what the form
    /// last wrote; a sheet only read here is never rewritten.
    func publish(force: Bool = false) {
        writeTask?.cancel()
        writeTask = nil
        if hasUnwrittenChanges {
            hasUnwrittenChanges = false
            source = FilmStudyMarkdown.render(study)
            wroteSource = true
            write?(source)
        } else if force, wroteSource {
            write?(source)
        }
    }

    /// Text another editor or 正文历史 wrote: read, unless the form holds
    /// typing not written yet (that typing is written over it next).
    func adopt(_ text: String) {
        guard !hasUnwrittenChanges, !text.isSameText(as: source) else { return }
        source = text
        wroteSource = false
        study = Self.read(text).keepingIdentity(of: study)
    }
}

enum FilmStudyFocus: Hashable {
    case title
    case start(UUID)
    case end(UUID)
    case place(UUID)
}

/// A film in 拉片 as a form: its profile and skeleton, the chain of scenes
/// (骨牌链), and one fixed table per scene to fill in against the film.
struct FilmStudyPane: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.undoManager) private var undoManager
    let session: LibraryEditorSession
    let tab: LibraryTab
    let sheet: LibrarySheet
    let context: LibraryPaneContext

    @State private var document: FilmStudyDocument?
    @State private var owner = UUID()
    @AppStorage(FilmStudyPreferences.backwardKey) private var backward = false
    @FocusState private var focus: FilmStudyFocus?

    private var palette: EditorTheme.Palette { context.palette }

    var body: some View {
        Group {
            if let document {
                content(document)
            } else {
                Color(nsColor: palette.background)
            }
        }
        .environment(\.colorScheme, palette.isDark ? .dark : .light)
        .onAppear(perform: attach)
        .onDisappear(perform: detach)
        .onChange(of: sheet.text) { _, text in document?.adopt(text) }
        .onChange(of: focus) { old, _ in
            switch old {
            case .start(let id), .end(let id): document?.normalizeTimecodes(of: id)
            default: break
            }
        }
    }

    private var columnWidth: CGFloat { min(980, max(720, context.style.columnWidth + 200)) }

    private func content(_ document: FilmStudyDocument) -> some View {
        let study = document.study
        let shown = backward ? Array(study.scenes.reversed()) : study.scenes
        let numbers = Dictionary(uniqueKeysWithValues: study.scenes.enumerated().map { ($0.element.id, $0.offset + 1) })
        // A film in the trash reads as the same form, unchangeable.
        let editable = !LibraryStore.isInTrash(sheet)
        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    FilmStudyTopBar(document: document, palette: palette, backward: $backward,
                                    isActive: context.layout.activeTab.id == tab.id) {
                        add(after: nil, in: document, proxy: proxy)
                    }
                    .disabled(!editable)
                    if !study.scenes.isEmpty {
                        FilmStudyChain(scenes: shown, numbers: numbers, backward: backward, palette: palette) { id in
                            document.collapsed.remove(id)
                            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) }
                        }
                    }
                }
                .frame(maxWidth: columnWidth + 32)
                .frame(maxWidth: .infinity)
                FilmStudyRule(palette: palette)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        FilmStudyProfile(document: document, palette: palette, focus: $focus)
                            .padding(.bottom, 6)
                        if study.scenes.isEmpty {
                            addButton("添加第一场", in: document, proxy: proxy)
                        }
                        ForEach(shown) { scene in
                            let number = numbers[scene.id] ?? 0
                            let previous = number > 1 ? study.scenes[number - 2].outcome : ""
                            FilmStudySceneCard(document: document, scene: scene, number: number,
                                               count: study.scenes.count, previousOutcome: previous,
                                               palette: palette, focus: $focus) { id in
                                add(after: id, in: document, proxy: proxy)
                            }
                            .id(scene.id)
                        }
                        if !study.scenes.isEmpty {
                            addButton("添加一场", in: document, proxy: proxy)
                        }
                        FilmStudyTakeaways(document: document, palette: palette)
                            .padding(.top, 6)
                    }
                    .disabled(!editable)
                    .frame(maxWidth: columnWidth, alignment: .leading)
                    .padding(.horizontal, 32)
                    .padding(.top, 28)
                    .padding(.bottom, 80)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background(Color(nsColor: palette.background))
        .overlay(alignment: .top) {
            if !editable {
                Text("这篇文稿在废纸篓里。恢复后才能编辑。")
                    .interfaceFont(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 12)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            context.layout.activate(tab)
            context.model.chooseInList(tab.content)
        })
    }

    private func addButton(_ title: String, in document: FilmStudyDocument, proxy: ScrollViewProxy) -> some View {
        Button {
            add(after: backward ? nil : document.study.scenes.last?.id, in: document, proxy: proxy)
        } label: {
            Label(title, systemImage: "plus")
                .interfaceFont(.system(size: 13, weight: .medium))
                .frame(maxWidth: .infinity)
                .interfaceMinHeight(40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(nsColor: palette.text).opacity(0.6))
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: palette.text).opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        }
        .help("在最后添加一场（⌘↩），开始时间接上一场的结束")
    }

    private func add(after id: UUID?, in document: FilmStudyDocument, proxy: ScrollViewProxy) {
        let made = document.addScene(after: id ?? document.study.scenes.last?.id, undoManager: undoManager)
        // Once the new card is in the stack: scrolling in the same update finds nothing to scroll to.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(50))
            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(made, anchor: .top) }
            try? await Task.sleep(for: .milliseconds(250))
            focus = .place(made)
        }
    }

    // MARK: Writing to the sheet

    private func attach() {
        let document = self.document ?? FilmStudyDocument(sheetID: sheet.id, text: sheet.text)
        self.document = document
        let model = context.model
        let sheet = self.sheet
        let modelContext = self.modelContext
        let session = self.session
        let origin = document.origin
        document.write = { text in
            let statistics = TextStatistics(markdown: text)
            model.sync.publish(text, sheet: sheet.id, origin: origin)
            model.publish(text, statistics: statistics, sheetID: sheet.id, context: modelContext, sheet: sheet)
            session.update(statistics: statistics)
        }
        session.formOwner = owner
        session.formPublishHandler = { [weak document] force in document?.publish(force: force) }
        LibraryEditorSync.register(session)
        session.update(statistics: sheet.statistics)
        if session.wantsFocus {
            session.wantsFocus = false
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(100))
                focus = .title
            }
        }
    }

    private func detach() {
        guard let document else { return }
        document.publish()
        if session.formOwner == owner {
            session.formPublishHandler = nil
            session.formOwner = nil
        }
        undoManager?.removeAllActions(withTarget: document)
    }
}

// MARK: - Bars

/// Above the form: how far the film has been taken apart, the reading
/// direction, and a new scene.
private struct FilmStudyTopBar: View {
    let document: FilmStudyDocument
    let palette: EditorTheme.Palette
    @Binding var backward: Bool
    let isActive: Bool
    let onAdd: () -> Void

    var body: some View {
        let study = document.study
        let runtime = FilmStudyTimecode.runtimeSeconds(study.runtime)
        HStack(spacing: 14) {
            Text("\(study.scenes.count) 场")
                .monospacedDigit()
            if let reached = study.reachedSeconds {
                HStack(spacing: 8) {
                    Text("已拉到 " + FilmStudyTimecode.format(reached)
                         + (runtime.map { " / " + FilmStudyTimecode.format($0) } ?? ""))
                        .monospacedDigit()
                    if let runtime, runtime > 0 {
                        ProgressView(value: min(1, Double(reached) / Double(runtime)))
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                            .frame(width: 90)
                    }
                }
                .help("最远的时间码；填了片长时显示进度")
            }
            Spacer(minLength: 8)
            Toggle(isOn: $backward) {
                Label("从结局倒推", systemImage: "arrow.uturn.backward")
            }
            .toggleStyle(.button)
            .labelStyle(.iconOnly)
            .help(backward ? "正在从结局倒推：最后一场在前。再点一次按影片顺序排列"
                           : "从结局倒推：从结果出发，逐张找出相邻的多米诺骨牌")
            .accessibilityLabel("从结局倒推")
            addButton
        }
        .interfaceFont(.callout)
        .foregroundStyle(Color(nsColor: palette.secondaryText))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var addButton: some View {
        let button = Button("添加一场", systemImage: "plus", action: onAdd)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("在最后添加一场（⌘↩）")
            .accessibilityLabel("添加一场")
        // Only the pane in use answers ⌘↩.
        if isActive { button.keyboardShortcut(.return, modifiers: .command) } else { button }
    }
}

/// 骨牌链: every scene as a tile, its value's turn on it; a click goes there.
private struct FilmStudyChain: View {
    let scenes: [FilmStudyScene]
    let numbers: [UUID: Int]
    let backward: Bool
    let palette: EditorTheme.Palette
    let onChoose: (UUID) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 3) {
                // Not the scenes' IDs: those belong to the cards that `scrollTo` looks for.
                ForEach(Array(scenes.enumerated()), id: \.offset) { offset, scene in
                    if offset > 0 {
                        Image(systemName: backward ? "chevron.left" : "chevron.right")
                            .interfaceFont(.system(size: 8, weight: .bold))
                            .foregroundStyle(Color(nsColor: palette.text).opacity(0.25))
                    }
                    tile(scene)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        // A sideways scroll view takes every point of height it is offered.
        .frame(height: 50)
        .accessibilityLabel("骨牌链")
    }

    private func tile(_ scene: FilmStudyScene) -> some View {
        let number = numbers[scene.id] ?? 0
        let turn = FilmStudyTurnStyle(scene.turn)
        return Button { onChoose(scene.id) } label: {
            VStack(spacing: 2) {
                Text("\(number)")
                    .interfaceFont(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color(nsColor: palette.text).opacity(0.8))
                Image(systemName: turn.symbol)
                    .interfaceFont(.system(size: 9, weight: .bold))
                    .foregroundStyle(turn.color(palette))
            }
            .frame(width: 28, height: 36)
            .background(Color(nsColor: palette.text).opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(alignment: .bottom) {
                if scene.turn != .unknown {
                    Capsule().fill(turn.color(palette)).frame(width: 14, height: 2).padding(.bottom, 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tileHelp(scene, number: number))
        .accessibilityLabel("第 \(number) 场，\(turn.title)")
    }

    private func tileHelp(_ scene: FilmStudyScene, number: Int) -> String {
        var lines = ["第 \(number) 场" + (scene.location.isEmpty ? "" : " · " + scene.location)]
        if !scene.start.isEmpty { lines.append(scene.start + (scene.end.isEmpty ? "" : " – " + scene.end)) }
        if !scene.want.isEmpty { lines.append("想要：" + scene.want) }
        if !scene.outcome.isEmpty { lines.append("结果：" + scene.outcome) }
        lines.append(FilmStudyTurnStyle(scene.turn).title)
        return lines.joined(separator: "\n")
    }
}

/// How a turn is drawn: in the chain, the card header and the value row.
private struct FilmStudyTurnStyle {
    let turn: FilmStudyTurn

    init(_ turn: FilmStudyTurn) { self.turn = turn }

    var symbol: String {
        switch turn {
        case .rising: "arrow.up.right"
        case .falling: "arrow.down.right"
        case .flat: "equal"
        case .unknown: "circle.dotted"
        }
    }

    var title: String {
        switch turn {
        case .rising: "价值由负转正"
        case .falling: "价值由正转负"
        case .flat: "价值没有变化"
        case .unknown: "价值变化未填"
        }
    }

    func color(_ palette: EditorTheme.Palette) -> Color {
        switch turn {
        case .rising: .green
        case .falling: .red
        case .flat: .orange
        case .unknown: Color(nsColor: palette.text).opacity(0.3)
        }
    }
}

// MARK: - The film

private struct FilmStudyProfile: View {
    let document: FilmStudyDocument
    let palette: EditorTheme.Palette
    var focus: FocusState<FilmStudyFocus?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FilmStudyTextField(prompt: "片名", text: document.binding(\.title), palette: palette,
                               style: .system(size: 26, weight: .bold), multiline: false, accessibility: "片名",
                               focus: focus, focusValue: .title)
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                fact("导演", \.director, width: 130)
                fact("编剧", \.writer, width: 130)
                fact("年份", \.year, width: 52)
                fact("片长", \.runtime, width: 76, prompt: "分钟")
                Spacer(minLength: 0)
            }
            Text("唯一目标是动作：触发 → 堆积，因果相连如多米诺骨牌；读潜文本：表面下的真实意图。")
                .interfaceFont(.callout)
                .foregroundStyle(Color(nsColor: palette.secondaryText))
            FilmStudyTableCard(palette: palette) {
                FilmStudyRowGroup(name: "全片", palette: palette) {
                    row("一句话故事", \.logline, prompt: "谁，想要什么，遇到什么阻碍，最后怎样")
                    FilmStudyRule(palette: palette)
                    row("主角与欲望", \.protagonist, prompt: "主角是谁，整部片里他最想要什么")
                    FilmStudyRule(palette: palette)
                    row("核心戏剧问题", \.centralQuestion, prompt: "全片让观众一直悬着的那个问题")
                    FilmStudyRule(palette: palette)
                    row("结局", \.ending, prompt: "最后一张骨牌：从这里倒推每一场",
                        help: "从结果倒退：先写清结局，再逐场找出相邻的骨牌")
                }
            }
        }
    }

    private func fact(_ label: String, _ field: FilmStudyField<String>, width: CGFloat, prompt: String = "") -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .interfaceFont(.callout)
                .foregroundStyle(Color(nsColor: palette.secondaryText))
            FilmStudyTextField(prompt: prompt, text: document.binding(field), palette: palette, multiline: false,
                               accessibility: label)
                .frame(width: width)
                .padding(.bottom, 3)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color(nsColor: palette.text).opacity(0.15)).frame(height: 1)
                }
        }
    }

    private func row(_ label: String, _ field: FilmStudyField<String>, prompt: String, help: String = "") -> some View {
        FilmStudyRow(label: label, help: help, palette: palette) {
            FilmStudyTextField(prompt: prompt, text: document.binding(field), palette: palette, accessibility: label)
        }
    }
}

private struct FilmStudyTakeaways: View {
    let document: FilmStudyDocument
    let palette: EditorTheme.Palette

    var body: some View {
        FilmStudyTableCard(palette: palette) {
            FilmStudyRowGroup(name: "心得", palette: palette) {
                FilmStudyRow(label: "拉片心得", palette: palette) {
                    FilmStudyTextField(prompt: "这部片教会我的：倒推出的因果链、潜台词、值得偷师的手法",
                                       text: document.binding(\.takeaways), palette: palette, accessibility: "拉片心得")
                        .frame(minHeight: 54, alignment: .topLeading)
                }
            }
        }
    }
}

// MARK: - A scene

/// One scene's fixed table: 坐标, 动作, 欲望, 冲突, 价值, 潜文本, 钩子 and 备注,
/// each group named in a merged cell on the left, as a printed 拉片表.
private struct FilmStudySceneCard: View {
    @Environment(\.undoManager) private var undoManager
    let document: FilmStudyDocument
    let scene: FilmStudyScene
    let number: Int
    let count: Int
    /// The scene before's 结果: the domino that tips this one.
    let previousOutcome: String
    let palette: EditorTheme.Palette
    var focus: FocusState<FilmStudyFocus?>.Binding
    let onInsert: (UUID) -> Void

    private var id: UUID { scene.id }
    private var isCollapsed: Bool { document.collapsed.contains(scene.id) }

    var body: some View {
        FilmStudyTableCard(palette: palette) {
            header
            if !isCollapsed {
                FilmStudyRule(palette: palette)
                coordinates
                FilmStudyRule(palette: palette)
                action
                FilmStudyRule(palette: palette)
                desireAndConflict
                FilmStudyRule(palette: palette)
                FilmStudyRowGroup(name: "价值", palette: palette) {
                    FilmStudyRow(label: "价值变化", help: "角色的价值状态必须发生正负变化", palette: palette) { value }
                }
                FilmStudyRule(palette: palette)
                subtextAndHook
            }
        }
        .contextMenu { menuItems }
    }

    private var coordinates: some View {
        FilmStudyRowGroup(name: "坐标", palette: palette) {
            FilmStudyRow(label: "场次与地点", help: "物理坐标：内外、地点、时间", palette: palette) { location }
            FilmStudyRule(palette: palette)
            field("人物", \.characters, prompt: "出场人物")
        }
    }

    private var action: some View {
        FilmStudyRowGroup(name: "动作", palette: palette) {
            FilmStudyRow(label: "触发", help: "两个紧密相连的事件之一：点燃这场戏的事。因果律，多米诺骨牌",
                         palette: palette) {
                VStack(alignment: .leading, spacing: 5) {
                    if !previousOutcome.isEmpty {
                        Label("上一张骨牌：" + previousOutcome, systemImage: "arrow.turn.down.right")
                            .interfaceFont(.callout)
                            .foregroundStyle(Color(nsColor: palette.secondaryText))
                            .lineLimit(2)
                            .help("第 \(number - 1) 场的结果")
                    }
                    text(\.trigger, prompt: "什么事点燃了这场戏（因）", label: "触发")
                }
            }
            FilmStudyRule(palette: palette)
            field("堆积", \.buildup, prompt: "动作怎样一步步加压，直到推倒下一张骨牌",
                  help: "两个紧密相连的事件之二：触发之后不断堆积的动作")
        }
    }

    private var desireAndConflict: some View {
        VStack(spacing: 0) {
            FilmStudyRowGroup(name: "欲望", palette: palette) {
                field("谁想要什么", \.want, prompt: "谁 · 想要什么（场景目标，动力源）", help: "场景目标，欲望（动力源）")
            }
            FilmStudyRule(palette: palette)
            FilmStudyRowGroup(name: "冲突", palette: palette) {
                field("阻碍", \.obstacle, prompt: "谁或什么挡在路上", help: "阻碍（冲突）")
                FilmStudyRule(palette: palette)
                field("期望", \.expectation, prompt: "他以为会得到什么", help: "期望与结果之间的鸿沟")
                FilmStudyRule(palette: palette)
                field("结果", \.outcome, prompt: "实际得到什么：鸿沟所在，也是下一场的因",
                      help: "期望与结果之间的鸿沟；它会作为“上一张骨牌”出现在下一场")
            }
        }
    }

    private var subtextAndHook: some View {
        VStack(spacing: 0) {
            FilmStudyRowGroup(name: "潜文本", palette: palette) {
                field("表面", \.surface, prompt: "说的、做的")
                FilmStudyRule(palette: palette)
                field("真实意图", \.intent, prompt: "表面下真正想要的", help: "潜文本：表面下的真实意图")
                FilmStudyRule(palette: palette)
                field("潜台词", \.subtext, prompt: "关键台词，以及话里没说出口的")
            }
            FilmStudyRule(palette: palette)
            FilmStudyRowGroup(name: "钩子", palette: palette) {
                field("观众的问题", \.question, prompt: "看完这场，观众最想知道什么",
                      help: "戏剧性问题：让人想继续看下一场的钩子")
            }
            FilmStudyRule(palette: palette)
            FilmStudyRowGroup(name: "其他", palette: palette) {
                field("备注", \.notes, prompt: "镜头、声音、剪辑，或别的发现")
            }
        }
    }

    // MARK: Header

    private var header: some View {
        let turn = FilmStudyTurnStyle(scene.turn)
        return HStack(spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { document.toggleCollapsed(id) }
            } label: {
                Image(systemName: "chevron.right")
                    .interfaceFont(.system(size: 10, weight: .bold))
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(nsColor: palette.secondaryText))
            .help(isCollapsed ? "展开这一场" : "收起这一场")
            .accessibilityLabel(isCollapsed ? "展开第 \(number) 场" : "收起第 \(number) 场")
            Text("第 \(number) 场")
                .interfaceFont(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color(nsColor: palette.text))
            if !scene.location.isEmpty {
                Text(scene.location)
                    .interfaceFont(.callout)
                    .foregroundStyle(Color(nsColor: palette.secondaryText))
                    .lineLimit(1)
            }
            if scene.turn != .unknown {
                Image(systemName: turn.symbol)
                    .interfaceFont(.system(size: 10, weight: .bold))
                    .foregroundStyle(turn.color(palette))
                    .help(turn.title)
            }
            Spacer(minLength: 12)
            timecode(\.start, prompt: "开始", focus: .start(id))
            Text("–").foregroundStyle(Color(nsColor: palette.secondaryText))
            timecode(\.end, prompt: "结束", focus: .end(id))
            if let duration = FilmStudyTimecode.duration(from: scene.start, to: scene.end) {
                Text(duration)
                    .interfaceFont(.callout.monospacedDigit())
                    .foregroundStyle(Color(nsColor: palette.secondaryText))
                    .frame(minWidth: 52, alignment: .trailing)
            }
            Menu { menuItems } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("这一场的操作")
            .accessibilityLabel("第 \(number) 场的操作")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(nsColor: palette.text).opacity(0.045))
    }

    @ViewBuilder
    private var menuItems: some View {
        Button("在后面插入一场") { onInsert(id) }
        Button("复制这一场") { document.duplicateScene(id, undoManager: undoManager) }
        Divider()
        Button("上移") { document.moveScene(id, by: -1, undoManager: undoManager) }
            .disabled(number <= 1)
        Button("下移") { document.moveScene(id, by: 1, undoManager: undoManager) }
            .disabled(number >= count)
        Divider()
        Button("删除这一场", role: .destructive) { document.removeScene(id, undoManager: undoManager) }
    }

    private func timecode(_ field: FilmStudySceneField<String>, prompt: String, focus value: FilmStudyFocus) -> some View {
        FilmStudyTextField(prompt: prompt, text: document.binding(field, of: id, fallback: ""), palette: palette,
                           style: .system(size: 13).monospacedDigit(), multiline: false,
                           accessibility: "第 \(number) 场\(prompt)时间", focus: focus, focusValue: value)
            .onSubmit { document.normalizeTimecodes(of: id) }
            .frame(width: 66)
            .help("时间码：输入 1234 即 00:12:34")
    }

    // MARK: Rows

    private var location: some View {
        HStack(spacing: 10) {
            FilmStudyChoice(title: "内/外", options: FilmStudyMarkdown.settings,
                            selection: document.binding(\.setting, of: id, fallback: ""), palette: palette)
            FilmStudyTextField(prompt: "地点", text: document.binding(\.place, of: id, fallback: ""), palette: palette,
                               accessibility: "第 \(number) 场地点", focus: focus, focusValue: .place(id))
            FilmStudyChoice(title: "时间", options: FilmStudyMarkdown.times,
                            selection: document.binding(\.time, of: id, fallback: ""), palette: palette)
        }
    }

    private var value: some View {
        let turn = FilmStudyTurnStyle(scene.turn)
        return HStack(spacing: 10) {
            FilmStudyTextField(prompt: "价值，如 信任、安全、爱", text: document.binding(\.value, of: id, fallback: ""),
                               palette: palette, accessibility: "价值")
                .frame(minWidth: 120)
            FilmStudyChargePicker(title: "开场", charge: document.binding(\.valueBefore, of: id, fallback: .unset),
                                  palette: palette)
            Image(systemName: "arrow.right")
                .interfaceFont(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color(nsColor: palette.secondaryText))
            FilmStudyChargePicker(title: "收场", charge: document.binding(\.valueAfter, of: id, fallback: .unset),
                                  palette: palette)
            if scene.turn != .unknown {
                Label(turn.title, systemImage: turn.symbol)
                    .interfaceFont(.callout)
                    .foregroundStyle(turn.color(palette))
                    .fixedSize()
                    .help(scene.turn == .flat ? "价值没有发生正负变化：这场戏可能没有转折" : turn.title)
            }
        }
    }

    private func field(_ label: String, _ field: FilmStudySceneField<String>, prompt: String, help: String = "") -> some View {
        FilmStudyRow(label: label, help: help, palette: palette) {
            text(field, prompt: prompt, label: label)
        }
    }

    private func text(_ field: FilmStudySceneField<String>, prompt: String, label: String) -> some View {
        FilmStudyTextField(prompt: prompt, text: document.binding(field, of: id, fallback: ""), palette: palette,
                           accessibility: "第 \(number) 场\(label)")
    }
}

// MARK: - Table parts

/// A table with rounded corners and a hairline frame.
private struct FilmStudyTableCard<Content: View>: View {
    let palette: EditorTheme.Palette
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color(nsColor: palette.background))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: palette.text).opacity(0.13))
            }
    }
}

/// Rows under one name, the name in a merged cell on the left.
private struct FilmStudyRowGroup<Rows: View>: View {
    let name: String
    let palette: EditorTheme.Palette
    @ViewBuilder let rows: Rows

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                ForEach(Array(name.enumerated()), id: \.offset) { _, character in
                    Text(String(character))
                }
            }
                .interfaceFont(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(nsColor: palette.secondaryText))
                .padding(.vertical, 5)
                .frame(width: 30)
                .frame(maxHeight: .infinity)
                .background(Color(nsColor: palette.text).opacity(0.05))
                .accessibilityHidden(true)
            FilmStudyRule(palette: palette, vertical: true)
            VStack(spacing: 0) { rows }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// One row: its label, a hairline, what is written.
private struct FilmStudyRow<Content: View>: View {
    let label: String
    var help = ""
    let palette: EditorTheme.Palette
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(label)
                .interfaceFont(.body)
                .foregroundStyle(Color(nsColor: palette.secondaryText))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(width: 104, alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .background(Color(nsColor: palette.text).opacity(0.02))
                .help(help.isEmpty ? label : help)
            FilmStudyRule(palette: palette, vertical: true)
            content
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct FilmStudyRule: View {
    let palette: EditorTheme.Palette
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: palette.text).opacity(0.1))
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

/// A borderless field in the theme's ink; its prompt drawn in the same ink, faint.
private struct FilmStudyTextField: View {
    let prompt: String
    @Binding var text: String
    let palette: EditorTheme.Palette
    var style: InterfaceTextStyle = .body
    var multiline = true
    var accessibility = ""
    var focus: FocusState<FilmStudyFocus?>.Binding?
    var focusValue: FilmStudyFocus?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty, !prompt.isEmpty {
                Text(prompt)
                    .interfaceFont(style)
                    .foregroundStyle(Color(nsColor: palette.text).opacity(0.3))
                    .lineLimit(1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            Group {
                if multiline {
                    TextField("", text: $text, axis: .vertical)
                } else {
                    TextField("", text: $text)
                }
            }
            .textFieldStyle(.plain)
            .interfaceFont(style)
            .foregroundStyle(Color(nsColor: palette.text))
            .modifier(FilmStudyFocusModifier(focus: focus, value: focusValue))
            .accessibilityLabel(accessibility.isEmpty ? prompt : accessibility)
        }
    }
}

private struct FilmStudyFocusModifier: ViewModifier {
    let focus: FocusState<FilmStudyFocus?>.Binding?
    let value: FilmStudyFocus?

    func body(content: Content) -> some View {
        if let focus, let value {
            content.focused(focus, equals: value)
        } else {
            content
        }
    }
}

/// 内外 or 时间: a word from a short list, or none.
private struct FilmStudyChoice: View {
    let title: String
    let options: [String]
    @Binding var selection: String
    let palette: EditorTheme.Palette

    var body: some View {
        // A word typed into the Markdown that the list lacks stays choosable.
        let shown = options + (selection.isEmpty || options.contains(selection) ? [] : [selection])
        Menu {
            Picker(title, selection: $selection) {
                Text("不填").tag("")
                ForEach(shown, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(selection.isEmpty ? title : selection)
                .interfaceFont(.body)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        // A borderless menu draws its label in its own style, not the label's.
        .foregroundStyle(Color(nsColor: palette.text).opacity(selection.isEmpty ? 0.35 : 0.9))
        .tint(Color(nsColor: palette.text).opacity(selection.isEmpty ? 0.35 : 0.9))
        .fixedSize()
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(selection.isEmpty ? "未填" : selection)
    }
}

/// ＋ or －; a second click on the chosen one clears it.
private struct FilmStudyChargePicker: View {
    let title: String
    @Binding var charge: FilmStudyCharge
    let palette: EditorTheme.Palette

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .interfaceFont(.callout)
                .foregroundStyle(Color(nsColor: palette.secondaryText))
            HStack(spacing: 2) {
                ForEach([FilmStudyCharge.positive, .negative], id: \.self) { option in
                    let chosen = charge == option
                    Button {
                        charge = chosen ? .unset : option
                    } label: {
                        Text(option.rawValue)
                            .interfaceFont(.system(size: 13, weight: .bold))
                            .frame(width: 22, height: 20)
                            .foregroundStyle(chosen ? Color.white : Color(nsColor: palette.text).opacity(0.55))
                            .background(chosen ? (option == .positive ? Color.green : Color.red)
                                               : Color(nsColor: palette.text).opacity(0.07),
                                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(title + (option == .positive ? "为正" : "为负"))
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
        .help("\(title)时的价值：正或负，再点一次取消")
    }
}
