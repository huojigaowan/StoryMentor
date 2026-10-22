import SwiftData
import SwiftUI

/// A read-only project companion can stay open beside the active manuscript.
/// Reopening it restores local checkpoints; only Start issues model requests.
struct ProjectReviewWorkspace: View {
    let projectID: UUID
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow) private var openWindow
    @Environment(AISettingsStore.self) private var settings
    @State private var session: ProjectReviewSession?
    @State private var revisions: ProjectRevisionBatchCoordinator?
    @State private var showsChecklist = false
    @State private var message = ""

    var body: some View {
        VStack(spacing: 0) {
            Picker("审阅内容", selection: $showsChecklist) {
                Text("全书审阅").tag(false)
                Text("修改清单").tag(true)
            }.pickerStyle(.segmented).padding()
            if showsChecklist, let revisions {
                ProjectRevisionBatchView(coordinator: revisions, onOpenReference: open,
                    onPrepare: openRevision, onShowTrial: openRevision, onRevert: openRevision,
                    preparationTitle: "前往文稿处理")
            } else if let session {
                ProjectReviewPanel(session: session, onPrepare: {
                    perform { try session.prepare(documents: capture()) }
                }, onStart: {
                    perform { session.start(documents: try capture(), settings: settings) }
                }, onOpenReference: open, onRevise: { report in
                    perform {
                        guard let revisions else { throw WorkbenchError.message("修改清单尚未准备好，请重新打开此窗口。") }
                        _ = try revisions.add(report: report, form: session.form)
                        showsChecklist = true
                    }
                })
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            if !message.isEmpty {
                Text(message).interfaceFont(.caption).textSelection(.enabled).padding()
            }
        }
        .frame(minWidth: 520, minHeight: 560)
        .task {
            perform {
                let review = try LibraryAIWorkspace.shared.review(projectID: projectID)
                if review.job == nil { review.form = .screenplay }
                session = review
                revisions = try LibraryAIWorkspace.shared.revisions(projectID: projectID)
            }
        }
    }

    private func capture() throws -> [UnifiedDocumentSnapshot] {
        try UnifiedDocumentCatalog.flushEditors(for: projectID, in: context)
        return try UnifiedDocumentCatalog.capture(in: context, projectID: projectID, includeSceneSnapshots: false)
    }

    private func open(_ address: String) {
        perform {
            guard let reference = UnifiedDocumentReference(url: address) else {
                throw WorkbenchError.message("这条原文引用无效，审阅记录仍然保留。")
            }
            if reference.kind == .librarySheet {
                guard let sheet = LibraryStore.sheet(reference.documentID, in: context),
                      !LibraryStore.isInTrash(sheet) else {
                    throw WorkbenchError.message("引用的文稿已经删除或移入废纸篓，请对照审阅时的原文快照核对。")
                }
                LibraryDetachedNavigation.shared.request(reference)
                openWindow(id: "library-document", value: reference.documentID)
            } else {
                let projects = try context.fetch(FetchDescriptor<StoryProject>())
                guard let project = projects.first(where: { $0.id == reference.projectID }) else {
                    throw WorkbenchError.message("引用的剧本项目已经不在工作区中，审阅记录仍然保留。")
                }
                if reference.kind == .screenplayEpisode || reference.kind == .screenplayScene {
                    let hasEpisode = project.episodes.contains(where: { $0.id == reference.documentID })
                    let isLegacyDocument = project.episodes.isEmpty && reference.documentID == project.id
                    guard hasEpisode || isLegacyDocument else {
                        throw WorkbenchError.message("引用的分集已经删除，无法确认原文位置。")
                    }
                    if hasEpisode {
                        _ = try StoryEpisodeStore.activate(episodeID: reference.documentID, project: project, in: context)
                    }
                }
                UnifiedDocumentNavigation.shared.request(reference)
                PrimaryWritingWorkspaceRoute.pending = .init(projectID: project.id, newProject: false, deleteProject: false)
                openWindow(id: "screenplay")
                NotificationCenter.default.post(name: .openPrimaryWritingWorkspace, object: nil)
            }
        }
    }

    private func openRevision(_ id: UUID) {
        guard let item = revisions?.batch.items.first(where: { $0.id == id }) else { return }
        open(item.reference.stableURL)
        guard message.isEmpty else { return }
        message = "已打开原文。文库文稿可在“写作 AI → 修改清单”中选中原句、查看试稿或撤回；剧本事项可在原文核对后标为已处理。"
    }

    private func perform(_ operation: () throws -> Void) {
        do { try operation(); message = "" }
        catch { message = error.localizedDescription }
    }
}
