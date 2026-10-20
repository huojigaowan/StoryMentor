import AppKit
import SwiftUI

struct WorkshopConversationView: View {
    let project: StoryProject
    let session: WorkshopSession
    let card: WorkshopCard
    let showProposal: () -> Void
    @Environment(AISettingsStore.self) private var settings
    @SceneStorage private var input: String
    @State private var preparing = false
    @State private var preparingTask: Task<Void, Never>?
    @State private var showEarlier = false
    @State private var recoverableDiscussion: WorkshopRecoveredDiscussion?
    @State private var recoveryNotice = ""

    init(project: StoryProject, session: WorkshopSession, card: WorkshopCard, showProposal: @escaping () -> Void) {
        self.project = project; self.session = session; self.card = card; self.showProposal = showProposal
        _input = SceneStorage(wrappedValue: "", "workshop.composer.\(project.id).\(card.id)")
    }
    private var recentStart: Int { card.messages.lastIndex(where: { $0.role == "user" }) ?? 0 }
    private var recent: [WorkshopMessage] { Array(card.messages.dropFirst(recentStart)) }
    private var earlier: [WorkshopMessage] { Array(card.messages.prefix(recentStart)) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 32) {
                        if !earlier.isEmpty {
                            DisclosureGroup("之前的讨论 · \(earlier.filter { $0.role == "user" }.count) 轮", isExpanded: $showEarlier) {
                                LazyVStack(alignment: .leading, spacing: 32) {
                                    ForEach(earlier) { message in WorkshopMessageView(message: message) }
                                }.padding(.top, 24)
                            }.font(.callout).foregroundStyle(.secondary)
                        }
                        if card.messages.isEmpty {
                            VStack(alignment: .leading, spacing: 16) {
                                Image(systemName: card.area.icon).font(.system(size: 28, weight: .light)).foregroundStyle(.secondary)
                                Text(card.area == .manuscript && !card.draft.isEmpty ? "这一集，\n想怎么改？" : "先聊聊，\n不必一次想完整。").font(.system(size: 28, weight: .medium)).lineSpacing(5)
                                Text(card.area == .manuscript && !card.draft.isEmpty ? "直接说要调整的情节、对白或节奏。" : card.area.question).font(.system(size: 16, weight: .regular)).foregroundStyle(.secondary).lineSpacing(6)
                                HStack(spacing: 10) {
                                    Button("帮我找几个方向") { input = "围绕这个元素，帮我比较两个有区别的方向。" }
                                    Button("问我一个关键问题") { input = "先问我一个最值得想清楚的问题。" }
                                }.buttonStyle(.bordered).controlSize(.regular).padding(.top, 8)
                            }.padding(.top, 40)
                        }
                        ForEach(recent) { message in WorkshopMessageView(message: message).id(message.id) }
                        if session.busyCardID == card.id {
                            HStack(spacing: 10) {
                                ProgressView().controlSize(.small)
                                Text("正在想…").font(.callout).foregroundStyle(.secondary)
                            }.id("thinking")
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 36).padding(.top, 28).padding(.bottom, 36)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: card.messages.last?.id) { _, id in
                    if let id { withAnimation { proxy.scrollTo(id, anchor: .top) } }
                }
            }
            composer
        }
        .task(id: card.messages.last?.id) { loadSavedDiscussion() }
        .onChange(of: session.busy) { _, busy in
            if !busy { loadSavedDiscussion() }
        }
        .onDisappear { preparingTask?.cancel() }
    }

    private var composer: some View {
        VStack(spacing: 10) {
            if let saved = recoverableDiscussion {
                HStack(alignment: .top) {
                    Text("已找到这次讨论的网页回答，可以从本地恢复。")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("恢复已收到的回复") {
                        do {
                            try session.recoverSavedWebDiscussion(card.id, requestID: saved.requestID)
                            recoverableDiscussion = nil
                            recoveryNotice = "网页回复已恢复，未重新发送请求。"
                        } catch { session.error = error.localizedDescription; loadSavedDiscussion() }
                    }.disabled(session.busy || preparing)
                }
            }
            if !recoveryNotice.isEmpty {
                Text(recoveryNotice).font(.caption).foregroundStyle(.secondary)
            }
            if card.area != .manuscript && session.document.cards.contains(where: { !$0.archived && $0.activeLockID != nil }) {
                HStack(alignment: .top) {
                    Text(WorkshopGlobalPolicy.isFinalized(card)
                        ? "全局已定案。后续讨论只探索如何落实，新的方案必须符合这项约束。"
                        : "已锁定的全局方向始终是边界。")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                }
            }
            if card.proposal != nil {
                HStack {
                    Label("有一份候选可以审阅", systemImage: "doc.badge.clock").foregroundStyle(.secondary)
                    Spacer()
                    Button("查看候选", action: showProposal)
                }.font(.callout)
            }
            VStack(alignment: .leading, spacing: 12) {
                TextField("说说你的想法…", text: $input, axis: .vertical)
                    .font(.system(size: 15, weight: .regular)).lineLimit(2...5).textFieldStyle(.plain)
                    .accessibilityLabel("与 AI 讨论当前元素")
                    .background(ComposerReturnKey(enabled: canSend) { send(drafting: false) })
                HStack {
                    if card.activeLockID == nil {
                        Button { send(drafting: true) } label: { Label(card.area == .manuscript && card.draft.isEmpty ? "依据大纲生成本集" : "整理草案", systemImage: "square.and.pencil") }
                            .buttonStyle(.borderless).font(.callout).foregroundStyle(.secondary)
                            .help("按已讨论的选择整理，并写入本集正文")
                            .disabled(session.busy || preparing || !WorkshopPolicy.unresolvedBases(for: card, in: session.document).isEmpty)
                    } else {
                        Label("已锁定，仍可讨论", systemImage: "lock").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if preparing || session.busyCardID == card.id {
                        Button("停止", systemImage: "stop.fill") { preparingTask?.cancel(); session.stop() }
                            .labelStyle(.iconOnly).accessibilityLabel("停止生成")
                    } else {
                        Button { send(drafting: false) } label: { Image(systemName: "arrow.up").frame(width: 20, height: 23) }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.circle)
                            .accessibilityLabel("发送讨论").help("发送 · Return。换行用 Shift+Return")
                            .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.busy)
                    }
                }
            }
            .padding(16)
            .studioGlassSurface(cornerRadius: 18)
        }
        .frame(maxWidth: 720).padding(.horizontal, 36).padding(.top, 12).padding(.bottom, 24)
        .frame(maxWidth: .infinity)
    }

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !session.busy && !preparing
    }

    private func loadSavedDiscussion() {
        guard !session.busy else { recoverableDiscussion = nil; return }
        recoverableDiscussion = try? session.savedWebDiscussion(card.id)
    }

    private func send(drafting: Bool) {
        guard !preparing, !session.busy else { return }
        preparing = true
        let message = input
        preparingTask = Task { @MainActor in
            defer { preparing = false; preparingTask = nil }
            do {
                let configuration = try await settings.readyConfiguration(for: .draft)
                let reviewClient: DeepSeekClient?
                if card.area == .manuscript { reviewClient = DeepSeekClient(configuration: try await settings.readyConfiguration(for: .review)) }
                else { reviewClient = nil }
                try Task.checkCancellation()
                ScreenplayEditorSync.flush(projectID: project.id)
                let sources = Dictionary(uniqueKeysWithValues: project.episodes.map { ($0.ordinal, $0.id == project.currentEpisode?.id ? project.screenplayText : $0.bodyText) })
                let source: String
                if let episode = project.episodes.first(where: { $0.ordinal == card.episodeOrdinal }) {
                    ScreenplayEditorSync.flush(projectID: project.id)
                    source = episode.id == project.currentEpisode?.id ? project.screenplayText : episode.bodyText
                } else { source = "" }
                if card.area == .manuscript && card.draft.isEmpty && drafting {
                    session.generateEpisodes([card.episodeOrdinal], sourceTexts: sources, client: DeepSeekClient(configuration: configuration), reviewClient: reviewClient)
                } else {
                    session.start(card.id, message: message, drafting: drafting, sourceText: source,
                        client: DeepSeekClient(configuration: configuration), sourceTexts: sources, reviewClient: reviewClient)
                }
                if session.error.isEmpty { input = "" }
            } catch is CancellationError {} catch { session.error = error.localizedDescription }
        }
    }
}

/// Vertical TextField consumes Return before SwiftUI shortcuts. This monitor
/// sends on Return while the composer is the field editor, and leaves Shift+Return as a newline.
private struct ComposerReturnKey: NSViewRepresentable {
    var enabled: Bool
    var submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.install(host: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.submit = submit
        context.coordinator.host = nsView
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator {
        var enabled = false
        var submit: () -> Void = {}
        weak var host: NSView?
        private var monitor: Any?

        func install(host: NSView) {
            self.host = host
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.enabled, event.window === self.host?.window else { return event }
                let isReturn = event.keyCode == 36 || event.keyCode == 76
                guard isReturn, !event.modifierFlags.contains(.shift) else { return event }
                guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
                if event.isARepeat { return nil }
                guard let textView = event.window?.firstResponder as? NSTextView, !textView.hasMarkedText() else { return event }
                self.submit()
                return nil
            }
        }

        func teardown() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

private struct WorkshopMessageView: View {
    let message: WorkshopMessage
    private var isAuthor: Bool { message.role == "user" }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !isAuthor {
                Label("一起推敲", systemImage: "sparkle").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                WorkshopReadingText(text: message.text)
            } else {
                HStack {
                    Spacer(minLength: 64)
                    Text(message.text).font(.system(size: 15, weight: .regular)).lineSpacing(5).textSelection(.enabled)
                        .padding(.horizontal, 18).padding(.vertical, 14)
                        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 18))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
