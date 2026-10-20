import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkshopUpgradeTests {
    @Test func oldPlanSpecKeepsEndingAndEpisodeCount() throws {
        let json = #"{"episodeCount":40,"ending":"拒后位，江南独美。"}"#
        let spec = try JSONDecoder().decode(SeriesPlanSpec.self, from: Data(json.utf8))
        #expect(spec.episodeCount == 40)
        #expect(spec.ending == "拒后位，江南独美。")
        #expect(spec.origin == .original)
        #expect(spec.targetDurationSeconds == 90)
        #expect(spec.targetBodyCharacters == 800)
        #expect(spec.budgetUSDText == "")
        let again = try JSONDecoder().decode(SeriesPlanSpec.self, from: JSONEncoder().encode(spec))
        #expect(again.ending == "拒后位，江南独美。")
        #expect(again.episodeCount == 40)
    }

    @Test func missingPlanFileStaysAtFortyAndNewProjectIsOneHundred() throws {
        let store = try temporaryStore()
        let missing = try SeriesPlanPolicy.spec(store)
        #expect(missing.episodeCount == 40)
        #expect(missing.ending == "")
        try SeriesPlanPolicy.save(.newProject, store: store)
        let saved = try SeriesPlanPolicy.spec(store)
        #expect(saved.episodeCount == 100)
        #expect(saved.targetDurationSeconds == 90)
        #expect(saved.targetBodyCharacters == 800)
        #expect(SeriesPlanSpec.defaultValue.episodeCount == 40)
    }

    @Test func spanLockRejectsACandidateThatDropsTheExcerpt() throws {
        let store = try temporaryStore()
        let lock = try TextSpanLockStore.lock(excerpt: "她把窗关上。", store: store)
        #expect(try TextSpanLockStore.violations(in: "内. 客厅 - 夜\n她把窗关上。\n林舟\n你终于来了。", store: store).isEmpty)
        let violations = try TextSpanLockStore.violations(in: "内. 客厅 - 夜\n她拉开了窗。", store: store)
        #expect(violations.map(\.id) == [lock.id])
        try TextSpanLockStore.unlock(id: lock.id, store: store)
        #expect(try TextSpanLockStore.violations(in: "她拉开了窗。", store: store).isEmpty)
    }

    @Test func priceEditDoesNotRewriteARecordedRow() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "workshop-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let ledger = StoryAIUsageLedger(defaults: defaults, directory: directory)
        let project = UUID()
        ledger.record(
            StoryAICompletion(content: "候选", usage: TokenUsage(promptTokens: 1_000_000, completionTokens: 0, totalTokens: 1_000_000), task: .writeEpisode),
            model: "deepseek-v4-flash",
            provider: "deepSeek",
            projectID: project
        )
        let before = try #require(ledger.rows.first?.usd)
        var prices = ledger.prices
        guard let index = prices.firstIndex(where: { $0.modelID == "deepseek-v4-flash" }) else {
            Issue.record("缺少 flash 参考价")
            return
        }
        prices[index].promptUSDPerMillion = "9"
        ledger.replacePrices(prices)
        #expect(ledger.rows.first?.usd == before)
        #expect(ledger.rows.first?.promptUSDPerMillion == "0.15")
        #expect(BudgetGate.level(spent: ledger.spent(projectID: project), cap: Decimal(string: "0.10")) == .stop)
        #expect(BudgetGate.level(spent: 8, cap: 10) == .notice)
        #expect(BudgetGate.level(spent: 1, cap: nil) == .clear)
        defaults.removePersistentDomain(forName: suite)
    }

    private func temporaryStore() throws -> LockedBundleStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return LockedBundleStore(root: root)
    }
}
