import AppKit
import SwiftUI

/// The 资料 page: what the story has settled, by group, read on every 试一笔.
/// Beat-board ideas are not here; they have the 节拍板 page.
struct ScreenplayMaterialShelf: View {
    let controller: ScreenplayPlanningController
    var packed = false
    @State private var search = ""
    @Environment(AISettingsStore.self) private var aiSettings

    private var project: StoryProject { controller.session.project }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Menu("添加") {
                    ScreenplayBeatTemplateItems(action: { controller.addTemplate($0) })
                }
                .menuStyle(.borderlessButton).fixedSize().font(.caption)
                TextField("搜索资料", text: $search).textFieldStyle(.roundedBorder)
                    .frame(minWidth: 72, maxWidth: 200).accessibilityLabel("搜索资料全文")
                Spacer(minLength: 4)
                StoryDigestMenu(coordinator: controller.digests, projectID: project.id,
                                canRunNow: !project.screenplayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                runNow: { controller.runDigestNow(settings: aiSettings) })
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12).frame(height: 40)
            Divider()
            ScreenplayPlanningDirectory(controller: controller, search: $search, prefersCompact: packed)
        }
        .focusedValue(\.screenplayBoardController, controller.activeTextBeatID == nil ? controller : nil)
        .accessibilityIdentifier("screenplay.material-shelf")
    }
}

/// The 资料 as a list: one short row per entry, one entry at a time beside it.
struct ScreenplayPlanningDirectory: View {
    let controller: ScreenplayPlanningController
    @Binding var search: String
    var prefersCompact = false
    /// The groups the author folded. Stored this way round so a group added
    /// in a later version (故事类型) opens expanded.
    @SceneStorage("screenplay.planning.directory.collapsed-groups")
    private var collapsedGroupsRaw = ""
    @State private var searchCollapsedGroups = Set<StoryMaterialGroup>()
    @State private var showsDetail = false

    /// Kept on the controller so Delete, handled above this view, can see it.
    private var selectedDigestID: UUID? {
        get { controller.selectedDigestID }
        nonmutating set { controller.selectedDigestID = newValue }
    }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var sections: [ScreenplayPlanningDirectorySection] {
        ScreenplayPlanningDirectoryPolicy.sections(
            beats: controller.plan.beats, document: controller.workshop?.document, search: search)
    }
    /// A board idea selected on the 节拍板 is not 资料 and does not open here.
    private var selectedBeat: ScreenplayBeat? {
        controller.plan.beats.first { $0.id == controller.selectedBeatID && $0.templateArea != nil }
    }
    private var project: StoryProject { controller.session.project }
    private var resolution: StoryDigestResolution { controller.digestResolution(search: search) }
    private var hasSelection: Bool {
        guard let id = selectedDigestID else { return selectedBeat != nil }
        let found = resolution
        return found.cluster(id: id) != nil || found.conflicts.contains { $0.id == id }
    }
    /// Groups with 资料 or with things 正文整理 found that the 资料 lacks, in the five-group order.
    private func groupedRows(_ found: StoryDigestResolution)
        -> [(group: StoryMaterialGroup, beats: [ScreenplayBeat], new: [StoryDigestCluster])] {
        let beats = Dictionary(uniqueKeysWithValues: sections.map { ($0.group, $0.beats) })
        return StoryMaterialGroup.allCases.compactMap { group in
            let rows = (group, beats[group] ?? [], found.newByGroup[group] ?? [])
            return rows.1.isEmpty && rows.2.isEmpty ? nil : rows
        }
    }
    private var expandedGroups: Set<StoryMaterialGroup> {
        let collapsed = Set(collapsedGroupsRaw.split(separator: ",").compactMap { StoryMaterialGroup(rawValue: String($0)) })
        return Set(StoryMaterialGroup.allCases).subtracting(collapsed)
    }
    /// ⇧ and ⌘ pick several; anything else is the single pick that opens an entry.
    private var selection: Binding<Set<UUID>> {
        Binding(get: {
            if !controller.pickedMaterialIDs.isEmpty { return controller.pickedMaterialIDs }
            return (controller.selectedBeatID ?? selectedDigestID).map { [$0] } ?? []
        }, set: { ids in
            if Self.pickingSeveral {
                if controller.pickMaterials(ids) { showsDetail = false }
                return
            }
            guard let id = ids.first, ids.count == 1 else { return }
            if controller.plan.beats.contains(where: { $0.id == id }) { select(id) }
            else { selectDigest(id) }
        })
    }

    /// The row click or arrow key that is changing the pick carries ⇧ or ⌘.
    private static var pickingSeveral: Bool {
        !NSEvent.modifierFlags.intersection([.shift, .command]).isEmpty
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = prefersCompact || geometry.size.width < 680
            HStack(spacing: 0) {
                if !compact || !showsDetail || !hasSelection {
                    directory
                        .frame(width: compact ? nil : min(340, max(240, geometry.size.width * 0.34)))
                        .frame(maxWidth: compact ? .infinity : nil, maxHeight: .infinity)
                }
                if !compact { Divider() }
                if !compact || (showsDetail && hasSelection) {
                    detail(compact: compact)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if let id = controller.selectedBeatID { reveal(id) }
        }
        .onChange(of: controller.revealBeatID) { _, id in
            if let id { reveal(id) }
        }
        .onChange(of: controller.selectedBeatID) { _, id in
            if let id {
                selectedDigestID = nil
                reveal(id)
            }
        }
        .task(id: project.id) {
            if let store = try? LockedBundleStore.project(project.id) { controller.digests.load(projectID: project.id, store: store) }
        }
        .onChange(of: search) { _, _ in
            searchCollapsedGroups = []
            // What a search hides is no longer picked either.
            controller.unpickMaterials(controller.pickedMaterialIDs)
            if !query.isEmpty { showsDetail = false }
            // A suggestion the search hides is no longer picked; Delete must not reach it.
            if selectedDigestID != nil, !hasSelection { selectedDigestID = nil }
        }
        .accessibilityIdentifier("screenplay.planning-directory")
    }

    private var directory: some View {
        let found = resolution
        let rows = groupedRows(found)
        return VStack(alignment: .leading, spacing: 0) {
            if !query.isEmpty {
                Text("搜索结果 · \(sections.reduce(0) { $0 + $1.beats.count }) 条")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.top, 10)
            }
            if rows.isEmpty && found.conflicts.isEmpty {
                ContentUnavailableView {
                    Label(query.isEmpty ? "从这里开始设计你的故事" : "没有找到资料",
                          systemImage: query.isEmpty ? "books.vertical" : "magnifyingglass")
                } description: {
                    Text(query.isEmpty ? "从上方“添加”选一类资料，比如故事前提、世界或人物，再用试一笔起稿。正文写起来以后，正文整理也会把人物和设定送到这里。"
                                       : "搜索包含资料的完整正文，试试其他关键词。")
                } actions: {
                    if !query.isEmpty { Button("清除搜索") { search = "" } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                directoryList(found, rows: rows)
            }
        }
    }

    private func directoryList(_ found: StoryDigestResolution,
                               rows: [(group: StoryMaterialGroup, beats: [ScreenplayBeat], new: [StoryDigestCluster])]) -> some View {
        ScrollViewReader { scroll in
            List(selection: selection) {
                if !found.conflicts.isEmpty {
                    Section {
                        ForEach(found.conflicts) { entry in
                            StoryDigestRow(title: entry.title, detail: entry.episodeLabel, isConflict: true, isStale: entry.isStale)
                                .tag(entry.id)
                                .id(entry.id)
                                .onTapGesture { if !Self.pickingSeveral { selectDigest(entry.id) } }
                        }
                    } header: {
                        Label("与资料不一致", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .help("正文整理发现的冲突：正文里逐字出现的句子，与某条资料矛盾。由你决定改正文、改资料，或忽略。")
                    }
                }
                ForEach(rows, id: \.group) { section in
                    DisclosureGroup(isExpanded: expansion(for: section.group)) {
                        ForEach(section.beats) { beat in
                            directoryRow(beat, news: found.notesByEntry[beat.id]?.count ?? 0)
                                .tag(beat.id)
                                .id(beat.id)
                                .onTapGesture { if !Self.pickingSeveral { select(beat.id) } }
                        }
                        // Things 正文整理 found that the 资料 does not have yet.
                        ForEach(section.new) { cluster in
                            StoryDigestRow(title: cluster.title, detail: cluster.episodeLabels, isStale: cluster.isStale)
                                .tag(cluster.id)
                                .id(cluster.id)
                                .onTapGesture { if !Self.pickingSeveral { selectDigest(cluster.id) } }
                        }
                    } label: {
                        HStack {
                            Label(section.group.title, systemImage: section.group.icon).fontWeight(.medium)
                            Spacer(minLength: 8)
                            if !section.new.isEmpty {
                                Label("\(section.new.count)", systemImage: "sparkles")
                                    .labelStyle(.titleAndIcon)
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    .help("正文整理找到、资料里还没有的内容")
                            }
                            Text("\(section.beats.count)")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .help(section.group.explanation)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .contextMenu(forSelectionType: UUID.self) { ids in
                materialMenu(for: ids)
            }
            .task(id: controller.selectedBeatID) {
                guard let id = controller.selectedBeatID else { return }
                await Task.yield()
                scroll.scrollTo(id, anchor: .center)
            }
        }
    }

    /// Right-click: on a row outside the picks it is that row; on one of
    /// several picked it is all of them.
    @ViewBuilder private func materialMenu(for ids: Set<UUID>) -> some View {
        let entries = controller.plan.beats.filter { ids.contains($0.id) && $0.templateArea != nil }
        let suggestions = ids.subtracting(entries.map(\.id))
        let total = entries.count + suggestions.count
        if total == 1, let beat = entries.first {
            Button("复制资料") { controller.duplicate(beat) }
            Divider()
            Button("删除资料", role: .destructive) { deleteWithBeep(ids) }
                .disabled(controller.isReadOnly(beat))
        } else if total == 1 {
            Button("忽略这条整理建议", role: .destructive) { deleteWithBeep(ids) }
        } else if total > 1 {
            Button("删除这 \(total) 条资料", role: .destructive) { deleteWithBeep(ids) }
                .disabled(suggestions.isEmpty && entries.allSatisfy { controller.isReadOnly($0) })
        }
    }

    private func deleteWithBeep(_ ids: Set<UUID>) {
        switch controller.deleteMaterials(ids) {
        case .locked, .partlyLocked: NSSound.beep()
        case .deleted, .nothing: break
        }
    }

    private func directoryRow(_ beat: ScreenplayBeat, news: Int) -> some View {
        let preview = ScreenplayPlanningDirectoryPolicy.preview(beat.body)
        return HStack(spacing: 9) {
            Image(systemName: beat.templateArea?.icon ?? "doc.text")
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 3) {
                Text(beat.title.isEmpty ? "未命名资料" : beat.title).lineLimit(1)
                Text(preview.isEmpty ? "暂无内容" : preview)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if news > 0 {
                Label("\(news)", systemImage: "sparkles")
                    .labelStyle(.titleAndIcon)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tint)
                    .help("正文整理有 \(news) 条新信息，打开这条资料可以整合进去")
                    .accessibilityLabel("\(news) 条新信息")
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func detail(compact: Bool) -> some View {
        let found = resolution
        if controller.pickedMaterialIDs.count > 1 {
            let picked = controller.pickedMaterialIDs
            ContentUnavailableView {
                Label("已选 \(picked.count) 条", systemImage: "checklist")
            } description: {
                Text("按 Delete 或右键可以一起删除（⌘Z 找回）。单击其中一条，回到一次看一条。")
            } actions: {
                Button("删除这 \(picked.count) 条", role: .destructive) { deleteWithBeep(picked) }
            }
        } else if let id = selectedDigestID, selectedBeat == nil, let cluster = found.cluster(id: id) {
            StoryDigestClusterDetail(cluster: cluster,
                create: { controller.createEntry(from: cluster) },
                dismiss: {
                    controller.dismissDigest(cluster.id)
                    selectedDigestID = nil
                })
                .id(cluster.id)
        } else if let id = selectedDigestID, selectedBeat == nil, let conflict = found.conflicts.first(where: { $0.id == id }) {
            StoryDigestConflictDetail(entry: conflict,
                dismiss: {
                    controller.dismissDigest(conflict.id)
                    selectedDigestID = nil
                },
                showMaterial: { id in
                    if controller.plan.beats.contains(where: { $0.id == id }) { select(id) }
                })
                .id(conflict.id)
        } else if let beat = selectedBeat {
            ScreenplayPlanningDetail(controller: controller, beat: beat,
                backToDirectory: compact ? { showsDetail = false } : nil,
                shortcutsNeedFocus: prefersCompact)
                .id(beat.id)
        } else {
            ContentUnavailableView {
                Label("选择一条资料", systemImage: "doc.text.magnifyingglass")
            } description: {
                Text("每条资料都可以直接写，也可以用底部的试一笔请 AI 起稿或修改；每次留下都会记成一个版本。选中后按 Delete 键可以删除（⌘Z 找回）；按住 ⇧ 或 ⌘ 单击可以多选，一起删除。")
            }
        }
    }

    private func expansion(for group: StoryMaterialGroup) -> Binding<Bool> {
        Binding(get: {
            query.isEmpty ? expandedGroups.contains(group) : !searchCollapsedGroups.contains(group)
        }, set: { expanded in
            // A folded group's rows are out of sight; they must not stay picked.
            if !expanded, !controller.pickedMaterialIDs.isEmpty {
                let hidden = (sections.first { $0.group == group }?.beats.map(\.id) ?? [])
                    + (resolution.newByGroup[group] ?? []).map(\.id)
                controller.unpickMaterials(Set(hidden))
            }
            if query.isEmpty {
                var next = expandedGroups
                if expanded { next.insert(group) } else { next.remove(group) }
                storeExpanded(next)
            } else if expanded {
                searchCollapsedGroups.remove(group)
            } else {
                searchCollapsedGroups.insert(group)
            }
        })
    }

    private func storeExpanded(_ groups: Set<StoryMaterialGroup>) {
        collapsedGroupsRaw = StoryMaterialGroup.allCases.filter { !groups.contains($0) }.map(\.rawValue).joined(separator: ",")
    }

    private func selectDigest(_ id: UUID) {
        guard controller.flushTextEdits() else { return }
        // Delete and ⌘Z now belong to this list, not to the paper beside it.
        controller.claimKeyboard()
        controller.focusTitleBeatID = nil
        selectedDigestID = id
        showsDetail = true
    }

    @discardableResult private func select(_ id: UUID) -> Bool {
        guard controller.flushTextEdits() else { return false }
        selectedDigestID = nil
        controller.focusTitleBeatID = nil
        controller.select(id)
        showsDetail = true
        return true
    }

    private func reveal(_ id: UUID) {
        guard let beat = controller.plan.beats.first(where: { $0.id == id }) else { return }
        if !query.isEmpty, !sections.contains(where: { $0.beats.contains(where: { $0.id == id }) }) {
            search = ""
        }
        let group = ScreenplayPlanningDirectoryPolicy.group(of: beat)
        var next = expandedGroups
        next.insert(group)
        storeExpanded(next)
        searchCollapsedGroups.remove(group)
        showsDetail = true
    }
}
