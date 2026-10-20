import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkshopRevisionAIServiceTests {
    final class Client: StoryAICompleting {
        var task: StoryAITask?
        var input = ""
        var context: WorkshopContextPacket?
        var requestID: UUID?
        var content: String
        init(_ content: String) { self.content = content }
        func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?) async throws -> StoryAICompletion {
            self.task = task; self.input = input
            return StoryAICompletion(content: content, usage: .zero, task: task)
        }
        func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?, context: WorkshopContextPacket?, requestID: UUID?) async throws -> StoryAICompletion {
            self.context = context; self.requestID = requestID
            return try await perform(task: task, input: input, store: store, revising: revising)
        }
    }

    private func setup() -> (LockedBundleStore, StoryWorkshop, WorkshopRevisionBatch, WorkshopRevisionItem) {
        let id = UUID(); let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let card = WorkshopCard(area: .theme, title: "主题", episodeOrdinal: 1)
        let document = StoryWorkshop(projectID: id, cards: [card], spec: SeriesPlanSpec(episodeCount: 1, ending: ""))
        let before = WorkshopCardSnapshot(card)
        let item = WorkshopRevisionItem(before: before)
        let batch = WorkshopRevisionBatch(id: UUID(), projectID: id, createdAt: .now, sourceIDs: [], changes: [], instruction: "保留已有候选", contextFingerprint: "x", items: [item])
        return (store, document, batch, item)
    }
    private func reviewJSON(ids: [UUID], status: String = "pass", findings: String = "") -> String {
        let checks = WorkshopRevisionReview.dimensions.map { "{\"dimension\":\"\($0)\",\"status\":\"\(status)\",\"reason\":\"逐项核对\"}" }.joined(separator: ",")
        let verdict = status == "pass" ? "pass" : "block"
        return "{\"verdict\":\"\(verdict)\",\"checkedCardIDs\":[\(ids.map { "\"\($0.uuidString)\"" }.joined(separator: ","))],\"checks\":[\(checks)],\"findings\":[\(findings)]}"
    }

    @Test func generateKeepsPriorCandidateAndRawResponse() async throws {
        let (store, document, batch, item) = setup(); defer { try? FileManager.default.removeItem(at: store.root) }
        let priorCard = WorkshopCard(area: .characters, title: "人物")
        var previous = WorkshopRevisionItem(before: WorkshopCardSnapshot(priorCard)); previous.proposal = "前卡候选"
        var currentBatch = batch; currentBatch.items = [previous, item]
        var currentDocument = document; currentDocument.cards.append(priorCard)
        let client = Client("{\"cardID\":\"\(item.id.uuidString)\",\"reply\":\"已整理\",\"proposal\":\"新候选\"}")
        let result = try await WorkshopRevisionAIService.generate(item: item, batch: currentBatch, document: currentDocument, store: store, client: client)
        #expect(result.proposal == "新候选")
        #expect(client.task == .workshopBatchDraft)
        #expect(client.input.contains("前卡候选"))
        #expect(client.context?.includedCardIDs.contains(priorCard.id) == true)
        let files = try FileManager.default.contentsOfDirectory(at: store.url("workshop/card-revision/responses/\(batch.id.uuidString)"), includingPropertiesForKeys: nil)
        #expect(files.count == 1)
    }

    @Test func generationPromptAlwaysCarriesSelectedPredecessorCandidates() async throws {
        let (store, document, batch, item) = setup(); defer { try? FileManager.default.removeItem(at: store.root) }
        // This card is intentionally unrelated to the target, so the bounded
        // packet is allowed to omit it. The batch prefix must still preserve it.
        let predecessorCard = WorkshopCard(area: .prop, title: "前序道具")
        var predecessor = WorkshopRevisionItem(before: WorkshopCardSnapshot(predecessorCard))
        predecessor.proposal = "前序候选：道具在雨夜转手"
        var currentBatch = batch; currentBatch.items = [predecessor, item]; currentBatch.mode = .directionChange
        let decision = WorkshopDirectionDecision(id: UUID(), instruction: "让信件成为主动诱饵", sourceIDs: [predecessor.id], outcome: .keptOriginal, createdAt: .now)
        var currentDocument = document; currentDocument.cards.append(predecessorCard); currentDocument.directionDecisions = [decision]
        let client = Client("{\"cardID\":\"\(item.id.uuidString)\",\"reply\":\"已整理\",\"proposal\":\"新候选\"}")

        _ = try await WorkshopRevisionAIService.generate(item: item, batch: currentBatch,
            document: currentDocument, store: store, client: client)

        #expect(client.input.contains("前序候选：道具在雨夜转手"))
        #expect(client.input.contains("不能当作已锁事实"))
        #expect(client.input.contains("批次模式：directionChange"))
        #expect(client.input.contains(item.id.uuidString))
        #expect(client.input.contains(predecessor.id.uuidString))
        #expect(client.input.contains("让信件成为主动诱饵"))
    }

    @Test func workshopPromptsSeparateOrdinaryDiscussionFromDirectionChangeAuthorization() {
        let discussion = StoryAITask.workshopDiscuss.instruction
        #expect(discussion.contains("可选变更提案"))
        #expect(discussion.contains("我已解锁"))
        #expect(discussion.contains("提出变更"))
        #expect(StoryAITask.workshopDraft.instruction.contains("原设定、新方向、收益、代价和受影响卡片"))
        #expect(StoryAITask.workshopBatchDraft.instruction.contains("明确的方向变更模式"))
        #expect(StoryAITask.workshopBatchDraft.instruction.contains("精确目标 ID"))
        #expect(StoryAITask.workshopBatchReview.instruction.contains("局部授权"))
    }

    @Test func assembledBatchPromptInjectsDecisionWithExplicitContextPacket() throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let card = WorkshopCard(area: .theme, title: "主题")
        var document = StoryWorkshop(projectID: UUID(), cards: [card], spec: SeriesPlanSpec(episodeCount: 1, ending: ""))
        document.directionDecisions = [.init(id: UUID(), instruction: "保留姐妹互不信任", sourceIDs: [card.id], outcome: .keptOriginal, createdAt: .now)]
        try WorkshopStore.save(document, store: store, expectedRevision: nil)
        let input = "批次模式：directionChange；本批精确目标卡片 ID：\(card.id)；作者 instruction：只改主题卡。"
        let packet = WorkshopContextPacket(text: "显式批次上下文", includedCardIDs: [card.id], broadScope: true,
                                           fingerprint: "packet", sourceCharacters: 8, sentCharacters: 8)
        let prepared = try PromptAssembler.prepare(task: .workshopBatchDraft, input: input,
            store: store, context: packet)
        #expect(prepared.preview.contains("显式批次上下文"))
        #expect(prepared.preview.contains("保留姐妹互不信任"))
        #expect(prepared.preview.contains(card.id.uuidString))
        #expect(prepared.preview.contains("仅精确选中的目标卡片"))
    }

    @Test func finalizedGlobalCardOverridesDirectionChangeEvenWithExplicitContext() throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        var card = WorkshopCard(area: .theme, title: "主题")
        let lockedText = "锁定主题句：选择必须承担代价。"
        card.draft = lockedText
        let dependencyHash = LockedBundleStore.hash("")
        let lock = WorkshopLockVersion(id: UUID(), number: 1, title: card.title, text: lockedText, episodeOrdinal: 1,
                                       dependencyHash: dependencyHash,
                                       contentHash: LockedBundleStore.hash("主题|1|\(lockedText)\(dependencyHash)"), createdAt: .now)
        card.versions = [lock]
        card.activeLockID = lock.id
        var document = StoryWorkshop(projectID: UUID(), cards: [card], spec: SeriesPlanSpec(episodeCount: 1, ending: ""))
        document.directionDecisions = [.init(id: UUID(), instruction: "推翻锁定主题", sourceIDs: [card.id], outcome: .keptOriginal, createdAt: .now)]
        try WorkshopStore.save(document, store: store, expectedRevision: nil)
        let input = "批次模式：directionChange；本批精确目标卡片 ID：\(card.id)；作者 instruction：改写主题。"
        let packet = WorkshopContextPacket(text: "显式缩窄上下文", includedCardIDs: [card.id], broadScope: false,
                                           fingerprint: "packet", sourceCharacters: 8, sentCharacters: 8)
        let prepared = try PromptAssembler.prepare(task: .workshopBatchDraft, input: input,
            store: store, context: packet)
        #expect(prepared.preview.contains("全局定案，只读边界"))
        #expect(prepared.preview.contains("锁定主题句：选择必须承担代价。"))
        #expect(prepared.preview.contains("directionChange"))
        #expect(prepared.preview.contains("全局方向卡"))
        #expect(prepared.preview.contains("不能覆盖、替换、解锁"))
    }

    @Test func ordinaryLocalRevisionRemainsAvailable() async throws {
        let (store, document, batch, item) = setup(); defer { try? FileManager.default.removeItem(at: store.root) }
        let client = Client("{\"cardID\":\"\(item.id.uuidString)\",\"reply\":\"已整理\",\"proposal\":\"局部候选\"}")
        let result = try await WorkshopRevisionAIService.generate(item: item, batch: batch, document: document, store: store,
            client: client)
        #expect(result.proposal == "局部候选")
    }

    @Test func unchangedReviewResumesButEditedCandidateGetsNewRequest() async throws {
        let (store, document, batch, item) = setup(); defer { try? FileManager.default.removeItem(at: store.root) }
        var candidate = item; candidate.proposal = "原候选"
        let client = Client(reviewJSON(ids: [item.id]))
        _ = try await WorkshopRevisionAIService.review(items: [candidate], batch: batch, document: document, store: store, client: client)
        let originalID = try #require(client.requestID)
        _ = try await WorkshopRevisionAIService.review(items: [candidate], batch: batch, document: document, store: store, client: client)
        #expect(client.requestID == originalID)
        candidate.proposal = "作者修改后的候选"
        _ = try await WorkshopRevisionAIService.review(items: [candidate], batch: batch, document: document, store: store, client: client)
        #expect(client.requestID != originalID)
    }

    @Test func wrongDraftIDIsRejected() async throws {
        let (store, document, batch, item) = setup(); defer { try? FileManager.default.removeItem(at: store.root) }
        let client = Client("{\"cardID\":\"\(UUID().uuidString)\",\"reply\":\"x\",\"proposal\":\"候选\"}")
        await #expect(throws: WorkbenchError.self) {
            try await WorkshopRevisionAIService.generate(item: item, batch: batch, document: document, store: store, client: client)
        }
    }

    @Test func reviewRejectsForgedCitation() async throws {
        let (store, document, batch, item) = setup(); defer { try? FileManager.default.removeItem(at: store.root) }
        var candidate = item; candidate.proposal = "候选原句"
        let checks = WorkshopRevisionReview.dimensions.map { "{\"dimension\":\"\($0)\",\"status\":\"block\",\"reason\":\"需核对\"}" }.joined(separator: ",")
        let raw = "{\"verdict\":\"block\",\"checkedCardIDs\":[\"\(item.id.uuidString)\"],\"checks\":[\(checks)],\"findings\":[{\"cardID\":\"\(item.id.uuidString)\",\"candidateQuote\":\"候选原句\",\"evidenceQuote\":\"伪造依据\",\"reason\":\"冲突\"}]}"
        let client = Client(raw)
        await #expect(throws: WorkbenchError.self) {
            try await WorkshopRevisionAIService.review(items: [candidate], batch: batch, document: document, store: store, client: client)
        }
    }

    @Test func reviewAcceptsExactSixChecksAndPrefixIDs() async throws {
        let (store, document, batch, item) = setup(); defer { try? FileManager.default.removeItem(at: store.root) }
        var candidate = item; candidate.proposal = "候选"
        let client = Client(reviewJSON(ids: [item.id]))
        let result = try await WorkshopRevisionAIService.review(items: [candidate], batch: batch, document: document, store: store, client: client)
        #expect(result.passed)
    }

    @Test func reviewRejectsMissingOrDuplicateIDs() async throws {
        let (store, document, batch, item) = setup(); defer { try? FileManager.default.removeItem(at: store.root) }
        var candidate = item; candidate.proposal = "候选"
        let duplicate = Client(reviewJSON(ids: [item.id, item.id]))
        await #expect(throws: WorkbenchError.self) {
            try await WorkshopRevisionAIService.review(items: [candidate], batch: batch, document: document, store: store, client: duplicate)
        }
        let missing = Client(reviewJSON(ids: []))
        await #expect(throws: WorkbenchError.self) {
            try await WorkshopRevisionAIService.review(items: [candidate], batch: batch, document: document, store: store, client: missing)
        }
    }

    @Test func missingProposalDoesNotSendReview() async throws {
        let (store, document, batch, item) = setup(); defer { try? FileManager.default.removeItem(at: store.root) }
        let client = Client("{}")
        await #expect(throws: WorkbenchError.self) {
            try await WorkshopRevisionAIService.review(items: [item], batch: batch, document: document, store: store, client: client)
        }
        #expect(client.task == nil)
    }

    @Test func reviewAcceptsEvidenceFromAnotherCandidate() async throws {
        let (store, document, batch, first) = setup(); defer { try? FileManager.default.removeItem(at: store.root) }
        let secondCard = WorkshopCard(area: .characters, title: "人物")
        var second = WorkshopRevisionItem(before: WorkshopCardSnapshot(secondCard)); second.proposal = "证据句"
        var candidate = first; candidate.proposal = "候选句"
        let finding = "{\"cardID\":\"\(candidate.id.uuidString)\",\"candidateQuote\":\"候选句\",\"evidenceQuote\":\"证据句\",\"reason\":\"两项相互冲突\"}"
        let client = Client(reviewJSON(ids: [candidate.id, second.id], status: "block", findings: finding))
        var secondBatch = batch; secondBatch.items = [candidate, second]
        let result = try await WorkshopRevisionAIService.review(items: [candidate, second], batch: secondBatch, document: document, store: store, client: client)
        #expect(result.verdict == "block")
    }
}
