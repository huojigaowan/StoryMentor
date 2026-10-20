import Foundation
import Observation

/// Remembers provider token counts for real writing calls. Connection tests are not recorded.
@MainActor
@Observable
final class StoryAIUsageLedger {
    static let shared = StoryAIUsageLedger()

    private enum Key {
        static let prompt = "storymentor.usage.prompt"
        static let completion = "storymentor.usage.completion"
        static let total = "storymentor.usage.total"
        static let calls = "storymentor.usage.calls"
        static let lastTask = "storymentor.usage.lastTask"
        static let lastPrompt = "storymentor.usage.lastPrompt"
        static let lastCompletion = "storymentor.usage.lastCompletion"
        static let lastTotal = "storymentor.usage.lastTotal"
        static let lastUsageReported = "storymentor.usage.lastUsageReported"
    }

    private let defaults: UserDefaults
    private(set) var promptTokens: Int
    private(set) var completionTokens: Int
    private(set) var totalTokens: Int
    private(set) var calls: Int
    private(set) var lastTask: String
    private(set) var lastPrompt: Int
    private(set) var lastCompletion: Int
    private(set) var lastTotal: Int
    private(set) var lastUsageReported: Bool
    private(set) var prices: [UsagePrice]
    private(set) var rows: [UsageRow]
    private let directory: URL?

    init(defaults: UserDefaults = .standard, directory: URL? = nil) {
        self.defaults = defaults
        self.directory = directory
        promptTokens = defaults.integer(forKey: Key.prompt)
        completionTokens = defaults.integer(forKey: Key.completion)
        totalTokens = defaults.integer(forKey: Key.total)
        calls = defaults.integer(forKey: Key.calls)
        lastTask = defaults.string(forKey: Key.lastTask) ?? ""
        lastPrompt = defaults.integer(forKey: Key.lastPrompt)
        lastCompletion = defaults.integer(forKey: Key.lastCompletion)
        lastTotal = defaults.integer(forKey: Key.lastTotal)
        lastUsageReported = defaults.object(forKey: Key.lastUsageReported) as? Bool ?? true
        let stored = Self.loadBook(directory: directory)
        prices = stored.prices
        rows = stored.rows
    }

    func record(_ completion: StoryAICompletion, model: String, provider: String, projectID: UUID? = nil) {
        promptTokens += completion.usage.promptTokens
        completionTokens += completion.usage.completionTokens
        totalTokens += completion.usage.totalTokens
        calls += 1
        lastTask = completion.task.title
        lastPrompt = completion.usage.promptTokens
        lastCompletion = completion.usage.completionTokens
        lastTotal = completion.usage.totalTokens
        lastUsageReported = completion.usageReported
        defaults.set(promptTokens, forKey: Key.prompt)
        defaults.set(completionTokens, forKey: Key.completion)
        defaults.set(totalTokens, forKey: Key.total)
        defaults.set(calls, forKey: Key.calls)
        defaults.set(lastTask, forKey: Key.lastTask)
        defaults.set(lastPrompt, forKey: Key.lastPrompt)
        defaults.set(lastCompletion, forKey: Key.lastCompletion)
        defaults.set(lastTotal, forKey: Key.lastTotal)
        defaults.set(lastUsageReported, forKey: Key.lastUsageReported)

        let price = prices.first { $0.modelID == model }
        let promptRate = price?.promptUSDPerMillion ?? "0"
        let completionRate = price?.completionUSDPerMillion ?? "0"
        let usd = UsageMoney.cost(
            promptTokens: completion.usage.promptTokens,
            completionTokens: completion.usage.completionTokens,
            promptRate: price?.promptRate ?? 0,
            completionRate: price?.completionRate ?? 0
        )
        rows.append(UsageRow(
            id: UUID(),
            at: .now,
            projectID: projectID,
            provider: provider,
            model: model,
            task: completion.task.title,
            promptTokens: completion.usage.promptTokens,
            completionTokens: completion.usage.completionTokens,
            promptUSDPerMillion: promptRate,
            completionUSDPerMillion: completionRate,
            usd: completion.usageReported ? UsageMoney.text(usd) : "",
            unpriced: price == nil || !completion.usageReported,
            usageReported: completion.usageReported
        ))
        persistBook()
    }

    func spent(projectID: UUID) -> Decimal {
        rows.filter { $0.projectID == projectID }.reduce(Decimal(0)) { partial, row in
            partial + (UsageMoney.decimal(row.usd) ?? 0)
        }
    }

    func replacePrices(_ updated: [UsagePrice]) {
        prices = updated
        persistBook()
    }

    var lastSummary: String {
        guard calls > 0, !lastTask.isEmpty else { return "还没有计入的模型调用。" }
        guard lastUsageReported else { return "最近一次 \(lastTask)：服务商未回报用量，请以其后台记录为准。" }
        return "最近一次 \(lastTask)：提示 \(lastPrompt) · 生成 \(lastCompletion) · 合计 \(lastTotal)"
    }

    var totalSummary: String {
        "累计 \(calls) 次：提示 \(promptTokens) · 生成 \(completionTokens) · 合计 \(totalTokens)"
    }

    var pricedSummary: String {
        let reportedRows = rows.filter { $0.usageReported != false }
        let missing = rows.count - reportedRows.count
        if reportedRows.isEmpty, missing > 0 {
            return "已有 \(missing) 次调用未回报用量，费用未计入，请以服务商后台为准。"
        }
        let total = reportedRows.reduce(Decimal(0)) { $0 + (UsageMoney.decimal($1.usd) ?? 0) }
        let unpriced = reportedRows.filter(\.unpriced).count
        var text = "已按参考单价记下 \(reportedRows.count) 次，合计 \(UsageMoney.text(total)) 美元。"
        if unpriced > 0 { text += " 其中 \(unpriced) 次的模型不在单价表里，按 0 记。" }
        if missing > 0 { text += " 另有 \(missing) 次未回报用量，费用未计入，请以服务商后台为准。" }
        return text
    }

    private struct Book: Codable {
        var prices: [UsagePrice]
        var rows: [UsageRow]
    }

    private static func loadBook(directory: URL?) -> Book {
        guard let url = try? bookURL(directory: directory),
              let data = try? Data(contentsOf: url),
              let book = try? JSONDecoder.usage.decode(Book.self, from: data) else {
            return Book(prices: UsageMoney.startingPrices, rows: [])
        }
        if book.prices.isEmpty {
            return Book(prices: UsageMoney.startingPrices, rows: book.rows)
        }
        return book
    }

    private func persistBook() {
        guard let url = try? Self.bookURL(directory: directory) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder.usage.encode(Book(prices: prices, rows: rows)).write(to: url, options: .atomic)
    }

    private static func bookURL(directory: URL?) throws -> URL {
        if let directory { return directory.appendingPathComponent("usage-ledger.json") }
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return support
            .appendingPathComponent(ProductIdentity.applicationSupportFolder, isDirectory: true)
            .appendingPathComponent("usage-ledger.json")
    }
}

private extension JSONEncoder {
    static var usage: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var usage: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
