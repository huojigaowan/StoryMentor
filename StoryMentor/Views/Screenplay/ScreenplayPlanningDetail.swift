import SwiftUI

/// One 资料 entry as a sheet of paper, the way the 正文 is: always editable,
/// with 试一笔 at its foot. A trial shows on the same paper and keeping it
/// makes the entry's next version. 资料 has no locks or drafts, only versions.
struct ScreenplayPlanningDetail: View {
    let controller: ScreenplayPlanningController
    let beat: ScreenplayBeat
    var backToDirectory: (() -> Void)?
    /// In 并排 the 正文 beside it keeps ⌘↩ unless this page holds the keyboard.
    var shortcutsNeedFocus = false

    @Environment(AISettingsStore.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @State private var trial: MaterialTrialSession?
    @State private var composerText = ""
    @State private var chosenScope: MaterialTrialScope.Kind?
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var paperFocused = false
    @State private var showsHistory = false
    @State private var showsNews = false
    @State private var showsReply = false
    @State private var showsRemoved = false
    @State private var diff = MaterialTextDiff()
    @State private var idleCheckpoint: Task<Void, Never>?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case title, composer, followup }

    init(controller: ScreenplayPlanningController, beat: ScreenplayBeat,
         backToDirectory: (() -> Void)? = nil, shortcutsNeedFocus: Bool = false) {
        self.controller = controller
        self.beat = beat
        self.backToDirectory = backToDirectory
        self.shortcutsNeedFocus = shortcutsNeedFocus
        _trial = State(initialValue: controller.trialSession(for: beat))
    }

    private var area: WorkshopArea? { beat.templateArea }
    /// The entry as the model has it this instant. The title and the paper read
    /// it, not `beat`: each keystroke changes the plan, and a redraw from the
    /// copy this view was built with would put back the text from before it.
    private var liveBeat: ScreenplayBeat { controller.plan.beats.first { $0.id == beat.id } ?? beat }
    private var isReadOnly: Bool { controller.isReadOnly(beat) }
    private var showsTrial: Bool { trial?.isShowingTrial == true }
    private var isSending: Bool { trial?.isSending == true }
    private var isStale: Bool { trial?.isStale(text: beat.body) == true }
    private var holdsKeyboard: Bool { paperFocused || focus != nil }

    var body: some View {
        let news = controller.digestResolution().notesByEntry[beat.id] ?? []
        VStack(alignment: .leading, spacing: 0) {
            header
            if !news.isEmpty, !showsTrial { newsBanner(news) }
            Divider()
            paper
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            foot
        }
        .task(id: trial?.candidate) { await refreshDiff() }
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
                if let backToDirectory {
                    Button {
                        controller.checkpoint(beat.id)
                        backToDirectory()
                    } label: {
                        Label("资料目录", systemImage: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .font(.callout)
                }
                TextField("资料标题", text: Binding(get: { liveBeat.title }, set: { controller.editText(beat.id, title: $0) }),
                          axis: .vertical)
                    .font(.title3.weight(.semibold))
                    .textFieldStyle(.plain)
                    .lineLimit(1...3)
                    .focused($focus, equals: .title)
                    .onSubmit { focus = nil }
                    .disabled(isReadOnly)
                    .accessibilityLabel("资料标题")
                Text(subtitle)
                    .font(.caption).foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 8)
            Button { showsHistory.toggle() } label: {
                Label("历史", systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(.borderless)
            .help("这条资料的各个版本，可以恢复其中任何一版")
            .popover(isPresented: $showsHistory, arrowEdge: .bottom) {
                MaterialHistoryPanel(controller: controller, beat: beat) { showsHistory = false }
            }
            Menu {
                if area?.materialGroup == .episodes {
                    Button("排进大纲…") {
                        controller.flushTextEdits()
                        controller.editingBeat = beat
                    }
                    Divider()
                }
                Button("删除资料", role: .destructive) { controller.deleteBeat(beat.id) }
                    .disabled(isReadOnly)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton).fixedSize()
            .accessibilityLabel("资料操作")
        }
        .padding(16)
    }

    private var subtitle: String {
        var parts = [area?.materialGroup.title ?? "资料", area?.title ?? "自由资料"]
        if let episode = controller.episode(of: beat) { parts.append("第\(episode)集") }
        parts.append("\(beat.body.count) 字")
        return parts.joined(separator: " · ")
    }

    // MARK: 正文整理's news

    private func newsBanner(_ news: [StoryDigestEntry]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").foregroundStyle(.tint)
            Text("正文整理有 \(news.count) 条新信息（\(episodeList(news))）")
                .font(.callout)
                .lineLimit(2)
            Spacer(minLength: 6)
            Button("看看") { showsNews.toggle() }
                .popover(isPresented: $showsNews, arrowEdge: .bottom) { newsList(news) }
            Button("整合进来") { workIn(news) }
                .buttonStyle(.borderedProminent)
                .disabled(isSending || isReadOnly)
                .help("AI 把这些新信息整合进这条资料，结果先作为试稿给你看")
            Button("忽略") { controller.dismissDigestEntries(news.map(\.id)) }
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.07))
    }

    private func newsList(_ news: [StoryDigestEntry]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(news) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.episodeLabel + (entry.isStale ? " · 正文已改" : ""))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(entry.isStale ? Color.orange : Color.secondary)
                        Text(verbatim: entry.text).font(.callout).textSelection(.enabled)
                        if let quote = entry.quote {
                            Text(verbatim: "“\(quote)”").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 380)
        .frame(maxHeight: 420)
    }

    private func episodeList(_ news: [StoryDigestEntry]) -> String {
        var labels: [String] = []
        for entry in news where !labels.contains(entry.episodeLabel) { labels.append(entry.episodeLabel) }
        return labels.joined(separator: "、")
    }

    // MARK: Paper

    @ViewBuilder private var paper: some View {
        if let trial, trial.isShowingTrial {
            MaterialTextView(text: Binding(get: { trial.candidate ?? "" }, set: { trial.editDraft($0) }),
                             highlights: diff.inserted, isEditable: !trial.isSending,
                             accessibilityLabel: "试稿全文", onFocusChange: { paperFocused = $0 })
                .background(Color.accentColor.opacity(0.035))
                .id("trial")
        } else {
            MaterialTextView(text: Binding(get: { liveBeat.body }, set: {
                                 controller.editText(beat.id, body: $0)
                                 scheduleIdleCheckpoint()
                             }),
                             isEditable: !isReadOnly, accessibilityLabel: "资料全文",
                             onSelectionChange: { selection = $0 }, onFocusChange: { paperFocused = $0 })
                .overlay(alignment: .topLeading) {
                    if beat.body.isEmpty {
                        // A question to write toward, never text put in the entry.
                        Text((area.map { $0.question + "\n\n" } ?? "") + "直接写，或用下面的试一笔起稿。")
                            .font(.system(size: 14))
                            .lineSpacing(5)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 19).padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .id("entry")
        }
    }

    // MARK: Foot

    @ViewBuilder private var foot: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let kept = controller.keptTrial, kept.beatID == beat.id { keptNotice(kept) }
            if let trial, trial.isShowingTrial { trialBar(trial) } else { composer }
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
            Text("已留下为第 \(kept.number) 版").font(.callout)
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

    @ViewBuilder private var composer: some View {
        if let trial, trial.hasTrial, trial.isSetAside {
            HStack(spacing: 8) {
                Label("有一份暂放的试稿", systemImage: "tray.full").font(.caption).foregroundStyle(.secondary)
                Button("看看") { trial.isSetAside = false }
                Button("丢掉") { trial.finish() }
                Spacer(minLength: 0)
            }
            .controlSize(.small)
            .buttonStyle(.borderless)
        }
        if isSending {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text((trial?.progressMessage).flatMap { $0.isEmpty ? nil : $0 } ?? "正在试写…")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 6)
                Button("停止") { trial?.stop() }.controlSize(.small)
            }
        } else {
            HStack(alignment: .center, spacing: 10) {
                Menu {
                    ForEach(availableScopes, id: \.self) { kind in
                        let option = MaterialTrialScope(kind: kind)
                        Button { chosenScope = kind } label: { Label(option.title, systemImage: option.symbol) }
                    }
                } label: {
                    Label(MaterialTrialScope(kind: scope).title, systemImage: MaterialTrialScope(kind: scope).symbol)
                }
                .menuStyle(.button)
                .buttonStyle(.glass)
                .fixedSize()
                .disabled(availableScopes.count < 2)
                .help("这一笔作用在哪里")
                TextField(MaterialTrialScope(kind: scope).placeholder, text: $composerText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...4)
                    .focused($focus, equals: .composer)
                    .onSubmit { send() }
                    .accessibilityLabel("这一笔的要求")
                Button("试一笔") { send() }
                    .buttonStyle(.glassProminent)
                    .disabled(!canSend)
                    .help("⌘↩")
            }
            if let area, !area.quickAsks.isEmpty, !isReadOnly {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(area.quickAsks, id: \.self) { ask in
                            Button(ask) { send(ask) }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                        }
                    }
                }
                .help("按这一类资料的写法，直接试一笔")
            }
        }
        if let reply = trial?.latestReply, !reply.isEmpty, trial?.hasTrial != true {
            Text(verbatim: reply).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        if let error = trial?.errorMessage, !error.isEmpty {
            Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
        }
    }

    private func trialBar(_ trial: MaterialTrialSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("试稿")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.tint.opacity(0.16), in: Capsule())
                    .foregroundStyle(.tint)
                    .accessibilityLabel("当前是试稿，资料还没有改")
                Text("第 \(trial.record?.activeRevision?.number ?? 1) 版 · \(trial.hasManualEdits ? "你改过" : "AI 试写")")
                    .font(.callout.weight(.medium)).fixedSize()
                Text(diff.insertedCount > 0 ? "新增 \(diff.insertedCount) 字" : (diff.isEmpty ? "与原文相同" : "没有新增"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize()
                if diff.removedCount > 0 {
                    Button("删去 \(diff.removedCount) 字") { showsRemoved.toggle() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .help("试稿去掉了原文里的这些内容，留下前请看清楚")
                        .popover(isPresented: $showsRemoved, arrowEdge: .top) { removedList }
                }
                if !trial.latestReply.isEmpty {
                    Button { showsReply.toggle() } label: {
                        Text(trial.latestReply)
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(showsReply ? 10 : 1)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .help(showsReply ? "收起说明" : "展开 AI 的说明")
                } else {
                    Spacer(minLength: 6)
                }
            }
            if isStale {
                HStack(spacing: 8) {
                    Label("资料在这之后改过，这份试稿只能参考，不能直接留下。", systemImage: "arrow.triangle.2.circlepath")
                        .font(.callout).foregroundStyle(.orange)
                    Spacer(minLength: 6)
                    Button("按现在的内容再试") { retryFromCurrent(trial) }.controlSize(.small)
                }
            }
            if !trial.errorMessage.isEmpty {
                Text(trial.errorMessage).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack(spacing: 8) {
                if trial.isSending {
                    ProgressView().controlSize(.small)
                    Text(trial.progressMessage.isEmpty ? "正在试写…" : trial.progressMessage)
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 6)
                    Button("停止") { trial.stop() }
                } else {
                    TextField("再改一笔：比如“阶层再残酷一点”", text: Binding(get: { trial.followupDraft },
                                                                       set: { trial.followupDraft = $0 }),
                              axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...3)
                        .focused($focus, equals: .followup)
                        .onSubmit { followUp(trial) }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.background.opacity(0.5), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityLabel("对这份试稿的下一句要求")
                    Button { tryAnother(trial) } label: { Image(systemName: "arrow.triangle.branch") }
                        .buttonStyle(.glass)
                        .disabled(isStale)
                        .help("再试一版：同样的要求，换一种处理（⌘R）")
                        .accessibilityLabel("再试一版")
                }
                Button("暂放") { trial.isSetAside = true }
                    .buttonStyle(.glass)
                    .help("回到资料，试稿保留（⌘.）")
                Button("留下") { controller.keepTrial(beat.id) }
                    .buttonStyle(.glassProminent)
                    .disabled(!canKeep)
                    .help("写进这条资料，成为新的一版（⌘↩）")
            }
        }
    }

    private var removedList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("试稿里没有了这些原文：").font(.caption).foregroundStyle(.secondary)
                ForEach(Array(diff.removed.prefix(12).enumerated()), id: \.offset) { _, passage in
                    Text(verbatim: passage).font(.callout).strikethrough().textSelection(.enabled)
                }
            }
            .padding(14)
        }
        .frame(width: 340)
        .frame(maxHeight: 360)
    }

    // MARK: Actions

    /// What a round can work on: an empty entry gets a first version; a
    /// selection can be reworked on its own; empty fields can be filled.
    private var availableScopes: [MaterialTrialScope.Kind] {
        if beat.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [.draft] }
        var kinds: [MaterialTrialScope.Kind] = []
        if selection.length > 0, NSMaxRange(selection) <= (beat.body as NSString).length { kinds.append(.selection) }
        if hasEmptyFields { kinds.append(.fill) }
        kinds += [.whole, .append]
        return kinds
    }

    private var scope: MaterialTrialScope.Kind {
        if let chosenScope, availableScopes.contains(chosenScope) { return chosenScope }
        return availableScopes[0]
    }

    private var hasEmptyFields: Bool {
        beat.body.components(separatedBy: .newlines).contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasSuffix("：") || trimmed.hasSuffix(":")
        }
    }

    private var canSend: Bool {
        guard !isSending, !isReadOnly, area != nil else { return false }
        return !composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || MaterialTrialScope(kind: scope).acceptsEmptyInstruction
    }

    private var canKeep: Bool { showsTrial && !isSending && !isStale && !isReadOnly && trial?.candidate != nil }

    private var actions: AuthoringActions {
        AuthoringActions(
            canStroke: canSend,
            isComposing: !showsTrial,
            isPreviewing: showsTrial,
            canKeep: canKeep,
            canKeepOnlyHere: false,
            canTryAnother: showsTrial && !isSending && !isStale,
            primary: {
                if showsTrial { controller.keepTrial(beat.id) } else { send() }
            },
            keepOnlyHere: {},
            tryAnother: { if let trial { tryAnother(trial) } },
            dismiss: {
                if showsTrial { trial?.isSetAside = true } else { composerText = "" }
            },
            discuss: { showsReply.toggle() },
            memory: {})
    }

    private func send(_ instruction: String? = nil) {
        guard area != nil, !isSending, !isReadOnly else { return }
        let words = (instruction ?? composerText).trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = scope
        guard !words.isEmpty || MaterialTrialScope(kind: kind).acceptsEmptyInstruction else { return }
        idleCheckpoint?.cancel()
        controller.beginTrial(beat.id, scope: MaterialTrialScope(kind: kind, range: kind == .selection ? CreativeTextRange(selection) : nil),
                              instruction: words, settings: settings)
        composerText = ""
        chosenScope = nil
    }

    private func workIn(_ news: [StoryDigestEntry]) {
        let notes = news.compactMap { entry -> MaterialTrialNote? in
            guard case .item(let item) = entry.kind else { return nil }
            return MaterialTrialNote(itemID: item.id, episodeID: entry.episodeID, episode: entry.episodeLabel,
                                     text: item.text, quote: item.quote)
        }
        guard !notes.isEmpty else { return }
        controller.beginTrial(beat.id, scope: .init(kind: .merge), instruction: "", notes: notes, settings: settings)
    }

    private func followUp(_ trial: MaterialTrialSession) {
        guard let area else { return }
        trial.followUp(area: area, episode: controller.episode(of: beat), settings: settings)
    }

    private func tryAnother(_ trial: MaterialTrialSession) {
        guard let area, !isStale else { return }
        trial.tryAnother(area: area, episode: controller.episode(of: beat), settings: settings)
    }

    /// The same request again on the entry as it is now. A selection may no
    /// longer be where it was, so that round works on the whole entry.
    private func retryFromCurrent(_ trial: MaterialTrialSession) {
        guard let record = trial.record else { return }
        let kind: MaterialTrialScope.Kind = record.scope.kind == .selection ? .whole : record.scope.kind
        let request = record.activeRevision?.request ?? record.messages.first(where: { $0.role == "user" })?.text ?? ""
        controller.beginTrial(beat.id, scope: .init(kind: beat.body.isEmpty ? .draft : kind), instruction: request,
                              notes: record.notes, settings: settings)
    }

    private func refreshDiff() async {
        guard let base = trial?.record?.baseText, let candidate = trial?.candidate else {
            diff = MaterialTextDiff()
            return
        }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        diff = MaterialTextDiff.between(base, candidate)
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
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(versions) { version in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("第 \(version.number) 版 · \(version.sourceTitle)").font(.callout)
                            Text(version.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(.secondary)
                            if !version.note.isEmpty {
                                Text(version.note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .tag(version.id)
                    }
                }
                if !discussion.isEmpty {
                    Section("以前的讨论（只读）") {
                        ForEach(discussion) { message in
                            Text(verbatim: (message.role == "user" ? "你：" : "AI：") + message.text)
                                .font(.caption).lineLimit(4)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .frame(width: 230)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if let selected {
                    Text(selected.title.isEmpty ? "未命名资料" : selected.title).font(.headline)
                    ScrollView {
                        Text(verbatim: selected.text.isEmpty ? "（这一版没有内容）" : selected.text)
                            .font(.system(size: 13)).lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack {
                        if selected.text == beat.body && selected.title == beat.title {
                            Text("这就是现在的内容").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("恢复这一版") {
                            controller.restore(selected, in: beat.id)
                            close()
                        }
                        .disabled(controller.isReadOnly(beat) || (selected.text == beat.body && selected.title == beat.title))
                    }
                } else if !error.isEmpty {
                    Text(error).foregroundStyle(.red).font(.callout)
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
