import Combine
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

private enum StudioSection: String {
    case writing, workshop
}

/// The screenplay is the default workspace; planning tools remain available.
struct WorkspaceView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AISettingsStore.self) private var settings
    @Query(sort: \StoryProject.updatedAt, order: .reverse)
    private var projects: [StoryProject]

    @AppStorage("storymentor.active-screenplay-id")
    private var storedProjectID = ""
    @State private var selectedProjectID: UUID?
    @State private var showingPersistenceError = false
    @State private var persistenceError = ""
    @State private var showingEpisodeRename = false
    @State private var episodeRenameDraft = ""
    @State private var pendingDeleteProject: StoryProject?
    @State private var pendingDeleteEpisodeIDs: [UUID] = []
    @State private var showingRecoveredCleanup = false
    @State private var didRepairLegacyProjects = false
    @State private var showingNewProject = false
    @State private var section: StudioSection = .writing
    @AppStorage("storymentor.planning.mode") private var planningModeRaw = ScreenplayPlanningMode.script.rawValue
    @AppStorage("storymentor.workspace.focused-writing-layout-version") private var writingLayoutVersion = 0
    @State private var workshopCardID: UUID?
    @State private var workshopSession: WorkshopSession?
    @State private var newProjectTitle = ""
    @State private var episodeSplitToast = ""
    @State private var showingEpisodeSplitToast = false
    @State private var episodeSplitToastToken = UUID()
    @State private var importingScript = false
    @State private var showingScriptAnalysis = false
    @State private var processingImport = false
    /// A failed import says why in an alert. Nothing is pinned above the page:
    /// a line there pushed every page down under the toolbar's blur.
    @State private var importProblem: String?
    /// A file read and parsed, waiting for the author to say where it goes.
    @State private var pendingImport: PendingImport?
    // Keep unsent starting ideas above the document identity boundary. Switching
    // episodes or projects in this window must not empty the author's input.
    @State private var writingSeeds: [UUID: String] = [:]
    @State private var navigator = WritingNavigator()
    @AppStorage("storymentor.workspace.shows-sidebar") private var showsSidebar = true

    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { showsSidebar ? .all : .detailOnly },
                set: { showsSidebar = $0 != .detailOnly })
    }

    @ViewBuilder private var sidebar: some View {
        if let project = selectedProject, section == .writing {
            WritingSidebar(project: project,
                onSelectEpisode: { activateEpisode($0, in: project) },
                onNewEpisode: { createEpisode(in: project) },
                onRenameEpisode: { episode in
                    if episode.id != project.currentDocumentID { activateEpisode(episode, in: project) }
                    episodeRenameDraft = episode.title
                    showingEpisodeRename = true
                },
                onMoveEpisode: { episode, ordinal in
                    moveEpisode(episode, to: ordinal, in: project)
                },
                onDeleteEpisodes: { requestDeleteEpisodes($0) })
        } else {
            ContentUnavailableView("没有打开的故事", systemImage: "folder")
        }
    }

    private var workspaceShell: some View {
        Group {
            if let project = selectedProject {
                workspaceContent(project)
                    .id("\(project.id)-\(section.rawValue)-\(section == .workshop ? (workshopCardID?.uuidString ?? "start") : "document")")
            } else {
                ContentUnavailableView("从一个故事开始", systemImage: "square.and.pencil",
                    description: Text("新建故事，从任意一个想法与 AI 开始。"))
            }
        }
        .frame(minWidth: 720, minHeight: 650)
        .navigationTitle(selectedProject?.title ?? ProductIdentity.displayName)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("工作区", selection: workspaceDestination) {
                    ForEach(ScreenplayPlanningMode.allCases) { mode in
                        Text(mode.displayTitle).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .controlSize(.regular)
                .frame(width: 290)
                .help("正文写作、按需查阅资料、在节拍板与大纲上规划，或并排参考")
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItemGroup(placement: .primaryAction) {
                if workshopSession?.generatingEpisodes == true {
                    Button { workshopSession?.stop() } label: { Image(systemName: "stop.fill") }
                        .accessibilityLabel("停止分集生成")
                        .help(workshopSession?.status ?? "停止分集生成")
                }
            }
        }
        .task {
            // Apply the requested quieter layout once, including installations
            // that saved the former card wall. Later layout choices stay saved.
            if writingLayoutVersion < 1 {
                planningModeRaw = ScreenplayPlanningMode.script.rawValue
                writingLayoutVersion = 1
            }
            activateInitialProject()
            repairLegacyDataIfNeeded()
        }
        .task(id: selectedProject?.id) { loadWorkshop() }
        .onReceive(NotificationCenter.default.publisher(for: .storyMentorImportScript)) { _ in importingScript = true }
        .onReceive(NotificationCenter.default.publisher(for: .storyMentorScriptAnalysis)) { _ in
            if workshopSession != nil, !processingImport { showingScriptAnalysis = true }
        }
        .fileImporter(isPresented: $importingScript, allowedContentTypes: ScriptIntake.contentTypes, allowsMultipleSelection: false) { result in
            readImport(result)
        }
        .confirmationDialog(pendingImport.map { "导入「\($0.fileName)」" } ?? "导入",
                            isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } }),
                            titleVisibility: .visible, presenting: pendingImport) { pending in
            if !pending.plan.entries.isEmpty {
                Button("读进资料，正文留空") { performImport(pending, fillingEmptyText: false) }
                    .keyboardShortcut(.defaultAction)
            }
            if pending.textIsEmpty {
                Button(pending.plan.entries.isEmpty ? "把原文放进正文" : "读进资料，原文也放进正文") {
                    performImport(pending, fillingEmptyText: true)
                }
            }
            Button("取消", role: .cancel) { pendingImport = nil }
        } message: { pending in
            Text(pending.message)
        }
        .sheet(isPresented: $showingScriptAnalysis) {
            if let session = workshopSession {
                WorkshopScriptAnalysisSheet(session: session) {
                    showingScriptAnalysis = false
                    planningModeRaw = ScreenplayPlanningMode.board.rawValue
                    section = .writing
                }
            }
        }
        .onChange(of: projects.map(\.id)) { _, _ in activateInitialProject() }
        .sheet(isPresented: $showingNewProject) {
            NewProjectSheet(defaultTitle: newProjectTitle) { request in
                // Conventional pagination and no saved episode plan: nothing
                // short-drama shaped is preset before the author asks for it.
                createProject(title: request.title, format: .standard) != nil
            }.id(newProjectTitle)
        }
    }

    private var workspaceDestination: Binding<String> {
        Binding(get: { planningModeRaw }, set: { value in
            if let project = selectedProject { ScreenplayEditorSync.flush(projectID: project.id) }
            workshopSession?.stopDiscussion()
            planningModeRaw = value
            section = .writing
        })
    }

    private func addWorkshopCard(_ area: WorkshopArea) {
        guard let session = workshopSession, let project = selectedProject else { return }
        do {
            let cards = session.document.cards(in: area)
            let ordinal = (area == .outline || area == .manuscript)
                ? ((1...session.document.spec.episodeCount).first { n in !cards.contains { $0.episodeOrdinal == n } } ?? 1)
                : min(project.currentEpisode?.ordinal ?? 1, session.document.spec.episodeCount)
            let episode = project.episodes.first { $0.ordinal == ordinal }
            ScreenplayEditorSync.flush(projectID: project.id)
            if area == .manuscript {
                planningModeRaw = ScreenplayPlanningMode.script.rawValue
                section = .writing
                return
            }
            let source = episode?.id == project.currentEpisode?.id ? project.screenplayText : (episode?.bodyText ?? "")
            workshopCardID = try session.add(area, ordinal: ordinal, sourceText: source)
            planningModeRaw = ScreenplayPlanningMode.board.rawValue
            section = .writing
            session.error = ""
        } catch { session.error = error.localizedDescription }
    }

    @ViewBuilder private func workspaceContent(_ project: StoryProject) -> some View {
        if section == .writing {
            composeWorkspace(project).id("\(project.currentDocumentID)-\(project.projectFormat.rawValue)")
        } else if let session = workshopSession, session.document.projectID == project.id {
            WorkshopView(project: project, session: session, selectedID: $workshopCardID, onAdd: addWorkshopCard,
                openEpisodes: { section = .writing }) { section = .writing }
        } else {
            VStack(spacing: 12) {
                Text("正在打开共创工作区…").foregroundStyle(.secondary)
                Button("重新载入") { loadWorkshop() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func loadWorkshop() {
        guard let project = selectedProject else { return }
        if workshopSession?.document.projectID == project.id { return }
        workshopSession?.stop()
        do {
            workshopSession = try WorkshopSessionRegistry.session(projectID: project.id, store: .project(project.id))
            workshopCardID = nil
        }
        catch { workshopSession = nil; presentPersistenceError(error) }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: sidebarVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 236, max: 340)
        } detail: {
            workspaceShell
        }
        .environment(navigator)
        .overlay(alignment: .bottom) { episodeSplitToastOverlay }
        .alert("无法保存更改", isPresented: $showingPersistenceError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(persistenceError)
        }
        .alert("无法导入", isPresented: Binding(
            get: { importProblem != nil },
            set: { if !$0 { importProblem = nil } }
        )) {
            Button("好", role: .cancel) { importProblem = nil }
        } message: {
            Text(importProblem ?? "")
        }
        .alert("重命名分集", isPresented: $showingEpisodeRename) {
            TextField("分集名称", text: $episodeRenameDraft)
            Button("取消", role: .cancel) {}
            Button("好") {
                guard let project = selectedProject, let episode = project.currentEpisode else { return }
                do { try StoryEpisodeStore.rename(episode, title: episodeRenameDraft, project: project); try ProjectPersistenceStore.savePendingChanges(in: modelContext) }
                catch { presentPersistenceError(error) }
            }
        }
        .alert(
            "删除项目",
            isPresented: Binding(
                get: { pendingDeleteProject != nil },
                set: { if !$0 { cancelDeleteProject() } }
            ),
            presenting: pendingDeleteProject
        ) { project in
            Button("取消", role: .cancel) { cancelDeleteProject() }
            Button("删除", role: .destructive) { performDeleteProject(project) }
        } message: { project in
            Text("确定要删除项目“\(project.title)”吗？此操作不可撤销，它的分集和剧本都会一并删除。")
        }
        .alert(deleteEpisodesTitle, isPresented: Binding(
            get: { !pendingDeleteEpisodeIDs.isEmpty },
            set: { if !$0 { pendingDeleteEpisodeIDs = [] } }
        )) {
            Button("取消", role: .cancel) { pendingDeleteEpisodeIDs = [] }
            Button("删除", role: .destructive) { performDeleteEpisodes() }
        } message: {
            Text(deleteEpisodesMessage)
        }
        .alert("清理自动恢复项目", isPresented: $showingRecoveredCleanup) {
            Button("取消", role: .cancel) {}
            Button("清理", role: .destructive) { cleanupRecoveredProjects() }
        } message: {
            let count = recoveredProjects.count
            Text(count == 0
                 ? "当前没有自动恢复项目。"
                 : "将删除 \(count) 个「恢复的剧本项目」。它们是旧版本删除项目时留下的残留，删除逻辑现已修好，不会再重新出现。此操作不可撤销。")
        }
    }

    private func composeWorkspace(_ project: StoryProject) -> some View {
        let documentID = project.currentDocumentID
        return MinimalScreenplayDocumentView(
            project: project,
            documents: projects,
            writingSeed: Binding(get: { writingSeeds[documentID] ?? "" },
                set: { writingSeeds[documentID] = $0 }),
            onCreateDocument: createNewProject,
            onCreateProject: createNewProject,
            onSelectDocument: selectProject,
            onDeleteDocument: { id in
                if let target = projects.first(where: { $0.id == id }) { requestDeleteProject(target) }
            },
            onRenameDocument: { renameProject(project, title: $0) },
            onOpenAssets: { },
            workshopSession: workshopSession?.document.projectID == project.id ? workshopSession : nil,
            requestedBeatID: workshopCardID
        )
    }

    private var selectedProject: StoryProject? {
        if let selectedProjectID,
           let selected = projects.first(where: { $0.id == selectedProjectID }) {
            return selected
        }
        return projects.first
    }

    private func activateInitialProject() {
        if let selectedProjectID,
           projects.contains(where: { $0.id == selectedProjectID }) {
            persistSelection(selectedProjectID)
            return
        }
        if let stored = UUID(uuidString: storedProjectID),
           projects.contains(where: { $0.id == stored }) {
            selectedProjectID = stored
            return
        }
        if let first = projects.first {
            selectedProjectID = first.id
            persistSelection(first.id)
            return
        }
        #if DEBUG
        if AppRuntime.usesIsolatedData {
            _ = createProject(title: "无题剧本", format: .standard)
            return
        }
        #endif
        _ = createNewProject()
    }

    private func createProject(
        title: String,
        format: StoryProjectFormat,
        genre: StoryGenre = .unselected,
        spec: SeriesPlanSpec? = nil
    ) -> UUID? {
        let project = StoryProject(title: title, genre: genre, projectFormat: format)
        modelContext.insert(project)
        do {
            _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: modelContext)
            _ = try ProjectPersistenceStore.screenplayState(
                for: project,
                in: modelContext
            )
            try ProjectPersistenceStore.savePendingChanges(in: modelContext)
            if let spec {
                try SeriesPlanPolicy.save(spec, store: .project(project.id))
            }
            selectProject(project.id)
            planningModeRaw = ScreenplayPlanningMode.script.rawValue
            return project.id
        } catch {
            presentPersistenceError(error)
            return nil
        }
    }

    private func createNewProject() -> UUID? {
        let count = projects.filter { $0.title.hasPrefix("新故事项目") }.count
        newProjectTitle = count == 0 ? "新故事项目" : "新故事项目 \(count + 1)"
        showingNewProject = true
        return nil
    }

    private func selectProject(_ projectID: UUID) {
        if let project = selectedProject { ScreenplayEditorSync.flush(projectID: project.id) }
        workshopSession?.stop()
        selectedProjectID = projectID
        workshopCardID = nil
        section = .writing
        persistSelection(projectID)
    }

    private func splitByEpisodeMarkers(in project: StoryProject) {
        guard project.episodes.count <= 1 else {
            presentEpisodeSplitToast("请先在编辑器打开整本，或从备份恢复")
            return
        }
        ScreenplayEditorSync.flush(projectID: project.id)
        do {
            switch try StoryEpisodeStore.splitSingleEpisodeProject(project: project, in: modelContext) {
            case .applied(let count):
                ScreenplayEditorSync.noteEpisodeSplit(projectID: project.id, text: project.screenplayText)
                presentEpisodeSplitToast("已拆成 \(count) 集")
            case .notEnoughMarkers:
                presentEpisodeSplitToast("未找到两个以上的「第N集」标题行")
            case .alreadyMultipleEpisodes:
                presentEpisodeSplitToast("请先在编辑器打开整本，或从备份恢复")
            }
        } catch {
            presentEpisodeSplitToast(error.localizedDescription)
        }
    }

    /// Reads the picked file and works out its 资料 at once, so the question
    /// that follows can say what will be added.
    private func readImport(_ result: Result<[URL], Error>) {
        guard let project = selectedProject else { return }
        guard workshopSession?.busy != true, !processingImport else {
            importProblem = "请先等待当前 AI 任务完成或停止，再导入新的原稿。"; return
        }
        do {
            guard let url = try result.get().first else { return }
            let text = try ScriptIntake.read(url: url)
            let pending = PendingImport(fileName: url.lastPathComponent, text: text,
                                        plan: ScriptMaterialImport.plan(text: text),
                                        textIsEmpty: ScriptIntake.textIsEmpty(project))
            guard !pending.plan.entries.isEmpty || pending.textIsEmpty else {
                importProblem = "「\(pending.fileName)」里没有认出人物、梗概、大纲或分集梗概。正文已经有内容，资料和正文都没有改动。"
                return
            }
            pendingImport = pending
        } catch {
            importProblem = error.localizedDescription
        }
    }

    /// To rework a script, its 人物、梗概、大纲 and each episode's synopsis
    /// go into 资料 and 正文 stays empty: the author redesigns the entries and
    /// writes the episodes again. The episodes go into 正文 only when asked.
    private func performImport(_ pending: PendingImport, fillingEmptyText: Bool) {
        pendingImport = nil
        guard let project = selectedProject else { return }
        loadWorkshop()
        guard let session = workshopSession, session.document.projectID == project.id else { return }
        guard !session.busy, !processingImport else {
            importProblem = "请先等待当前 AI 任务完成或停止，再导入新的原稿。"; return
        }
        ScreenplayEditorSync.flush(projectID: project.id)
        processingImport = true
        defer { processingImport = false }
        do {
            let outcome = try ScriptMaterialImport.importScript(
                pending.text, fileName: pending.fileName, plan: pending.plan, fillingEmptyText: fillingEmptyText,
                project: project, context: modelContext, session: session, store: .project(project.id))
            workshopCardID = nil
            section = .writing
            planningModeRaw = ScreenplayPlanningMode.board.rawValue
            presentEpisodeSplitToast(outcome.summary)
        } catch {
            importProblem = error.localizedDescription
        }
    }

    /// Longer messages stay up long enough to read; a newer message keeps its
    /// own time instead of being cut short by the one before it.
    private func presentEpisodeSplitToast(_ message: String) {
        let token = UUID()
        episodeSplitToast = message
        episodeSplitToastToken = token
        withAnimation { showingEpisodeSplitToast = true }
        let seconds = min(9, max(2.6, Double(message.count) * 0.09))
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard episodeSplitToastToken == token else { return }
            withAnimation { showingEpisodeSplitToast = false }
        }
    }

    @ViewBuilder
    private var episodeSplitToastOverlay: some View {
        if showingEpisodeSplitToast {
            Text(episodeSplitToast)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .studioGlassSurface(cornerRadius: 12)
                .padding(.bottom, 20)
        }
    }

    private func createEpisode(in project: StoryProject) {
        do {
            let episode = StoryEpisodeStore.createEpisode(project: project, title: "", in: modelContext)
            _ = try StoryEpisodeStore.activate(episodeID: episode.id, project: project, in: modelContext)
            try ProjectPersistenceStore.savePendingChanges(in: modelContext)
        } catch { presentPersistenceError(error) }
    }

    private func activateEpisode(_ episode: StoryEpisode, in project: StoryProject) {
        guard episode.id != project.currentDocumentID else { return }
        do {
            _ = try StoryEpisodeStore.activate(episodeID: episode.id, project: project, in: modelContext)
            try ProjectPersistenceStore.savePendingChanges(in: modelContext)
        } catch { presentPersistenceError(error) }
    }

    private func requestDeleteEpisodes(_ episodes: [StoryEpisode]) {
        guard workshopSession?.busy != true, !processingImport else {
            presentEpisodeSplitToast("请先等当前的 AI 任务或导入完成，再删除分集")
            return
        }
        pendingDeleteEpisodeIDs = episodes.sorted { $0.ordinal < $1.ordinal }.map(\.id)
    }

    private var pendingDeleteEpisodes: [StoryEpisode] {
        guard let project = selectedProject else { return [] }
        let ids = Set(pendingDeleteEpisodeIDs)
        return project.episodes.filter { ids.contains($0.id) }.sorted { $0.ordinal < $1.ordinal }
    }

    private var deleteEpisodesTitle: String {
        let episodes = pendingDeleteEpisodes
        guard episodes.count > 1 else { return "删除第 \(episodes.first?.ordinal ?? 1) 集？" }
        return "删除这 \(episodes.count) 集？"
    }

    private var deleteEpisodesMessage: String {
        let episodes = pendingDeleteEpisodes
        let total = selectedProject?.episodes.count ?? 0
        var lines: [String] = []
        if episodes.count > 1 {
            lines.append("第 " + EpisodeListFormatting.ranges(episodes.map(\.ordinal)) + " 集会从项目里移除。")
        }
        lines.append("后面的集往前补位；大纲上排在这些集的卡片移到“未定集”，资料不受影响。")
        lines.append("删掉的正文另存一份在项目文件夹的 deleted-episodes 里，但不能用 ⌘Z 撤销。")
        if !episodes.isEmpty, episodes.count >= total {
            lines.append("全部分集都删掉后，会留下一个空白的第 1 集。")
        }
        return lines.joined(separator: "\n")
    }

    private func performDeleteEpisodes() {
        let episodes = pendingDeleteEpisodes
        pendingDeleteEpisodeIDs = []
        guard let project = selectedProject, !episodes.isEmpty else { return }
        do {
            // The paper is rebuilt for the episode that opens; one that stays open keeps its caret.
            let result = try StoryEpisodeStore.delete(episodes, project: project, in: modelContext)
            presentEpisodeSplitToast(result.madeBlankEpisode
                ? "已删除全部 \(result.ordinals.count) 集，留下一个空白的第 1 集"
                : "已删除 \(result.ordinals.count) 集")
        } catch {
            presentPersistenceError(error)
        }
    }

    private func saveEpisodes() {
        do { try ProjectPersistenceStore.savePendingChanges(in: modelContext) }
        catch { presentPersistenceError(error) }
    }

    private func moveEpisode(_ episode: StoryEpisode, to ordinal: Int, in project: StoryProject) {
        do {
            try StoryEpisodeStore.reorder(episode, to: ordinal, project: project)
            saveEpisodes()
        } catch { presentPersistenceError(error) }
    }

    private func persistSelection(_ projectID: UUID) {
        storedProjectID = projectID.uuidString
    }

    private func renameProject(_ project: StoryProject, title: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        project.title = cleanTitle
        project.touch()
        do {
            try ProjectPersistenceStore.savePendingChanges(in: modelContext)
        } catch {
            presentPersistenceError(error)
        }
    }

    /// 启动删除流程：先记录目标项目并打开输入项目名确认的弹窗。
    /// 保留 selectedProject 不立即切换，避免删除中途布局闪烁。
    private func requestDeleteProject(_ project: StoryProject) {
        guard projects.count > 1 else { return }
        pendingDeleteProject = project
    }

    private func cancelDeleteProject() {
        pendingDeleteProject = nil
    }

    private func performDeleteProject(_ project: StoryProject) {
        WorkshopSessionRegistry.remove(project.id)
        // 先把选中切到别的项目，避免视图瞬间找不到 selectedProject
        if selectedProjectID == project.id,
           let other = projects.first(where: { $0.id != project.id }) {
            selectProject(other.id)
        } else if selectedProjectID == project.id {
            selectedProjectID = nil
        }
        do {
            // 必须走 store 提供的删除：它会先立墓碑，再删掉这个项目及其分集的
            // ScreenplayWorkspaceState。仅 modelContext.delete 会留下孤立工作区，
            // 下次 repairGraph 会把项目当成「旧版本残留」自动恢复成「恢复的剧本项目」。
            try ProjectPersistenceStore.delete(project: project, in: modelContext)
            try ProjectPersistenceStore.savePendingChanges(in: modelContext)
        } catch {
            presentPersistenceError(error)
        }
        cancelDeleteProject()
    }

    private var recoveredProjects: [StoryProject] {
        projects.filter { ProjectPersistenceStore.isRecoveredProject($0) }
    }

    private func cleanupRecoveredProjects() {
        let targets = recoveredProjects
        guard !targets.isEmpty else { return }
        if let selected = selectedProjectID, targets.contains(where: { $0.id == selected }) {
            selectedProjectID = nil
        }
        do {
            for project in targets {
                WorkshopSessionRegistry.remove(project.id)
                try ProjectPersistenceStore.delete(project: project, in: modelContext)
            }
            try ProjectPersistenceStore.savePendingChanges(in: modelContext)
            activateInitialProject()
        } catch {
            presentPersistenceError(error)
        }
    }

    private func repairLegacyDataIfNeeded() {
        guard !didRepairLegacyProjects else { return }
        do {
            try ProjectPersistenceStore.transaction(in: modelContext) {
                _ = try ProjectPersistenceStore.migrateLegacyWhitePageColors(in: modelContext)
                _ = try ProjectPersistenceStore.repairGraph(
                    projects: projects,
                    in: modelContext
                )
            }
            didRepairLegacyProjects = true
        } catch {
            presentPersistenceError(error)
        }
    }

    private func presentPersistenceError(_ error: Error) {
        persistenceError = error.localizedDescription
        showingPersistenceError = true
    }
}

/// A picked file, read and parsed, before the author chooses where it goes.
private struct PendingImport {
    let fileName: String
    let text: String
    let plan: ScriptMaterialImport.Plan
    /// 正文 has no text at all, so the episodes could go in.
    let textIsEmpty: Bool

    var message: String {
        var lines: [String] = []
        if plan.entries.isEmpty {
            lines.append("没有认出可以放进资料的人物、梗概、大纲或分集梗概。")
        } else {
            lines.append("资料里会新增：\(ScriptMaterialImport.contents(plan))。已有同名的资料不会被覆盖。")
            lines.append("改稿时建议正文留空：在资料里重新设计各类内容，再一集一集重写。")
        }
        if !textIsEmpty { lines.append("正文里已经有内容，不会改动。") }
        lines.append("原稿另存在项目文件夹里，“导入稿拆解”仍然可以用。")
        return lines.joined(separator: "\n")
    }
}
