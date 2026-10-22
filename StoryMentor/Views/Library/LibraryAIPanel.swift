import SwiftUI

/// A companion for one captured manuscript range. The workspace owns the
/// request and editor transaction; this view never writes to the live paper.
struct LibraryAIPanel: View {
    @Binding var action: LibraryAIAction
    @Binding var instruction: String
    @Binding var style: String
    @Binding var candidate: String

    let request: LibraryAIRequest?
    let reply: String
    let isSending: Bool
    let isStale: Bool
    let hasCandidate: Bool
    let canAdopt: Bool
    let canSend: Bool
    let progress: String
    let error: String
    let status: String
    let onSend: () -> Void
    let onRetry: () -> Void
    let onKeep: () -> Void
    let onStop: () -> Void
    let onRefresh: () -> Void
    let onClose: () -> Void
    var isApplied = false
    var history: [LibraryAITrial] = []
    var onSelectHistory: (UUID) -> Void = { _ in }
    var results: [LibraryAITrial.Result] = []
    var selectedResultID: UUID?
    var onSelectResult: (UUID) -> Void = { _ in }
    var form: Binding<WritingForm> = .constant(.novel)
    var usesProjectContext: Binding<Bool> = .constant(false)
    var pinnedReferenceIDs: Binding<Set<String>> = .constant([])
    var projectSources: [UnifiedDocumentSnapshot] = []
    var onOpenReference: (String) -> Void = { _ in }

    @State private var showsStyle = false
    @State private var showsOriginal = false
    @State private var showsReferences = false
    @State private var showsComparison = false
    @State private var referenceSearch = ""

    private var deletesSelection: Bool {
        hasCandidate && !isApplied && candidate.isEmpty && (request?.range.length ?? 0) > 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    composer
                    if let request { capturedRange(request) }
                    if isStale {
                        Label("这份试稿所依据的原文已变化。候选仍保留，重新取入当前范围后再试。",
                              systemImage: "arrow.triangle.2.circlepath")
                            .interfaceFont(.callout)
                            .foregroundStyle(.orange)
                    }
                    if !reply.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(request?.action.isReadOnly == true ? "只读反馈" : "这一笔的说明")
                                .interfaceFont(.caption).foregroundStyle(.secondary)
                            Text(reply).interfaceFont(.callout).textSelection(.enabled)
                            if let evidence = results.first(where: { $0.id == selectedResultID })?.evidence,
                               !evidence.isEmpty {
                                DisclosureGroup("回复引用的原文") {
                                    ForEach(Array(evidence.enumerated()), id: \.offset) { _, item in
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text("“\(item.quote)”").textSelection(.enabled)
                                            if !item.note.isEmpty { Text(item.note).foregroundStyle(.secondary).textSelection(.enabled) }
                                            if let excerpt = request?.projectContext?.excerpts.first(where: { $0.id == item.sourceID }) {
                                                Button("查看来源：" + excerpt.title) { onOpenReference(excerpt.referenceURL) }
                                                    .buttonStyle(.link)
                                            } else if item.sourceID == "selection" {
                                                Text("来自本次选段").foregroundStyle(.secondary)
                                            }
                                        }.padding(.vertical, 4)
                                    }
                                    Text("引句已与生成时的原文核对；解释仍由你判断。")
                                        .foregroundStyle(.secondary)
                                }.interfaceFont(.caption)
                            }
                        }
                    }
                    if hasCandidate { candidateSection }
                    if !error.isEmpty {
                        Text(error).interfaceFont(.callout).foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                    if !status.isEmpty {
                        Text(status).interfaceFont(.caption).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(16)
            }
            Divider()
            footer.padding(16)
        }
        .writingToolsBehavior(.disabled)
        .accessibilityIdentifier("library.ai.panel")
        .onChange(of: request?.id) { _, _ in
            showsOriginal = false
            showsComparison = false
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Label("写作 AI", systemImage: "sparkles")
                .interfaceFont(.headline)
            Spacer(minLength: 8)
            if !history.isEmpty {
                Menu("历史") {
                    ForEach(Array(history.sorted { $0.createdAt > $1.createdAt }.prefix(20))) { trial in
                        Button(trial.request.action.title + " · "
                               + trial.createdAt.formatted(date: .numeric, time: .shortened)) {
                            onSelectHistory(trial.id)
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(isSending)
                .help("打开这篇文稿最近的试写，正式稿不会改变")
                .accessibilityIdentifier("library.ai.history")
            }
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .accessibilityLabel("暂放并收起写作 AI")
                .help("收起面板，已生成的试稿保留")
        }
        .padding(16)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("文体", selection: form) {
                ForEach(WritingForm.allCases) { Text($0.title).tag($0) }
            }
            .disabled(isSending)
            Text(form.wrappedValue.guidance).interfaceFont(.caption).foregroundStyle(.secondary)
            DisclosureGroup("项目参考与必读资料") {
                Toggle("检索同项目的章节与资料", isOn: usesProjectContext)
                    .disabled(isSending)
                if usesProjectContext.wrappedValue {
                    TextField("筛选可固定的参考", text: $referenceSearch)
                        .textFieldStyle(.roundedBorder)
                    ScrollView {
                        LazyVStack(alignment: .leading) {
                            ForEach(referenceChoices.prefix(100)) { source in
                                Toggle(source.title.isEmpty ? "未命名文稿" : source.title, isOn: Binding(
                                    get: { pinnedReferenceIDs.wrappedValue.contains(source.id) },
                                    set: { value in
                                        if value { pinnedReferenceIDs.wrappedValue.insert(source.id) }
                                        else { pinnedReferenceIDs.wrappedValue.remove(source.id) }
                                    }))
                                .disabled(isSending)
                            }
                        }
                    }
                    .frame(maxHeight: 140)
                    Text("勾选的资料完整提供；其余按本次任务检索原文片段。必读资料放不下时会提示，不会静默截断。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                }
            }
            .interfaceFont(.caption)
            Picker("这一笔", selection: $action) {
                ForEach(LibraryAIAction.allCases, id: \.rawValue) { item in
                    Text(item.title).tag(item)
                }
            }
            .disabled(isSending)
            .accessibilityIdentifier("library.ai.action")
            Text(action.isReadOnly ? "只分析当前范围，不生成替换稿。"
                 : (action.requiresSelection ? "先在正文中选一段，再试写；选区外保持不动。"
                    : "在正文光标处接着写，前后原文保持不动。"))
                .interfaceFont(.caption).foregroundStyle(.secondary)
            TextField("这次想怎样写？可以留空", text: $instruction, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
                .disabled(isSending)
                .accessibilityLabel("写作 AI 要求")
            DisclosureGroup("文风要求（可选）", isExpanded: $showsStyle) {
                TextField("例如：少解释，用动作表现情绪；沿用原有视角", text: $style, axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                    .disabled(isSending)
                    .accessibilityLabel("本次文风要求")
                    .padding(.top, 6)
            }
            .interfaceFont(.caption)
            Button(action.isReadOnly ? "查看反馈" : "试一笔", action: onSend)
                .buttonStyle(.borderedProminent)
                .disabled(!canSend || isSending)
                .accessibilityIdentifier("library.ai.send")
            Text("先生成供你审阅的内容，点“留下”才会改正文。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
        }
    }

    private func capturedRange(_ request: LibraryAIRequest) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(request.title.isEmpty ? "这一笔对应：未命名文稿" : "这一笔对应：\(request.title)")
                .interfaceFont(.callout.weight(.medium))
                .lineLimit(2)
                .textSelection(.enabled)
            Text(request.action.title + " · " + (request.range.length == 0
                 ? "光标处插入" : "\(request.selectedText.count) 字的原文范围"))
                .interfaceFont(.caption).foregroundStyle(.secondary)
            if !request.selectedText.isEmpty {
                DisclosureGroup("生成时的原文", isExpanded: $showsOriginal) {
                    CreativeManuscriptPreview(text: request.selectedText,
                        accessibilityLabel: "这次试写范围的原文，只读，可滚动、选择和复制")
                        .frame(height: 180)
                        .padding(.top, 6)
                }
                .interfaceFont(.caption)
            }
            DisclosureGroup("本次参考", isExpanded: $showsReferences) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(request.contextSummary).interfaceFont(.caption).foregroundStyle(.secondary)
                    Text("当时的要求：" + request.instruction)
                        .interfaceFont(.caption).textSelection(.enabled)
                    if !request.style.isEmpty {
                        Text("当时的文风要求：" + request.style)
                            .interfaceFont(.caption).textSelection(.enabled)
                    }
                    if !request.maskedSelection.isEmpty {
                        referenceText("实际提供的选段", request.maskedSelection)
                    }
                    if !request.protectedObjects.isEmpty {
                        Text("选段中的链接、图片、脚注和表格使用保留标记；模型不负责改写这些对象。")
                            .interfaceFont(.caption).foregroundStyle(.secondary)
                    }
                    if !request.before.isEmpty {
                        referenceText("范围前的原文", request.before)
                    }
                    if !request.after.isEmpty {
                        referenceText("范围后的原文", request.after)
                    }
                    if let packet = request.projectContext {
                        ForEach(packet.excerpts) { excerpt in
                            VStack(alignment: .leading, spacing: 5) {
                                Button(excerpt.title + (excerpt.pinned ? " · 固定必读" : " · 检索片段")) {
                                    onOpenReference(excerpt.referenceURL)
                                }
                                .buttonStyle(.link)
                                Text(excerpt.complete ? "完整提供" : "提供部分原文")
                                    .interfaceFont(.caption).foregroundStyle(.secondary)
                                referenceText("生成时的参考原文", excerpt.text)
                            }
                        }
                        Text("另有 \(packet.omittedDocuments) 份文档没有提供。片段检索不代表全书检查已经完成。")
                            .interfaceFont(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 6)
            }
            .interfaceFont(.caption)
        }
    }

    private var referenceChoices: [UnifiedDocumentSnapshot] {
        projectSources.filter { source in
            source.kind != .screenplayScene && source.reference.documentID != request?.sheetID
                && (referenceSearch.isEmpty || source.title.localizedCaseInsensitiveContains(referenceSearch))
        }.sorted { left, right in
            if left.isMaterial != right.isMaterial { return left.isMaterial }
            if left.ordinal != right.ordinal { return left.ordinal < right.ordinal }
            return left.id < right.id
        }
    }

    private func referenceText(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).interfaceFont(.caption.weight(.medium))
            CreativeManuscriptPreview(text: text,
                accessibilityLabel: title + "，只读，可滚动、选择和复制")
                .frame(height: 150)
        }
    }

    private var candidateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(isApplied ? "已处理的试稿 · 只读" : "试稿 · 可直接修改")
                    .interfaceFont(.callout.weight(.medium))
                Spacer(minLength: 4)
                if results.count > 1 { versionsMenu }
            }
            if isApplied {
                CreativeManuscriptPreview(text: candidate,
                    accessibilityLabel: "已处理的小说试稿，只读，可滚动、选择和复制")
                    .frame(height: 240)
            } else {
                // Empty hand edits keep their editor on screen; adoption
                // validation, rather than display state, rejects empty drafts.
                TextEditor(text: $candidate)
                    .interfaceFont(.system(.body, design: .monospaced))
                    .frame(minHeight: 200, idealHeight: 260, maxHeight: 340)
                    .disabled(isSending)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
                    .accessibilityLabel("小说试稿，采用前可修改，正式稿尚未改变")
                    .accessibilityIdentifier("library.ai.candidate")
            }
            Text("双链、图片、脚注和表格保留原始标记；采用时会再次校验。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            if deletesSelection {
                Label("试稿已被清空。点“删掉选段”会删除这次原文范围，⌘Z 可撤回。",
                      systemImage: "minus.circle")
                    .interfaceFont(.callout).foregroundStyle(.orange)
            }
            if let request {
                DisclosureGroup("查看文字差异", isExpanded: $showsComparison) {
                    if showsComparison {
                        LibraryAIComparison(original: request.selectedText, candidate: candidate)
                            .padding(.top, 6)
                    }
                }
                .interfaceFont(.caption)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if isSending {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(progress.isEmpty ? "正在试写…" : progress)
                        .interfaceFont(.callout).lineLimit(2)
                    Spacer(minLength: 4)
                    Button("停止", action: onStop)
                }
            } else {
                HStack(spacing: 8) {
                    if request != nil {
                        Button("重新取入范围", action: onRefresh)
                            .help("按当前文稿和选区开始新一笔，已有试稿保留")
                    }
                    Spacer(minLength: 4)
                    Button("暂放", action: onClose)
                }
                if hasCandidate && !isApplied {
                    HStack(spacing: 8) {
                        Button("再试一版", action: onRetry)
                            .disabled(isStale || !canSend)
                            .help("沿用这一轮的原要求和范围。修改上方要求后，点“试一笔”开始新一轮")
                        Spacer(minLength: 4)
                        Button(deletesSelection ? "删掉选段" : "留下", action: onKeep)
                            .buttonStyle(.borderedProminent)
                            .disabled(!canAdopt)
                            .help("写进对应文稿，⌘Z 可撤回")
                            .accessibilityIdentifier("library.ai.keep")
                    }
                }
            }
        }
    }

    private var versionsMenu: some View {
        Menu("版本") {
            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                Button {
                    onSelectResult(result.id)
                } label: {
                    HStack {
                        Text("第\(index + 1)版 · " + result.createdAt.formatted(date: .numeric, time: .shortened))
                        if result.id == selectedResultID { Image(systemName: "checkmark") }
                    }
                }
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(isSending || isApplied)
        .help("比较这一轮保存的不同版本，不会自动改正文")
        .accessibilityIdentifier("library.ai.versions")
    }
}

/// Raw Markdown is compared as text, without interpreting it as a screenplay.
private struct LibraryAIComparison: View {
    let original: String
    let candidate: String

    var body: some View {
        if original == candidate {
            Text("与原文相同。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
        } else if needsSeparatePreviews {
            VStack(alignment: .leading, spacing: 7) {
                Text("文字或分段较多，分别对照原文与试稿。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
                Text("原文").interfaceFont(.caption.weight(.medium))
                CreativeManuscriptPreview(text: original, accessibilityLabel: "差异对照中的原文，只读")
                    .frame(height: 160)
                Text("试稿").interfaceFont(.caption.weight(.medium))
                CreativeManuscriptPreview(text: candidate, accessibilityLabel: "差异对照中的试稿，只读")
                    .frame(height: 160)
            }
        } else {
            let rows = ScreenplayLineDiff.rows(old: original, new: candidate)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(rows) { row in
                        HStack(alignment: .top, spacing: 6) {
                            Text(marker(row.kind)).frame(width: 14)
                                .foregroundStyle(row.kind == .removed ? .red : .secondary)
                            Text(row.text.isEmpty ? " " : row.text)
                                .strikethrough(row.kind == .removed)
                                .foregroundStyle(row.kind == .removed ? .secondary : .primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .interfaceFont(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .accessibilityLabel(accessibilityPrefix(row.kind) + row.text)
                    }
                }
            }
            .frame(maxHeight: 240)
        }
    }

    /// Avoid a quadratic line diff on thousands of short lines while the
    /// author types; the full text stays available in bounded native previews.
    private var needsSeparatePreviews: Bool {
        original.utf16.count + candidate.utf16.count > 16_000
            || original.split(separator: "\n", omittingEmptySubsequences: false).count
                + candidate.split(separator: "\n", omittingEmptySubsequences: false).count > 800
    }

    private func marker(_ kind: ScreenplayLineRow.Kind) -> String {
        switch kind {
        case .same: " "
        case .removed: "−"
        case .added: "+"
        }
    }

    private func accessibilityPrefix(_ kind: ScreenplayLineRow.Kind) -> String {
        switch kind {
        case .same: "保留："
        case .removed: "删去："
        case .added: "新增："
        }
    }
}
