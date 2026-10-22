import SwiftUI

/// One card's own sheet of paper: its title, its text, its versions. The
/// author writes here; at the foot, 看一眼 looks at this card from somewhere
/// else and changes nothing. A trial written before 看一眼 replaced 试一笔 can
/// still be kept or dropped. Cards have no locks or drafts, only versions.
struct ScreenplayPlanningDetail: View {
    let controller: ScreenplayPlanningController
    let beat: ScreenplayBeat
    /// Closes the panel beside the 节拍板 this entry is open in.
    var close: (() -> Void)?
    /// When 正文 is beside it, 正文 keeps ⌘↩ unless this paper holds the keyboard.
    var shortcutsNeedFocus = false

    @Environment(AISettingsStore.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @State private var trial: MaterialTrialSession?
    @State private var paperFocused = false
    @State private var showsHistory = false
    @State private var showsTrialText = false
    @State private var idleCheckpoint: Task<Void, Never>?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case title }

    init(controller: ScreenplayPlanningController, beat: ScreenplayBeat,
         close: (() -> Void)? = nil, shortcutsNeedFocus: Bool = false) {
        self.controller = controller
        self.beat = beat
        self.close = close
        self.shortcutsNeedFocus = shortcutsNeedFocus
        _trial = State(initialValue: controller.trialSession(for: beat))
    }

    /// The entry as the model has it this instant. The title and the paper read
    /// it, not `beat`: each keystroke changes the plan, and a redraw from the
    /// copy this view was built with would put back the text from before it.
    private var liveBeat: ScreenplayBeat { controller.plan.beats.first { $0.id == beat.id } ?? beat }
    private var isReadOnly: Bool { controller.isReadOnly(beat) }
    private var holdsKeyboard: Bool { paperFocused || focus != nil }
    private var glances: BoardGlanceSession { controller.glances }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            paper
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            foot
        }
        .task(id: controller.focusTitleBeatID) {
            guard controller.focusTitleBeatID == beat.id, !isReadOnly else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            focus = .title
            controller.focusTitleBeatID = nil
        }
        .onChange(of: holdsKeyboard) { _, holds in
            controller.flushTextEdits()
            if holds { controller.activeTextBeatID = beat.id }
            else if controller.activeTextBeatID == beat.id { controller.activeTextBeatID = nil }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { controller.checkpoint(beat.id) }
        }
        .onAppear { controller.refreshCast() }
        .onDisappear {
            idleCheckpoint?.cancel()
            controller.checkpoint(beat.id)
            if controller.activeTextBeatID == beat.id { controller.activeTextBeatID = nil }
        }
        .focusedSceneValue(\.materialActions, (!shortcutsNeedFocus || holdsKeyboard) ? actions : nil)
        .accessibilityIdentifier("screenplay.planning-detail")
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                TextField("标题", text: Binding(get: { liveBeat.title }, set: { controller.editText(beat.id, title: $0) }),
                          axis: .vertical)
                    .interfaceFont(.title3.weight(.semibold))
                    .textFieldStyle(.plain)
                    .lineLimit(1...3)
                    .focused($focus, equals: .title)
                    .onSubmit { focus = nil }
                    .disabled(isReadOnly)
                    .accessibilityLabel("标题")
                Text(subtitle)
                    .interfaceFont(.caption).foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            Button { showsHistory.toggle() } label: {
                Label("历史", systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(.borderless)
            .help("这张卡的各个版本，可以恢复其中任何一版")
            .popover(isPresented: $showsHistory, arrowEdge: .bottom) {
                MaterialHistoryPanel(controller: controller, beat: beat) { showsHistory = false }
            }
            Menu {
                if beat.templateArea?.usesEpisode == true {
                    Button("排进大纲…") {
                        controller.flushTextEdits()
                        controller.editingBeat = beat
                    }
                    Divider()
                }
                Button("删除卡片", role: .destructive) { controller.deleteBeat(beat.id) }
                    .disabled(isReadOnly)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("卡片操作")
            if let close {
                Button {
                    controller.checkpoint(beat.id)
                    close()
                } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("收起，卡片留在节拍板上")
                .accessibilityLabel("收起")
            }
        }
        .padding(16)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let episode = controller.episode(of: beat) { parts.append("第\(episode)集") }
        parts.append("\(liveBeat.body.count) 字")
        return parts.joined(separator: " · ")
    }

    // MARK: Paper

    private var paper: some View {
        MaterialTextView(text: Binding(get: { liveBeat.body }, set: {
                             controller.editText(beat.id, body: $0)
                             scheduleIdleCheckpoint()
                         }),
                         isEditable: !isReadOnly, accessibilityLabel: "卡片全文",
                         onFocusChange: { paperFocused = $0 })
            .overlay(alignment: .topLeading) {
                if liveBeat.body.isEmpty {
                    Text("直接写。")
                        .interfaceFont(.system(size: 14))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 19).padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
    }

    // MARK: Foot

    private var foot: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let kept = controller.keptTrial, kept.beatID == beat.id { keptNotice(kept) }
            if let trial, trial.hasTrial { earlierTrial(trial) }
            glanceLine
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 720, alignment: .leading)
        .studioGlassSurface(cornerRadius: 18)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
        .writingToolsBehavior(.disabled)
    }

    private func keptNotice(_ kept: KeptMaterialTrial) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text("已留下为第 \(kept.number) 版").interfaceFont(.callout)
            Spacer(minLength: 6)
            Button("撤回") { controller.takeBackKeptTrial() }
                .controlSize(.small)
                .help("回到留下之前的那一版")
        }
        .task {
            try? await Task.sleep(for: .seconds(12))
            if controller.keptTrial == kept { controller.keptTrial = nil }
        }
    }

    /// 看一眼这条: from where the author picks, or wherever the model chooses.
    @ViewBuilder private var glanceLine: some View {
        if glances.isSending {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在看：" + (glances.sendingTitle ?? "…"))
                    .interfaceFont(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 6)
                Button("停止") { glances.stop() }.controlSize(.small)
            }
        } else {
            HStack(spacing: 10) {
                Menu {
                    GlanceSeatItems(controller: controller, scope: .card(beat.id)) { look(from: $0) }
                } label: {
                    Label("看一眼这条", systemImage: "sparkles")
                } primaryAction: {
                    look(from: nil)
                }
                .menuStyle(.button)
                .buttonStyle(.glass)
                .fixedSize()
                .disabled(!canGlance)
                .help("AI 从你以外的位置看这张卡：别的人物、观众、另一集、市场、理论……给几条新信息，不改这张卡（⌘↩）")
                Text(canGlance ? "从别的位置看这张卡，不改它。" : "先写下几个字，才有东西可看。")
                    .interfaceFont(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
    }

    /// A 资料 trial from before 看一眼: kept as it was, until the author keeps or drops it.
    private func earlierTrial(_ trial: MaterialTrialSession) -> some View {
        let stale = trial.isStale(text: liveBeat.body)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label("有一份之前的试稿", systemImage: "tray.full")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
                Button("看看") { showsTrialText.toggle() }
                    .popover(isPresented: $showsTrialText, arrowEdge: .top) { trialText(trial) }
                Spacer(minLength: 6)
                if trial.isSending {
                    Button("停止") { trial.stop() }
                }
                Button("丢掉") { trial.finish() }
                    .disabled(trial.isSending)
                    .help("这份试稿不再保留；卡片和它的历史不变")
                Button("留下") { controller.keepTrial(beat.id) }
                    .disabled(!canKeep)
                    .help("写进这张卡，成为新的一版")
            }
            .controlSize(.small)
            .buttonStyle(.borderless)
            if stale {
                Text("卡片在这之后改过，这份试稿只能参考，不能直接留下。")
                    .interfaceFont(.caption).foregroundStyle(.orange)
            }
            if !trial.errorMessage.isEmpty {
                Text(trial.errorMessage).interfaceFont(.caption).foregroundStyle(.red).textSelection(.enabled)
            }
        }
    }

    private func trialText(_ trial: MaterialTrialSession) -> some View {
        ScrollView {
            Text(verbatim: trial.candidate ?? "")
                .interfaceFont(.system(size: 13)).lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .frame(width: 380)
        .frame(maxHeight: 420)
    }

    // MARK: Actions

    private var canGlance: Bool {
        !glances.isSending && !liveBeat.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canKeep: Bool {
        guard let trial, trial.hasTrial, !trial.isSending, !isReadOnly, trial.candidate != nil else { return false }
        return !trial.isStale(text: liveBeat.body)
    }

    private func look(from seat: GlanceSeat?) {
        guard canGlance else { return }
        idleCheckpoint?.cancel()
        controller.checkpoint(beat.id)
        controller.glance(.card(beat.id), from: seat, settings: settings)
    }

    private var actions: AuthoringActions {
        AuthoringActions(
            canGlance: canGlance,
            isPreviewing: false,
            canKeep: false,
            canKeepOnlyHere: false,
            canDismiss: glances.isSending,
            primary: { look(from: nil) },
            keepOnlyHere: {},
            dismiss: { glances.stop() },
            togglePanel: { controller.toggleGlancePanel() })
    }

    /// Typing that stops for a while becomes a version.
    private func scheduleIdleCheckpoint() {
        idleCheckpoint?.cancel()
        let id = beat.id
        idleCheckpoint = Task { @MainActor [controller] in
            try? await Task.sleep(for: .seconds(180))
            guard !Task.isCancelled else { return }
            controller.checkpoint(id)
        }
    }
}

/// Every version of one entry, newest first. Picking one shows it in full;
/// restoring makes it current again and keeps the one it replaces.
struct MaterialHistoryPanel: View {
    let controller: ScreenplayPlanningController
    let beat: ScreenplayBeat
    let close: () -> Void

    @State private var history: MaterialHistory?
    @State private var error = ""
    @State private var selectedID: UUID?

    private var versions: [MaterialVersion] { (history?.versions ?? []).reversed() }
    private var selected: MaterialVersion? { versions.first { $0.id == selectedID } ?? versions.first }
    private var discussion: [WorkshopMessage] { controller.workshopCard(for: beat)?.messages ?? [] }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $selectedID) {
                Section("版本") {
                    if versions.isEmpty {
                        Text("还没有版本。写下内容或留下试稿后会开始记录。")
                            .interfaceFont(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(versions) { version in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("第 \(version.number) 版 · \(version.sourceTitle)").interfaceFont(.callout)
                            Text(version.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .interfaceFont(.caption).foregroundStyle(.secondary)
                            if !version.note.isEmpty {
                                Text(version.note).interfaceFont(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .tag(version.id)
                    }
                }
                if !discussion.isEmpty {
                    Section("以前的讨论（只读）") {
                        ForEach(discussion) { message in
                            Text(verbatim: (message.role == "user" ? "你：" : "AI：") + message.text)
                                .interfaceFont(.caption).lineLimit(4)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(width: 230)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if let selected {
                    Text(selected.title.isEmpty ? "未命名资料" : selected.title).interfaceFont(.headline)
                    ScrollView {
                        Text(verbatim: selected.text.isEmpty ? "（这一版没有内容）" : selected.text)
                            .interfaceFont(.system(size: 13)).lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack {
                        if selected.text == beat.body && selected.title == beat.title {
                            Text("这就是现在的内容").interfaceFont(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("恢复这一版") {
                            controller.restore(selected, in: beat.id)
                            close()
                        }
                        .disabled(controller.isReadOnly(beat) || (selected.text == beat.body && selected.title == beat.title))
                    }
                } else if !error.isEmpty {
                    Text(error).foregroundStyle(.red).interfaceFont(.callout)
                } else {
                    Text("选一个版本查看全文。").foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 660, height: 440)
        .task {
            // What was typed since the last version is a version too.
            controller.checkpoint(beat.id)
            do { history = try controller.history(of: beat) }
            catch { self.error = error.localizedDescription }
        }
    }
}
