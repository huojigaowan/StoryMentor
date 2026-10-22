import Observation
import SwiftData
import SwiftUI

/// Requests that travel from the window's sidebar to the paper. The paper
/// decides how to honour them, so the formal editor keeps its identity.
@MainActor
@Observable
final class WritingNavigator {
    struct SceneRequest: Equatable {
        let index: Int
        let token = UUID()
    }

    private(set) var sceneRequest: SceneRequest?

    func jump(toScene index: Int) {
        sceneRequest = SceneRequest(index: index)
    }
}

/// Episodes and the current episode's scenes, as a native sidebar. The
/// episode list has its own scroll area and a height the author can drag, so a
/// long series never pushes the scenes out of sight. Navigation and episode
/// housekeeping only; nothing here asks the author to fill in or approve.
struct WritingSidebar: View {
    @Environment(\.interfaceTypography) private var typography
    @Bindable var project: StoryProject
    var projects: [StoryProject] = []
    var onSelectProject: ((StoryProject) -> Void)? = nil
    var onNewProject: (() -> Void)? = nil
    let onSelectEpisode: (StoryEpisode) -> Void
    let onNewEpisode: () -> Void
    let onRenameEpisode: (StoryEpisode) -> Void
    let onMoveEpisode: (StoryEpisode, Int) -> Void
    let onDeleteEpisodes: ([StoryEpisode]) -> Void

    @Environment(WritingNavigator.self) private var navigator
    @Environment(\.modelContext) private var modelContext
    @State private var scenes: [FountainSceneSnapshot] = []
    /// 当前这一集的工作区状态：作者的元素指定在这里。指定成场景标题的段落也算一场。
    @State private var workspace: ScreenplayWorkspaceState?
    @State private var parsedDocumentID: UUID?
    /// ⇧ and ⌘ extend this; a plain click leaves one episode and opens it.
    @State private var selectedIDs: Set<UUID> = []
    /// Each episode's length in the 作品框架's unit, for its ring.
    @State private var lengths: [UUID: Double] = [:]
    @AppStorage("storymentor.sidebar.episode-list-height") private var episodeListHeight = 260.0
    @State private var heightAtDragStart: Double?

    private static let rowHeight = 28.0
    private static let headerHeight = 34.0
    private static let minimumListHeight = 96.0
    private static let minimumScenesHeight = 140.0

    private var episodes: [StoryEpisode] {
        project.episodes.sorted { $0.ordinal < $1.ordinal }
    }

    private var frame: WorkFrame { WorkFrameStore.shared.frame(for: project.id) }

    var body: some View {
        VStack(spacing: 0) {
            if !projects.isEmpty {
                projectHeader
                Divider()
            }
            GeometryReader { geometry in
                let available = max(0, geometry.size.height - 9)
                let content = typography.pointSize(Self.headerHeight + Double(episodes.count) * Self.rowHeight) + 12
                let ceiling = max(Self.minimumListHeight, available - Self.minimumScenesHeight)
                let listHeight = min(content, min(ceiling, max(Self.minimumListHeight, episodeListHeight)))
                VStack(spacing: 0) {
                    episodeList
                        .frame(height: listHeight)
                    divider(ceiling: ceiling, shown: listHeight)
                    sceneList
                        .frame(maxHeight: .infinity)
                }
            }
        }
        .task(id: SceneOutlineKey(documentID: project.currentDocumentID, text: project.screenplayText,
                                  assignments: workspace?.documentElementAssignmentsData ?? Data())) {
            // Typing publishes the text several times a second. Re-read the
            // scenes once the author pauses; a new episode shows at once.
            if parsedDocumentID == project.currentDocumentID {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
            }
            let documentID = project.currentDocumentID
            if workspace?.projectID != documentID || workspace?.isDeleted == true {
                workspace = try? ProjectPersistenceStore.existingScreenplayState(documentID: documentID, in: modelContext)
            }
            let overrides = workspace.map {
                ScreenplayScenes.headingOverrides(assignments: $0.documentElementAssignments, styles: $0.elementStyles)
            } ?? []
            // Parsing a long episode takes a moment; typing must not wait for it.
            let text = project.screenplayText
            let parsed = await Task.detached(priority: .userInitiated) {
                FountainParser.scenes(in: text, overrides: overrides)
                    .filter { $0.hasHeading && !$0.heading.trimmingCharacters(in: .whitespaces).isEmpty }
            }.value
            guard !Task.isCancelled else { return }
            scenes = parsed
            parsedDocumentID = documentID
        }
        .task(id: EpisodeLengthKey(frame: frame, documentID: project.currentDocumentID, text: project.screenplayText,
                                   episodes: project.episodes.map(\.id))) {
            // Counted only against a target, and once the author pauses.
            guard self.frame.target != nil else {
                lengths = [:]
                return
            }
            if !lengths.isEmpty {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
            }
            let unit = self.frame.unit
            let texts = project.episodes.map { episode in
                (id: episode.id, text: episode.id == project.currentDocumentID ? project.screenplayText : episode.bodyText)
            }
            let counted = await Task.detached(priority: .utility) {
                Dictionary(texts.map { ($0.id, WorkFrame.measure($0.text, in: unit)) }, uniquingKeysWith: { first, _ in first })
            }.value
            guard !Task.isCancelled else { return }
            lengths = counted
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: onNewEpisode) {
                Label("新建一集", systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .help("新建一集")
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .accessibilityIdentifier("writing.sidebar")
    }

    private var projectHeader: some View {
        Menu {
            Section("剧本项目") {
                ForEach(projects) { item in
                    Button {
                        onSelectProject?(item)
                    } label: {
                        if item.id == project.id {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                    }
                }
            }
            if onNewProject != nil {
                Divider()
                Button("新建剧本…") {
                    onNewProject?()
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "film")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 13, weight: .medium))
                Text(project.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("切换或新建剧本项目")
    }

    private var episodeList: some View {
        ScrollViewReader { scroll in
            List(selection: $selectedIDs) {
                Section {
                    ForEach(episodes) { episode in
                        episodeRow(episode)
                            .tag(episode.id)
                            .id(episode.id)
                    }
                } header: {
                    HStack {
                        Label("分集", systemImage: "film.stack")
                            .labelStyle(.iconOnly)
                            .help("分集")
                        Spacer(minLength: 4)
                        if selectedIDs.count > 1 {
                            Label("\(selectedIDs.count)", systemImage: "checkmark.circle")
                                .help("已选 \(selectedIDs.count) 集")
                        } else {
                            Text("\(episodes.count)").monospacedDigit()
                                .help("共 \(episodes.count) 集")
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .contextMenu(forSelectionType: UUID.self) { ids in
                episodeMenu(for: ids)
            }
            .onDeleteCommand { requestDelete(selectedIDs) }
            .onChange(of: selectedIDs) { _, ids in
                // Only a single pick opens an episode; ⇧/⌘ picks are for batch actions.
                guard ids.count == 1, let id = ids.first, id != project.currentDocumentID,
                      let episode = project.episodes.first(where: { $0.id == id }) else { return }
                onSelectEpisode(episode)
            }
            .task(id: project.currentDocumentID) {
                if !selectedIDs.contains(project.currentDocumentID) || selectedIDs.count == 1 {
                    selectedIDs = [project.currentDocumentID]
                }
                await Task.yield()
                // No anchor: only scroll when the open episode is out of view.
                // Centering moved the row just clicked, so a quick ⇧-click
                // that followed landed on a different episode.
                scroll.scrollTo(project.currentDocumentID)
            }
            .onChange(of: project.episodes.map(\.id)) { _, ids in
                let known = Set(ids)
                let kept = selectedIDs.intersection(known)
                if kept != selectedIDs { selectedIDs = kept.isEmpty ? [project.currentDocumentID] : kept }
            }
        }
    }

    @ViewBuilder private func episodeMenu(for ids: Set<UUID>) -> some View {
        let picked = episodes.filter { ids.contains($0.id) }
        if picked.count == 1, let episode = picked.first {
            Button("重命名…") { onRenameEpisode(episode) }
            Button("上移") { onMoveEpisode(episode, episode.ordinal - 1) }
                .disabled(episode.ordinal <= 1)
            Button("下移") { onMoveEpisode(episode, episode.ordinal + 1) }
                .disabled(episode.ordinal >= (episodes.last?.ordinal ?? 1))
            Divider()
            Button("删除这一集…", role: .destructive) { onDeleteEpisodes(picked) }
        } else if picked.count > 1 {
            Button("删除这 \(picked.count) 集…", role: .destructive) { onDeleteEpisodes(picked) }
        }
    }

    private func requestDelete(_ ids: Set<UUID>) {
        let picked = episodes.filter { ids.contains($0.id) }
        guard !picked.isEmpty else { return }
        onDeleteEpisodes(picked)
    }

    /// Drag to give the episode list more or less room; the scenes keep the rest.
    private func divider(ceiling: Double, shown: Double) -> some View {
        Rectangle().fill(.clear).frame(height: 9)
            .overlay { Divider() }
            .overlay { Capsule().fill(.secondary.opacity(0.35)).frame(width: 28, height: 3) }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                if heightAtDragStart == nil { heightAtDragStart = shown }
                let proposed = (heightAtDragStart ?? shown) + value.translation.height
                episodeListHeight = min(ceiling, max(Self.minimumListHeight, proposed))
            }.onEnded { _ in heightAtDragStart = nil })
            .pointerStyle(.frameResize(position: .bottom))
            .help("上下拖动，调整分集列表的高度")
            .accessibilityLabel("调整分集列表高度")
    }

    private var sceneList: some View {
        List {
            Section {
                if scenes.isEmpty {
                    Image(systemName: "text.alignleft")
                        .interfaceFont(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("还没有场次")
                        .help("写下第一个场景标题后，这里会出现场次。")
                } else {
                    ForEach(scenes) { scene in
                        Button { navigator.jump(toScene: scene.index) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(scene.index + 1)")
                                    .interfaceFont(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(minWidth: 18, alignment: .trailing)
                                Text(FountainParser.displaySceneHeading(scene.heading))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(scene.summary.isEmpty ? scene.heading : scene.summary)
                    }
                }
            } header: {
                Label("这一集的场次", systemImage: "list.bullet")
                    .labelStyle(.iconOnly)
                    .help("这一集的场次")
            }
        }
        .listStyle(.sidebar)
    }

    private func episodeRow(_ episode: StoryEpisode) -> some View {
        let title = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let isEmpty = (episode.id == project.currentDocumentID ? project.screenplayText : episode.bodyText)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let progress = lengths[episode.id].flatMap { ScreenplayFlow.progress(of: $0, frame: frame) }
        return HStack(spacing: 8) {
            Text("\(episode.ordinal)")
                .interfaceFont(.callout.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .frame(minWidth: 20, alignment: .trailing)
            Text(title.isEmpty ? "第\(episode.ordinal)集" : title)
                .lineLimit(1)
            Spacer(minLength: 4)
            if episode.id == project.currentDocumentID, selectedIDs.count > 1 {
                Image(systemName: "pencil").interfaceFont(.caption2).foregroundStyle(.secondary)
                    .help("正在编辑这一集")
            }
            if isEmpty {
                Image(systemName: "doc").interfaceFont(.caption2).foregroundStyle(.tertiary)
                    .help("空白")
            } else if let progress {
                if progress >= 1 {
                    Image(systemName: "checkmark.circle.fill").interfaceFont(.caption2).foregroundStyle(.green)
                        .help("写够了：\(frame.lengthLabel ?? "")")
                } else {
                    ScreenplayProgressRing(progress: progress, size: 10)
                        .help("写到目标篇幅的 \(Int((progress * 100).rounded(.down)))%")
                }
            }
        }
        .accessibilityLabel("第\(episode.ordinal)集 \(title)\(isEmpty ? "，空白" : progress.map { $0 >= 1 ? "，写够了" : "" } ?? "")")
    }
}

private struct EpisodeLengthKey: Equatable {
    let frame: WorkFrame
    let documentID: UUID
    let text: String
    let episodes: [UUID]
}

private struct SceneOutlineKey: Equatable {
    let documentID: UUID
    let text: String
    let assignments: Data
}
