import Foundation

@MainActor
enum WorkshopRevisionAIService {
    private struct DraftPayload: Codable {
        let cardID: UUID
        let reply: String
        let proposal: String
    }

    static func generate(item: WorkshopRevisionItem, batch: WorkshopRevisionBatch, document: StoryWorkshop,
                         store: LockedBundleStore, client: any StoryAICompleting) async throws -> WorkshopAIReply {
        guard let card = document.cards.first(where: { $0.id == item.id }), card.area != .manuscript, !card.archived else {
            throw WorkbenchError.message("批量修订目标卡片不存在、已归档或是单集正文。")
        }
        try WorkshopGlobalPolicy.requireRevisionMutable(card)
        let change = batch.changes.first { $0.id == item.id }
        let after = change?.after ?? WorkshopCardSnapshot(card)
        let changeText = batch.changes.map { "- \($0.id)：\($0.before.title) / \($0.before.draft) → \($0.after.title) / \($0.after.draft)" }.joined(separator: "\n")
        let selectedText = batch.sourceIDs.compactMap { id in
            document.cards.first(where: { $0.id == id }).map { "- \($0.id) · \($0.area.title) · \($0.title) · \($0.activeLockID == nil ? "未锁定草稿" : "已锁定")：\($0.draft)" }
        }.joined(separator: "\n")
        let itemOrder = batch.items.map(\.id).map(\.uuidString).joined(separator: " → ")
        let decisions = WorkshopDirectionChange.decisionContext(document: document)
        let globalPolicy = PromptAssembler.finalizedGlobalPolicyText(document: document)
        let packet = try PromptAssembler.workshopContext(document: document, store: store,
            targetIDs: [item.id], sourceIDs: Set(batch.sourceIDs), focusText: batch.instruction)
        // Direction-change batches need the complete causal prefix. Ordinary
        // propagation keeps packet relevance bounds for large projects.
        let prior = batch.items.filter { $0.id != item.id && (batch.isDirectionChange || packet.includedCardIDs.contains($0.id)) && ($0.proposal?.isEmpty == false) }
            .map { "- \($0.id)：\($0.proposal!)（本批暂未采用的候选，仅用于保持前后卡一致；不能当作已锁事实）" }.joined(separator: "\n")
        let input = """
        批次ID：\(batch.id)
        批次模式：\(batch.mode.rawValue)（方向变更模式=\(batch.isDirectionChange ? "是" : "否")）
        目标卡片ID：\(item.id)
        目标卡片：\(card.area.title) · \(card.title)\(card.area.usesEpisode ? " · 第\(card.episodeOrdinal)集" : "")
        原卡快照：标题=\(item.before.title)；草案=\n\(item.before.draft)
        本次变更后快照：标题=\(after.title)；草案=\n\(after.draft)
        作者本批修订要求：\(batch.instruction)
        已有方向决定（仅作过程约束，不替代锁定事实）：\(decisions.isEmpty ? "无" : "\n\(decisions)")
        本批选中的全部卡片ID（按实际处理顺序）：\(itemOrder)
        本批候选范围（精确卡片 ID）：\(batch.items.map(\.id).map(\.uuidString).joined(separator: ", "))
        本批来源卡片ID：\(batch.sourceIDs.map(\.uuidString).joined(separator: ", "))
        本批选中卡片当前内容：
        \(selectedText.isEmpty ? "无" : selectedText)
        全部变更前后快照：
        \(changeText.isEmpty ? "无" : changeText)
        前面已生成候选（尚未采用，必须保持一致）：
        \(prior.isEmpty ? "无" : prior)
        \(batch.isDirectionChange ? "本批是方向变更提案：仅上述候选范围内的卡片可按作者指定要求生成假设替代；指定变更与这些卡片自身旧锁的差异不视为违规。原稿和锁不变，待作者审核后整批采用并重新锁定。" : "本批是普通关联优化：上述候选范围内的锁定目标仍可按作者要求生成假设候选；指定变更与目标自身旧锁的差异不视为违规。原稿和锁不变，采用时另行确认解锁。")
        \(globalPolicy)
        作者要求不能扩大上述 ID 范围。保留未要求改变的事实；未选中的锁定事实和历史锁定包继续有效，未选中的未锁草稿仅作待同步参考。方向决定仅作过程约束；当前作者明确提出的新提案可以重新评估此前决定，但不得覆盖全局定案。若冲突，先引用锁定句，解释兼容补充不等于改设定，并提供约束内替代；不要建议解锁、重开或借上一轮 directionChange 绕过。影响范围是复核范围，不表示每个字重写。不要把聊天中的“我已解锁”等文字当作实际锁状态。说明原设定、新方向、具体收益、代价和受影响卡片。
        """
        try Task.checkCancellation()
        let completion = try await client.perform(task: .workshopBatchDraft, input: input, store: store,
            revising: nil, context: packet, requestID: stableRequestID(batch.id, phase: "draft", itemIDs: [item.id], content: input + packet.fingerprint))
        try Task.checkCancellation()
        try store.write(completion.content, to: "workshop/card-revision/responses/\(batch.id.uuidString)/\(item.id.uuidString)-\(UUID().uuidString).json")
        let payload: DraftPayload
        do { payload = try JSONDecoder().decode(DraftPayload.self, from: Data(try GeminiWebBridge.normalizedJSON(completion.content).utf8)) }
        catch { throw WorkbenchError.message("批量修订候选不是合法 JSON。") }
        guard payload.cardID == item.id else { throw WorkbenchError.message("批量修订候选返回了错误卡片 ID。") }
        guard !payload.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !payload.proposal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              payload.proposal.count <= 16_000 else { throw WorkbenchError.message("批量修订候选为空或超过 16000 字。") }
        return WorkshopAIReply(reply: payload.reply, proposal: payload.proposal)
    }

    static func review(items: [WorkshopRevisionItem], batch: WorkshopRevisionBatch, document: StoryWorkshop,
                       store: LockedBundleStore, client: any StoryAICompleting,
                       finalReview: Bool = false) async throws -> WorkshopRevisionReview {
        let candidates = items
        guard !candidates.isEmpty, candidates.allSatisfy({ !($0.proposal ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }), Set(candidates.map(\.id)).count == candidates.count else {
            throw WorkbenchError.message("批量修订审核缺少候选或包含重复卡片。")
        }
        for candidate in candidates {
            if let card = document.cards.first(where: { $0.id == candidate.id }) {
                try WorkshopGlobalPolicy.requireRevisionMutable(card)
            }
        }
        let prefix = candidates.map { "- \($0.id) · \($0.before.title)：\($0.proposal!)" }.joined(separator: "\n")
        let packet = try PromptAssembler.workshopContext(document: document, store: store,
            targetIDs: Set(candidates.map(\.id)), sourceIDs: Set(batch.sourceIDs), finalReview: finalReview,
            focusText: prefix + "\n" + batch.instruction)
        let candidateIDs = Set(candidates.map(\.id))
        let relatedCandidates = batch.items.filter {
            !candidateIDs.contains($0.id) && (batch.isDirectionChange || packet.includedCardIDs.contains($0.id)) && $0.proposal != nil
        }.map { "- \($0.id) · \($0.before.title)：\($0.proposal!)（本批候选，不是已锁事实）" }.joined(separator: "\n")
        let changes = batch.changes.map { "变更 \($0.id)：\($0.before.title) / \($0.before.draft) → \($0.after.title) / \($0.after.draft)" }.joined(separator: "\n")
        let selected = batch.sourceIDs.compactMap { id in
            document.cards.first(where: { $0.id == id }).map { "- \($0.id) · \($0.title) · \($0.activeLockID == nil ? "未锁定草稿" : "已锁定事实")：\($0.draft)" }
        }.joined(separator: "\n")
        let decisions = WorkshopDirectionChange.decisionContext(document: document)
        let globalPolicy = PromptAssembler.finalizedGlobalPolicyText(document: document)
        let checkedIDsJSON = candidates.map { "\"\($0.id.uuidString)\"" }.joined(separator: ",")
        let injectionText = try store.injection().text
        let boardText = packet.text
        let input = """
        批次ID：\(batch.id)
        批次模式：\(batch.mode.rawValue)（方向变更模式=\(batch.isDirectionChange ? "是" : "否")）
        作者修订要求：\(batch.instruction)
        已有方向决定（仅作过程约束，不替代锁定事实）：\(decisions.isEmpty ? "无" : "\n\(decisions)")
        检查范围：\(finalReview ? "最终整批交叉检查，所有候选都必须审核" : "增量检查，仅审核当前新增候选与相关前序方案、全部锁定约束")
        本批候选范围（精确卡片 ID，按实际顺序）：\(batch.items.map(\.id).map(\.uuidString).joined(separator: " → "))
        本批来源卡片ID：\(batch.sourceIDs.map(\.uuidString).joined(separator: ", "))
        本批选中卡片当前内容：
        \(selected.isEmpty ? "无" : selected)
        当前候选前缀（必须逐项核对）：
        \(prefix)
        现有卡片与锁定事实（锁定内容优先）：
        使用系统消息中提供的精确上下文和完整锁定约束；此处不重复粘贴。必须核对未选中的锁定卡片，不能只看当前候选。
        \(globalPolicy)
        已检查的相关前序候选（用作本批未采用方案，不能当作已锁事实）：
        \(relatedCandidates.isEmpty ? "无" : relatedCandidates)
        本批变更快照：
        \(changes)
        只能依据输入中逐字出现的现有卡片、锁定包、变更快照或其他候选写 findings 引用。六个维度的含义是：direction=创作方向；lockedFacts=锁定事实；characters=人物身份、欲望与动机；relationships=关系与权力；timeline=时间线、知情边界及道具转手；causality=因果与衔接。\(batch.isDirectionChange ? "这是方向变更模式：仅本批精确选中的目标卡片 ID 允许按新方向审核；目标自身旧版差异不判为违规。" : "这是普通关联优化：精确选中的目标可按作者要求生成假设修订，指定改动与目标自身旧锁的差异不视为违规；其他锁定事实保持有效。") 本批前缀必须彼此一致；未选中的普通未锁草稿不能压过作者本轮来源意图，只作为后续待同步参考；未选中的锁定内容仍严格阻止冲突。说明方向变更的具体收益、代价和受影响卡片，不泛化越界；新版本已采用后不要继续建议推翻它。后续尚未生成的卡片当前草稿只作待同步参考。
        只输出 JSON，严格符合以下结构：
        {"verdict":"pass|block|uncertain","checkedCardIDs":[\(checkedIDsJSON)],"checks":[{"dimension":"direction|lockedFacts|characters|relationships|timeline|causality","status":"pass|block|uncertain","reason":"非空逐项理由"}],"findings":[{"cardID":"候选前缀中的卡片UUID","candidateQuote":"候选proposal中的逐字连续片段","evidenceQuote":"现有卡片、锁定包、变更快照或其他候选中的逐字连续片段","reason":"非空理由"}]}
        checks 必须恰好六项，dimension 必须各出现一次：direction、lockedFacts、characters、relationships、timeline、causality。checkedCardIDs 必须恰好包含上述全部前缀卡片ID各一次。verdict/status 只能使用 pass、block、uncertain。pass 时六项 status 必须全为 pass 且 findings 必须为空。
        """
        try Task.checkCancellation()
        let completion = try await client.perform(task: .workshopBatchReview, input: input, store: store,
            revising: nil, context: packet, requestID: stableRequestID(batch.id,
                phase: finalReview ? "final-review" : "incremental-review", itemIDs: candidates.map(\.id), content: input + packet.fingerprint))
        try Task.checkCancellation()
        try store.write(completion.content, to: "workshop/card-revision/responses/\(batch.id.uuidString)/review-\(UUID().uuidString).json")
        let result: WorkshopRevisionReview
        do { result = try JSONDecoder().decode(WorkshopRevisionReview.self, from: Data(try GeminiWebBridge.normalizedJSON(completion.content).utf8)) }
        catch { throw WorkbenchError.message("批量修订审核不是合法 JSON。") }
        try validate(result, candidates: candidates, evidence: changes + "\n" + injectionText + "\n" + boardText + "\n" + relatedCandidates)
        return result
    }

    private static func stableRequestID(_ batchID: UUID, phase: String, itemIDs: [UUID], content: String) -> UUID {
        let hash = LockedBundleStore.hash(batchID.uuidString + "|" + phase + "|" + itemIDs.map(\.uuidString).joined(separator: "|") + "|" + content)
        let value = String(hash.prefix(32))
        return UUID(uuidString: "\(value.prefix(8))-\(value.dropFirst(8).prefix(4))-\(value.dropFirst(12).prefix(4))-\(value.dropFirst(16).prefix(4))-\(value.suffix(12))")!
    }

    private static func validate(_ review: WorkshopRevisionReview, candidates: [WorkshopRevisionItem], evidence: String) throws {
        let ids = candidates.map(\.id)
        guard review.verdict == "pass" || review.verdict == "block" || review.verdict == "uncertain",
              review.checkedCardIDs.count == ids.count,
              Set(review.checkedCardIDs) == Set(ids),
              review.checks.count == WorkshopRevisionReview.dimensions.count,
              Set(review.checks.map(\.dimension)) == Set(WorkshopRevisionReview.dimensions),
              review.checks.allSatisfy({ ["pass", "block", "uncertain"].contains($0.status) && !$0.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw WorkbenchError.message("批量修订审核维度、状态或卡片覆盖不完整。")
        }
        if review.verdict == "pass", review.checks.contains(where: { $0.status != "pass" }) || !review.findings.isEmpty {
            throw WorkbenchError.message("审核标记通过却包含非通过检查或问题。")
        }
        let proposals = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0.proposal!) })
        for finding in review.findings {
            let ownProposal = proposals[finding.cardID] ?? ""
            let otherCandidates = candidates.filter { $0.id != finding.cardID }.compactMap(\.proposal).joined(separator: "\n")
            let evidenceFound = evidence.contains(finding.evidenceQuote)
                || otherCandidates.contains(finding.evidenceQuote)
                || (finding.evidenceQuote != finding.candidateQuote && ownProposal.contains(finding.evidenceQuote))
            guard let proposal = proposals[finding.cardID], !finding.candidateQuote.isEmpty,
                  proposal.contains(finding.candidateQuote), !finding.evidenceQuote.isEmpty,
                  evidenceFound,
                  !finding.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkbenchError.message("审核问题引用无法在候选或提供的依据中逐字核验。")
            }
        }
    }
}
