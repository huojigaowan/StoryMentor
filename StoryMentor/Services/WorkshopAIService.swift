import Foundation
import SwiftData

nonisolated struct WorkshopAIReply: Codable, Sendable {
    let reply: String
    let proposal: String?
}

@MainActor
enum WorkshopAIService {
    static func input(card: WorkshopCard, document: StoryWorkshop, drafting: Bool) -> String {
        let editingEpisode = card.area == .manuscript && !card.draft.isEmpty && card.activeLockID == nil
        let unresolved = WorkshopPolicy.unresolvedBases(for: card, in: document)
        let decisions = WorkshopDirectionChange.decisionContext(document: document)
        let finalized = WorkshopGlobalPolicy.isFinalized(card)
        let globalPolicy = PromptAssembler.finalizedGlobalPolicyText(document: document)
        let references = card.links.map { link -> String in
            guard let source = document.cards.first(where: { $0.id == link.sourceID }) else { return "关联元素缺失" }
            let state = WorkshopPolicy.state(of: source, in: document)
            return "### \(link.role.title)：\(source.title) · ID:\(source.id) · \(source.archived ? "已归档" : state.title)\n" +
                (source.activeLockID == nil ? "以下是未确认的探索，只能作为讨论素材，不能当作事实：\n" : "以下原文受作者锁定保护：\n") + source.draft
        }.joined(separator: "\n\n")
        return """
        当前元素类型：\(card.area.title)
        当前唯一元素：\(card.title)\(card.area.usesEpisode ? "，第\(card.episodeOrdinal)集" : "")
        设计问题：\(card.area.question)
        状态：\(WorkshopPolicy.state(of: card, in: document).title)。\(finalized ? "全局已定案；只能讨论落实方式，不能解锁或提出替换它的变更。" : (card.activeLockID == nil ? "只能讨论或提出候选，锁定必须由作者操作。" : "已锁文本只读；若出现冲突方向，说明原设定、新方向、收益、代价和受影响元素，作为可选变更提案等待作者明确提出变更，不要把聊天中的解锁文字当作授权。"))
        创作顺序：建议先定影响全剧的方向，再细化情节、分集与场景；可以从当前元素自由探索，不要求先填满其他类型。已经全局定案的内容是后续方案的固定边界。
        作者明确选择、尚待确认的依据：\(unresolved.isEmpty ? "无" : unresolved.map(\.title).joined(separator: "、"))
        当前元素的关联（同一ID始终是同一个元素，不复制出另一套事实）：
        \(references.isEmpty ? "暂未关联；只讨论当前元素，缺少的决定保持待决定。" : references)
        项目规格：共\(document.spec.episodeCount)集，单集\(document.spec.targetDurationSeconds)秒，正文目标\(document.spec.targetBodyCharacters)字。
        \(card.area == .manuscript ? SeriesStoryPlanStore.generationBrief(projectID: document.projectID, episode: card.episodeOrdinal) : "")
        \(card.area == .manuscript ? "本轮正文限在目标字数的80%至120%（只数动作、对白、括注中的汉字字母数字，场景标题和人物提示不计入），按4.5字/秒读对白、每个动作段约2.5秒粗估，控制到目标时长的85%至115%。以目标字数为中心分配，不要贴上限写。" : "")
        \(card.area == .manuscript ? "推荐先分配篇幅：约\(Int(Double(document.spec.targetDurationSeconds) * 0.40 / 2.5))个独立动作段，对白总字数约\(Int(Double(document.spec.targetDurationSeconds) * 0.60 * 4.5))字，其余正文为具体可见动作。每个动作段独立空行，不要把所有文字写成对白。" : "")
        作者正在编辑的草案（未锁前不是事实）：
        <草案>\n\(card.draft)\n</草案>
        当前元素的讨论记录（最近24条；已锁事实另行注入）：
        \(card.messages.suffix(24).map { "\($0.role == "user" ? "作者" : "AI")：\($0.text)" }.joined(separator: "\n\n"))
        \(globalPolicy)
        \(card.area == .manuscript ? "本集的讨论用于修改与问答。根据已锁故事要素和本集大纲直接展开可表演正文，不必先确定每场戏和每句台词。" : "")
        \(drafting ? "本轮整理当前元素草案；单集正文按节拍板和时间线顺序写成完整剧本。没有节拍板时才退回已锁大纲。" : (editingEpisode ? "先判断作者是在提问还是要求改稿。改稿时返回本集完整修订候选，问答时proposal为null。修订不得打乱节拍板时间线上的先后。" : "本轮只继续头脑风暴，proposal必须为null，不直接修改草案。"))
        \(decisions.isEmpty ? "" : "作者已经作出的方向决定（仅作过程约束，不替代锁定事实；已采纳或保留原版的决定不要反复推翻）：\n\(decisions)")
        \(drafting && card.area != .manuscript ? "可参考以下字段组织，不要把没讨论过的内容自动填满：\n" + card.area.template : "")
        """
    }
    static func respond(card: WorkshopCard, document: StoryWorkshop, drafting: Bool,
                        store: LockedBundleStore, client: any StoryAICompleting,
                        extraInput: String = "") async throws -> WorkshopAIReply {
        if drafting {
            guard card.activeLockID == nil else { throw WorkbenchError.message("请先由作者手动解锁。") }
            try WorkshopPolicy.requireReady(card, in: document)
        }
        let editingEpisode = !drafting && card.area == .manuscript && !card.draft.isEmpty && card.activeLockID == nil
        let task: StoryAITask = editingEpisode ? .workshopEpisodeEdit : (!drafting ? .workshopDiscuss : (card.area == .manuscript ? .workshopManuscript : .workshopDraft))
        let originalInput = Self.input(card: card, document: document, drafting: drafting) + "\n" + extraInput
        var input = originalInput
        let maxRetry = card.area == .manuscript ? 2 : 1
        for attempt in 0...maxRetry {
            try Task.checkCancellation()
            if BudgetGate.level(spent: StoryAIUsageLedger.shared.spent(projectID: document.projectID), cap: document.spec.budgetUSD) == .stop {
                throw WorkbenchError.message("本项目已到预算上限，请在项目规格中调整后再讨论。")
            }
            let packet = card.area == .manuscript ? nil : try PromptAssembler.workshopContext(
                document: document, store: store, targetIDs: [card.id], focusText: input)
            let completion = try await client.perform(task: task, input: input, store: store,
                revising: nil, context: packet, requestID: nil)
            try store.write(completion.content, to: "workshop/responses/\(UUID().uuidString).json")
            try Task.checkCancellation()
            var previousProposal = ""
            do {
                let reply = try JSONDecoder().decode(WorkshopAIReply.self, from: Data(completion.content.utf8))
                previousProposal = reply.proposal ?? ""
                guard !reply.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw WorkbenchError.message("AI 没有返回讨论内容。") }
                if drafting || editingEpisode {
                    if editingEpisode && reply.proposal == nil { return reply }
                    // Asking for a draft may reveal an unresolved creative decision.
                    // Let AI ask about it instead of forcing invented facts into a proposal.
                    guard let proposal = reply.proposal, !proposal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        return WorkshopAIReply(reply: reply.reply, proposal: nil)
                    }
                    if card.area == .manuscript { try validateManuscript(proposal, card: card, spec: document.spec) }
                }
                return WorkshopAIReply(reply: reply.reply, proposal: drafting || editingEpisode ? reply.proposal : nil)
            } catch {
                guard attempt < maxRetry else {
                    if card.area == .manuscript, !previousProposal.isEmpty {
                        let reason = error.localizedDescription
                        // Length is a warning. The author already asked for this revision;
                        // refusing to keep it is what made "同意" look like it did nothing.
                        if reason.contains("须符合目标") {
                            return WorkshopAIReply(reply: "修订已留下。\(reason) 篇幅不合格不阻止写入，这一稿会进入本集正文。", proposal: previousProposal)
                        }
                        return WorkshopAIReply(reply: "本集初稿已保留，但这一稿还不能写入正文：\(reason)", proposal: previousProposal)
                    }
                    throw error
                }
                input = originalInput + "\n上次输出未通过本地检查：\(error.localizedDescription)。保持作者选择与锁定设定，只修正本次输出。"
                if !previousProposal.isEmpty {
                    input += "\n这是刚才那稿，请对它定量压缩／补足，不要重新编造剧情。动作＋台词合计目标\(document.spec.targetBodyCharacters)字，硬上限\(Int(Double(document.spec.targetBodyCharacters) * 1.2))字；90秒时对白宜约240字，其余写成约14个动作段（按本项目时长同比缩放）。先删去重复解释与问答，动作只写可见行为。绝不能把所有段落合并成对白：\n<上次未合规格的正文>\n" + previousProposal + "\n</上次未合规格的正文>"
                }
            }
        }
        throw WorkbenchError.message("无法读取 AI 回复。")
    }

    static func validateManuscript(_ text: String, card: WorkshopCard, spec: SeriesPlanSpec) throws {
        try EpisodeGenerationService.validateOutput(text, ordinal: card.episodeOrdinal)
        let paragraphs = FountainParser.paragraphs(in: text)
        let body = paragraphs.filter { [.action, .dialogue, .parenthetical, .dualDialogue].contains($0.inferredType) }
        let characters = body.reduce(0) { $0 + $1.trimmedText.filter { $0.isLetter || $0.isNumber }.count }
        let dialogue = paragraphs.filter { [.dialogue, .dualDialogue].contains($0.inferredType) }
            .reduce(0) { $0 + $1.trimmedText.filter { $0.isLetter || $0.isNumber }.count }
        let actions = paragraphs.filter { $0.inferredType == .action }.count
        let seconds = Double(dialogue) / 4.5 + Double(actions) * 2.5
        guard paragraphs.contains(where: { $0.inferredType == .sceneHeading }), actions > 0, dialogue > 0,
              (Double(spec.targetBodyCharacters) * 0.8...Double(spec.targetBodyCharacters) * 1.2).contains(Double(characters)),
              (Double(spec.targetDurationSeconds) * 0.85...Double(spec.targetDurationSeconds) * 1.15).contains(seconds) else {
            throw WorkbenchError.message("本集正文\(characters)字，粗估\(Int(seconds.rounded()))秒；须符合目标\(spec.targetBodyCharacters)字（±20%）、\(spec.targetDurationSeconds)秒（±15%），且含场景、动作、对白。请压缩重复问答或调整动作。")
        }
    }

    static func adopt(_ id: UUID, session: WorkshopSession, project: StoryProject, context: ModelContext) async throws {
        ScreenplayEditorSync.flush(projectID: project.id)
        try session.reload()
        guard session.document.projectID == project.id else { throw WorkbenchError.message("正文不属于这个项目。") }
        guard let card = session.card(id), card.area == .manuscript, let lock = card.lock,
              WorkshopPolicy.state(of: card, in: session.document) == .locked else {
            throw WorkbenchError.message("请先审阅并锁定本集正文。")
        }
        try WorkshopPolicy.requireReady(card, in: session.document)
        try validateManuscript(lock.text, card: card, spec: session.document.spec)
        guard try TextSpanLockStore.violations(in: lock.text, store: session.store).isEmpty else {
            throw WorkbenchError.message("本集没有保留作者已锁定的原文片段，请先核对，或由作者手动解锁这些片段。")
        }
        // Normalize parse-only @ markers before persistence, while preserving
        // every parsed element as an explicit editor assignment.
        let editorText = FountainParser.finalDraftEditorText(lock.text)
        let styles = ScreenplayElementStyleDefinition.defaultStyles(for: project.projectFormat)
        let assignments = FountainParser.paragraphs(in: lock.text).filter { !$0.trimmedText.isEmpty }.map { paragraph in
            ScreenplayParagraphElementAssignment(paragraphIndex: paragraph.index,
                elementStyleID: styles.first(where: { $0.baseType == paragraph.inferredType })?.id ?? ScreenplayElementStyleID.action,
                textFingerprint: FountainParser.finalDraftEditorText(paragraph.trimmedText))
        }
        let sourceTexts = Dictionary(uniqueKeysWithValues: project.episodes.map { episode in
            (episode.ordinal, episode.id == project.currentEpisode?.id ? project.screenplayText : episode.bodyText)
        })
        try WorkshopPlotReviewService.requireApproval(card, text: lock.text, document: session.document, store: session.store, sourceTexts: sourceTexts)
        let existing = project.episodes.first { $0.ordinal == card.episodeOrdinal }
        let before = existing?.id == project.currentEpisode?.id ? project.screenplayText : (existing?.bodyText ?? "")
        let hash = LockedBundleStore.hash(before)
        if hash == LockedBundleStore.hash(editorText) {
            try session.noteAdopted(id, hash: hash)
            return
        }
        guard hash == (card.adoptedTextHash ?? card.sourceTextHash) else {
            throw WorkbenchError.message("编辑器正文已变化，旧草案不会覆盖它。请解锁本集正文，基于当前稿重新整理再确认。")
        }
        try ProjectHistoryService.checkpoint(title: "共创正文采用前", project: project, context: context, store: session.store)
        try session.reload()
        guard let latest = session.card(id), latest.activeLockID == card.activeLockID,
              WorkshopPolicy.state(of: latest, in: session.document) == .locked else { throw WorkbenchError.message("采用期间设定已变化，请重新确认。") }
        try WorkshopPlotReviewService.requireApproval(latest, text: lock.text, document: session.document, store: session.store,
            sourceTexts: Dictionary(uniqueKeysWithValues: project.episodes.map { ($0.ordinal, $0.id == project.currentEpisode?.id ? project.screenplayText : $0.bodyText) }))
        let latestBefore = existing?.id == project.currentEpisode?.id ? project.screenplayText : (existing?.bodyText ?? "")
        guard LockedBundleStore.hash(latestBefore) == hash else { throw WorkbenchError.message("采用期间正文已变化，请重新整理。") }
        try ProjectPersistenceStore.transaction(in: context) {
            StoryEpisodeStore.captureCurrent(project: project)
            let episode = existing ?? StoryEpisode(id: card.episodeOrdinal == 1 && project.episodes.isEmpty ? project.id : UUID(), ordinal: card.episodeOrdinal, title: card.title, targetPages: project.targetPages)
            if existing == nil { episode.project = project; project.episodes.append(episode); context.insert(episode) }
            episode.bodyText = editorText; episode.title = card.title
            project.activeEpisodeID = episode.id; project.screenplayText = editorText
            let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
            state.documentElementAssignments = assignments
            _ = state.reconcileScenes(FountainParser.scenes(in: editorText))
            project.touch()
        }
        ScreenplayEditorSync.noteEpisodeSplit(projectID: project.id, text: editorText)
        try session.noteAdopted(id, hash: LockedBundleStore.hash(editorText))
        try ProjectHistoryService.checkpoint(title: "采用共创第\(card.episodeOrdinal)集", project: project, context: context, store: session.store)
    }

    /// Author asked for this revision. Length and plot-review gates do not apply.
    /// A multi-episode dump and a missing locked excerpt still refuse to overwrite.
    static func writeAgreedRevision(_ id: UUID, text: String, session: WorkshopSession, project: StoryProject, context: ModelContext) async throws {
        let proposal = FountainParser.elementFormattedText(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !proposal.isEmpty else { throw WorkbenchError.message("没有可写入的修订。") }
        ScreenplayEditorSync.flush(projectID: project.id)
        try session.reload()
        guard session.document.projectID == project.id else { throw WorkbenchError.message("正文不属于这个项目。") }
        guard let card = session.card(id), card.area == .manuscript, card.activeLockID == nil else {
            throw WorkbenchError.message("这一集已锁定，请先解锁再写入。")
        }
        try EpisodeGenerationService.validateOutput(proposal, ordinal: card.episodeOrdinal)
        guard try TextSpanLockStore.violations(in: proposal, store: session.store).isEmpty else {
            throw WorkbenchError.message("这一稿缺了已锁定的原文，没有写入。")
        }
        let editorText = FountainParser.finalDraftEditorText(proposal)
        let styles = ScreenplayElementStyleDefinition.defaultStyles(for: project.projectFormat)
        let names = ScriptFormatEngine.mineCharacterNames(from: editorText)
        let assignments = FountainParser.paragraphs(in: editorText, knownCharacterNames: names).filter { !$0.trimmedText.isEmpty }.map { paragraph in
            ScreenplayParagraphElementAssignment(paragraphIndex: paragraph.index,
                elementStyleID: styles.first(where: { $0.baseType == paragraph.inferredType })?.id ?? ScreenplayElementStyleID.action,
                textFingerprint: paragraph.trimmedText)
        }
        try ProjectHistoryService.checkpoint(title: "写入同意的修订前", project: project, context: context, store: session.store)
        try session.reload()
        guard let latest = session.card(id), latest.activeLockID == nil else {
            throw WorkbenchError.message("写入期间这一集被锁定，没有覆盖正文。")
        }
        try ProjectPersistenceStore.transaction(in: context) {
            StoryEpisodeStore.captureCurrent(project: project)
            let existing = project.episodes.first { $0.ordinal == latest.episodeOrdinal }
            let episode = existing ?? StoryEpisode(id: latest.episodeOrdinal == 1 && project.episodes.isEmpty ? project.id : UUID(), ordinal: latest.episodeOrdinal, title: latest.title, targetPages: project.targetPages)
            if existing == nil {
                episode.project = project
                project.episodes.append(episode)
                context.insert(episode)
            }
            episode.bodyText = editorText
            episode.title = latest.title
            project.activeEpisodeID = episode.id
            project.screenplayText = editorText
            let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
            state.documentElementAssignments = assignments
            _ = state.reconcileScenes(FountainParser.scenes(in: editorText))
            project.touch()
        }
        ScreenplayEditorSync.noteEpisodeSplit(projectID: project.id, text: editorText, resetAssignments: false)
        try session.replaceDraft(id, text: editorText, sourceText: editorText)
        try session.noteAdopted(id, hash: LockedBundleStore.hash(editorText))
    }
}
