import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct AIUsageReportingTests {
    @Test
    func unreportedUsageIsNotPresentedAsZeroDollars() throws {
        let (defaults, directory, cleanup) = try isolatedStorage()
        defer { cleanup() }
        let ledger = StoryAIUsageLedger(defaults: defaults, directory: directory)
        let completion = StoryAICompletion(
            content: "候选正文",
            usage: .zero,
            task: .writeEpisode,
            usageReported: false
        )

        ledger.record(completion, model: "grok-4.7", provider: "ccSwitch")

        #expect(ledger.lastSummary.contains("未回报用量"))
        #expect(ledger.rows.last?.usageReported == false)
        #expect(ledger.rows.last?.usd == "")
        #expect(ledger.pricedSummary.contains("未回报用量"))
        #expect(ledger.pricedSummary.contains("合计 0 美元") == false)
    }

    @Test
    func reloadKeepsAnUnknownUsageReportedValueFromOldBook() throws {
        let (defaults, directory, cleanup) = try isolatedStorage()
        defer { cleanup() }

        let id = UUID()
        let at = ISO8601DateFormatter().string(from: .now)
        let oldRow: [String: Any] = [
            "id": id.uuidString,
            "at": at,
            "provider": "deepSeek",
            "model": "deepseek-v4-flash",
            "task": "写本集",
            "promptTokens": 12,
            "completionTokens": 34,
            "promptUSDPerMillion": "0.15",
            "completionUSDPerMillion": "0.6",
            "usd": "0.000022",
            "unpriced": false
        ]
        let pricesData = try JSONEncoder().encode([UsagePrice(
            modelID: "deepseek-v4-flash",
            promptUSDPerMillion: "0.15",
            completionUSDPerMillion: "0.6",
            note: "legacy"
        )])
        let prices = try JSONSerialization.jsonObject(with: pricesData)
        let book: [String: Any] = ["prices": prices, "rows": [oldRow]]
        let data = try JSONSerialization.data(withJSONObject: book)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent("usage-ledger.json"))

        let ledger = StoryAIUsageLedger(defaults: defaults, directory: directory)

        #expect(ledger.rows.count == 1)
        #expect(ledger.rows.first?.id == id)
        #expect(ledger.rows.first?.usageReported == nil)
        #expect(ledger.rows.first?.usd == "0.000022")
    }

    @Test
    func usageRowDecodesLegacyJSONWithoutUsageReported() throws {
        let json = """
        {
          "id": "00000000-0000-0000-0000-000000000001",
          "at": "2026-10-17T00:00:00Z",
          "provider": "deepSeek",
          "model": "deepseek-v4-flash",
          "task": "写本集",
          "promptTokens": 1,
          "completionTokens": 2,
          "promptUSDPerMillion": "0.15",
          "completionUSDPerMillion": "0.6",
          "usd": "0.000001",
          "unpriced": false
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let row = try decoder.decode(UsageRow.self, from: Data(json.utf8))

        #expect(row.usageReported == nil)
        #expect(row.provider == "deepSeek")
        #expect(row.usd == "0.000001")
    }

    private func isolatedStorage() throws -> (UserDefaults, URL, () -> Void) {
        let suite = "ai-usage-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-usage-\(UUID().uuidString)", isDirectory: true)
        let cleanup = {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        return (defaults, directory, cleanup)
    }
}
