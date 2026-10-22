import SwiftUI

/// One line at the foot of the page: where to try, and an optional direction.
/// Nothing here is required; an empty direction is a valid request.
struct StrokeComposerBar: View {
    @Bindable var desk: AuthoringDesk
    let scopes: [CreativeCaptureScope]
    let scopeDetail: String
    let errorMessage: String
    /// The 作品框架 has no 类型 yet: nothing is sent until it does.
    var needsFrame = false
    /// Where the 类型 is written right here when it is missing; nil shows only the reason.
    var projectID: UUID?
    let onSend: () -> Void
    let onCancel: () -> Void
    /// The 类型 was just written: an old "no 类型" error no longer applies.
    var onFrameSaved: () -> Void = {}

    @FocusState private var isFocused: Bool
    @State private var showsMore = false

    private var canSend: Bool {
        guard !needsFrame else { return false }
        return !desk.composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || [.continuation, .insertion, .beginning].contains(desk.composerScope)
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
                    .interfaceFont(.body)
                    .lineLimit(1...4)
                    .focused($isFocused)
                    .onSubmit { if canSend { onSend() } }
                    .onExitCommand(perform: onCancel)
                    .accessibilityLabel("这一笔的方向，可以留空")

                Button { showsMore.toggle() } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.borderless)
                .help("保留什么、写多少、写到哪里停、大胆一点")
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
                if !desk.composerPreservations.isEmpty || !desk.composerStopAt.isEmpty || desk.composerIsBold
                    || reach != .exchange {
                    Text("· 已加要求").foregroundStyle(.tint)
                }
                Spacer(minLength: 4)
                if !CreativeQuickAction.available(in: desk.composerScope).isEmpty {
                    Menu {
                        ForEach(CreativeQuickAction.available(in: desk.composerScope)) { action in
                            Button {
                                desk.useQuickAction(action)
                                isFocused = true
                            } label: {
                                Label(action.title, systemImage: action.symbol)
                            }
                        }
                    } label: {
                        Label("快捷要求", systemImage: "sparkles")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("选择后填入要求，可以继续修改；点“试一笔”才开始")
                    .accessibilityLabel("快捷创作要求")
                    .accessibilityIdentifier("authoring.quick-actions")
                }
            }
            .interfaceFont(.caption)
            .foregroundStyle(.secondary)
            if needsFrame {
                StrokeFrameRow(projectID: projectID, onSaved: onFrameSaved)
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
            } else if !errorMessage.isEmpty {
                Text(errorMessage)
                    .interfaceFont(.caption)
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

    /// What the composer will ask for: a reach the scope cannot take is one exchange.
    private var reach: CreativeWritingGoal.Reach {
        guard let kind = desk.composerScope.writingKind, desk.composerReach.fits(kind) else { return .exchange }
        return desk.composerReach
    }

    private var morePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("想原样保留的：一句对白、关系或结尾（每行一条）", text: $desk.composerPreservations, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.roundedBorder)
            if let kind = desk.composerScope.writingKind {
                Picker("写多少", selection: $desk.composerReach) {
                    ForEach(CreativeWritingGoal.Reach.allCases.filter { $0.fits(kind) }, id: \.self) { reach in
                        Text(reach.title).tag(reach)
                    }
                }
                .pickerStyle(.segmented)
                switch reach {
                case .exchange:
                    TextField("写到哪里停？例如：她放下第二把钥匙", text: $desk.composerStopAt, axis: .vertical)
                        .lineLimit(1...3)
                        .textFieldStyle(.roundedBorder)
                case .bridge:
                    Text("光标前是你写好的开头，光标后是结尾：补全中间的戏，接上结尾，不改两边。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                case .episode:
                    Text("按本集大纲写到本集结束，不写大纲之外的事。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                }
            } else {
                Toggle("大胆一点：可以换处理方式，但不越出范围", isOn: $desk.composerIsBold)
            }
            Text("都可以留空。默认只试一个动作及回应。")
                .interfaceFont(.caption)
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
                .interfaceFont(.callout)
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

/// Actions for a trial written before 看一眼 replaced 试一笔, still on the
/// page. Keeping it is one explicit act; setting it aside never asks for a
/// reason. Nothing here asks the model again.
struct ProposalActionBar: View {
    @Bindable var desk: AuthoringDesk
    @Bindable var session: CreativeRevisionSession
    let changeCount: Int
    let canKeepOnlyHere: Bool
    let onKeep: () -> Void
    let onKeepOnlyHere: () -> Void
    let onSetAside: () -> Void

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
                    .interfaceFont(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.tint.opacity(0.16), in: Capsule())
                    .foregroundStyle(.tint)
                    .accessibilityLabel("当前是试稿纸面，正式稿保持不变")
                Text(revisionLabel).interfaceFont(.callout.weight(.medium)).fixedSize()
                Text(changeSummary).interfaceFont(.caption).foregroundStyle(.secondary).fixedSize()
                // The model's note stays one quiet line until the author asks.
                if !session.latestReply.isEmpty {
                    Button { desk.showsReply.toggle() } label: {
                        Text(session.latestReply)
                            .interfaceFont(.caption)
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
            }
            if isStale {
                Label("正文在这一笔之后改过，这份试稿只能参考，不能直接留下。", systemImage: "arrow.triangle.2.circlepath")
                    .interfaceFont(.callout)
                    .foregroundStyle(.orange)
            }
            CreativeReferenceReviewNotice(session: session)
            if !session.errorMessage.isEmpty {
                Text(session.errorMessage)
                    .interfaceFont(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            if !desk.notice.isEmpty {
                Text(desk.notice).interfaceFont(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                if session.isSending {
                    ProgressView().controlSize(.small)
                    Text(session.progressMessage.isEmpty ? "正在试写…" : session.progressMessage)
                        .interfaceFont(.callout).foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Button("停止", action: session.stop)
                } else {
                    Spacer(minLength: 6)
                    if canKeepOnlyHere, !isStale {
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
                    .disabled(!session.canAdopt)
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
