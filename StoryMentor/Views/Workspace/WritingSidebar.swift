import Observation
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
    @Bindable var project: StoryProject
    let onSelectEpisode: (StoryEpisode) -> Void
    let onNewEpisode: () -> Void
    let onRenameEpisode: (StoryEpisode) -> Void
    let onMoveEpisode: (StoryEpisode, Int) -> Void
    let onDeleteEpisodes: ([StoryEpisode]) -> Void

    @Environment(WritingNavigator.self) private var navigator
    @State private var scenes: [FountainSceneSnapshot] = []
    @State private var parsedDocumentID: UUID?
    /// ⇧ and ⌘ extend this; a plain click leaves one episode and opens it.
    @State private var selectedIDs: Set<UUID> = []
    @AppStorage("storymentor.sidebar.episode-list-height") private var episodeListHeight = 260.0
    @State private var heightAtDragStart: Double?

    private static let rowHeight = 28.0
    private static let headerHeight = 34.0
    private static let minimumListHeight = 96.0
    private static let minimumScenesHeight = 140.0

    private var episodes: [StoryEpisode] {
        project.episodes.sorted { $0.ordinal < $1.ordinal }
    }

    var body: some View {
        GeometryReader { geometry in
            let available = max(0, geometry.size.height - 9)
            let content = Self.headerHeight + Double(episodes.count) * Self.rowHeight + 12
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
        .task(id: SceneOutlineKey(documentID: project.currentDocumentID, text: project.screenplayText)) {
            // Typing publishes the text several times a second. Re-read the
            // scenes once the author pauses; a new episode shows at once.
            if parsedDocumentID == project.currentDocumentID {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
            }
            // Parsing a long episode takes a moment; typing must not wait for it.
            let text = project.screenplayText
            let documentID = project.currentDocumentID
            let parsed = await Task.detached(priority: .userInitiated) {
                FountainParser.scenes(in: text)
                    .filter { $0.hasHeading && !$0.heading.trimmingCharacters(in: .whitespaces).isEmpty }
            }.value
            guard !Task.isCancelled else { return }
            scenes = parsed
            parsedDocumentID = documentID
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: onNewEpisode) {
                Label("新建一集", systemImage: "plus")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .accessibilityIdentifier("writing.sidebar")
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
                        Text("分集")
                        Spacer(minLength: 4)
                        if selectedIDs.count > 1 {
                            Text("已选 \(selectedIDs.count) 集").monospacedDigit()
                        } else {
                            Text("\(episodes.count) 集").monospacedDigit()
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
            Section("这一集的场次") {
                if scenes.isEmpty {
                    Text("写下第一个场景标题后，这里会出现场次。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(scenes) { scene in
                        Button { navigator.jump(toScene: scene.index) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(scene.index + 1)")
                                    .font(.caption.monospacedDigit())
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
            }
        }
        .listStyle(.sidebar)
    }

    private func episodeRow(_ episode: StoryEpisode) -> some View {
        let title = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let isEmpty = (episode.id == project.currentDocumentID ? project.screenplayText : episode.bodyText)
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            Text("\(episode.ordinal)")
                .font(.callout.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .frame(minWidth: 20, alignment: .trailing)
            Text(title.isEmpty ? "第\(episode.ordinal)集" : title)
                .lineLimit(1)
            Spacer(minLength: 4)
            if episode.id == project.currentDocumentID, selectedIDs.count > 1 {
                Image(systemName: "pencil").font(.caption2).foregroundStyle(.secondary)
                    .help("正在编辑这一集")
            }
            if isEmpty {
                Text("空白").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .accessibilityLabel("第\(episode.ordinal)集 \(title)\(isEmpty ? "，空白" : "")")
    }
}

private struct SceneOutlineKey: Equatable {
    let documentID: UUID
    let text: String
}
