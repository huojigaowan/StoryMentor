import AppKit
import SwiftData
import SwiftUI

enum ScreenplayPlanningMode: String, CaseIterable, Identifiable {
    /// The beat board and outline have their own page (`plan`), as in Final
    /// Draft. The stored values predate the names.
    case script = "剧本", plan = "节拍规划"
    var id: String { rawValue }
    var displayTitle: String {
        switch self {
        case .script: "正文"
        case .plan: "节拍板"
        }
    }
    var symbol: String {
        switch self {
        case .script: "doc.text"
        case .plan: "rectangle.3.group"
        }
    }
    /// The script stays mounted but hidden on these pages.
    var hidesScript: Bool { self != .script }

    /// The page a saved value opens. The 资料 page (stored as 节拍板) and the
    /// 故事 page (stored as 阴阳八卦) are gone; a choice saved on either opens
    /// the 节拍板.
    static func stored(_ raw: String) -> Self {
        if raw == "并排" { return .script }
        if raw == legacyStoryPage || raw == legacyMaterialPage { return .plan }
        return Self(rawValue: raw) ?? .script
    }

    /// What the removed 故事 page was saved as.
    static let legacyStoryPage = "阴阳八卦"
    /// What the removed 资料 page was saved as.
    static let legacyMaterialPage = "节拍板"

    /// Where the page is saved.
    static let storageKey = "storymentor.planning.mode"

    /// Turns the page from outside it: 找到它 shows the 正文.
    static func show(_ mode: Self) {
        UserDefaults.standard.set(mode.rawValue, forKey: storageKey)
    }
}

/// 正文页分屏：水平是上下两栏，垂直是左右两栏。两栏编辑同一集正文，各自滚动；
/// 第二栏也可以换成译文或双语对照。
enum ScreenplaySplitAxis: String, CaseIterable, Identifiable {
    case off, horizontal, vertical
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: "关闭分屏"
        case .horizontal: "水平分屏（上下）"
        case .vertical: "垂直分屏（左右）"
        }
    }
}

/// 正文页上的概览：场景视图与索引卡视图，只读，点一场即回到正文定位。
enum ScreenplayOverview: String, CaseIterable, Identifiable {
    case off, scenes, cards
    var id: String { rawValue }
}

struct ScreenplayPlanningActions {
    var mode: ScreenplayPlanningMode
    var setMode: (ScreenplayPlanningMode) -> Void
    var splitAxis: ScreenplaySplitAxis
    var setSplitAxis: (ScreenplaySplitAxis) -> Void
    var overview: ScreenplayOverview
    var setOverview: (ScreenplayOverview) -> Void
    var newBeat: () -> Void
    /// Final Draft's 显示/隐藏大纲编辑器 over the beat board.
    var outlineHidden: Bool
    var setOutlineHidden: (Bool) -> Void
}

private struct ScreenplayPlanningActionsKey: FocusedValueKey {
    typealias Value = ScreenplayPlanningActions
}

private struct ScreenplayBoardControllerKey: FocusedValueKey {
    typealias Value = ScreenplayPlanningController
}

extension FocusedValues {
    var screenplayBoardController: ScreenplayPlanningController? {
        get { self[ScreenplayBoardControllerKey.self] }
        set { self[ScreenplayBoardControllerKey.self] = newValue }
    }
    var screenplayPlanningActions: ScreenplayPlanningActions? {
        get { self[ScreenplayPlanningActionsKey.self] }
        set { self[ScreenplayPlanningActionsKey.self] = newValue }
    }
}

struct ScreenplayPlanningWorkspace<Editor: View, SecondPane: View>: View {
    @State private var controller: ScreenplayPlanningController
    @AppStorage(ScreenplayPlanningMode.storageKey) private var modeRaw = ScreenplayPlanningMode.script.rawValue
    @AppStorage("storymentor.planning.split-ratio") private var splitRatio = 0.5
    @AppStorage("storymentor.outline.hidden") private var outlineHidden = false
    @AppStorage("storymentor.planning.split-axis") private var splitAxisRaw = ScreenplaySplitAxis.off.rawValue
    @AppStorage("storymentor.screenplay.overview") private var overviewRaw = ScreenplayOverview.off.rawValue
    @State private var ratioAtDragStart: Double?
    @State private var toolbarTopInset: CGFloat = 52
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    let isVisible: Bool
    let workshop: WorkshopSession?
    let requestedBeatID: UUID?
    let session: ScreenplayStudioSession
    let editor: Editor
    let secondPane: SecondPane

    init(session: ScreenplayStudioSession, workshop: WorkshopSession? = nil, requestedBeatID: UUID? = nil,
         isVisible: Bool, @ViewBuilder editor: () -> Editor, @ViewBuilder secondPane: () -> SecondPane) {
        self.session = session
        // SwiftUI builds this struct again on every update of the page, and only
        // the first controller is kept. Building a controller reads the plan from
        // disk and registers it with the session, so a new one per update would
        // leave the session pointing at one SwiftUI already threw away.
        _controller = State(initialValue: session.planningController
            ?? ScreenplayPlanningController(session: session, workshop: workshop))
        self.workshop = workshop
        self.requestedBeatID = requestedBeatID
        self.isVisible = isVisible
        self.editor = editor()
        self.secondPane = secondPane()
    }

    private var mode: ScreenplayPlanningMode { .stored(modeRaw) }
    private var splitAxis: ScreenplaySplitAxis {
        get { ScreenplaySplitAxis(rawValue: splitAxisRaw) ?? .off }
    }
    private var overview: ScreenplayOverview { ScreenplayOverview(rawValue: overviewRaw) ?? .off }

    private var boardCommandController: ScreenplayPlanningController? {
        guard isVisible, controller.activeTextBeatID == nil else { return nil }
        if mode.hidesScript || controller.keyboardOwnedByBoard { return controller }
        return nil
    }

    /// Delete acts on what the 节拍板 shows as picked: a card or a link. A
    /// pick left over from another page is never deleted from here.
    private var beatDeleteArmed: Bool {
        guard boardCommandController != nil else { return false }
        switch mode {
        case .plan: return controller.selectedBeatID != nil || controller.selectedConnectionID != nil
        case .script: return false
        }
    }

    /// 分屏：两栏一样大小起步，中间一条细线，拖动调整，双击回到各占一半。
    private var splitColumns: some View {
        GeometryReader { geometry in
            let vertical = splitAxis == .vertical
            let ratio = min(0.8, max(0.2, splitRatio))
            let length = max(1, vertical ? geometry.size.width : geometry.size.height)
            let stack = vertical
                ? AnyLayout(HStackLayout(spacing: 0))
                : AnyLayout(VStackLayout(spacing: 0))
            stack {
                scriptSurface
                    .environment(\.screenplayForceFitWidth, true)
                    .frame(width: vertical ? length * ratio : nil, height: vertical ? nil : length * ratio)
                Rectangle().fill(Color(nsColor: .separatorColor))
                    .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
                    .overlay {
                        // 线只有一点宽，能拖的范围宽一些。
                        Color.clear
                            .frame(width: vertical ? 9 : nil, height: vertical ? nil : 9)
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside { (vertical ? NSCursor.columnResize : NSCursor.rowResize).push() }
                                else { NSCursor.pop() }
                            }
                            .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                                if ratioAtDragStart == nil { ratioAtDragStart = splitRatio }
                                let delta = vertical ? value.translation.width : value.translation.height
                                splitRatio = min(0.8, max(0.2, (ratioAtDragStart ?? splitRatio) + delta / length))
                            }.onEnded { _ in ratioAtDragStart = nil })
                            .onTapGesture(count: 2) { splitRatio = 0.5 }
                            .help("拖动调整两栏的大小，双击各占一半")
                            .accessibilityLabel("调整分屏大小")
                    }
                    .zIndex(1)
                secondPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var scriptSurface: some View {
        ZStack {
            let hidesEditor = mode.hidesScript || overview != .off
            editor.opacity(hidesEditor ? 0 : 1).allowsHitTesting(!hidesEditor)
                .accessibilityHidden(hidesEditor)
            if mode == .script, overview != .off {
                ScreenplayOverviewView(session: session, kind: overview) {
                    overviewRaw = ScreenplayOverview.off.rawValue
                }
            }

            if mode.hidesScript {
                VStack(spacing: 0) {
                    if toolbarTopInset > 0 {
                        Color(nsColor: .windowBackgroundColor)
                            .frame(height: toolbarTopInset)
                        ScreenplayPlanningPalette.separator.frame(height: 1)
                    }
                    // The board comes after the outline so a card lifted from it
                    // is drawn over the outline while it is dragged up there.
                    if !outlineHidden {
                        ScreenplayEpisodeTimeline(controller: controller) { outlineHidden = true }
                        ScreenplayPlanningPalette.separator.frame(height: 1)
                    }
                    ScreenplayBeatBoard(controller: controller)
                }
                .background(WindowToolbarTopInsetTracker { inset in
                    if abs(toolbarTopInset - inset) > 0.5 {
                        toolbarTopInset = inset
                    }
                })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var body: some View {
        // Keep TextKit mounted on the 节拍板 page so page slices and
        // flushes still target the live editor. Script body is edited only there.
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if mode == .script {
                    ScriptBeatBar(controller: controller)
                    Divider()
                }
                Group {
                    if mode == .script, splitAxis != .off {
                        splitColumns
                    } else {
                        scriptSurface
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(.named("screenplay-planning"))
        .sheet(item: Binding(get: { controller.editingBeat }, set: { controller.editingBeat = $0 })) { beat in
            ScreenplayBeatEditor(controller: controller, beat: beat)
        }
        .task {
            // 旧版“并排”页的存值迁移为正文页的垂直分屏；去掉了的故事页、资料页回到节拍板。
            if modeRaw == "并排" {
                modeRaw = ScreenplayPlanningMode.script.rawValue
                splitAxisRaw = ScreenplaySplitAxis.vertical.rawValue
            }
            if modeRaw == ScreenplayPlanningMode.legacyStoryPage || modeRaw == ScreenplayPlanningMode.legacyMaterialPage {
                modeRaw = ScreenplayPlanningMode.plan.rawValue
            }
            controller.workshop = workshop
            controller.retireLocks()
            controller.synchronizeWorkshop()
            controller.clearUntouchedTemplates()
            controller.placeMaterialsOnBoard()
        }
        .onChange(of: workshop?.document.revision) { _, _ in
            controller.workshop = workshop
            controller.retireLocks()
            controller.synchronizeWorkshop()
        }
        .task(id: requestedBeatID) {
            controller.synchronizeWorkshop()
            if let id = requestedBeatID { controller.focus(id) }
        }
        .onChange(of: controller.session.workspace.documentOptionsData) { _, _ in controller.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: ScreenplayEditorSync.flushRequested)) { _ in
            controller.flushTextEdits()
        }
        .onReceive(NotificationCenter.default.publisher(for: ScreenplayEditorSync.seriesPlanChanged)) { note in
            if note.object as? UUID == controller.session.project.id { controller.refresh() }
        }
        .onDisappear { controller.flushTextEdits(); controller.endBoardDrag(); controller.endTimelineDrag() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { controller.flushTextEdits() } }
        .focusedSceneValue(\.screenplayPlanningActions, isVisible ? ScreenplayPlanningActions(
            mode: mode,
            setMode: { modeRaw = $0.rawValue },
            splitAxis: splitAxis,
            setSplitAxis: { splitAxisRaw = $0.rawValue },
            overview: overview,
            setOverview: { overviewRaw = $0.rawValue },
            newBeat: {
                modeRaw = ScreenplayPlanningMode.plan.rawValue
                controller.addBeat()
            },
            outlineHidden: outlineHidden,
            setOutlineHidden: { outlineHidden = $0 }) : nil)
        .focusedSceneValue(\.screenplayBoardController, boardCommandController)
        .background(BeatKeyboardMonitor(
            deleteArmed: beatDeleteArmed,
            undoArmed: boardCommandController != nil,
            boardMode: mode.hidesScript,
            canUndo: controller.canUndo,
            canRedo: controller.canRedo,
            onDelete: deleteKeyboardSelection,
            onUndo: { controller.undo() },
            onRedo: { controller.redo() },
            onScriptFocus: {
                if mode.hidesScript { Self.resignTextFocus() }
                else { controller.releaseKeyboardToScript() }
            }
        ))
        .onAppear { updateScriptKeyYield() }
        .onChange(of: modeRaw) { _, _ in updateScriptKeyYield() }
        .onChange(of: isVisible) { _, _ in updateScriptKeyYield() }
        .onChange(of: controller.selectedBeatID) { _, id in
            guard id != nil, mode.hidesScript || controller.keyboardOwnedByBoard else { return }
            if controller.focusTitleBeatID != id { Self.resignTextFocus() }
        }
        .onChange(of: controller.keyboardOwnedByBoard) { _, owned in
            if owned, controller.focusTitleBeatID == nil { Self.resignTextFocus() }
        }
        .onDisappear { if isVisible { ScreenplayEditorSync.scriptYieldsKeyFocus = false } }
    }

    private func updateScriptKeyYield() {
        guard isVisible else { return }
        ScreenplayEditorSync.scriptYieldsKeyFocus = mode.hidesScript
        if mode.hidesScript { Self.resignTextFocus() }
    }

    /// A card picked on the outline only leaves the outline; one picked on the
    /// board is deleted. Both undo with ⌘Z.
    private func deleteKeyboardSelection() {
        switch mode {
        case .script:
            return
        case .plan:
            break
        }
        if controller.selectedConnectionID != nil {
            controller.deleteSelectedConnection()
        } else if let id = controller.selectedBeatID {
            if controller.selectionOnTimeline, controller.plan.slot(for: id) != nil {
                controller.unplace(id)
            } else {
                controller.deleteBeat(id)
            }
        }
    }

    private static func resignTextFocus() {
        guard let window = NSApp.keyWindow, window.firstResponder is NSTextView else { return }
        window.makeFirstResponder(nil)
    }
}

/// Delete and ⌘Z reach the hidden script editor unless something consumes them first.
private struct BeatKeyboardMonitor: NSViewRepresentable {
    var deleteArmed: Bool
    var undoArmed: Bool
    var boardMode: Bool
    var canUndo: Bool
    var canRedo: Bool
    var onDelete: () -> Void
    var onUndo: () -> Void
    var onRedo: () -> Void
    var onScriptFocus: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.install()
        return NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let box = context.coordinator.box
        box.deleteArmed = deleteArmed
        box.undoArmed = undoArmed
        box.boardMode = boardMode
        box.canUndo = canUndo
        box.canRedo = canRedo
        box.onDelete = onDelete
        box.onUndo = onUndo
        box.onRedo = onRedo
        box.onScriptFocus = onScriptFocus
        box.host = nsView
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator {
        let box = BeatKeyBox()
        private var monitor: Any?
        private var scriptObserver: NSObjectProtocol?

        func install() {
            guard monitor == nil else { return }
            let box = box
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                // AppKit invokes local event monitors on the main thread.
                let consumed = MainActor.assumeIsolated {
                    box.handle(BeatKeyFact(event))
                }
                return consumed ? nil : event
            }
            scriptObserver = NotificationCenter.default.addObserver(
                forName: ScreenplayEditorSync.scriptDidFocus, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { box.onScriptFocus() }
            }
        }

        func teardown() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            if let scriptObserver {
                NotificationCenter.default.removeObserver(scriptObserver)
                self.scriptObserver = nil
            }
        }
    }
}

private final class BeatKeyBox: @unchecked Sendable {
    var deleteArmed = false
    var undoArmed = false
    var boardMode = false
    var canUndo = false
    var canRedo = false
    var onDelete: () -> Void = {}
    var onUndo: () -> Void = {}
    var onRedo: () -> Void = {}
    var onScriptFocus: () -> Void = {}
    weak var host: NSView?

    func handle(_ fact: BeatKeyFact) -> Bool {
        guard let hostWindow = host?.window, hostWindow.windowNumber == fact.windowNumber, !fact.hasSheet else { return false }
        if fact.command, !fact.control, !fact.option, fact.characters?.lowercased() == "z" {
            guard undoArmed else { return false }
            if fact.firstResponderIsText, !(fact.firstResponderIsPaper && boardMode) { return false }
            if fact.shift {
                guard canRedo || boardMode else { return false }
                onRedo()
            } else {
                guard canUndo || boardMode else { return false }
                onUndo()
            }
            return true
        }
        guard deleteArmed, !fact.command, !fact.control, !fact.option else { return false }
        guard fact.keyCode == 51 || fact.keyCode == 117 else { return false }
        if fact.firstResponderIsText, !(fact.firstResponderIsPaper && boardMode) { return false }
        onDelete()
        return true
    }
}

private nonisolated struct BeatKeyFact: Sendable {
    var keyCode: UInt16
    var command: Bool
    var shift: Bool
    var control: Bool
    var option: Bool
    var characters: String?
    var windowNumber: Int
    var firstResponderIsText: Bool
    var firstResponderIsPaper: Bool
    var hasSheet: Bool

    @MainActor
    init(_ event: NSEvent) {
        keyCode = event.keyCode
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        command = flags.contains(.command)
        shift = flags.contains(.shift)
        control = flags.contains(.control)
        option = flags.contains(.option)
        characters = event.charactersIgnoringModifiers
        windowNumber = event.window?.windowNumber ?? -1
        hasSheet = event.window?.attachedSheet != nil
        if let textView = event.window?.firstResponder as? NSTextView {
            firstResponderIsText = true
            firstResponderIsPaper = textView is ScreenplayPaperTextView
        } else {
            firstResponderIsText = false
            firstResponderIsPaper = false
        }
    }
}


/// Observes the host NSWindow to report the toolbar/titlebar height
/// so fullSizeContentView contents (like the beat board) do not slip behind the window toolbar.
private struct WindowToolbarTopInsetTracker: NSViewRepresentable {
    let onInsetChange: (CGFloat) -> Void

    func makeNSView(context: Context) -> InsetTrackingNSView {
        let view = InsetTrackingNSView()
        view.onInsetChange = onInsetChange
        return view
    }

    func updateNSView(_ nsView: InsetTrackingNSView, context: Context) {
        nsView.onInsetChange = onInsetChange
        nsView.reportCurrentInset()
    }

    final class InsetTrackingNSView: NSView {
        var onInsetChange: ((CGFloat) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reportCurrentInset()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(windowDidResize),
                    name: NSWindow.didResizeNotification, object: window)
                NotificationCenter.default.addObserver(self, selector: #selector(windowDidResize),
                    name: NSWindow.didEnterFullScreenNotification, object: window)
                NotificationCenter.default.addObserver(self, selector: #selector(windowDidResize),
                    name: NSWindow.didExitFullScreenNotification, object: window)
            }
        }

        @objc private func windowDidResize() {
            reportCurrentInset()
        }

        override func layout() {
            super.layout()
            reportCurrentInset()
        }

        func reportCurrentInset() {
            guard let window else { return }
            let inset = max(0, window.frame.height - window.contentLayoutRect.height)
            onInsetChange?(inset)
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }
    }
}
