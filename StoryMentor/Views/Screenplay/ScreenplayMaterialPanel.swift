import AppKit
import SwiftUI

/// Beside the 节拍板: the older 资料 card the author opened, as a sheet of
/// paper with its history; 看一眼, 换个分法 or 用旧的词. Beside the 正文 it
/// shows 看一眼 only. 正文整理 and 推回 are no longer opened from anywhere;
/// their panels stay for their records until a later clean-up.
struct ScreenplayMaterialPanel: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        switch controller.materialPanel {
        case .entry(let id)?:
            if let beat = controller.material(id) {
                ScreenplayPlanningDetail(controller: controller, beat: beat,
                                         close: { controller.closeMaterialPanel() })
                    .id(beat.id)
            } else {
                // Deleted, or turned back into a plain card, while it was open.
                Color.clear.onAppear { controller.materialPanel = nil }
            }
        case .digest?:
            ScreenplayDigestInbox(controller: controller)
        case .pushback(let target)?:
            ScreenplayPushbackPanel(controller: controller, target: target)
                .id(target)
        case .wornWords?:
            Color.clear.onAppear { controller.materialPanel = nil }
        case .glance?:
            ScreenplayGlancePanel(controller: controller)
        case .regroup?:
            ScreenplayRegroupPanel(controller: controller)
        case .ideas?:
            Color.clear.onAppear { controller.materialPanel = nil }
        case .themeDesign?:
            ScreenplayThemeDesignPanel(controller: controller)
        case nil:
            EmptyView()
        }
    }
}

/// What 正文整理 found that 资料 does not have yet, and the 正文 lines that
/// contradict 资料. Picking one shows it in full; making one an entry puts
/// a new card on the board and opens it here.
private struct ScreenplayDigestInbox: View {
    let controller: ScreenplayPlanningController

    private var picked: UUID? {
        get { controller.selectedDigestID }
        nonmutating set { controller.selectedDigestID = newValue }
    }

    var body: some View {
        let found = controller.digestResolution()
        let new = StoryMaterialGroup.digestGroups.flatMap { found.newByGroup[$0] ?? [] }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if picked != nil {
                    Button { picked = nil } label: { Label("整理结果", systemImage: "chevron.left") }
                        .buttonStyle(.borderless)
                } else {
                    Label("正文整理", systemImage: "text.badge.plus").interfaceFont(.headline)
                }
                Spacer(minLength: 8)
                Button { controller.closeMaterialPanel() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("收起")
                    .accessibilityLabel("收起正文整理")
            }
            .padding(.horizontal, 14).interfaceMinHeight(40)
            Divider()
            if let id = picked, let cluster = found.cluster(id: id) {
                StoryDigestClusterDetail(cluster: cluster,
                    create: { controller.createEntry(from: cluster) },
                    dismiss: { controller.dismissDigest(cluster.id) })
                    .id(cluster.id)
            } else if let id = picked, let conflict = found.conflicts.first(where: { $0.id == id }) {
                StoryDigestConflictDetail(entry: conflict,
                    dismiss: { controller.dismissDigest(conflict.id) },
                    showMaterial: { id in
                        guard controller.material(id) != nil else { return }
                        controller.select(id)
                        controller.revealBeatID = id
                        controller.openMaterial(id)
                    })
                    .id(conflict.id)
            } else if new.isEmpty && found.conflicts.isEmpty {
                ContentUnavailableView {
                    Label("没有待处理的整理结果", systemImage: "checkmark.circle")
                } description: {
                    Text("正文整理找到的新人物和新内容会列在这里；已有资料的新信息直接显示在那张卡片上，打开卡片就能整合。")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !found.conflicts.isEmpty {
                        Section {
                            ForEach(found.conflicts) { entry in
                                row(StoryDigestRow(title: entry.title, detail: entry.episodeLabel,
                                                   isConflict: true, isStale: entry.isStale), id: entry.id)
                            }
                        } header: {
                            Label("与资料不一致", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.red)
                                .help("正文整理发现的冲突：正文里逐字出现的句子，与某条资料矛盾。由你决定改正文、改资料，或忽略。")
                        }
                    }
                    ForEach(StoryMaterialGroup.digestGroups) { group in
                        if let clusters = found.newByGroup[group], !clusters.isEmpty {
                            Section {
                                ForEach(clusters) { cluster in
                                    row(StoryDigestRow(title: cluster.title, detail: cluster.episodeLabels,
                                                       isStale: cluster.isStale), id: cluster.id)
                                }
                            } header: {
                                Label("资料里还没有的\(group.title)", systemImage: group.icon)
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
        }
        .accessibilityIdentifier("screenplay.digest-inbox")
    }

    private func row(_ content: StoryDigestRow, id: UUID) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture {
                guard controller.flushTextEdits() else { return }
                // Delete now ignores this suggestion, not a card on the board.
                controller.claimKeyboard()
                controller.focusTitleBeatID = nil
                picked = id
            }
            .contextMenu {
                Button("忽略这条整理建议", role: .destructive) { controller.dismissDigest(id) }
            }
    }
}
