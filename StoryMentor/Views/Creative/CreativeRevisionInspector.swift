import SwiftUI

/// The on-demand companion beside the screenplay: why a trial reads as it does,
/// what it was based on, the author's standing decisions and earlier rounds.
/// The trial itself is read and edited on the paper, not here.
struct CreativeRevisionInspector: View {
    @Bindable var session: CreativeRevisionSession
    let canCaptureSelection: Bool
    let canBeginWriting: Bool
    let onCapture: (CreativeCaptureScope) -> Void
    let onAdopt: () -> Void
    let onOpenOnPaper: () -> Void
    let onUndo: () -> Void
    let onLoad: (CreativeRevisionBranch) -> Void
    let onOpenEvidence: (CreativeEvidenceReference) -> Void
    let onClose: () -> Void

    @Environment(AISettingsStore.self) private var settings
    @State private var showsOriginal = false
    @State private var showsConversation = false
    @State private var showsEvidence = true
    @State private var showsDecisions = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    scopeControls
                    intentSection
                    decisionsSection
                    manuscriptSection
                    CreativeReferenceReviewNotice(session: session)
                    if !session.latestReply.isEmpty { replySection }
                    if let context = session.contextRecord { evidenceSection(context) }
                    if let discussion = session.discussionRecord { evidenceSection(discussion) }
                    if let branch = session.branch, !branch.messages.isEmpty { conversationSection(branch) }
                }
                .padding(16)
            }
            Divider()
            actionSection.padding(16)
        }
        .inspectorColumnWidth(min: 340, ideal: 420, max: 560)
        .writingToolsBehavior(.disabled)
        .onChange(of: session.branch?.activeRevisionID) { _, _ in showsOriginal = false }
        // Hiding the companion must not stop a stroke the author is waiting for.
        .onDisappear { try? session.flushCandidateEdits() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Label("依据与讨论", systemImage: "text.bubble").interfaceFont(.headline)
                Text(settings.provider.displayName + " · " + settings.selectedModel)
                    .interfaceFont(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !session.history.isEmpty {
                Menu {
                    ForEach(session.history) { branch in
                        Button {
                            onLoad(branch)
                        } label: {
                            Text(String(branch.intent.instruction.prefix(42)))
                        }
                    }
                } label: {
                    Label("往轮", systemImage: "clock.arrow.circlepath")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(session.isSending)
                .help("重新打开已保存的创作轮次")
            }
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel("收起依据与讨论")
                .help("收起；试稿和正在进行的一笔都保留")
        }
        .padding(16)
    }

    private var scopeControls: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.documentTitle.isEmpty ? "当前剧本" : session.documentTitle)
                    .interfaceFont(.subheadline.weight(.medium))
                Text(session.writingGoal != nil ? "\(session.scopeTitle) · 在本集末尾追加"
                     : (session.hasScope ? "\(session.scopeTitle) · \(session.originalText.count) 字" : "选择文字，或从一个想法开始"))
                    .interfaceFont(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 10)
            Menu(session.branch == nil ? "换范围" : "新一轮") {
                Button("从一个想法起戏") { onCapture(.beginning) }.disabled(!canBeginWriting)
                Button("在本集末尾接着写") { onCapture(.continuation) }.disabled(canBeginWriting)
                Divider()
                Button("取入所选文字") { onCapture(.selection) }.disabled(!canCaptureSelection)
                Button("取入当前这一场") { onCapture(.scene) }
                Button("取入当前整集") { onCapture(.document) }
            }
            .fixedSize()
            .disabled(session.isSending || session.needsRequestRecovery || session.needsReceiptRecovery)
        }
    }

    @ViewBuilder private var intentSection: some View {
        if let branch = session.branch {
            VStack(alignment: .leading, spacing: 8) {
                Text("本轮意图").interfaceFont(.caption).foregroundStyle(.secondary)
                Text(branch.intent.instruction).textSelection(.enabled)
                if !branch.intent.preservations.isEmpty {
                    Label(branch.intent.preservations.joined(separator: "；"), systemImage: "pin")
                        .interfaceFont(.callout).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if let goal = branch.intent.writingGoal {
                    Text(goal.stopAt.map { "写到这里停：\($0)" } ?? "本次先试一小场")
                        .interfaceFont(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                } else {
                    Text(branch.intent.mode.title).interfaceFont(.caption).foregroundStyle(.secondary)
                }
            }
        } else if let goal = session.writingGoal {
            CreativeWritingComposer(goal: goal, instruction: $session.instructionDraft,
                stopAt: $session.stopAtDraft, preservations: $session.preservationDraft)
                .disabled(session.isSending)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                TextField("这一轮，你想怎样改变这场戏？", text: $session.instructionDraft, axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("本轮创作意图")
                TextField("希望保留什么？例如结尾、关系或一句台词", text: $session.preservationDraft, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("本轮保留条件，可留空")
                Picker("试写方式", selection: $session.mode) {
                    ForEach(CreativeRevisionMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }
            .disabled(session.isSending)
        }
    }

    private var manuscriptSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let branch = session.branch, let candidate = branch.activeRevision {
                    Menu {
                        ForEach(branch.revisions.reversed()) { revision in
                            Button {
                                session.selectCandidate(revision.id)
                            } label: {
                                Text("第\(revision.number)版 · \(revision.source == .author ? "你的手改" : "AI 试写")")
                            }
                        }
                    } label: {
                        Text("第\(candidate.number)版 · \(candidate.source == .author ? "你的手改" : "AI 试写")")
                    }
                    .disabled(session.isSending || !session.canContinue)
                    Spacer(minLength: 8)
                } else {
                    Text("原文").interfaceFont(.subheadline.weight(.medium))
                    Spacer()
                }
            }

            if session.hasCandidate {
                Picker("对照版本", selection: $showsOriginal) {
                    Text("原稿").tag(true)
                    Text(session.isApplied ? "采用稿" : "试写 · 可手改").tag(false)
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("比较原稿与试写")
            }

            if session.hasCandidate && !showsOriginal {
                if session.isDeletion {
                    Label("此方案将删除所选 \(session.originalText.count) 字。", systemImage: "minus.circle")
                        .interfaceFont(.callout.weight(.medium))
                        .accessibilityLabel("删除候选：采用后将删除所选 \(session.originalText.count) 字")
                }
                if !session.isSending && session.canContinue {
                    Button("在纸面上打开，直接改", systemImage: "doc.richtext", action: onOpenOnPaper)
                        .buttonStyle(.glassProminent)
                        .help("试稿出现在剧本原位，用真实格式阅读和手改")
                }
                // The paper is where a trial is edited. Here it stays a
                // read-only, scrollable, copyable reference.
                CreativeManuscriptPreview(
                    text: session.candidateDraft,
                    accessibilityLabel: session.isApplied ? "采用稿，只读，可以滚动、选择和复制" : "候选正文，只读，可以滚动、选择和复制")
                    .frame(minHeight: 180, idealHeight: 260, maxHeight: 380)
                if session.candidateMatchesSource {
                    Text("与原稿相同，无需采用；可以继续试写。").interfaceFont(.caption).foregroundStyle(.secondary)
                } else if session.hasManualEdits {
                    Text("手改正在保存…").interfaceFont(.caption).foregroundStyle(.secondary)
                }
            } else if session.writingGoal?.kind == .continuation {
                VStack(alignment: .leading, spacing: 7) {
                    Text("从当前结尾接着写").interfaceFont(.subheadline.weight(.medium))
                    Text(verbatim: String((session.sourceDocuments.first { $0.documentID == session.documentID }?.text ?? "").suffix(320)))
                        .interfaceFont(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary).textSelection(.enabled)
                    Text("新内容会先出现在试稿中，采用时只追加到本集末尾。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                }
            } else if session.originalText.isEmpty {
                ContentUnavailableView("从空白处起笔", systemImage: "pencil.line",
                    description: Text("写下一个人物动作、一句对白或一个创作意图。"))
                    .frame(minHeight: 170)
            } else {
                Text(session.originalText)
                    .interfaceFont(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            }

            if session.sourceHasChanged && !session.isApplied && !session.isReverted {
                Label("正文已变化。这份试写会保留；采用前请重新取入当前原文。", systemImage: "arrow.triangle.2.circlepath")
                    .interfaceFont(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var replySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("这一笔的说明").interfaceFont(.caption).foregroundStyle(.secondary)
            Text(session.latestReply).interfaceFont(.callout).textSelection(.enabled)
        }
    }

    private var decisionsSection: some View {
        DisclosureGroup("作者决定 · \(session.decisions.count) 条生效", isExpanded: $showsDecisions) {
            VStack(alignment: .leading, spacing: 10) {
                Text("只有你明确记下的决定会保留到后续请求。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
                ForEach(session.decisions) { decision in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(decision.text).interfaceFont(.callout).textSelection(.enabled)
                            Text(decisionScopeTitle(decision.scope)).interfaceFont(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button { session.removeDecision(decision) } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                        .help("让这条决定停止生效")
                        .accessibilityLabel("停用作者决定：\(decision.text)")
                    }
                }
                TextField("例如：妹妹暂时不知道这场局", text: $session.decisionDraft, axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("新的作者决定")
                HStack {
                    Picker("适用范围", selection: $session.decisionScope) {
                        ForEach(CreativeDecisionCaptureScope.allCases) { scope in
                            Text(scope.title).tag(scope)
                        }
                    }
                    .pickerStyle(.menu)
                    Spacer(minLength: 5)
                    Button("记住", action: session.saveDecision)
                        .disabled(session.decisionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if session.lastRemovedDecision != nil {
                    Button("恢复刚停用的决定", action: session.restoreLastDecision).interfaceFont(.callout)
                }
            }
            .padding(.top, 10)
        }
    }

    private func decisionScopeTitle(_ scope: CreativeDecisionScope) -> String {
        switch scope {
        case .intent: "本轮生效"
        case .document: "本集后续创作生效"
        case .project: "全剧后续创作生效"
        }
    }

    private func evidenceSection(_ context: CreativeSessionContextRecord) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(context.kind == .candidate ? "这份试写的原文依据" : "这次讨论的原文依据")
                .interfaceFont(.caption.weight(.medium))
            Text(context.coverage.summary).interfaceFont(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
            CreativeReferencePanel(inventory: context.referenceInventory)
            if let intent = context.requestIntent, !intent.decisions.isEmpty {
                Text("这次请求使用了 \(intent.decisions.count) 条作者决定。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
            }
            if let notes = context.requestIntent?.storyNotes, !notes.isEmpty {
                DisclosureGroup("本次参考的计划和问题 · \(notes.count) 条") {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(notes) { note in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(note.kind.title).interfaceFont(.caption).foregroundStyle(.secondary)
                                Text(note.text).interfaceFont(.callout).textSelection(.enabled)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .interfaceFont(.caption)
            }
            if !context.evidence.isEmpty {
                DisclosureGroup("原文依据 · \(context.evidence.count) 处", isExpanded: $showsEvidence) {
                    VStack(alignment: .leading, spacing: 13) {
                        ForEach(context.evidence) { evidence in
                            VStack(alignment: .leading, spacing: 5) {
                                Button { onOpenEvidence(evidence) } label: {
                                    Label(evidence.title, systemImage: "doc.text.magnifyingglass")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.link)
                                Text(evidence.quote).interfaceFont(.callout).textSelection(.enabled)
                                if !evidence.note.isEmpty {
                                    Text(evidence.note).interfaceFont(.caption).foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                    .padding(.top, 9)
                }
            }
        }
    }

    private func conversationSection(_ branch: CreativeRevisionBranch) -> some View {
        DisclosureGroup("本轮讨论记录", isExpanded: $showsConversation) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(branch.messages) { message in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message.role == .author ? "你" : "AI")
                            .interfaceFont(.caption).foregroundStyle(.secondary)
                        Text(message.text).interfaceFont(.callout).textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 9)
        }
    }

    @ViewBuilder private var actionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if session.hasCandidate {
                Text(session.writingGoal != nil
                     ? "采用时只追加本轮试稿，已有正文保留。"
                     : "仅修改本轮范围，其他集和资料卡不会自动改写。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
            }
            if !session.errorMessage.isEmpty {
                Text(session.errorMessage).interfaceFont(.callout).foregroundStyle(.red).textSelection(.enabled)
                    .accessibilityLabel("共创错误：\(session.errorMessage)")
            }
            if session.needsRequestRecovery {
                Button("重新保存停止状态", action: session.stop)
            }
            if session.needsReceiptRecovery, let branch = session.branch {
                Button("重新核对保存状态") { onLoad(branch) }
                Text("会核对当前正文与回执，不会再次写入正文。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
            }
            if session.isSending {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(session.progressMessage).interfaceFont(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("停止", action: session.stop)
                }
                Text("可以继续写正文；这次回复会单独保留为候选。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
            } else if session.isApplied {
                HStack {
                    Label("本轮已采用", systemImage: "checkmark.circle")
                    Spacer()
                    Button("撤销本轮", action: onUndo).disabled(!session.canUndo)
                }
                Button(canBeginWriting ? "从一个想法起戏" : "接着写下一段") {
                    onCapture(canBeginWriting ? .beginning : .continuation)
                }
                .buttonStyle(.borderedProminent)
                Text("会读取最新正文开始新一轮；这一轮的试稿和记录仍保留。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
            } else if session.isReverted {
                Label("本轮已撤销，候选保留在历史中。", systemImage: "arrow.uturn.backward")
                    .interfaceFont(.callout)
                Button("从当前场开始新一轮") { onCapture(.scene) }
            } else {
                if session.branch != nil {
                    TextField("怎样调整这份试稿？也可以先问一个问题", text: $session.followupDraft, axis: .vertical)
                        .lineLimit(2...4).textFieldStyle(.roundedBorder)
                        .accessibilityLabel("下一笔创作要求")
                }
                HStack {
                    Button(sendTitle) { session.send(settings: settings) }
                        .disabled(!session.canSendDraft)
                    Spacer(minLength: 8)
                    if session.hasCandidate {
                        Button(session.isDeletion ? "删除所选" : "采用本轮", action: onAdopt)
                            .buttonStyle(.borderedProminent)
                            .disabled(!session.canAdopt)
                    }
                }
                if session.hasCandidate && session.canContinue {
                    HStack {
                        Button(session.writingGoal == nil ? "另试一版" : "试另一个走向") { session.tryAnother(settings: settings) }
                        Button("查跨集影响") { session.inspectImpacts(settings: settings) }
                    }
                    .interfaceFont(.callout)
                }
            }
            if !session.statusMessage.isEmpty && !session.isSending {
                Text(session.statusMessage).interfaceFont(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var sendTitle: String {
        if session.branch != nil { return "调整这份试稿" }
        guard let goal = session.writingGoal else { return "试写这一笔" }
        switch goal.kind {
        case .beginning: return "试写这一场"
        case .continuation: return "接着写"
        case .insertion: return "试这一笔"
        }
    }
}
