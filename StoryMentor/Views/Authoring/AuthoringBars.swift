import SwiftUI

/// One line at the foot of the page: where to try, and an optional direction.
/// Nothing here is required; an empty direction is a valid request.
struct StrokeComposerBar: View {
    @Bindable var desk: AuthoringDesk
    let scopes: [CreativeCaptureScope]
    let scopeDetail: String
    let errorMessage: String
    let onSend: () -> Void
    let onCancel: () -> Void

    @FocusState private var isFocused: Bool
    @State private var showsMore = false

    private var canSend: Bool {
        !desk.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || [.continuation, .insertion].contains(desk.composerScope)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Menu {
                    ForEach(scopes) { scope in
                        Button { desk.composerScope = scope } label: {
                            Label(scope.strokeTitle, systemImage: scope.strokeSymbol)
                        }
                    }
                } label: {
                    Label(desk.composerScope.strokeTitle, systemImage: desk.composerScope.strokeSymbol)
                }
                .menuStyle(.button)
                .buttonStyle(.glass)
                .fixedSize()
                .disabled(scopes.count < 2)
                .help("这一笔作用在哪里")

                TextField(desk.composerScope.strokePlaceholder, text: $desk.composerText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(1...4)
                    .focused($isFocused)
                    .onSubmit { if canSend { onSend() } }
                    .onExitCommand(perform: onCancel)
                    .accessibilityLabel("这一笔的方向，可以留空")

                Button { showsMore.toggle() } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.borderless)
                .help("保留什么、写到哪里停、大胆一点")
                .accessibilityLabel("更多要求")
                .popover(isPresented: $showsMore, arrowEdge: .top) { morePanel }

                Button("试一笔", action: onSend)
                    .buttonStyle(.glassProminent)
                    .disabled(!canSend)
                    .help("⌘↩")

                Button(action: onCancel) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("收起，正文不变（⌘.）")
                    .accessibilityLabel("收起试一笔")
            }
            HStack(spacing: 8) {
                Text(scopeDetail)
                if !desk.composerPreservations.isEmpty || !desk.composerStopAt.isEmpty || desk.composerIsBold {
                    Text("· 已加要求").foregroundStyle(.tint)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 680)
        .studioGlassSurface(cornerRadius: 20)
        .writingToolsBehavior(.disabled)
        .onAppear { isFocused = true }
        .accessibilityIdentifier("authoring.stroke-composer")
    }

    private var morePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("想原样保留的：一句对白、关系或结尾（每行一条）", text: $desk.composerPreservations, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
            if desk.composerScope.acceptsStopAt {
                TextField("写到哪里停？例如：她放下第二把钥匙", text: $desk.composerStopAt, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
            } else {
                Toggle("大胆一点：可以换处理方式，但不越出范围", isOn: $desk.composerIsBold)
            }
            Text("都可以留空。默认只试一个动作及回应。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 380)
        .writingToolsBehavior(.disabled)
    }
}

/// Quiet status at the foot of the page. It never takes focus.
struct AuthoringStatusPill: View {
    let systemImage: String
    let text: String
    var isWorking = false
    var tint: Color? = nil
    var primaryTitle: String? = nil
    var primaryAction: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            if isWorking {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: systemImage).foregroundStyle(tint ?? .accentColor)
            }
            Text(text)
                .lineLimit(2)
                .font(.callout)
                .textSelection(.enabled)
            if let primaryTitle, let primaryAction {
                Button(primaryTitle, action: primaryAction).buttonStyle(.glassProminent).controlSize(.small)
            }
            if let secondaryTitle, let secondaryAction {
                Button(secondaryTitle, action: secondaryAction).buttonStyle(.borderless).controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: 620)
        .studioGlassSurface(cornerRadius: 18)
        .accessibilityElement(children: .contain)
    }
}

/// Actions for the trial on the page. Keeping it is one explicit act; setting
/// it aside or trying again never asks for a reason.
struct ProposalActionBar: View {
    @Bindable var desk: AuthoringDesk
    @Bindable var session: CreativeRevisionSession
    let changeCount: Int
    let canKeepOnlyHere: Bool
    let onKeep: () -> Void
    let onKeepOnlyHere: () -> Void
    let onTryAnother: () -> Void
    let onSendFollowup: () -> Void
    let onSetAside: () -> Void
    let onDiscuss: () -> Void
    let onRetryFromCurrent: () -> Void

    @FocusState private var followupFocused: Bool

    private var revisionLabel: String {
        guard let revision = session.branch?.activeRevision else { return "试稿" }
        let source = session.hasManualEdits || revision.source == .author ? "你改过" : "AI 试写"
        return "第 \(revision.number) 版 · \(source)"
    }

    private var isStale: Bool { session.sourceHasChanged && !session.isApplied }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("试稿")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.tint.opacity(0.16), in: Capsule())
                    .foregroundStyle(.tint)
                    .accessibilityLabel("当前是试稿纸面，正式稿保持不变")
                Text(revisionLabel).font(.callout.weight(.medium)).fixedSize()
                Text(changeSummary).font(.caption).foregroundStyle(.secondary).fixedSize()
                // The model's note stays one quiet line until the author asks.
                if !session.latestReply.isEmpty {
                    Button { desk.showsReply.toggle() } label: {
                        Text(session.latestReply)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(desk.showsReply ? 8 : 1)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .help(desk.showsReply ? "收起说明" : "展开 AI 的说明")
                    .accessibilityLabel("AI 的说明：\(session.latestReply)")
                } else {
                    Spacer(minLength: 6)
                }
                Button(action: onDiscuss) { Image(systemName: "text.bubble") }
                    .buttonStyle(.borderless)
                    .help("依据与讨论（⌥⌘I）")
                    .accessibilityLabel("依据与讨论")
            }
            if isStale {
                Label("正文在这一笔之后改过，这份试稿只能参考，不能直接留下。", systemImage: "arrow.triangle.2.circlepath")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if !session.errorMessage.isEmpty {
                Text(session.errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            if !desk.notice.isEmpty {
                Text(desk.notice).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if session.isSending {
                    ProgressView().controlSize(.small)
                    Text(session.progressMessage.isEmpty ? "正在试写…" : session.progressMessage)
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Button("停止", action: session.stop)
                } else if isStale {
                    Button("按现在的正文再试", systemImage: "arrow.clockwise", action: onRetryFromCurrent)
                        .buttonStyle(.glass)
                    Spacer(minLength: 6)
                } else {
                    TextField("再改一笔：比如“别解释，让他把钥匙放下”", text: $session.followupDraft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...3)
                        .focused($followupFocused)
                        .onSubmit {
                            if !session.followupDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { onSendFollowup() }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.background.opacity(0.5), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .accessibilityLabel("对这份试稿的下一句要求")
                    Button(action: onTryAnother) { Image(systemName: "arrow.triangle.branch") }
                        .buttonStyle(.glass)
                        .help("再试一版：同一意图，换一种处理（⌘R）")
                        .accessibilityLabel("再试一版")
                    if canKeepOnlyHere {
                        Button(action: onKeepOnlyHere) { Image(systemName: "scope") }
                            .buttonStyle(.glass)
                            .help("只留光标处这一处：其他改动不进正文，完整试稿留在历史里（⌥⌘↩）")
                            .accessibilityLabel("只留光标处这一处")
                    }
                }
                Button("暂放", action: onSetAside)
                    .buttonStyle(.glass)
                    .help("回到正文，试稿保留（⌘.）")
                Button(session.isDeletion ? "删掉所选" : "留下", action: onKeep)
                    .buttonStyle(.glassProminent)
                    .disabled(session.isSending || isStale || !session.hasCandidate || !session.canContinue)
                    .help("写进正文，⌘Z 可以撤回（⌘↩）")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: 720)
        .studioGlassSurface(cornerRadius: 20)
        .writingToolsBehavior(.disabled)
        .accessibilityIdentifier("authoring.proposal-bar")
    }

    private var changeSummary: String {
        if session.isDeletion { return "删除所选" }
        if changeCount == 0 { return "与原稿相同" }
        if session.writingGoal != nil { return "新增" }
        return "\(changeCount) 处改动"
    }
}
