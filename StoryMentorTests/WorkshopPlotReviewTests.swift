import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkshopPlotReviewTests {
    private func setup() throws -> (WorkshopSession, UUID) {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let session = try WorkshopSession(projectID: UUID(), store: store)
        let premise = try session.add(.premise)
        try session.edit(premise, text: "姐妹追查父亲留下的信。父亲三年前已去世，不能出场递信。")
        try session.lock(premise)
        let outline = try session.add(.outline)
        try session.edit(outline, text: "姐妹在照相馆发现信，不知道寄信人。第二集才发现邮戳。")
        try session.lock(outline)
        let id = try session.prepareEpisode(1, sourceText: "第1集\n父亲推门走进照相馆，把信递给女儿。")
        return (session, id)
    }
    @Test func aPlotContradictionIsPreservedAndBlocksApproval() async throws {
        let (session, id) = try setup(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let card = try #require(session.card(id))
        let client = PlotCheckClient()
        client.verdict = "block"
        client.findings = [.init(dimension: "timeline", candidateQuote: "父亲推门走进照相馆", evidenceQuote: "父亲三年前已去世", reason: "死亡后三年不能在当前场景递信。")]
        let receipt = try await WorkshopPlotReviewService.review(card, text: card.draft, document: session.document, store: session.store, sourceTexts: [:], client: client)
        #expect(!receipt.review.passed)
        #expect(session.card(id)?.draft == card.draft)
        #expect(throws: WorkbenchError.self) { try WorkshopPlotReviewService.requireApproval(card, text: card.draft, document: session.document, store: session.store, sourceTexts: [:]) }
        #expect(receipt.review.report.contains("死亡后三年"))
    }
    @Test func aBlockedDiagnosisWithAnUnmatchedQuoteRemainsVisibleAndNeverApproves() async throws {
        let (session, id) = try setup(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let card = try #require(session.card(id))
        let client = PlotCheckClient(); client.verdict = "block"
        client.findings = [.init(dimension: "timeline", candidateQuote: "模型改了标点的引句", evidenceQuote: "父亲三年前已去世", reason: "供作者核对")]
        let report = try await WorkshopPlotReviewService.review(card, text: card.draft, document: session.document, store: session.store, sourceTexts: [:], client: client)
        #expect(report.validationWarning != nil)
        #expect(WorkshopPlotReviewService.receipt(card, text: card.draft, document: session.document, store: session.store, sourceTexts: [:]) != nil)
        #expect(throws: WorkbenchError.self) { try WorkshopPlotReviewService.requireApproval(card, text: card.draft, document: session.document, store: session.store, sourceTexts: [:]) }
    }
    @Test func passingReceiptExpiresOnTextCanonOrOtherEpisodeChange() async throws {
        let (session, id) = try setup(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let card = try #require(session.card(id))
        _ = try await WorkshopPlotReviewService.review(card, text: card.draft, document: session.document, store: session.store, sourceTexts: [2: "前集原文"], client: PlotCheckClient())
        try WorkshopPlotReviewService.requireApproval(card, text: card.draft, document: session.document, store: session.store, sourceTexts: [2: "前集原文"])
        #expect(throws: WorkbenchError.self) { try WorkshopPlotReviewService.requireApproval(card, text: card.draft + "改动", document: session.document, store: session.store, sourceTexts: [2: "前集原文"]) }
        #expect(throws: WorkbenchError.self) { try WorkshopPlotReviewService.requireApproval(card, text: card.draft, document: session.document, store: session.store, sourceTexts: [2: "其他集有变化"]) }
        let prop = try session.add(.prop)
        try session.edit(prop, text: "信在女儿手里。")
        try session.lock(prop)
        #expect(throws: WorkbenchError.self) { try WorkshopPlotReviewService.requireApproval(card, text: card.draft, document: session.document, store: session.store, sourceTexts: [2: "前集原文"]) }
    }
    @Test func partialChecksAndFabricatedQuotesCannotProduceAnApproval() throws {
        let checks = ConsistencyReviewService.dimensionOrder.map { ConsistencyCheck(dimension: $0, status: "pass", reason: "已核对") }
        #expect(throws: WorkbenchError.self) {
            try WorkshopPlotReviewService.validate(.init(verdict: "pass", checks: Array(checks.prefix(9)), findings: []), candidate: "原文", evidence: "设定")
        }
        #expect(throws: WorkbenchError.self) {
            try WorkshopPlotReviewService.validate(.init(verdict: "block", checks: checks,
                findings: [.init(dimension: "props", candidateQuote: "并不存在", evidenceQuote: "设定", reason: "冲突")]), candidate: "原文", evidence: "设定")
        }
        #expect(throws: WorkbenchError.self) {
            try WorkshopPlotReviewService.validate(.init(verdict: "pass", checks: checks,
                findings: [.init(dimension: "props", candidateQuote: "原文", evidenceQuote: "设定", reason: "冲突")]), candidate: "原文", evidence: "设定")
        }
    }
    @Test func reviewerGetsAllLockedOutlinesAndDistinguishesUnconfirmedEpisodes() async throws {
        let (session, id) = try setup(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        _ = try session.prepareEpisode(2, sourceText: "一个尚未确定的寄信人")
        let client = PlotCheckClient()
        let card = try #require(session.card(id))
        _ = try await WorkshopPlotReviewService.review(card, text: card.draft, document: session.document, store: session.store, sourceTexts: [:], client: client)
        #expect(client.lastInput.contains("第二集才发现邮戳"))
        #expect(client.lastInput.contains("不是已确认事实"))
        #expect(client.lastInput.contains("一个尚未确定的寄信人"))
    }
}

@MainActor
final class PlotCheckClient: StoryAICompleting {
    var calls = 0
    var verdict = "pass"
    var findings: [WorkshopPlotFinding] = []
    var lastInput = ""
    func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?) async throws -> StoryAICompletion {
        calls += 1
        lastInput = input
        _ = try PromptAssembler.prepare(task: task, input: input, store: store)
        let checks = ConsistencyReviewService.dimensionOrder.map { ConsistencyCheck(dimension: $0, status: verdict == "pass" ? "pass" : ($0 == "timeline" ? verdict : "pass"), reason: "测试桩核对该项，不代表真实模型能力。") }
        let report = WorkshopPlotReview(verdict: verdict, checks: checks, findings: findings)
        return StoryAICompletion(content: String(decoding: try JSONEncoder().encode(report), as: UTF8.self), usage: .zero, task: task)
    }
}
