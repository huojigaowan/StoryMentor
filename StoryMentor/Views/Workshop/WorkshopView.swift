import SwiftUI
import SwiftData

private enum WorkshopPane: String, CaseIterable {
    case discussion = "讨论", draft = "草案", proposal = "候选"
}

struct WorkshopView: View {
    let project: StoryProject
    let session: WorkshopSession
    @Binding var selectedID: UUID?
    let onAdd: (WorkshopArea) -> Void
    let openEpisodes: () -> Void
    let openEditor: () -> Void
    @Environment(\.modelContext) private var context
    @State private var pane: WorkshopPane = .discussion
    @State private var showingDetails = false
    @State private var showingSpec = false
    @State private var confirmingUnlock = false
    @State private var confirmingGlobalLock = false
    @State private var adopting = false
    private var current: WorkshopCard? { session.card(selectedID) }

    var body: some View {
        VStack(spacing: 0) {
            if let card = current {
                header(card)
                Divider().opacity(0.5)
                if card.area == .manuscript {
                    WorkshopPlotReviewBar(project: project, session: session, card: card,
                        text: pane == .proposal ? (card.proposal ?? card.draft) : card.draft)
                }
                switch pane {
                case .discussion:
                    WorkshopConversationView(project: project, session: session, card: card,
                        showProposal: { pane = .proposal })
                case .draft:
                    WorkshopDraftView(session: session, card: card, discuss: { pane = .discussion },
                        confirm: {
                            if WorkshopGlobalPolicy.isGlobal(area: card.area) { confirmingGlobalLock = true }
                            else { perform { try session.lock(card.id) } }
                        }, unlock: { confirmingUnlock = true },
                        adopt: { adopt(card) }, showDetails: { showingDetails = true }, adopting: adopting)
                case .proposal:
                    if let proposal = card.proposal {
                        WorkshopProposalView(proposal: proposal, currentDraft: card.draft, busy: session.busy,
                            apply: { perform { try session.applyProposal(card.id); pane = .draft } }, discuss: { pane = .discussion })
                    } else {
                        ContentUnavailableView("还没有候选", systemImage: "doc", description: Text("在讨论中，让 AI 整理你的选择。"))
                    }
                }
            } else {
                welcome
            }
            if !session.error.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    Text(session.error).textSelection(.enabled).font(.callout)
                    Spacer()
                    Button("重新载入") { perform { try session.reload() } }
                    Button { session.error = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain).accessibilityLabel("关闭提示")
                }.padding(16).background(.orange.opacity(0.06))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear { session.stopDiscussion() }
        .task {
            if current?.area == .manuscript, !(current?.draft ?? "").isEmpty { pane = .draft }
        }
        .onChange(of: current?.draft) { old, value in
            if current?.area == .manuscript, (old ?? "").isEmpty, !(value ?? "").isEmpty { pane = .draft }
        }
        .onChange(of: current?.proposal) { old, value in
            if old != value, value != nil, pane == .discussion { pane = .proposal }
        }
        .inspector(isPresented: $showingDetails) {
            if let card = current {
                WorkshopDetailsView(session: session, card: card, select: { selectedID = $0 }, sourceText: sourceText)
                    .inspectorColumnWidth(min: 260, ideal: 290, max: 340)
            }
        }
        .sheet(isPresented: $showingSpec) { WorkshopSpecSheet(session: session) }
        .confirmationDialog("解锁并编辑？", isPresented: $confirmingUnlock, titleVisibility: .visible) {
            Button("解锁编辑") { if let card = current { perform { try session.unlock(card.id) } } }
            Button("取消", role: .cancel) {}
        } message: { Text("保留历史版本，引用这项的内容会提示复核。") }
        .confirmationDialog("将这张卡片作为全局定案？", isPresented: $confirmingGlobalLock, titleVisibility: .visible) {
            Button("定案并锁定") { if let card = current { perform { try session.lock(card.id) } } }
            Button("继续打磨", role: .cancel) {}
        } message: {
            Text("确认后，本项目不能再解锁、替换或归档这张卡片。后续梗概、分集与正文都要遵守它。")
        }
    }

    private func header(_ card: WorkshopCard) -> some View {
        VStack(spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    if card.area == .manuscript {
                        Button("全部分集", systemImage: "chevron.left", action: openEpisodes).buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(card.area.title).font(.caption).foregroundStyle(.secondary)
                    if card.activeLockID == nil {
                        TextField("给这个元素起个名字", text: Binding(get: { session.card(card.id)?.title ?? "" }, set: { title in
                            perform { try session.edit(card.id, title: title) }
                        })).textFieldStyle(.plain).font(.system(size: 22, weight: .semibold)).accessibilityLabel("元素名称")
                            .disabled(session.busy)
                    } else { Text(card.title).font(.system(size: 22, weight: .semibold)).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if WorkshopGlobalPolicy.isFinalized(card) {
                    Label("全局定案", systemImage: "lock.shield").font(.caption).foregroundStyle(.secondary)
                } else { WorkshopStateLabel(state: WorkshopPolicy.state(of: card, in: session.document)) }
                Button { showingDetails.toggle() } label: { Image(systemName: "sidebar.right") }
                    .buttonStyle(.borderless).accessibilityLabel("关联与历史").help("关联与历史")
                Menu {
                    if card.area == .manuscript { Button("打开正文编辑器", action: openEditor) }
                    Button("项目规格") { showingSpec = true }
                    Divider()
                    Button("归档元素") { perform { try session.archive(card.id, archived: true); selectedID = nil } }
                        .disabled(card.activeLockID != nil || session.busy)
                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("元素操作")
            }
            HStack {
                Picker("工作区", selection: $pane) {
                    Text("讨论").tag(WorkshopPane.discussion)
                    Text("草案").tag(WorkshopPane.draft)
                    if card.proposal != nil { Text("候选 · 1").tag(WorkshopPane.proposal) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: card.proposal == nil ? 180 : 260)
                Spacer()
                if pane == .draft { Text("\(card.draft.count) 字").font(.caption).foregroundStyle(.tertiary) }
            }
            .padding(8)
            .studioGlassSurface(cornerRadius: 12)
            if WorkshopGlobalPolicy.isGlobal(area: card.area) {
                Text(WorkshopGlobalPolicy.isFinalized(card)
                    ? "这项是全剧的固定边界。可以讨论如何落实，不能再解锁或通过变更提案替换。"
                    : "全剧方向：建议先确定这一项。确认锁定后，本项目中不能再修改。")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(.horizontal, 36).padding(.top, 18).padding(.bottom, 12)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 28) {
            Image(systemName: "text.book.closed").font(.system(size: 38, weight: .ultraLight)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                Text("让一个想法，\n慢慢长成故事。").font(.system(size: 34, weight: .medium)).lineSpacing(7)
                Text("从你最想聊的地方开始。").font(.system(size: 16, weight: .regular)).foregroundStyle(.secondary)
            }
            GlassEffectContainer(spacing: 14) {
                HStack(spacing: 14) {
                    startButton("一个人物", icon: "person", area: .characters)
                    startButton("一段关系", icon: "person.2", area: .relationships)
                    startButton("一个悬念", icon: "eye", area: .information)
                }
            }
            WorkshopAddMenu(action: onAdd).controlSize(.large)
        }.frame(maxWidth: 600, alignment: .leading).padding(48).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func startButton(_ title: String, icon: String, area: WorkshopArea) -> some View {
        Button { onAdd(area) } label: {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: icon).font(.system(size: 22, weight: .light)).foregroundStyle(.secondary)
                Text(title).font(.system(size: 15, weight: .medium))
            }.frame(width: 112, alignment: .leading).padding(16)
        }.buttonStyle(.glass)
    }
    private func sourceText(_ ordinal: Int) -> String {
        guard let episode = project.episodes.first(where: { $0.ordinal == ordinal }) else { return "" }
        return episode.id == project.currentEpisode?.id ? project.screenplayText : episode.bodyText
    }
    private func adopt(_ card: WorkshopCard) {
        adopting = true
        Task { @MainActor in
            defer { adopting = false }
            do {
                try await WorkshopAIService.adopt(card.id, session: session, project: project, context: context)
                openEditor()
            } catch { session.error = error.localizedDescription }
        }
    }
    private func perform(_ operation: () throws -> Void) {
        do { try operation(); session.error = "" } catch { session.error = error.localizedDescription }
    }
}
