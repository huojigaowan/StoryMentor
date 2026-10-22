import Foundation
import Observation

/// One sheet's durable AI trials. Requests never own an editor or write a
/// manuscript; the active editor is captured again at the adoption boundary.
@MainActor @Observable
final class LibraryAISession: StrokeRequestOwner {
    let sheetID: UUID
    let store: LockedBundleStore
    var traceStore: LockedBundleStore
    var title: String
    var action = LibraryAIAction.rewrite { didSet { scheduleSave() } }
    var instruction = "" { didSet { scheduleSave() } }
    var style = "" { didSet { scheduleSave() } }
    var form = WritingForm.novel { didSet { scheduleSave() } }
    var usesProjectContext = true { didSet { scheduleSave() } }
    var pinnedReferenceIDs: Set<String> = [] { didSet { scheduleSave() } }
    var projectSources: [UnifiedDocumentSnapshot] = []
    var isPreparing = false
    private(set) var candidateDraft = ""
    private(set) var trial: LibraryAITrial?
    private(set) var history: [LibraryAITrial] = []
    private(set) var isSending = false
    private(set) var sourceHasChanged = false
    private(set) var progressMessage = ""
    private(set) var errorMessage = ""
    private(set) var statusMessage = ""
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var requestToken: UUID?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var isLoading = false

    init(sheetID: UUID, title: String, store: LockedBundleStore, traceStore: LockedBundleStore? = nil) {
        self.sheetID = sheetID
        self.title = title
        self.store = store
        self.traceStore = traceStore ?? store
        do {
            isLoading = true
            let draft = try LibraryAITrialStore.composer(sheetID: sheetID, store: store)
            action = draft.action; instruction = draft.instruction; style = draft.style
            form = draft.form ?? .novel
            usesProjectContext = draft.usesProjectContext ?? true
            pinnedReferenceIDs = Set(draft.pinnedReferenceIDs ?? [])
            history = try LibraryAITrialStore.recent(sheetID: sheetID, store: store)
            if let latest = history.first { use(latest) }
            if var interrupted = trial, interrupted.phase == .generating {
                interrupted.phase = .interrupted
                interrupted.message = "上次请求没有完成，已有试稿保留；不会自动重新发送。"
                try persist(interrupted)
                statusMessage = interrupted.message
            }
            isLoading = false
        } catch {
            isLoading = false
            errorMessage = "试稿历史未能完整读取：\(error.localizedDescription)。正式文稿仍可编辑。"
        }
    }

    var request: LibraryAIRequest? { trial?.request }
    var reply: String { trial?.activeResult?.reply ?? "" }
    var hasCandidate: Bool { trial?.activeResult?.proposal != nil && request?.action.isReadOnly == false }
    var isApplied: Bool { trial?.phase == .applied || trial?.phase == .reverted }
    var needsRecovery: Bool { trial?.phase == .applying }
    var canSend: Bool { !isSending && !isPreparing && !needsRecovery }
    var canAdopt: Bool {
        hasCandidate && !isSending && !isPreparing && !sourceHasChanged && !isApplied && !needsRecovery
            && !(candidateDraft.isEmpty && request?.action == .continueWriting)
            && candidateDraft != request?.selectedText
    }

    func updateCandidate(_ text: String) {
        guard hasCandidate, !isSending, !isPreparing, !isApplied, !needsRecovery else { return }
        candidateDraft = text
        scheduleSave()
    }

    func report(_ error: Error) { errorMessage = error.localizedDescription }

    func refreshCapture(snapshot: LibraryAIEditorSnapshot) {
        guard !isSending, !isPreparing, snapshot.sheetID == sheetID else { return }
        noteSourceText(snapshot.text)
        guard !needsRecovery else { return }
        do {
            try flush()
            trial = nil
            candidateDraft = ""
            sourceHasChanged = false
            errorMessage = ""
            statusMessage = "已回到当前文稿。选好范围后再点“试一笔”；旧试稿保留在历史中。"
        } catch { report(error) }
    }

    /// Includes a recovery check, but never repeats a previously prepared write.
    func noteSourceText(_ text: String) {
        guard let request else { sourceHasChanged = false; return }
        let hash = LockedBundleStore.hash(text)
        sourceHasChanged = (try? LibraryAISelectionAnchor.resolve(request, in: text, sourceHash: hash)) == nil
        guard var current = trial, let receipt = current.receipt else { return }
        if current.phase == .applying {
            if hash == receipt.afterHash {
                current.phase = .applied
                current.receipt?.completedAt = .now
                current.message = "已确认这份试稿已经写入，没有重复采用。"
            } else if hash == receipt.beforeHash {
                current.phase = .ready
                current.receipt = nil
                current.message = "正文仍是采用前的版本，试稿已保留，可以重试。"
            } else {
                statusMessage = "正文与采用前后版本都不同；请先保留当前正文并核对历史，不能重复采用。"
                return
            }
        } else if current.phase == .applied && hash == receipt.beforeHash {
            current.phase = .reverted
            current.message = "编辑器已撤销这次采用，试稿仍保留。"
        } else if current.phase == .reverted && hash == receipt.afterHash {
            current.phase = .applied
            current.message = "编辑器已重做这次采用。"
        } else { return }
        do { try persist(current); statusMessage = current.message }
        catch { report(error) }
    }

    func send(snapshot: LibraryAIEditorSnapshot, settings: AISettingsStore,
              client: (any StoryAICompleting)? = nil, projectContext: ProjectWritingContextPacket? = nil) {
        guard canSend else { return }
        do {
            guard snapshot.sheetID == sheetID else { throw WorkbenchError.message("当前文稿已切换，请在目标文稿中重新打开小说 AI。") }
            try flush()
            let request = try LibraryAIService.prepare(action: action, sheetID: sheetID,
                title: title, text: snapshot.text, range: snapshot.selection,
                instruction: instruction, style: style, form: form, projectContext: projectContext)
            let new = LibraryAITrial(request: request)
            try persist(new)
            candidateDraft = ""
            sourceHasChanged = false
            launch(request: request, settings: settings, client: client, currentProposal: nil)
        } catch { report(error) }
    }

    func retry(snapshot: LibraryAIEditorSnapshot, settings: AISettingsStore,
               client: (any StoryAICompleting)? = nil) {
        guard canSend, !isApplied, let request else { return }
        do {
            guard snapshot.sheetID == sheetID, snapshot.contentHash == request.sourceHash else {
                sourceHasChanged = true
                throw WorkbenchError.message("正文已变化。请重新选择范围并点“试一笔”，旧试稿会留在历史中。")
            }
            try flush()
            guard var current = trial else { return }
            current.phase = .generating
            current.message = ""
            try persist(current)
            launch(request: request, settings: settings, client: client,
                   currentProposal: hasCandidate ? candidateDraft : nil)
        } catch { report(error) }
    }

    private func launch(request: LibraryAIRequest, settings: AISettingsStore,
                        client injected: (any StoryAICompleting)?, currentProposal: String?) {
        let token = UUID()
        let trialID = trial?.id
        let provider = settings.provider
        let selectedModel = settings.selectedModel
        let trace = traceStore
        requestToken = token
        isSending = true
        progressMessage = "准备当前写作连接…"
        errorMessage = ""
        statusMessage = ""
        StoryDigestCoordinator.shared.strokeStarted(self)
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.requestToken == token {
                    self.requestToken = nil; self.task = nil; self.isSending = false
                    self.progressMessage = ""
                    StoryDigestCoordinator.shared.strokeFinished()
                }
            }
            do {
                try Task.checkCancellation()
                let client: any StoryAICompleting
                let providerName: String
                let modelName: String
                if let injected {
                    client = injected; providerName = "test"; modelName = "test"
                } else {
                    #if DEBUG
                    if CreativePreviewClient.isEnabled {
                        client = LibraryAIPreviewClient(); providerName = "preview"; modelName = "canned"
                    } else {
                        let configuration = try await settings.readyConfiguration(for: request.action.isReadOnly ? .review : .draft)
                        guard settings.provider == provider, settings.selectedModel == selectedModel else {
                            throw WorkbenchError.message("准备时模型连接发生变化，请按当前设置重试。")
                        }
                        client = DeepSeekClient(configuration: configuration)
                        providerName = configuration.provider.rawValue; modelName = configuration.model
                    }
                    #else
                    let configuration = try await settings.readyConfiguration(for: request.action.isReadOnly ? .review : .draft)
                    guard settings.provider == provider, settings.selectedModel == selectedModel else {
                        throw WorkbenchError.message("准备时模型连接发生变化，请按当前设置重试。")
                    }
                    client = DeepSeekClient(configuration: configuration)
                    providerName = configuration.provider.rawValue; modelName = configuration.model
                    #endif
                }
                try Task.checkCancellation()
                guard self.requestToken == token, self.trial?.id == trialID else { return }
                self.progressMessage = request.action.isReadOnly ? "正在阅读本次提供的片段…" : "正在试写，正式文稿保持不变…"
                let response = try await LibraryAIService.respond(request: request, currentProposal: currentProposal,
                    store: trace, client: client, requestID: token)
                try Task.checkCancellation()
                guard self.requestToken == token, var current = self.trial, current.id == trialID else { return }
                let result = LibraryAITrial.Result(id: UUID(), createdAt: .now, reply: response.reply,
                    proposal: response.proposal, provider: providerName, model: modelName, evidence: response.evidence)
                current.results.append(result)
                current.activeResultID = result.id
                current.candidateDraft = response.proposal ?? ""
                current.phase = response.proposal == nil ? .feedback : .ready
                try self.persist(current)
                self.candidateDraft = current.candidateDraft
                self.statusMessage = response.proposal == nil ? "反馈已保存，文稿没有改动。" : "试稿已保存，核对后再留下。"
            } catch {
                guard self.requestToken == token, var current = self.trial, current.id == trialID else { return }
                current.phase = .interrupted
                current.message = Task.isCancelled ? "这次请求已停止，已有试稿保留。" : error.localizedDescription
                do { try self.persist(current) }
                catch { self.errorMessage = "保存请求状态失败：\(error.localizedDescription)" }
                if self.errorMessage.isEmpty { self.errorMessage = current.message }
            }
        }
    }

    func stop() {
        guard isSending else { return }
        requestToken = nil
        task?.cancel(); task = nil
        isSending = false; progressMessage = ""
        StoryDigestCoordinator.shared.strokeFinished()
        guard var current = trial else { return }
        current.phase = .interrupted
        current.message = "这次请求已停止，已有试稿保留；迟到的回复不会写入。"
        do { try persist(current); statusMessage = current.message }
        catch { report(error) }
    }

    /// The apply closure must either persist the exact replacement through one
    /// native undo transaction or restore the editor and model before throwing.
    func adopt(snapshot: LibraryAIEditorSnapshot,
               apply: (LibraryAIRequest, String) throws -> String) {
        guard !isSending, !isPreparing, let request, hasCandidate, !isApplied, !needsRecovery else { return }
        errorMessage = ""
        do {
            try flush()
            guard snapshot.sheetID == sheetID else {
                sourceHasChanged = true
                throw WorkbenchError.message("正文已变化，这份试稿不能直接留下。请重新取入当前范围；旧试稿仍保留。")
            }
            let rebased: LibraryAIRequest
            do {
                rebased = try LibraryAISelectionAnchor.rebased(request, onto: snapshot.text)
                sourceHasChanged = false
            } catch {
                // Adoption reads the live paper even before a UI refresh; a
                // failed anchor must also disable the stale Adopt button.
                sourceHasChanged = true
                throw error
            }
            let source = snapshot.text as NSString
            let range = rebased.range.nsRange
            guard range.location >= 0, range.length >= 0, range.location <= source.length,
                  range.length <= source.length - range.location else {
                throw WorkbenchError.message("试稿的写入范围已无效。")
            }
            guard candidateDraft != source.substring(with: range) else {
                throw WorkbenchError.message("试稿与原选段相同，无需采用。")
            }
            guard !request.action.isReadOnly,
                  request.action != .continueWriting || !candidateDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkbenchError.message("这次没有可采用的新正文。")
            }
            let expected = source.replacingCharacters(in: range, with: candidateDraft)
            guard var current = trial else { return }
            current.phase = .applying
            current.receipt = .init(beforeHash: snapshot.contentHash, afterHash: LockedBundleStore.hash(expected), preparedAt: .now)
            try persist(current)
            let actual = try apply(rebased, candidateDraft)
            guard actual.utf16.elementsEqual(expected.utf16) else {
                throw WorkbenchError.message("采用结果与试稿不符，请重新核对；不会重复写入。")
            }
            current = self.trial ?? current
            current.phase = .applied
            current.receipt?.completedAt = .now
            current.message = "已留下这份试稿，⌘Z 可以撤销。"
            try persist(current)
            statusMessage = current.message
        } catch { report(error) }
    }

    func selectHistory(_ id: UUID) {
        guard !isSending, !isPreparing, !needsRecovery else { return }
        do {
            try flush()
            guard let saved = try LibraryAITrialStore.load(id, sheetID: sheetID, store: store) else { return }
            use(saved)
            action = saved.request.action
            instruction = saved.request.instruction
            style = saved.request.style
            sourceHasChanged = true // The caller must compare with the live editor.
            statusMessage = "已打开保存的试稿，没有重新请求 AI。"
            errorMessage = ""
        } catch { report(error) }
    }

    func selectResult(_ id: UUID) {
        guard !isSending, !isPreparing, !isApplied, !needsRecovery, var current = trial,
              let result = current.results.first(where: { $0.id == id }) else { return }
        do {
            try flush()
            current = trial ?? current
            current.activeResultID = id
            current.candidateDraft = current.editedCandidates?[id.uuidString] ?? result.proposal ?? ""
            current.phase = result.proposal == nil ? .feedback : .ready
            try persist(current)
            candidateDraft = current.candidateDraft
            errorMessage = ""
        } catch { report(error) }
    }

    func flush() throws {
        saveTask?.cancel(); saveTask = nil
        try LibraryAITrialStore.saveComposer(.init(action: action, instruction: instruction, style: style,
                                             form: form, usesProjectContext: usesProjectContext,
                                             pinnedReferenceIDs: pinnedReferenceIDs.sorted()),
                                             sheetID: sheetID, store: store)
        if var current = trial, hasCandidate, current.candidateDraft != candidateDraft {
            current.candidateDraft = candidateDraft
            if let id = current.activeResultID {
                var edited = current.editedCandidates ?? [:]
                edited[id.uuidString] = candidateDraft
                current.editedCandidates = edited
            }
            try persist(current)
        }
    }

    private func scheduleSave() {
        guard !isLoading else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self else { return }
            do { try self.flush() } catch { self.report(error) }
        }
    }

    private func use(_ saved: LibraryAITrial) {
        trial = saved
        candidateDraft = saved.candidateDraft
        statusMessage = saved.message
    }

    private func persist(_ updated: LibraryAITrial) throws {
        let expected = trial?.id == updated.id ? trial?.revision : nil
        let saved = try LibraryAITrialStore.save(updated, expectedRevision: expected, store: store)
        trial = saved
        history.removeAll { $0.id == saved.id }
        history.insert(saved, at: 0)
        if history.count > 20 { history = Array(history.prefix(20)) }
    }
}
