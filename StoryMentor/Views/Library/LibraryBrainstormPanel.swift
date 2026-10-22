import SwiftUI

/// Exploration stays separate from manuscript edits and established facts.
/// Candidate replacement, keepers and exclusions belong to the session/store.
struct LibraryBrainstormPanel: View {
    @Binding var topic: LibraryBrainstormTopic
    @Binding var seed: String
    @Binding var useContext: Bool

    let ideas: [LibraryBrainstormIdea]
    let keepers: [LibraryBrainstormIdea]
    let excluded: [LibraryBrainstormIdea]
    let isSending: Bool
    let canGenerate: Bool
    let progress: String
    let error: String
    let status: String
    let contextDescription: String
    let onGenerate: () -> Void
    let onStop: () -> Void
    let onKeep: (UUID) -> Void
    let onExclude: (UUID) -> Void
    let onRestore: (UUID) -> Void
    let onDiverge: (UUID) -> Void
    let onUse: (UUID) -> Void
    let onClose: () -> Void
    var canUseContext = true
    var focusIdea: LibraryBrainstormIdea?
    var contextRequest: LibraryAIRequest?

    @State private var showsExcluded = false
    @State private var showsKeepers = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    composer
                    if let focusIdea {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(isSending ? "正在沿这个想法发散" : "这一组沿此想法发散", systemImage: "arrow.triangle.branch")
                                .interfaceFont(.caption.weight(.medium))
                            Text(focusIdea.title).interfaceFont(.callout)
                            Text(focusIdea.direction).interfaceFont(.caption).foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                    }
                    if !error.isEmpty {
                        Text(error).interfaceFont(.callout).foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                    if !status.isEmpty {
                        Text(status).interfaceFont(.caption).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if let contextRequest {
                        referenceSection(contextRequest)
                    }
                    keeperSection
                    candidateSection
                    excludedSection
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .writingToolsBehavior(.disabled)
        .accessibilityIdentifier("library.brainstorm.panel")
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Label("头脑风暴", systemImage: "lightbulb")
                .interfaceFont(.headline)
            Spacer(minLength: 8)
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("收起面板，保留的想法和排除项仍会保存")
                .accessibilityLabel("收起头脑风暴")
        }
        .padding(16)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("先探索不同走向，再留下值得继续的想法。")
                .interfaceFont(.callout)
            Picker("探索什么", selection: $topic) {
                ForEach(LibraryBrainstormTopic.allCases, id: \.rawValue) { item in
                    Text(item.title).tag(item)
                }
            }
            .disabled(isSending)
            .accessibilityIdentifier("library.brainstorm.topic")
            TextField(topic.seedPlaceholder, text: $seed, axis: .vertical)
                .lineLimit(3...8)
                .textFieldStyle(.roundedBorder)
                .disabled(isSending)
                .accessibilityLabel("头脑风暴的题目或原始想法")
                .accessibilityIdentifier("library.brainstorm.seed")
            Toggle("参考当前选段及附近正文", isOn: $useContext)
                .disabled(isSending || (!canUseContext && !useContext))
                .interfaceFont(.callout)
                .accessibilityIdentifier("library.brainstorm.use-context")
            Text(useContext ? "发送时读取当前选段和有限的前后文，不会读取整部小说或素材。"
                 : "只使用这里的创意、保留与排除偏好；不读取正文。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            Text("每轮最多参考最近 4 个保留想法和 10 个排除方向，完整创意池会一直保存。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            if !contextDescription.isEmpty {
                DisclosureGroup("最近一轮的输入范围") {
                    Text(contextDescription).interfaceFont(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .interfaceFont(.caption)
            }
            HStack(spacing: 8) {
                if isSending {
                    ProgressView().controlSize(.small)
                    Text(progress.isEmpty ? "正在构思不同方向…" : progress)
                        .interfaceFont(.callout).lineLimit(2)
                    Spacer(minLength: 4)
                    Button("停止", action: onStop)
                } else {
                    Button(ideas.isEmpty ? "生成不同方向" : "再找一组方向", action: onGenerate)
                        .buttonStyle(.borderedProminent)
                        .disabled(!canGenerate)
                        .accessibilityIdentifier("library.brainstorm.generate")
                }
            }
            Text("每次给出 3–5 个不同想法。新结果不会覆盖保留区；想法不会自动写入正文或成为已定设定。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
        }
    }

    private var keeperSection: some View {
        DisclosureGroup(isExpanded: $showsKeepers) {
            VStack(alignment: .leading, spacing: 12) {
                if keepers.isEmpty {
                    Text("遇到值得继续的方向，点“保留”。换一组结果后仍能在这里找到。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(keepers) { idea in
                        card(idea, disposition: .kept)
                    }
                }
            }
            .padding(.top, 7)
        } label: {
            Label("保留的想法 · \(keepers.count)", systemImage: "bookmark")
                .interfaceFont(.callout.weight(.medium))
        }
        .accessibilityIdentifier("library.brainstorm.keepers")
    }

    private var candidateSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("待选方向 · \(ideas.count)")
                .interfaceFont(.callout.weight(.medium))
            if ideas.isEmpty {
                Text(isSending ? "新方向会在完成后出现在这里。"
                     : "写下一个问题或片段，试着找几条真正不同的路。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(ideas) { idea in
                    card(idea, disposition: .candidate)
                }
            }
        }
        .accessibilityIdentifier("library.brainstorm.ideas")
    }

    private var excludedSection: some View {
        DisclosureGroup(isExpanded: $showsExcluded) {
            VStack(alignment: .leading, spacing: 12) {
                if excluded.isEmpty {
                    Text("暂时没有排除项。排除的方向可以随时恢复。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(excluded) { idea in
                        card(idea, disposition: .excluded)
                    }
                }
            }
            .padding(.top, 7)
        } label: {
            Label("排除的想法 · \(excluded.count)", systemImage: "archivebox")
                .interfaceFont(.callout.weight(.medium))
        }
        .accessibilityIdentifier("library.brainstorm.excluded")
    }

    private func referenceSection(_ request: LibraryAIRequest) -> some View {
        DisclosureGroup("最近一轮实际参考") {
            VStack(alignment: .leading, spacing: 8) {
                Text("文稿：\(request.title)")
                    .interfaceFont(.callout.weight(.medium))
                Text(request.contextSummary)
                    .interfaceFont(.caption).foregroundStyle(.secondary)
                Text("以下是本轮提供的文字；选段内的文稿对象以保留标记提供。附件内容没有读取。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
                referenceText("前文", request.before)
                referenceText("选段或当前段落", request.maskedSelection)
                referenceText("后文", request.after)
            }
            .padding(.top, 7)
        }
        .interfaceFont(.callout)
        .accessibilityIdentifier("library.brainstorm.reference")
    }

    private func referenceText(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).interfaceFont(.caption.weight(.medium))
            if text.isEmpty {
                Text("未提供").interfaceFont(.caption).foregroundStyle(.secondary)
            } else {
                CreativeManuscriptPreview(text: text, accessibilityLabel: "头脑风暴实际参考的\(title)，只读")
                    .frame(height: min(160, max(64, CGFloat(text.split(separator: "\n").count) * 20)))
            }
        }
    }

    private func card(_ idea: LibraryBrainstormIdea, disposition: BrainstormCardDisposition) -> some View {
        BrainstormIdeaCard(idea: idea, disposition: disposition, isSending: isSending,
            useTitle: "带入试写要求", useHelp: "把这个想法填入小说 AI 的要求，仍由你决定何时试写与采用",
            identifier: "library.brainstorm.idea.\(idea.id.uuidString)",
            onKeep: { onKeep(idea.id) }, onExclude: { onExclude(idea.id) },
            onRestore: { onRestore(idea.id) }, onDiverge: { onDiverge(idea.id) }, onUse: { onUse(idea.id) })
    }
}

enum BrainstormCardDisposition: Equatable {
    case candidate, kept, excluded
}

/// One idea with the author's choices on it; shared by the 文库 and screenplay panels.
struct BrainstormIdeaCard: View {
    let idea: LibraryBrainstormIdea
    let disposition: BrainstormCardDisposition
    let isSending: Bool
    let useTitle: String
    let useHelp: String
    let identifier: String
    let onKeep: () -> Void
    let onExclude: () -> Void
    let onRestore: () -> Void
    let onDiverge: () -> Void
    let onUse: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(idea.title).interfaceFont(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if disposition == .kept {
                    Image(systemName: "bookmark.fill")
                        .foregroundStyle(.tint)
                        .accessibilityLabel("已保留")
                }
            }
            Text(idea.direction).interfaceFont(.callout)
                .lineLimit(expanded ? nil : 3)
            detail("冲突", idea.conflict)
            detail("可能后果", idea.consequence)
            detail("取舍与代价", idea.tradeoff)
            detail("还要决定", idea.openQuestion)
            HStack(spacing: 10) {
                Button(expanded ? "收起细节" : "展开细节") { expanded.toggle() }
                    .buttonStyle(.borderless)
                    .interfaceFont(.caption)
                Spacer(minLength: 4)
                if disposition == .excluded {
                    Button("恢复", action: onRestore)
                } else {
                    if disposition == .candidate { Button("保留", action: onKeep) }
                    Button("排除", action: onExclude)
                }
            }
            if disposition != .excluded {
                HStack(spacing: 8) {
                    Button("沿此发散", systemImage: "arrow.triangle.branch", action: onDiverge)
                        .disabled(isSending)
                        .help("围绕这个方向继续找不同变化，原想法保留")
                    Spacer(minLength: 4)
                    Button(useTitle, action: onUse)
                        .help(useHelp)
                }
            }
        }
        .padding(12)
        .background(.background, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.separator))
        .textSelection(.enabled)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func detail(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).interfaceFont(.caption.weight(.medium)).foregroundStyle(.secondary)
            Text(value).interfaceFont(.caption).lineLimit(expanded ? nil : 2)
        }
    }
}
