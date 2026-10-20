import AppKit
import SwiftUI

enum ScreenplayPlanningMode: String, CaseIterable, Identifiable {
    /// `board` is the 资料 page; its stored value predates the name. The beat
    /// board and timeline got their own page with a new value, so a saved
    /// choice still opens the page it opened before.
    case script = "剧本", board = "节拍板", plan = "节拍规划", split = "并排"
    var id: String { rawValue }
    /// Keep stored values stable while the workspace names follow the manuscript-first flow.
    var displayTitle: String {
        switch self {
        case .script: "正文"
        case .board: "资料"
        case .plan: "节拍板"
        case .split: "并排"
        }
    }
    /// The script stays mounted but hidden on these pages.
    var hidesScript: Bool { self == .board || self == .plan }
}

struct ScreenplayPlanningActions {
    var mode: ScreenplayPlanningMode
    var setMode: (ScreenplayPlanningMode) -> Void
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

struct ScreenplayPlanningWorkspace<Editor: View>: View {
    @State private var controller: ScreenplayPlanningController
    @AppStorage("storymentor.planning.mode") private var modeRaw = ScreenplayPlanningMode.script.rawValue
    @AppStorage("storymentor.planning.split-ratio") private var splitRatio = 0.66
    @AppStorage("storymentor.outline.hidden") private var outlineHidden = false
    @State private var ratioAtDragStart: Double?
    @Environment(\.scenePhase) private var scenePhase
    let isVisible: Bool
    let workshop: WorkshopSession?
    let requestedBeatID: UUID?
    let editor: Editor

    init(session: ScreenplayStudioSession, workshop: WorkshopSession? = nil, requestedBeatID: UUID? = nil,
         isVisible: Bool, @ViewBuilder editor: () -> Editor) {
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
    }

    private var mode: ScreenplayPlanningMode { ScreenplayPlanningMode(rawValue: modeRaw) ?? .script }

    private var boardCommandController: ScreenplayPlanningController? {
        guard isVisible, controller.activeTextBeatID == nil else { return nil }
        if mode.hidesScript || controller.keyboardOwnedByBoard { return controller }
        return nil
    }

    /// Delete acts on what the page in front shows as picked: an entry or a
    /// 整理 suggestion on 资料 and 并排, a card or a link on the 节拍板. A pick
    /// left over from another page is never deleted from here.
    private var beatDeleteArmed: Bool {
        guard boardCommandController != nil else { return false }
        switch mode {
        case .board, .split: return controller.hasDeletableMaterialSelection
        case .plan: return controller.selectedBeatID != nil || controller.selectedConnectionID != nil
        case .script: return false
        }
    }

    private var splitColumns: some View {
        GeometryReader { geometry in
            let ratio = min(0.74, max(0.52, splitRatio))
            let width = max(1, geometry.size.width)
            HStack(spacing: 0) {
                scriptSurface
                    .environment(\.screenplayForceFitWidth, true)
                    .frame(width: width * ratio)
                Rectangle().fill(.quaternary).frame(width: 5)
                    .overlay { Capsule().fill(.secondary.opacity(0.45)).frame(width: 2, height: 28) }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                        if ratioAtDragStart == nil { ratioAtDragStart = splitRatio }
                        splitRatio = min(0.74, max(0.52, (ratioAtDragStart ?? splitRatio) + value.translation.width / width))
                    }.onEnded { _ in ratioAtDragStart = nil })
                    .help("左右拖动调整正文和资料的宽度")
                    .accessibilityLabel("调整并排宽度")
                ScreenplayMaterialShelf(controller: controller, packed: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var scriptSurface: some View {
        ZStack {
            editor.opacity(mode.hidesScript ? 0 : 1).allowsHitTesting(!mode.hidesScript)
                .accessibilityHidden(mode.hidesScript)
            if mode == .board { ScreenplayMaterialShelf(controller: controller) }
            if mode == .plan {
                // The board comes after the outline so a card lifted from it
                // is drawn over the outline while it is dragged up there.
                VStack(spacing: 0) {
                    if !outlineHidden {
                        ScreenplayEpisodeTimeline(controller: controller) { outlineHidden = true }
                        ScreenplayPlanningPalette.separator.frame(height: 1)
                    }
                    ScreenplayBeatBoard(controller: controller)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var body: some View {
        // Keep TextKit mounted on the 资料 and 节拍板 pages so page slices and
        // flushes still target the live editor. Script body is edited only there.
        Group {
            if mode == .split {
                splitColumns
            } else {
                scriptSurface
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(.named("screenplay-planning"))
        .sheet(item: Binding(get: { controller.editingBeat }, set: { controller.editingBeat = $0 })) { beat in
            ScreenplayBeatEditor(controller: controller, beat: beat)
        }
        .task {
            controller.workshop = workshop
            controller.retireLocks()
            controller.synchronizeWorkshop()
            controller.clearUntouchedTemplates()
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
        case .board, .split:
            // A locked entry stays; say so the way the system does.
            switch controller.deleteSelectedMaterial() {
            case .locked, .partlyLocked: NSSound.beep()
            case .deleted, .nothing: break
            }
            return
        case .script:
            return
        case .plan:
            break
        }
        if controller.selectedConnectionID != nil {
            controller.deleteSelectedConnection()
        } else if let id = controller.selectedBeatID {
            if controller.selectionOnTimeline, mode == .plan, controller.plan.slot(for: id) != nil {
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
