import Foundation

nonisolated struct WorkshopPlotFinding: Codable, Sendable {
    let dimension: String
    let candidateQuote: String
    let evidenceQuote: String
    let reason: String
}

nonisolated struct WorkshopPlotReview: Codable, Sendable {
    let verdict: String
    let checks: [ConsistencyCheck]
    let findings: [WorkshopPlotFinding]
    var passed: Bool { verdict == "pass" && checks.count == 10 && checks.allSatisfy { $0.status == "pass" } && findings.isEmpty }
    private func title(_ value: String) -> String {
        ["character": "人物", "motivation": "动机", "knowledge": "知情边界", "timeline": "时间线", "relationships": "人物关系", "props": "道具流转", "causality": "因果", "outline": "大纲", "unity": "跨集一致性", "plausibility": "合理性", "pass": "通过", "block": "需修正", "uncertain": "待确认"][value] ?? value
    }
    var report: String {
        (passed ? "本稿剧情检查通过" : "本稿有待修正／待确认的问题") + "\n\n"
        + checks.map { "\(title($0.dimension))：\(title($0.status)) — \($0.reason)" }.joined(separator: "\n\n")
        + "\n\n" + findings.map { "原文：\($0.candidateQuote)\n核对依据：\($0.evidenceQuote)\n\($0.reason)" }.joined(separator: "\n\n")
    }
}

nonisolated struct WorkshopPlotReceipt: Codable, Sendable {
    let textHash: String
    let canonHash: String
    let contextHash: String
    let createdAt: Date
    let review: WorkshopPlotReview
    var validationWarning: String? = nil
    var report: String { (validationWarning.map { "检查未通过，诊断中的引用仍待核对：\($0)\n\n" } ?? "") + review.report }
}

/// A separate read-only API call audits the exact draft. Receipts expire when
/// the text, locked story facts, specification, or other episode context changes.
@MainActor
enum WorkshopPlotReviewService {
    static func canon(_ document: StoryWorkshop, store: LockedBundleStore) throws -> String {
        var facts = document
        facts.cards.removeAll { $0.area == .manuscript }
        return try store.injection().text + "\n" + WorkshopPolicy.lockedContext(facts)
            + "\n规格：\(document.spec.episodeCount)集／\(document.spec.targetDurationSeconds)秒／\(document.spec.targetBodyCharacters)字"
    }
    static func context(_ document: StoryWorkshop, ordinal: Int, sourceTexts: [Int: String]) -> String {
        (1...document.spec.episodeCount).filter { $0 != ordinal }.compactMap { number -> String? in
            let card = document.cards(in: .manuscript).first { $0.episodeOrdinal == number }
            let text = card?.lock?.text ?? card?.proposal ?? card?.draft ?? ""
            let adopted = sourceTexts[number] ?? ""
            guard !text.isEmpty || !adopted.isEmpty else { return nil }
            return "第\(number)集：\n已采用正文（若与已锁设定冲突，以设定为准）：\n\(adopted)\n共创\(card?.lock == nil ? "未锁草案／候选，只供衔接核对，不是已确认事实" : "已锁正文")：\n\(text)"
        }.joined(separator: "\n\n")
    }
    static func path(_ id: UUID, text: String) -> String {
        "workshop/reviews/\(id.uuidString)-\(LockedBundleStore.hash(text)).json"
    }
    static func receipt(_ card: WorkshopCard, text: String, document: StoryWorkshop, store: LockedBundleStore,
                        sourceTexts: [Int: String]) -> WorkshopPlotReceipt? {
        guard let raw = try? store.read(path(card.id, text: text)),
              let receipt = try? JSONDecoder().decode(WorkshopPlotReceipt.self, from: Data(raw.utf8)),
              receipt.textHash == LockedBundleStore.hash(text),
              receipt.canonHash == (try? LockedBundleStore.hash(canon(document, store: store))),
              receipt.contextHash == LockedBundleStore.hash(context(document, ordinal: card.episodeOrdinal, sourceTexts: sourceTexts)),
              ((receipt.validationWarning != nil && !receipt.review.passed) || (try? validate(receipt.review, candidate: text, evidence: canon(document, store: store) + context(document, ordinal: card.episodeOrdinal, sourceTexts: sourceTexts))) != nil) else { return nil }
        return receipt
    }
    static func requireApproval(_ card: WorkshopCard, text: String, document: StoryWorkshop, store: LockedBundleStore,
                                sourceTexts: [Int: String]) throws {
        guard receipt(card, text: text, document: document, store: store, sourceTexts: sourceTexts)?.review.passed == true else {
            throw WorkbenchError.message("这一稿的剧情检查未通过或已过期。请先检查剧情，修正问题后再采用到正文。")
        }
    }
    static func validate(_ review: WorkshopPlotReview, candidate: String, evidence: String) throws {
        guard ["pass", "block", "uncertain"].contains(review.verdict),
              review.checks.count == ConsistencyReviewService.dimensions.count,
              Set(review.checks.map(\.dimension)) == ConsistencyReviewService.dimensions,
              review.checks.allSatisfy({ ["pass", "block", "uncertain"].contains($0.status) && !$0.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw WorkbenchError.message("剧情检查未覆盖全部十项，不能视作通过。")
        }
        for finding in review.findings {
            guard ConsistencyReviewService.dimensions.contains(finding.dimension),
                  !finding.candidateQuote.isEmpty, candidate.contains(finding.candidateQuote),
                  !finding.evidenceQuote.isEmpty, (evidence + "\n" + candidate).contains(finding.evidenceQuote),
                  finding.evidenceQuote != finding.candidateQuote, !finding.reason.isEmpty else {
                throw WorkbenchError.message("剧情检查的引用无法核对，不能视作通过。")
            }
        }
        if review.verdict == "pass", !review.passed { throw WorkbenchError.message("剧情检查结论与问题清单矛盾。") }
    }
    static func review(_ card: WorkshopCard, text: String, document: StoryWorkshop, store: LockedBundleStore,
                       sourceTexts: [Int: String], client: any StoryAICompleting) async throws -> WorkshopPlotReceipt {
        _ = try WorkshopEpisodePolicy.basis(for: card.episodeOrdinal, document: document, store: store)
        let canon = try canon(document, store: store)
        let context = context(document, ordinal: card.episodeOrdinal, sourceTexts: sourceTexts)
        guard canon.count + context.count + text.count < 180_000 else { throw WorkbenchError.message("连续性资料过大，请先整理分集事件档案。") }
        if BudgetGate.level(spent: StoryAIUsageLedger.shared.spent(projectID: document.projectID), cap: document.spec.budgetUSD) == .stop {
            throw WorkbenchError.message("项目预算已用完，剧情检查尚未完成。")
        }
        let input = """
        审核第\(card.episodeOrdinal)集的确切文本，不改写。锁定资料：
        \(canon)
        其他分集供衔接核对；未锁版本的冲突标 uncertain，不能把探索稿当铁律。旧稿与已锁设定冲突时以设定为准，不要求当前集去补演旧稿：
        \(context)
        <candidate>\n\(text)\n</candidate>
        \(ConsistencyReviewService.dimensionInstructions)
        unity 按本项目已锁设定与所有提供的分集核对，不要求固定前五集。缺少前集正文时可根据已锁大纲核对，但不能声称看过未提供的正文。
        已锁资料自身互相冲突时标 uncertain，明确列出两条相冲突依据，不能任选一条再归罪于本稿。区分道具「此前取得」「本集转手／归还」；后集归还不代表后集才首次取得，禁止据此误报提前。明确的回忆、梦境或已锁世界规则允许的复生须按其叙事语境核对，不套用现实生死规则。
        大纲规定的出场、发现、揭露顺序必须核对。集末悬念允许亮出问题，不能提前回答后集才揭晓的答案。
        允许把大纲合理展开为动作对白；不因未提前锁定每个动作、临时群众或普通布景就阻止通过。检查真实矛盾，不能编造规则。
        不确定写 uncertain；block/uncertain 写明原因，能引用时在 findings 引用候选与设定／别集／本稿另一处的连续短原文。不得虚构引用。两个 quote 都尽量只取原文中连续的10至20字短片段，保留原标点和换行；不要把多行拼成一句、不要改引号或加省略号。长分析写 reason。
        只输出 JSON：{"verdict":"pass或block或uncertain","checks":[{"dimension":"character","status":"pass或block或uncertain","reason":"具体依据"}],"findings":[{"dimension":"timeline","candidateQuote":"本稿原句","evidenceQuote":"核对原句","reason":"为什么冲突"}]}
        checks 必须恰好覆盖：\(ConsistencyReviewService.dimensionOrder.joined(separator: "、"))。有待确认或问题时不得 pass。findings 可空。
        """
        let completion = try await client.perform(task: .workshopReview, input: input, store: store, revising: nil)
        try store.write(completion.content, to: "workshop/responses/\(UUID().uuidString).json")
        try Task.checkCancellation()
        let review = try JSONDecoder().decode(WorkshopPlotReview.self, from: Data(completion.content.utf8))
        var validationWarning: String?
        do { try validate(review, candidate: text, evidence: canon + context) }
        catch {
            guard !review.passed else { throw error }
            validationWarning = error.localizedDescription
        }
        let receipt = WorkshopPlotReceipt(textHash: LockedBundleStore.hash(text), canonHash: LockedBundleStore.hash(canon),
            contextHash: LockedBundleStore.hash(context), createdAt: .now, review: review, validationWarning: validationWarning)
        try store.write(String(decoding: JSONEncoder().encode(receipt), as: UTF8.self), to: path(card.id, text: text))
        return receipt
    }
}
