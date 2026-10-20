import Foundation

@MainActor
enum ConsistencyReviewService {
    static let dimensionOrder = ["character", "motivation", "knowledge", "timeline", "relationships", "props", "causality", "outline", "unity", "plausibility"]
    static let dimensions = Set(dimensionOrder)
    /// Shared checklist. Single-episode review and the whole-play review both use it.
    static let dimensionInstructions = """
    逐项检查，缺一不可：
    - character：身份和行为是否符合人设
    - motivation：欲望和选择
    - knowledge：人物获知信息的先后
    - timeline：时间线。必须核对跨集先后顺序、人物生死与在场、年龄与身份、道具和文书状态的先后。死人不能再出场做事，文书不能在出现之前被使用，后集的事不能提前发生。
    - relationships：关系
    - props：持有人、位置、功能
    - causality：因果
    - outline：当前文本与全剧大纲
    - unity：前5集正文、已采用的整段剧本、人设三者是否同一套事实。姓名、身份、关系、关键说法有一处不一致就 block。
    - plausibility：剧情是否合理。奇怪、说不通、违反常理的情节必须 block，不能因为像戏剧冲突就放行。
    """
    static func wholePlayReviewID(_ projectID: UUID) -> UUID {
        CanonRegistryStore.identity(namespace: projectID.uuidString, value: "review:whole-play")
    }
    static func context(
        _ project: StoryProject,
        preferred: [UUID: String] = [:],
        omittingEpisode episodeID: UUID? = nil,
        whenBodyEquals manuscript: String? = nil,
        omissionNote: String = "（与本集原稿相同）"
    ) -> String {
        project.episodes.sorted { $0.ordinal < $1.ordinal }.map { episode in
            let adopted = episode.id == project.currentEpisode?.id ? project.screenplayText : episode.bodyText
            let text = preferred[episode.id] ?? adopted
            let body = episode.id == episodeID && manuscript != nil && text == manuscript ? omissionNote : text
            return "第\(episode.ordinal)集 [\(episode.id.uuidString)]\n" + body
        }.joined(separator: "\n\n")
    }
    static func localCheck(candidate: String, store: LockedBundleStore) throws -> CanonRegistry {
        let injection = try store.injection()
        guard injection.bundle.hasRequiredLocks else { throw WorkbenchError.message("人设、开局与完整总纲尚未全部锁定。") }
        try SeriesPlanPolicy.validateOutline(store.read(LockKind.outline.path), count: SeriesPlanPolicy.spec(store).episodeCount)
        let registry = try CanonRegistryStore.build(store)
        guard !registry.characters.isEmpty else { throw WorkbenchError.message("锁定人设未能建立角色ID，请整理角色条目。") }
        _ = try EpisodeDesignCanon.prompt(store: store, registry: registry)
        let known = Set(registry.characters.flatMap { [$0.name] + $0.aliases })
        for paragraph in FountainParser.paragraphs(in: candidate) where paragraph.inferredType == .character {
            let name = FountainParser.strippedCharacterCueName(paragraph.trimmedText)
                .replacingOccurrences(of: #"\s*(?:VO|OS|V\.O\.|O\.S\.)$"#, with: "", options: .regularExpression)
            if !known.contains(name), !["VO", "画外音"].contains(name) {
                throw WorkbenchError.message("候选出现未锁定角色“\(name)”，请先确认人设或修正候选。")
            }
        }
        return registry
    }
    static func validate(_ review: ConsistencyReview, candidate: String, registry: CanonRegistry, canon: String, alternateEvidence: String = "") throws {
        guard ["pass", "block", "uncertain"].contains(review.verdict),
              Set(review.checks.map(\.dimension)) == dimensions, review.checks.count == dimensions.count,
              review.checks.allSatisfy({ ["pass", "block", "uncertain"].contains($0.status) && !$0.reason.isEmpty }) else {
            throw WorkbenchError.message("审核维度不完整或状态无效，不能采用。")
        }
        let ids = Set(registry.characters.map { $0.id.uuidString })
        let ruleIDs = Set(registry.rules.map { $0.id.uuidString })
        let covered = Set(review.reviewedCharacterIDs)
        let needed = Set(registry.characters.filter { candidate.contains($0.name) || $0.aliases.contains(where: candidate.contains) }.map { $0.id.uuidString })
        guard covered.isSubset(of: ids), needed.isSubset(of: covered) else { throw WorkbenchError.message("审核漏检角色或返回了未知角色ID。") }
        for finding in review.findings {
            guard ["blocker", "warning", "uncertain"].contains(finding.severity) else {
                throw WorkbenchError.message("审核问题的严重度无效，不能采用。")
            }
            guard finding.characterID.isEmpty || ids.contains(finding.characterID) else {
                throw WorkbenchError.message("审核问题用了未知角色，不能采用。")
            }
            guard ruleIDs.contains(finding.ruleID) else {
                throw WorkbenchError.message("审核问题没有对上已锁约束，不能采用。")
            }
            guard !finding.candidateQuote.isEmpty, candidate.contains(finding.candidateQuote) else {
                throw WorkbenchError.message("审核引用的剧本原句在这一稿里对不上，不能采用。")
            }
            let evidence = alternateEvidence.isEmpty ? canon : canon + "\n" + alternateEvidence
            guard !finding.canonQuote.isEmpty, finding.canonQuote != finding.candidateQuote, evidence.contains(finding.canonQuote) else {
                throw WorkbenchError.message("审核引用的设定原句在锁定内容里对不上，不能采用。")
            }
            guard !finding.reason.isEmpty else {
                throw WorkbenchError.message("审核问题没有写明理由，不能采用。")
            }
        }
        if review.verdict == "pass", review.checks.contains(where: { $0.status != "pass" }) {
            throw WorkbenchError.message("审核结论与逐项检查矛盾，不能采用。")
        }
    }
    static func review(id: UUID, candidate: String, project: StoryProject, store: LockedBundleStore, client: any StoryAICompleting, additionalContext: String = "", wholePlay: Bool = false, preferred: [UUID: String] = [:]) async throws -> ConsistencyApproval {
        ScreenplayEditorSync.flush(projectID: project.id)
        let registry = try localCheck(candidate: candidate, store: store)
        let canon = try store.injection().text
        let context = context(project, preferred: preferred)
        let fullContext = context + additionalContext
        guard fullContext.count + candidate.count + canon.count < 180_000 else { throw WorkbenchError.message("全剧资料过大，请先整理可核验的分集事件档案。") }
        let scope = wholePlay
            ? "这次一起审核四份材料：前5集全部正文、已采用的整段剧本、人设、大纲。不改写。人设和大纲以已锁原文为准。尚未锁定的草稿不进入这次审核。"
            : "审核以下候选与故事梗概、人物小传、全部分集大纲及已有正文的一致性。不改写剧本。人物小传在本集设计上下文中；故事梗概和全部分集大纲以已锁总纲为准。锁定引用仍须逐字来自已锁原文。"
        let evidenceNote = wholePlay
            ? "两集正文互相矛盾时，candidateQuote 用出错的那句，canonQuote 用另一处连续原文，可以是另一集正文，也可以是已锁人设或大纲。canonQuote 不能引用尚未锁定的草稿。两句不能相同。"
            : "candidateQuote 必须是 <candidate> 中的连续原文。canonQuote 必须是已锁原文中的连续原文，不能引用尚未锁定的草稿。"
        let input = """
        \(scope)
        \(registry.prompt)
        已有正文仅供连续性核对。别集旧稿与锁定冲突，不能算当前候选的问题，不要要求当前集去补演、声明或清算别集。旧稿与锁定约束冲突时，以锁定约束为准，但只在审核那一集自己的正文时处理：
        \(context)
        已审阅的前集新候选（与同集旧稿冲突时，此处新候选优先；不可忽略其物证与信息边界）：
        \(additionalContext)
        候选正文：
        <candidate>\n\(candidate)\n</candidate>
        \(dimensionInstructions)
        不确定就 uncertain，不准为了放行写 pass。\(evidenceNote)大纲规定留到后集的悬念若在本集被当众说破，必须 block。
        只输出 JSON，\(dimensions.count) 个维度都必须给出：
        {"verdict":"pass或block或uncertain","reviewedCharacterIDs":["实际检查过的角色UUID"],"checks":[{"dimension":"character","status":"pass或block或uncertain","reason":"逐项具体依据"}],"findings":[{"severity":"blocker或warning或uncertain","characterID":"角色UUID，非角色问题可空字符串","ruleID":"上文约束UUID","candidateQuote":"候选中逐字短引","canonQuote":"锁定内容或另一处原文中的逐字短引","reason":"冲突为何成立"}]}
        checks 必须包含全部 \(dimensions.count) 项：\(dimensionOrder.joined(separator: "、"))。不能只有示例的一项。findings 可以为空；不能编造引用。
        """
        let result = try await client.perform(task: .consistencyReview, input: input, store: store, revising: nil).content
        try Task.checkCancellation()
        let review = try JSONDecoder().decode(ConsistencyReview.self, from: Data(result.utf8))
        do {
            try validate(review, candidate: candidate, registry: registry, canon: canon, alternateEvidence: wholePlay ? candidate : "")
        } catch {
            // 引用对不上时仍留下这一稿的审核，供修改；通过结论必须引用成立，否则不能当作已通过。
            guard !review.passed else { throw error }
        }
        guard context == self.context(project, preferred: preferred), canon == (try store.injection().text) else { throw WorkbenchError.message("审核期间正文或锁定包发生变化，请重审。") }
        let approval = ConsistencyApproval(candidateID: id, candidateHash: LockedBundleStore.hash(candidate),
            contextHash: LockedBundleStore.hash(fullContext), lockHash: LockedBundleStore.hash(canon),
            registryHash: LockedBundleStore.hash(registry.prompt), review: review, createdAt: .now)
        try store.write(String(decoding: JSONEncoder().encode(approval), as: UTF8.self), to: "research/reviews/\(id.uuidString).json")
        return approval
    }
    static func requireApproval(id: UUID, candidate: String, project: StoryProject, store: LockedBundleStore, additionalContext: String = "", alternateEvidence: String = "") throws {
        let approval = try JSONDecoder().decode(ConsistencyApproval.self, from: Data(contentsOf: store.url("research/reviews/\(id.uuidString).json")))
        let registry = try localCheck(candidate: candidate, store: store)
        let canon = try store.injection().text
        try validate(approval.review, candidate: candidate, registry: registry, canon: canon, alternateEvidence: alternateEvidence)
        guard approval.review.passed, approval.candidateID == id,
              approval.candidateHash == LockedBundleStore.hash(candidate),
              approval.contextHash == LockedBundleStore.hash(context(project) + additionalContext),
              approval.lockHash == LockedBundleStore.hash(canon),
              approval.registryHash == LockedBundleStore.hash(registry.prompt) else {
            throw WorkbenchError.message("一致性审核未通过或已过期，禁止采用。请修改候选后重审。")
        }
    }
}
