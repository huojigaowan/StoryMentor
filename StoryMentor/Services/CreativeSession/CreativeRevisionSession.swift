import Foundation
import Observation

/// One document's ongoing author/AI collaboration. Completed work is durable;
/// an in-flight task is owned by this session and cannot outlive its request ID.
@MainActor
@Observable
final class CreativeRevisionSession: StrokeRequestOwner {
    let projectID: UUID
    let documentID: UUID
    let store: LockedBundleStore

    private(set) var branch: CreativeRevisionBranch?
    private(set) var history: [CreativeRevisionBranch] = []
    private(set) var sourceDocuments: [CreativeDocumentSnapshot] = []
    private(set) var capturedRange: CreativeTextRange?
    private(set) var protectedSpans: [CreativeProtectedSpan] = []
    private(set) var scopeTitle = "当前这一场"
    private(set) var documentTitle = ""
    private(set) var isSending = false
    private(set) var progressMessage = ""
    private(set) var errorMessage = ""
    private(set) var statusMessage = ""

    /// 试稿生成后的程序核对结果，接在状态提示后面；没有问题时为空。
    private func checkNote(for instruction: String) -> String {
        let findings = CreativeOutputChecks.findings(
            candidate: candidateDraft,
            original: originalText,
            sourceText: sourceDocuments.map(\.text).joined(separator: "\n"),
            instruction: instruction
        )
        guard !findings.isEmpty else { return "" }
        return " 请核对：" + findings.map { CreativeOutputChecks.sanitize($0.message) }.joined(separator: " ")
    }
    private(set) var sourceHasChanged = false
    private(set) var referenceChanges: [String] = []
    private(set) var referenceCheckError = ""
    private var referenceFingerprint: String?
    private var reviewedReferenceFingerprint: String?

    var referenceReviewRequired: Bool {
        !referenceCheckError.isEmpty || (!referenceChanges.isEmpty
            && (referenceFingerprint == nil || referenceFingerprint != reviewedReferenceFingerprint))
    }
    var referenceChangeMessage: String {
        referenceCheckError.isEmpty ? referenceChanges.joined(separator: "\n") : referenceCheckError
    }
    private(set) var contextRecord: CreativeSessionContextRecord?
    private(set) var discussionRecord: CreativeSessionContextRecord?
    private(set) var decisions: [CreativeAuthorDecision] = []
    private(set) var lastRemovedDecision: CreativeAuthorDecision?
    private(set) var writingGoal: CreativeWritingGoal?

    var instructionDraft = ""
    var stopAtDraft = ""
    /// How far the next stroke goes: one exchange, 首尾帧 or the rest of the episode.
    var reachDraft = CreativeWritingGoal.Reach.exchange
    var preservationDraft = ""
    var mode: CreativeRevisionMode = .refine
    var followupDraft = ""
    var decisionDraft = ""
    var decisionScope: CreativeDecisionCaptureScope = .document
    /// The episode number this document has now, kept current by the editor.
    /// Its timeline cards go with every request; nil sends no timeline.
    var episodeOrdinal: Int? {
        didSet { if oldValue != episodeOrdinal { refreshReferenceState() } }
    }
    private(set) var candidateDraft = ""
    /// Element choices the author made on the trial paper, one set per exact
    /// candidate text. A set names paragraphs of its own text and no other.
    private(set) var candidateElements: [CreativeCandidateElements] = []

    @ObservationIgnored private var savedCandidateElements: [CreativeCandidateElements] = []
    @ObservationIgnored private var requestTask: Task<Void, Never>?
    @ObservationIgnored private var requestID: UUID?
    @ObservationIgnored private var editSaveTask: Task<Void, Never>?
    @ObservationIgnored private var draftIntentID = UUID()
    @ObservationIgnored private var discussionReadDocumentIDs = Set<UUID>()

    init(projectID: UUID, documentID: UUID, store: LockedBundleStore) {
        self.projectID = projectID
        self.documentID = documentID
        self.store = store
    }

    var originalText: String {
        guard let source = sourceDocuments.first(where: { $0.documentID == documentID }),
              let capturedRange else { return "" }
        return (try? CreativeScopeCapture.excerpt(in: source.text, range: capturedRange.nsRange)) ?? ""
    }

    var hasScope: Bool { capturedRange != nil }
    var hasCandidate: Bool { branch?.activeRevision?.candidateText != nil }
    var hasManualEdits: Bool {
        guard let original = branch?.activeRevision?.candidateText else { return false }
        return !candidateDraft.utf16.elementsEqual(original.utf16)
    }
    var isApplied: Bool { branch?.status == .applied }
    var isReverted: Bool { branch?.status == .reverted }
    var canContinue: Bool {
        guard let status = branch?.status else { return hasScope }
        return [.draft, .ready, .interrupted].contains(status)
    }
    var canSendDraft: Bool {
        guard !isSending, canContinue else { return false }
        if branch == nil, writingGoal?.kind == .continuation || writingGoal?.kind == .insertion { return true }
        if branch == nil, writingGoal?.kind == .beginning {
            if let record = (try? BaguaRitualStore.read(store: store)) ?? BaguaRitualStore.read(projectID: projectID),
               record.oracle != nil {
                return true
            }
            // 故事页落定了本集梗概，或至少定下了他要什么，也可以直接起戏
            if let journey = (try? StoryJourneyStore.read(store: store)) ?? StoryJourneyStore.read(projectID: projectID),
               journey.state(of: .stake) == .settled {
                return true
            }
        }
        let text = branch == nil ? instructionDraft : followupDraft
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var hasUnsentInput: Bool {
        let writingInputs = branch == nil
            ? [instructionDraft, preservationDraft, stopAtDraft] : [followupDraft]
        return (writingInputs + [decisionDraft]).contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    var needsRequestRecovery: Bool { !isSending && branch?.status == .generating }
    var needsReceiptRecovery: Bool {
        guard let status = branch?.status else { return false }
        return [.applying, .reverting].contains(status)
    }
    var candidateMatchesSource: Bool {
        hasCandidate && candidateDraft.utf16.elementsEqual(originalText.utf16)
    }
    var isDeletion: Bool { hasCandidate && candidateDraft.isEmpty && !originalText.isEmpty }
    var canAdopt: Bool {
        hasCandidate && !candidateMatchesSource && canContinue && !isSending && !sourceHasChanged && !referenceReviewRequired
            && (writingGoal == nil || !candidateDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    var canUndo: Bool { isApplied && !isSending }
    var latestReply: String {
        if let discussionRecord { return discussionRecord.reply }
        if let contextRecord { return contextRecord.reply }
        guard let branch else { return "" }
        if branch.activeRevision == nil { return branch.messages.last(where: { $0.role == .assistant })?.text ?? "" }
        var cursor = branch.activeRevision
        while let revision = cursor {
            if !revision.reply.isEmpty { return revision.reply }
            cursor = branch.revisions.first { $0.id == revision.parentRevisionID }
        }
        return ""
    }
    var readDocuments: [CreativeDocumentSnapshot] {
        let ids = Set(branch?.activeRevision?.changeSet.readSet.map(\.documentID) ?? [])
        return sourceDocuments.filter { ids.contains($0.documentID) }
    }

    func restore(currentDocuments: [CreativeDocumentSnapshot]) throws {
        try refreshDecisions()
        history = try CreativeRevisionStore.list(projectID: projectID, documentID: documentID, store: store)
        guard let saved = history.first else { return }
        try load(saved, currentDocuments: currentDocuments)
    }

    func load(_ saved: CreativeRevisionBranch, currentDocuments: [CreativeDocumentSnapshot]) throws {
        try flushCandidateEdits()
        stop()
        guard let fresh = try CreativeRevisionStore.load(id: saved.id, projectID: projectID,
                                                         documentID: documentID, store: store) else {
            throw WorkbenchError.message("这轮候选已不在保存目录中，请重新打开历史。")
        }
        branch = fresh
        // Keep every displayed field on the same branch even if saving a
        // recovered pending state fails below.
        useBranchCapture()
        let recovered = try CreativeRevisionPolicy.recover(fresh, currentDocuments: currentDocuments)
        if recovered != fresh { try persist(recovered) }
        if let recoveryError = recovered.errorMessage { errorMessage = recoveryError }
        if let current = currentDocuments.first(where: { $0.documentID == documentID }) {
            noteDocumentChanged(current.text)
        }
        refreshReferenceState()
        statusMessage = "已打开保存的这一轮；不会自动重新发送请求。"
    }

    /// Retry only the durable state transition after a failed save. This never
    /// sends a request or replays the formal-text write.
    func resume(currentDocuments: [CreativeDocumentSnapshot]) throws {
        if !isSending, let branch {
            let recovered = try CreativeRevisionPolicy.recover(branch, currentDocuments: currentDocuments)
            if recovered != branch {
                try persist(recovered)
                errorMessage = recovered.errorMessage ?? ""
            }
        }
        try refreshDecisions()
        if let current = currentDocuments.first(where: { $0.documentID == documentID }) {
            noteDocumentChanged(current.text)
        }
        refreshReferenceState()
    }

    func capture(sources: [CreativeDocumentSnapshot], range: NSRange,
                 scope: CreativeCaptureScope, title: String) throws {
        try flushCandidateEdits()
        stop()
        guard !needsRequestRecovery else {
            throw WorkbenchError.message("上一轮停止状态还未保存，请先重试保存停止状态，再开始新一轮。")
        }
        if needsReceiptRecovery { try resume(currentDocuments: sources) }
        guard !needsReceiptRecovery else {
            throw WorkbenchError.message("上一轮采用或撤销回执还未完成，请先恢复回执，再开始新一轮。")
        }
        guard let source = sources.first(where: { $0.documentID == documentID }) else {
            throw WorkbenchError.message("当前文档不在项目中，请重新打开。")
        }
        _ = try CreativeScopeCapture.excerpt(in: source.text, range: range)
        let goal = scope.writingKind.map { CreativeWritingGoal(kind: $0) }
        if let goal {
            try CreativeWritingScopePolicy.validate(goal: goal, range: CreativeTextRange(range), text: source.text)
        }
        guard range.length <= CreativeWritingContextBuilder.maximumSelectionUTF16 else {
            throw WorkbenchError.message("这个范围超过单次试写预算。请选一场戏或更短的片段，其他正文会继续作为上下文检索。")
        }
        let protections = try CreativeScopeCapture.protectedSpans(in: source, scope: range,
            locks: TextSpanLockStore.load(store))
        let nextIntentID = UUID()
        let nextDecisions = try CreativeAuthorDecisionStore.applicable(projectID: projectID,
            documentID: documentID, intentID: nextIntentID, store: store)
        // Finish every fallible read before replacing an unsent writing draft.
        branch = nil
        draftIntentID = nextIntentID
        sourceDocuments = sources
        capturedRange = CreativeTextRange(range)
        protectedSpans = protections
        scopeTitle = scope.title
        documentTitle = title
        instructionDraft = ""
        writingGoal = goal
        stopAtDraft = ""
        reachDraft = .exchange
        preservationDraft = ""
        followupDraft = ""
        candidateDraft = ""
        candidateElements = []
        savedCandidateElements = []
        sourceHasChanged = false
        referenceChanges = []
        referenceCheckError = ""
        referenceFingerprint = nil
        reviewedReferenceFingerprint = nil
        errorMessage = ""
        switch goal?.kind {
        case .beginning: statusMessage = "从一句对白、一个画面或一个困境开始，先试写一小场。"
        case .continuation: statusMessage = "接住已采用的正文，下一段只会追加到本集末尾。"
        case .insertion: statusMessage = "在光标所在段落之后试一笔，前后原文保持不动。"
        case nil: statusMessage = "已取入当前原文。写下这一轮的意图，就可以开始。"
        }
        contextRecord = nil
        discussionRecord = nil
        discussionReadDocumentIDs = []
        decisions = nextDecisions
    }

    /// `elements`, when given, are the author's element choices on exactly
    /// this text; without them earlier choices stay bound to their own text.
    func updateCandidate(_ text: String, elements: [ProposalElementChoice]? = nil) {
        guard !isSending, canContinue, hasCandidate else { return }
        candidateDraft = text
        if let elements { setElements(CreativeCandidateElements(candidate: text, choices: elements)) }
        editSaveTask?.cancel()
        let expectedBranchID = branch?.id
        editSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self, self.branch?.id == expectedBranchID else { return }
            do { try self.flushCandidateEdits() }
            catch { self.errorMessage = error.localizedDescription }
        }
    }

    func flushCandidateEdits() throws {
        editSaveTask?.cancel()
        editSaveTask = nil
        guard let branch else { return }
        var saved = false
        if hasManualEdits {
            try CreativeCandidateDraftStore.save(candidateDraft, for: branch, store: store)
            guard let source = sourceDocuments.first(where: { $0.documentID == documentID }),
                  let capturedRange else { throw WorkbenchError.message("本轮原文范围缺失。") }
            let normalized = try CreativeCandidateNormalizer.replacement(candidateDraft,
                range: capturedRange, source: source, writingGoal: branch.intent.writingGoal)
            // Normalizing can move or rewrite lines; element choices follow
            // the lines that survive instead of pointing at stale offsets.
            if normalized != candidateDraft,
               let carried = candidateElements.first(where: { $0.refers(to: candidateDraft) })?
                .carried(from: candidateDraft, to: normalized) {
                setElements(carried)
            }
            candidateDraft = normalized
            if hasManualEdits {
                try persist(CreativeRevisionPolicy.editCandidate(branch, replacement: normalized))
                // The candidate count also prevents an obsolete draft from resurfacing
                // if optional cleanup fails and the author later selects its old parent.
                try? CreativeCandidateDraftStore.clear(for: branch, store: store)
                discussionRecord = nil
                statusMessage = candidateMatchesSource ? "这份手改与原稿相同，无需采用；可以继续试写。" : "手改已保存到本轮候选。"
            } else {
                try CreativeCandidateDraftStore.clear(for: branch, store: store)
            }
            saved = true
        }
        if try saveCandidateElements() { saved = true }
        if saved { CreativeSessionRecoveryCache.discard(self) }
    }

    /// Element choices the author made for exactly this candidate text.
    func elementChoices(for candidate: String) -> [ProposalElementChoice]? {
        candidateElements.first { $0.refers(to: candidate) }?.choices
    }

    private func setElements(_ set: CreativeCandidateElements) {
        candidateElements.removeAll { $0.candidateHash == set.candidateHash }
        candidateElements.append(set)
    }

    /// Keeps one set per text this round still has: each candidate version
    /// and the live draft. Sets for half-typed texts in between are dropped.
    private func saveCandidateElements() throws -> Bool {
        guard let branch else { return false }
        let texts = Set((branch.revisions.compactMap(\.candidateText) + [candidateDraft]).map(LockedBundleStore.hash))
        let kept = candidateElements.filter { texts.contains($0.candidateHash) }
            .sorted { $0.candidateHash < $1.candidateHash }
        candidateElements = kept
        guard kept != savedCandidateElements else { return false }
        try CreativeCandidateElementStore.save(kept, for: branch, store: store)
        savedCandidateElements = kept
        return true
    }

    func selectCandidate(_ revisionID: UUID) {
        guard !isSending else { return }
        do {
            try flushCandidateEdits()
            guard let branch else { return }
            try persist(CreativeRevisionPolicy.selectCandidate(branch, revisionID: revisionID))
            candidateDraft = self.branch?.activeRevision?.candidateText ?? ""
            contextRecord = nil
            discussionRecord = nil
            if let saved = self.branch {
                contextRecord = try CreativeSessionContextStore.latest(for: saved, store: store)
                discussionRecord = try CreativeSessionContextStore.latestDiscussion(for: saved, store: store)
            }
            errorMessage = ""
            refreshReferenceState()
            statusMessage = "已恢复这份候选，没有重新请求 AI。"
        } catch {
            discussionReadDocumentIDs.formUnion(sourceDocuments.map(\.documentID))
            errorMessage = error.localizedDescription
        }
    }

    func send(settings: AISettingsStore, instruction override: String? = nil) {
        if needsRequestRecovery { stop() }
        guard !isSending, canContinue else { return }
        var instruction = (override ?? (branch == nil ? instructionDraft : followupDraft))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if instruction.isEmpty, override == nil, branch == nil, writingGoal?.kind == .continuation {
            if reachDraft == .episode {
                instruction = "承接已采用的正文，按本集大纲写完本集。"
            } else {
                instruction = stopAtDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "承接已采用的正文，先写一个动作及回应。"
                    : "承接已采用的正文，继续写到我指定的事件。"
            }
        }
        if instruction.isEmpty, override == nil, branch == nil, writingGoal?.kind == .insertion {
            instruction = reachDraft == .bridge
                ? "补全前后之间的戏：从前文最后一刻接起，一直写到能直接接上后文。"
                : "在这里接一笔：一个动作及回应，与前后原文直接衔接。"
        }
        let baguaRecord = (try? BaguaRitualStore.read(store: store)) ?? BaguaRitualStore.read(projectID: projectID)
        let journeyRecord = (try? StoryJourneyStore.read(store: store)) ?? StoryJourneyStore.read(projectID: projectID)
        if instruction.isEmpty, override == nil, branch == nil, writingGoal?.kind == .beginning,
           let journeyRecord, journeyRecord.state(of: .stake) == .settled {
            // 故事页的设计在先：有本集梗概就照它起戏，没有就照定下的人与事
            let ep = episodeOrdinal ?? 1
            if let outline = journeyRecord.episodes.first(where: { $0.episode == ep }),
               journeyRecord.state(of: .episode(ep)) == .settled {
                instruction = "照故事页第\(ep)集《\(outline.title)》的梗概起戏（情境：\(outline.situation)；交锋：\(outline.conflict)；收尾：\(outline.close)）"
                    + (ep > 1 ? "，从上一集的结尾接起，不重复前面的集" : "") + "，按 Final Draft 格式写本集开场正文。"
            } else if let who = journeyRecord.who, let stake = journeyRecord.stake {
                instruction = "照故事页定下的人与事起戏（\(who.name)：\(who.task)；他要的：\(stake.want)）"
                    + (ep > 1 ? "，承接上一集，不重复前面的集" : "") + "，按 Final Draft 格式写第\(ep)集开场正文。"
            }
        }
        if instruction.isEmpty, override == nil, branch == nil, writingGoal?.kind == .beginning {
            if let oracle = baguaRecord?.oracle, !oracle.mainBrain.isEmpty {
                let ep = episodeOrdinal ?? 1
                if let epOutline = baguaRecord?.episodeOutlines.first(where: { $0.episode == ep }) {
                    if ep > 1 {
                        instruction = "依据八卦周天分集纪第\(ep)集《\(epOutline.title)》（开场情境：\(epOutline.situation)；核心动作：\(epOutline.conflict)；集末留扣：\(epOutline.cliffhanger)），直接承接上一集结尾事件，按照 Final Draft 格式撰写第\(ep)集开场正文，严禁重复前集内容。"
                    } else {
                        instruction = "依据八卦周天分集纪第1集《\(epOutline.title)》（开场情境：\(epOutline.situation)；核心动作：\(epOutline.conflict)；集末留扣：\(epOutline.cliffhanger)），按照 Final Draft 格式撰写开场正文。"
                    }
                } else {
                    let matchingStaging = baguaRecord?.stagings.first(where: { s in
                        s.episodeRange.contains("第\(ep)集") || s.episodeRange.contains("第\(ep)出") || s.foldIndex == min(ep, 8)
                    }) ?? baguaRecord?.stagings.first
                    let sceneTitle = matchingStaging?.title ?? "第\(ep)折出目"
                    if ep > 1 {
                        instruction = "依据八卦周天演算法则（一人一事立主脑：\(oracle.mainBrain)）及第\(ep)集出目（\(sceneTitle)），承接上集剧情，按照 Final Draft 格式撰写第\(ep)集开场正文，严禁重复前集内容。"
                    } else {
                        instruction = "依据八卦周天演算法则（一人一事立主脑：\(oracle.mainBrain)）及排场录（\(sceneTitle)），按照 Final Draft 格式撰写开场正文。"
                    }
                }
            }
        }
        guard !instruction.isEmpty else {
            errorMessage = writingGoal?.kind == .beginning ? "写下一句对白、一个画面或一个人物困境，就能起戏。" : "写下这一笔想怎样改。"
            return
        }
        guard instruction.count <= 8_000 else {
            errorMessage = "请把这一笔要求缩短到 8,000 字以内。"
            return
        }
        do {
            try flushCandidateEdits()
            try refreshDecisions()
            let notes = try CreativeStoryMemoryStore.applicable(projectID: projectID, documentID: documentID, store: store)
            let noteSnapshot = notes.isEmpty ? nil : notes
            // Every request carries the 资料 as it is now; its entries bind the model.
            let materials = try StoryMaterialCatalog.current(store: store, episode: episodeOrdinal)
            let materialSnapshot = materials.isEmpty ? nil : materials
            // And this episode's timeline as it is now. The free board is never read.
            let planSnapshot = try episodeOrdinal.flatMap { try StoryMaterialCatalog.episodePlan(store: store, episode: $0) }
            if branch == nil {
                guard let capturedRange else { throw WorkbenchError.message("请先取入所选文字或当前场景。") }
                let goal = writingGoal.map { CreativeWritingGoal(kind: $0.kind, stopAt: stopAtDraft, reach: reachDraft) }
                if let goal, let source = sourceDocuments.first(where: { $0.documentID == documentID }) {
                    try CreativeWritingScopePolicy.validate(goal: goal, range: capturedRange, text: source.text)
                }
                let preservations = preservationDraft.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let intent = CreativeIntent(id: draftIntentID, projectID: projectID, instruction: instruction, mode: mode,
                    scope: [CreativeWriteScope(documentID: documentID, range: capturedRange)],
                    preservations: preservations, protectedSpans: protectedSpans, decisions: decisions,
                    writingGoal: goal, storyNotes: noteSnapshot, storyMaterials: materialSnapshot,
                    episodePlan: planSnapshot, baguaRitual: baguaRecord, storyJourney: journeyRecord, episodeOrdinal: episodeOrdinal)
                let newBranch = CreativeRevisionBranch(projectID: projectID, documentID: documentID,
                    sourceDocuments: sourceDocuments, intent: intent)
                try persist(newBranch)
                writingGoal = goal
            }
            guard let branch else { return }
            let token = UUID()
            try persist(CreativeRevisionPolicy.beginGeneration(branch, requestText: instruction, requestID: token))
            guard let requestBranch = self.branch else { return }
            let proposal = requestBranch.activeRevision == nil ? nil : candidateDraft
            let requestIntent = CreativeIntent(id: requestBranch.intent.id, projectID: projectID,
                instruction: requestBranch.intent.instruction, mode: requestBranch.intent.mode,
                scope: requestBranch.intent.scope, preservations: requestBranch.intent.preservations,
                protectedSpans: requestBranch.intent.protectedSpans, decisions: decisions,
                writingGoal: requestBranch.intent.writingGoal, storyNotes: noteSnapshot,
                storyMaterials: materialSnapshot, episodePlan: planSnapshot, baguaRitual: baguaRecord,
                storyJourney: journeyRecord, episodeOrdinal: episodeOrdinal)
            let discussionDependencies = discussionReadDocumentIDs
            let provider = settings.provider
            let model = settings.selectedModel
            requestID = token
            isSending = true
            // The stroke goes first: background 正文整理 stops and waits.
            StoryDigestCoordinator.shared.strokeStarted(self)
            progressMessage = "准备当前 AI 连接…"
            errorMessage = ""
            statusMessage = ""
            followupDraft = ""
            requestTask = Task { @MainActor [weak self] in
                guard let self else { return }
                defer {
                    if self.requestID == token {
                        self.isSending = false
                        self.requestID = nil
                        self.requestTask = nil
                        StoryDigestCoordinator.shared.strokeFinished()
                    }
                }
                do {
                    try Task.checkCancellation()
                    let route = try await Self.route(settings: settings, provider: provider, model: model)
                    try Task.checkCancellation()
                    guard self.isCurrentRequest(token, branchID: requestBranch.id) else { return }
                    let conversation = requestBranch.messages.map {
                        ChatMessage(role: $0.role == .author ? "user" : "assistant", content: $0.text)
                    }
                    let response = try await CreativeWritingService.respond(
                        intent: requestIntent, sources: requestBranch.sourceDocuments,
                        conversation: conversation, currentProposal: proposal, store: self.store,
                        client: route.client, requestID: token,
                        progress: { [weak self] message in
                            guard let self, self.isCurrentRequest(token, branchID: requestBranch.id) else { return }
                            self.progressMessage = message
                        })
                    try Task.checkCancellation()
                    guard self.isCurrentRequest(token, branchID: requestBranch.id),
                          let liveBranch = self.branch else { return }
                    if let replacement = response.replacement {
                        guard let scope = requestBranch.intent.scope.first,
                              scope.documentID == self.documentID,
                              let source = requestBranch.sourceDocuments.first(where: { $0.documentID == self.documentID }) else {
                            throw WorkbenchError.message("本轮写入范围不完整，原稿没有改变。")
                        }
                        let normalized = try CreativeCandidateNormalizer.replacement(replacement,
                            range: scope.range, source: source, writingGoal: requestBranch.intent.writingGoal)
                        if requestBranch.intent.writingGoal != nil,
                           normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            throw WorkbenchError.message("模型没有给出可采用的新正文；已有正文和候选保留，请调整这次想写什么。")
                        }
                        let generated = try CreativeRevisionPolicy.replacementChangeSet(
                            intent: requestBranch.intent, sources: requestBranch.sourceDocuments,
                            documentID: self.documentID, range: scope.range, replacement: normalized)
                        // Full episode manifests may be used to locate material. Only
                        // actually read text, the target, and protected spans are dependencies.
                        let readIDs = Self.readDocumentIDs(response.readDocumentIDs, continuing: requestBranch)
                            .union(discussionDependencies)
                        let changeSet = try CreativeRevisionPolicy.restrictingReadSet(generated,
                            to: readIDs, intent: requestBranch.intent, sources: requestBranch.sourceDocuments)
                        let next = try CreativeRevisionPolicy.appendCandidate(liveBranch,
                            changeSet: changeSet, reply: response.reply, requestText: instruction,
                            source: .ai, provider: route.provider,
                            model: route.model, requestID: token)
                        let context = self.makeContextRecord(response, branch: next, requestID: token,
                            candidateRevisionID: next.activeRevisionID, requestIntent: requestIntent,
                            readDocumentIDs: readIDs, kind: .candidate)
                        try CreativeSessionContextStore.save(context, store: self.store)
                        try self.persist(next)
                        self.contextRecord = context
                        self.discussionRecord = nil
                        self.discussionReadDocumentIDs = readIDs
                        self.candidateDraft = self.branch?.activeRevision?.candidateText ?? ""
                        self.refreshReferenceState()
                        self.statusMessage = "试写已保存。可以直接手改，或接着提出下一笔要求。" + self.checkNote(for: instruction)
                    } else {
                        let readIDs = Self.readDocumentIDs(response.readDocumentIDs, continuing: requestBranch)
                            .union(discussionDependencies)
                        let next = try CreativeRevisionPolicy.finishDiscussion(liveBranch,
                            reply: response.reply, requestID: token)
                        let context = self.makeContextRecord(response, branch: next,
                            requestID: token, candidateRevisionID: next.activeRevisionID,
                            requestIntent: requestIntent, readDocumentIDs: readIDs, kind: .discussion)
                        try CreativeSessionContextStore.save(context, store: self.store)
                        try self.persist(next)
                        self.discussionRecord = context
                        self.discussionReadDocumentIDs = readIDs
                        self.statusMessage = "讨论已保存；正式正文没有改动。"
                    }
                } catch {
                    guard self.isCurrentRequest(token, branchID: requestBranch.id),
                          let liveBranch = self.branch else { return }
                    let reason = Task.isCancelled ? "这次请求已停止，已有候选保留。" : error.localizedDescription
                    do {
                        try self.persist(CreativeRevisionPolicy.failGeneration(liveBranch,
                            requestID: token, reason: reason))
                    } catch { self.errorMessage = "保存请求状态失败：\(error.localizedDescription)" }
                    if self.errorMessage.isEmpty { self.errorMessage = reason }
                    self.followupDraft = instruction
                }
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func tryAnother(settings: AISettingsStore) {
        send(settings: settings,
             instruction: "在本轮意图、保留条件和已有决定的范围内，换一种人物行动或场面处理再试一版。请给出具体正文，不要只替换同义词。")
    }

    /// Refresh the reference inputs without recapturing a different selection
    /// or dropping the author's original preservation and stopping rules.
    func retryWithCurrentReferences(settings: AISettingsStore) {
        guard !sourceHasChanged else {
            errorMessage = "正文已变化，请先按现在的正文重新选择试写范围。"
            return
        }
        send(settings: settings,
             instruction: "依据这次提供的当前资料、大纲、作者决定与故事记忆，重新完成本轮试写要求。保留原有作用范围、必须保留的内容、写作方式与停止位置；核对已有试稿与最新设定的差异，不沿用已经失效的设定。请给出一份完整试稿。")
    }

    func inspectImpacts(settings: AISettingsStore) {
        send(settings: settings,
             instruction: "先不改正文。请围绕当前候选和本轮决定查找可能受影响的其他分集，给出实际原文出处、因果或人物认知的疑点，以及作者需要判断的戏剧代价。没有读取或不能确定的部分明确说明，不要声称全剧检查通过。proposal 返回 null。")
    }

    func saveDecision() {
        let text = decisionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        stop()
        do {
            let scope: CreativeDecisionScope
            switch decisionScope {
            case .round: scope = .intent(branch?.intent.id ?? draftIntentID)
            case .document: scope = .document(documentID)
            case .project: scope = .project(projectID)
            }
            _ = try CreativeAuthorDecisionStore.save(CreativeAuthorDecision(projectID: projectID,
                scope: scope, text: text, sourceRevisionID: branch?.activeRevisionID),
                projectID: projectID, store: store)
            try refreshDecisions()
            decisionDraft = ""
            statusMessage = "已记住你的决定，会从下一次请求开始使用。"
            errorMessage = ""
        } catch { errorMessage = error.localizedDescription }
    }

    func removeDecision(_ decision: CreativeAuthorDecision) {
        stop()
        do {
            try CreativeAuthorDecisionStore.remove(id: decision.id, projectID: projectID, store: store)
            lastRemovedDecision = decision
            try refreshDecisions()
            statusMessage = "这条决定已停止生效，过去请求的记录仍然保留。"
        } catch { errorMessage = error.localizedDescription }
    }

    func restoreLastDecision() {
        guard let lastRemovedDecision else { return }
        stop()
        do {
            _ = try CreativeAuthorDecisionStore.restore(id: lastRemovedDecision.id, projectID: projectID, store: store)
            self.lastRemovedDecision = nil
            try refreshDecisions()
            statusMessage = "已恢复这条作者决定。"
        } catch { errorMessage = error.localizedDescription }
    }

    private func refreshDecisions() throws {
        decisions = try CreativeAuthorDecisionStore.applicable(projectID: projectID,
            documentID: documentID, intentID: branch?.intent.id ?? draftIntentID, store: store)
        refreshReferenceState()
    }

    /// Called after settings writes, when returning to this document, and at
    /// the final adoption boundary. This does not rerun an AI request.
    func refreshReferenceState() {
        guard let branch, hasCandidate, !isApplied, !isReverted else {
            referenceChanges = []
            referenceCheckError = ""
            referenceFingerprint = nil
            reviewedReferenceFingerprint = nil
            return
        }
        do {
            let current = try CreativeReferenceSnapshot(projectID: projectID, documentID: documentID,
                intentID: branch.intent.id, episode: episodeOrdinal, store: store)
            let basis: String
            if let record = contextRecord, let intent = record.requestIntent {
                referenceChanges = current.changes(since: CreativeReferenceSnapshot(intent: intent))
                basis = record.requestID.uuidString
            } else {
                referenceChanges = ["这份旧试稿没有完整的生成时设定记录，无法确认资料、大纲和作者决定是否变化。"]
                basis = branch.activeRevisionID?.uuidString ?? branch.id.uuidString
            }
            let fingerprint = try current.fingerprint(basis: basis)
            if referenceFingerprint != fingerprint { reviewedReferenceFingerprint = nil }
            referenceFingerprint = fingerprint
            referenceCheckError = ""
        } catch {
            referenceFingerprint = nil
            reviewedReferenceFingerprint = nil
            referenceCheckError = "暂时无法核对当前资料，不能留下试稿。请检查资料后重试。（\(error.localizedDescription)）"
        }
    }

    /// Acknowledges only the changes already shown. If another write happened
    /// since the notice was displayed, show its new state before allowing keep.
    func acknowledgeReferenceChanges() {
        let displayedFingerprint = referenceFingerprint
        refreshReferenceState()
        guard referenceCheckError.isEmpty, let fingerprint = referenceFingerprint,
              displayedFingerprint == fingerprint, !referenceChanges.isEmpty else { return }
        reviewedReferenceFingerprint = fingerprint
        if errorMessage.hasSuffix("请先核对这些变化，或根据现在的设定再试。正文没有改动。") {
            errorMessage = ""
        }
    }

    func report(_ error: Error) {
        errorMessage = error.localizedDescription
    }

    /// A new stroke starts without the previous round's complaint on it.
    func clearError() {
        errorMessage = ""
    }

    func stop() {
        let token = requestID ?? branch?.requestID
        if requestID != nil { StoryDigestCoordinator.shared.strokeFinished() }
        requestID = nil
        requestTask?.cancel()
        requestTask = nil
        isSending = false
        guard let token, let branch, branch.requestID == token else { return }
        if followupDraft.isEmpty { followupDraft = branch.pendingInstruction ?? "" }
        do {
            try persist(CreativeRevisionPolicy.interrupt(branch, requestID: token))
            errorMessage = ""
            statusMessage = "这次请求已停止，已完成的候选和手改保留。"
        } catch { errorMessage = "保存停止状态失败：\(error.localizedDescription)\n请求已在本机停止，可重试保存停止状态。" }
    }

    @discardableResult
    func suspend() -> Bool {
        var saved = true
        do { try flushCandidateEdits() }
        catch {
            errorMessage = "手改尚未形成可采用候选：\(error.localizedDescription)\n已在本次打开期间保留；回到本集可以继续修改和重试保存。"
            saved = false
        }
        stop()
        if !saved || hasUnsentInput { CreativeSessionRecoveryCache.retain(self) }
        else { CreativeSessionRecoveryCache.discard(self) }
        return saved
    }

    func noteDocumentChanged(_ text: String) {
        guard let original = sourceDocuments.first(where: { $0.documentID == documentID }) else {
            sourceHasChanged = false
            return
        }
        let hash = LockedBundleStore.hash(text)
        sourceHasChanged = original.contentHash != hash
        reconcileCommittedText(text, hash: hash)
    }

    /// Native undo/redo may run while the inspector stays open. Reconcile only
    /// exact receipt hashes; an unrelated manual edit remains a conflict.
    private func reconcileCommittedText(_ text: String, hash: String) {
        guard let branch, let receipt = branch.adoptionReceipt else { return }
        let expected: [CreativeReadSetEntry]
        if branch.status == .applied { expected = receipt.before }
        else if branch.status == .reverted { expected = receipt.after }
        else { return }
        guard expected.count == 1, expected.first?.documentID == documentID,
              expected.first?.contentHash == hash else { return }
        do {
            let current = CreativeDocumentSnapshot(documentID: documentID, title: documentTitle, text: text)
            let recovered = try CreativeRevisionPolicy.recover(branch, currentDocuments: [current])
            if recovered != branch {
                try persist(recovered)
                statusMessage = recovered.status == .reverted
                    ? "编辑器已撤销本轮，原稿已恢复。" : "编辑器已重做本轮采用。"
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func adopt(currentDocuments: () throws -> [CreativeDocumentSnapshot],
               apply: (CreativePreparedChange) throws -> Void) {
        performCommit(reversing: false, currentDocuments: currentDocuments, apply: apply)
    }

    func undo(currentDocuments: () throws -> [CreativeDocumentSnapshot],
              apply: (CreativePreparedChange) throws -> Void) {
        performCommit(reversing: true, currentDocuments: currentDocuments, apply: apply)
    }

    private func performCommit(reversing: Bool,
                               currentDocuments: () throws -> [CreativeDocumentSnapshot],
                               apply: (CreativePreparedChange) throws -> Void) {
        guard !isSending else { return }
        errorMessage = ""
        do {
            try flushCandidateEdits()
            guard let branch else { return }
            if !reversing && candidateMatchesSource {
                throw WorkbenchError.message("当前候选与原稿相同，无需采用。")
            }
            let documents = try currentDocuments()
            if !reversing {
                refreshReferenceState()
                guard !referenceReviewRequired else {
                    throw WorkbenchError.message(referenceChangeMessage + "\n请先核对这些变化，或根据现在的设定再试。正文没有改动。")
                }
            }
            let prepared: CreativePreparedChange
            if reversing { prepared = try CreativeRevisionPolicy.prepareUndo(branch, currentDocuments: documents) }
            else { prepared = try CreativeRevisionPolicy.prepareAdoption(branch, currentDocuments: documents) }
            // A durable pending receipt precedes the only formal-text write.
            try persist(prepared.branch)
            try apply(prepared)
            guard let pending = self.branch else { return }
            let after = try currentDocuments()
            let completed: CreativeRevisionBranch
            if reversing { completed = try CreativeRevisionPolicy.finishUndo(pending, currentDocuments: after) }
            else { completed = try CreativeRevisionPolicy.finishAdoption(pending, currentDocuments: after) }
            try persist(completed)
            statusMessage = reversing ? "已撤销本轮，原稿已恢复，候选仍在历史中。" : "本轮已采用。原稿和候选均已保存，可以撤销本轮。"
        } catch {
            let failure = error.localizedDescription
            if let pending = branch, [.applying, .reverting].contains(pending.status),
               let current = try? currentDocuments(),
               let recovered = try? CreativeRevisionPolicy.recover(pending, currentDocuments: current) {
                do { try persist(recovered) }
                catch { errorMessage = "\(failure)\n回执恢复也未保存：\(error.localizedDescription)" }
            }
            if errorMessage.isEmpty { errorMessage = failure }
        }
    }

    /// The author's selected connection. A provider or model switch while it
    /// was being prepared stops this request instead of silently rerouting it.
    private static func route(settings: AISettingsStore, provider: AIProvider, model: String) async throws
        -> (client: any StoryAICompleting, provider: String, model: String) {
        #if DEBUG
        if CreativePreviewClient.isEnabled { return (CreativePreviewClient(), "preview", "canned") }
        #endif
        let configuration = try await settings.readyConfiguration(for: .draft)
        try Task.checkCancellation()
        guard settings.provider == provider, settings.selectedModel == model,
              configuration.provider == provider else {
            throw WorkbenchError.message("准备连接时 AI 服务或模型已切换，请按当前设置重新发送。")
        }
        return (DeepSeekClient(configuration: configuration), configuration.provider.rawValue, configuration.model)
    }

    private func isCurrentRequest(_ token: UUID, branchID: UUID) -> Bool {
        requestID == token && branch?.id == branchID && branch?.requestID == token
    }

    /// A proposal carries information from the requests that produced it, even
    /// when a later request does not retrieve those source windows again.
    static func readDocumentIDs(_ responseIDs: [UUID], continuing branch: CreativeRevisionBranch) -> Set<UUID> {
        Set(responseIDs)
            .union(branch.activeRevision?.changeSet.readSet.map(\.documentID) ?? [])
            .union(branch.intent.scope.map(\.documentID))
            .union(branch.intent.protectedSpans.map(\.documentID))
    }

    private func useBranchCapture() {
        guard let branch else { return }
        sourceDocuments = branch.sourceDocuments
        capturedRange = branch.intent.scope.first(where: { $0.documentID == documentID })?.range
        protectedSpans = branch.intent.protectedSpans
        writingGoal = branch.intent.writingGoal
        stopAtDraft = branch.intent.writingGoal?.stopAt ?? ""
        reachDraft = branch.intent.writingGoal?.reach ?? .exchange
        documentTitle = sourceDocuments.first(where: { $0.documentID == documentID })?.title ?? "剧本"
        scopeTitle = writingGoal?.kind.title
            ?? (capturedRange?.length == sourceDocuments.first(where: { $0.documentID == documentID })?.text.utf16.count
                ? "当前整集" : "本轮选段")
        instructionDraft = branch.intent.instruction
        draftIntentID = branch.intent.id
        preservationDraft = branch.intent.preservations.joined(separator: "\n")
        mode = branch.intent.mode
        candidateDraft = branch.activeRevision?.candidateText ?? ""
        followupDraft = branch.pendingInstruction ?? ""
        errorMessage = branch.errorMessage ?? ""
        contextRecord = nil
        discussionRecord = nil
        discussionReadDocumentIDs = []
        do {
            contextRecord = try CreativeSessionContextStore.latest(for: branch, store: store)
            discussionRecord = try CreativeSessionContextStore.latestDiscussion(for: branch, store: store)
            discussionReadDocumentIDs = try CreativeSessionContextStore.discussionReadDocumentIDs(for: branch, store: store)
        } catch {
            discussionReadDocumentIDs = Set(sourceDocuments.map(\.documentID))
            errorMessage = error.localizedDescription
        }
        do {
            if let draft = try CreativeCandidateDraftStore.load(for: branch, store: store) { candidateDraft = draft }
        } catch { errorMessage = error.localizedDescription }
        candidateElements = []
        savedCandidateElements = []
        do {
            candidateElements = try CreativeCandidateElementStore.load(for: branch, store: store)
            savedCandidateElements = candidateElements
        } catch { errorMessage = error.localizedDescription }
        decisions = []
        do {
            try refreshDecisions()
        } catch { errorMessage = error.localizedDescription }
    }

    private func makeContextRecord(_ response: CreativeWritingReply, branch: CreativeRevisionBranch,
                                   requestID: UUID, candidateRevisionID: UUID?,
                                   requestIntent: CreativeIntent,
                                   readDocumentIDs: Set<UUID>,
                                   kind: CreativeSessionContextKind) -> CreativeSessionContextRecord {
        CreativeSessionContextRecord(projectID: projectID, documentID: documentID,
            branchID: branch.id, candidateRevisionID: candidateRevisionID, requestID: requestID,
            createdAt: .now, contextFingerprint: response.contextFingerprint,
            evidence: response.evidence, coverage: response.coverage, requestIntent: requestIntent,
            inheritedReadDocumentIDs: readDocumentIDs.sorted { $0.uuidString < $1.uuidString },
            kind: kind, assistantMessageID: branch.messages.last(where: { $0.role == .assistant })?.id ?? requestID,
            reply: response.reply, referenceInventory: response.referenceInventory)
    }

    private func persist(_ updated: CreativeRevisionBranch) throws {
        let expected = branch?.id == updated.id ? branch?.revision : nil
        let saved = try CreativeRevisionStore.save(updated, store: store, expectedRevision: expected)
        branch = saved
        if let index = history.firstIndex(where: { $0.id == saved.id }) { history[index] = saved }
        else { history.insert(saved, at: 0) }
    }
}
