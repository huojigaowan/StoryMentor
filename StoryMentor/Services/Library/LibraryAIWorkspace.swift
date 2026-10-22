import Foundation
import Observation
import SwiftData

/// Shares sheet-scoped trial state across this app's windows, not native views.
/// Moving a sheet to another folder keeps its history in the same stable vault.
@MainActor @Observable
final class LibraryAIWorkspace {
    static let shared = LibraryAIWorkspace()
    private(set) var sessions: [UUID: LibraryAISession] = [:]
    private(set) var brainstorms: [UUID: LibraryBrainstormSession] = [:]
    private(set) var reviews: [UUID: ProjectReviewSession] = [:]
    private(set) var revisionBatches: [UUID: ProjectRevisionBatchCoordinator] = [:]
    @ObservationIgnored private let isolatedRoot: URL?
    @ObservationIgnored private var preparationTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var preparationTokens: [UUID: UUID] = [:]

    init(isolatedRoot: URL? = nil) {
        self.isolatedRoot = isolatedRoot ?? (AppRuntime.usesIsolatedData
            ? FileManager.default.temporaryDirectory.appendingPathComponent("storymentor-library-ai-" + UUID().uuidString)
            : nil)
    }

    func session(for sheet: LibrarySheet) throws -> LibraryAISession {
        let projectID = sheet.group?.root.id ?? sheet.id
        let trace = try vault(projectID)
        if let session = sessions[sheet.id] {
            session.title = sheet.title.isEmpty ? "未命名文稿" : sheet.title
            session.traceStore = trace
            return session
        }
        let session = LibraryAISession(sheetID: sheet.id,
            title: sheet.title.isEmpty ? "未命名文稿" : sheet.title,
            store: try vault(sheet.id), traceStore: trace)
        sessions[sheet.id] = session
        return session
    }

    func brainstorm(for sheet: LibrarySheet) throws -> LibraryBrainstormSession {
        try brainstorm(projectID: sheet.group?.root.id ?? sheet.id)
    }

    func brainstorm(projectID: UUID) throws -> LibraryBrainstormSession {
        if let session = brainstorms[projectID] { return session }
        let session = LibraryBrainstormSession(projectID: projectID, store: try vault(projectID))
        brainstorms[projectID] = session
        return session
    }

    func review(projectID: UUID) throws -> ProjectReviewSession {
        if let existing = reviews[projectID] { return existing }
        let session = ProjectReviewSession(projectID: projectID, store: try vault(projectID))
        reviews[projectID] = session
        return session
    }

    func revisions(projectID: UUID) throws -> ProjectRevisionBatchCoordinator {
        if let existing = revisionBatches[projectID] { return existing }
        let coordinator = ProjectRevisionBatchCoordinator(projectID: projectID, store: try vault(projectID))
        revisionBatches[projectID] = coordinator
        return coordinator
    }

    func flush() {
        for session in sessions.values {
            do { try session.flush() } catch { session.report(error) }
        }
        for session in brainstorms.values {
            do { try session.flush() } catch { session.report(error) }
        }
    }

    func refresh(_ session: LibraryAISession, editor: LibraryEditorSession) {
        do {
            let capture = try editor.captureAIContext()
            guard capture.sheetID == session.sheetID else {
                throw WorkbenchError.message("当前编辑器对应另一篇文稿，请回到试稿对应的文稿。")
            }
            session.noteSourceText(capture.text)
        } catch { session.report(error) }
    }

    func send(_ session: LibraryAISession, editor: LibraryEditorSession,
              settings: AISettingsStore, retry: Bool = false, context: ModelContext? = nil) {
        do {
            guard session.canSend else { return }
            if let context, session.usesProjectContext || (retry && session.request?.projectContext != nil) {
                let sheets = try context.fetch(FetchDescriptor<LibrarySheet>())
                guard let sheet = sheets.first(where: { $0.id == session.sheetID }), !LibraryStore.isInTrash(sheet) else {
                    throw WorkbenchError.message("试稿对应的文稿已删除或移入废纸篓。")
                }
                let projectID = sheet.group?.root.id ?? sheet.id
                if retry, let packet = session.request?.projectContext, packet.projectID != projectID {
                    throw WorkbenchError.message("文稿已移到另一个项目，请按当前项目重新试写。")
                }
                try UnifiedDocumentCatalog.flushEditors(for: projectID, in: context)
            }
            let capture = try editor.captureAIContext()
            guard capture.sheetID == session.sheetID else {
                throw WorkbenchError.message("当前编辑器对应另一篇文稿，请回到试稿对应的文稿。")
            }
            let title = MarkdownXL.title(of: capture.text)
            session.title = title.isEmpty ? "未命名文稿" : title
            if retry {
                if let packet = session.request?.projectContext, let context {
                    let documents = try UnifiedDocumentCatalog.capture(in: context, projectID: packet.projectID,
                                                                       liveTexts: [capture.sheetID: capture.text], includeSceneSnapshots: false)
                    guard packet.changedSources(in: documents).isEmpty else {
                        throw WorkbenchError.message("本次参考资料已变化，请按当前资料重新试写。")
                    }
                }
                session.retry(snapshot: capture, settings: settings)
            } else if session.usesProjectContext, let context {
                editor.publishNow(force: true)
                let sheets = try context.fetch(FetchDescriptor<LibrarySheet>())
                guard let sheet = sheets.first(where: { $0.id == capture.sheetID }) else { return }
                let projectID = sheet.group?.root.id ?? sheet.id
                let documents = try UnifiedDocumentCatalog.capture(in: context, projectID: projectID,
                                                                    liveTexts: [capture.sheetID: capture.text], includeSceneSnapshots: false)
                session.projectSources = documents
                let bounded = try LibraryAIService.prepare(action: session.action, sheetID: capture.sheetID,
                    title: session.title, text: capture.text, range: capture.selection,
                    instruction: session.instruction, style: session.style, form: session.form)
                let query = session.instruction + "\n" + session.title + "\n" + String(bounded.selectedText.prefix(2_000))
                    + String(bounded.before.suffix(1_000)) + String(bounded.after.prefix(500))
                let pins = session.pinnedReferenceIDs
                let instruction = session.instruction, style = session.style, form = session.form, action = session.action
                let token = UUID()
                preparationTokens[session.sheetID] = token
                session.isPreparing = true
                preparationTasks[session.sheetID] = Task { @MainActor [weak self, weak session, weak editor] in
                    guard let self, let session, let editor else { return }
                    defer {
                        if self.preparationTokens[session.sheetID] == token {
                            session.isPreparing = false
                            self.preparationTasks[session.sheetID] = nil
                            self.preparationTokens[session.sheetID] = nil
                        }
                    }
                    do {
                        let packet = try await ProjectWritingContextIndex.shared.prepare(projectID: projectID,
                            documents: documents, currentDocumentID: capture.sheetID, query: query, pinnedIDs: pins)
                        try Task.checkCancellation()
                        guard self.preparationTokens[session.sheetID] == token else { return }
                        let liveCapture = try editor.captureAIContext()
                        guard liveCapture.sheetID == capture.sheetID, liveCapture.contentHash == capture.contentHash,
                              liveCapture.selection == capture.selection,
                              session.instruction == instruction, session.style == style,
                              session.form == form, session.action == action, session.pinnedReferenceIDs == pins,
                              session.usesProjectContext else {
                            throw WorkbenchError.message("准备参考时正文、选区或要求发生变化，请按当前范围重新试写。")
                        }
                        guard (sheet.group?.root.id ?? sheet.id) == projectID, !LibraryStore.isInTrash(sheet) else {
                            throw WorkbenchError.message("准备参考时文稿已移动或删除，请在当前项目中重新试写。")
                        }
                        try UnifiedDocumentCatalog.flushEditors(for: projectID, in: context)
                        let freshDocuments = try UnifiedDocumentCatalog.capture(in: context, projectID: projectID,
                            liveTexts: [capture.sheetID: liveCapture.text], includeSceneSnapshots: false)
                        guard packet.changedSources(in: freshDocuments).isEmpty else {
                            throw WorkbenchError.message("准备参考时依据的正文或资料已变化，请按当前资料重新试写。")
                        }
                        session.isPreparing = false
                        session.send(snapshot: capture, settings: settings, projectContext: packet)
                        session.noteSourceText(try editor.captureAIContext().text)
                    } catch { if !Task.isCancelled { session.report(error) } }
                }
            } else { session.send(snapshot: capture, settings: settings) }
        } catch { session.report(error) }
    }

    func stop(_ session: LibraryAISession) {
        preparationTokens[session.sheetID] = nil
        preparationTasks[session.sheetID]?.cancel()
        preparationTasks[session.sheetID] = nil
        session.isPreparing = false
        session.stop()
    }

    func adopt(_ session: LibraryAISession, editor: LibraryEditorSession,
               sheet: LibrarySheet, model: LibraryWorkspaceModel, context: ModelContext,
               save: ((ModelContext) throws -> Void)? = nil) {
        let save = save ?? LibraryStore.save
        do {
            guard sheet.id == session.sheetID, !sheet.isDeleted, !LibraryStore.isInTrash(sheet),
                  sheet.modelContext === context else {
                throw WorkbenchError.message("这篇文稿已删除、移入废纸篓或离开当前文库，不能采用。")
            }
            // No source is captured from stale SwiftData text. Flush existing
            // author edits before preparing a receipt or changing the live view.
            _ = try editor.captureAIContext()
            model.publishAll()
            if let packet = session.request?.projectContext {
                try UnifiedDocumentCatalog.flushEditors(for: packet.projectID, in: context)
            }
            let capture = try editor.captureAIContext()
            guard capture.sheetID == sheet.id else {
                throw WorkbenchError.message("选区或文稿已切换，请重新核对试稿。")
            }
            try save(context)
            if let packet = session.request?.projectContext {
                guard packet.projectID == (sheet.group?.root.id ?? sheet.id) else {
                    throw WorkbenchError.message("文稿已移到另一个项目，请按当前项目重新试写。")
                }
                let documents = try UnifiedDocumentCatalog.capture(in: context, projectID: packet.projectID,
                                                                   liveTexts: [capture.sheetID: capture.text], includeSceneSnapshots: false)
                let changed = packet.changedSources(in: documents)
                guard changed.isEmpty else {
                    throw WorkbenchError.message("生成依据已变化：" + changed.joined(separator: "、") + "。请按当前资料重新试写。")
                }
            }
            session.adopt(snapshot: capture) { request, candidate in
                try editor.applyAIReplacement(snapshot: capture, range: request.range,
                                               replacement: candidate) { id, text in
                    guard id == sheet.id, !sheet.isDeleted, !LibraryStore.isInTrash(sheet) else {
                        throw WorkbenchError.message("采用时文稿已不再可编辑。")
                    }
                    let previousText = sheet.text
                    let previousCounts = sheet.statistics
                    let previousDate = sheet.updatedAt
                    let previousGoal = sheet.goalData
                    let previousAliases = sheet.linkAliasesData
                    var groupGoals: [(LibraryGroup, Data)] = []
                    var group = sheet.group
                    var visited = Set<UUID>()
                    while let item = group, visited.insert(item.id).inserted {
                        groupGoals.append((item, item.goalData))
                        group = item.parent
                    }
                    do {
                        LibraryGoals.noteDayStart(before: sheet)
                        sheet.replaceText(with: text)
                        try save(context)
                    } catch {
                        // Do not roll back the shared context and lose edits to
                        // unrelated documents. Only this attempted AI write is undone.
                        sheet.text = previousText
                        sheet.updateCounts(previousCounts)
                        sheet.updatedAt = previousDate
                        sheet.goalData = previousGoal
                        sheet.linkAliasesData = previousAliases
                        for (group, goal) in groupGoals { group.goalData = goal }
                        throw error
                    }
                }
            }
            // A failed final receipt write can be reconciled without applying
            // the replacement twice; a failed editor/save returns to beforeHash.
            refresh(session, editor: editor)
        } catch { session.report(error) }
    }

    private func vault(_ id: UUID) throws -> LockedBundleStore {
        if let isolatedRoot { return LockedBundleStore(root: isolatedRoot.appendingPathComponent(id.uuidString)) }
        return try LockedBundleStore.project(id)
    }
}
