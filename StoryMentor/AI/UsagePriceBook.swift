import Foundation

/// Reference prices from the 2026-10-15 notes. They are editable starting values, not a measured rate.
nonisolated struct UsagePrice: Codable, Equatable, Sendable, Identifiable {
    var modelID: String
    var promptUSDPerMillion: String
    var completionUSDPerMillion: String
    var note: String
    var id: String { modelID }
    var promptRate: Decimal { UsageMoney.decimal(promptUSDPerMillion) ?? 0 }
    var completionRate: Decimal { UsageMoney.decimal(completionUSDPerMillion) ?? 0 }
}

nonisolated struct UsageRow: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    var at: Date
    var projectID: UUID?
    var provider: String
    var model: String
    var task: String
    var promptTokens: Int
    var completionTokens: Int
    var promptUSDPerMillion: String
    var completionUSDPerMillion: String
    /// Captured when the call was recorded. Later price edits do not change it.
    var usd: String
    var unpriced: Bool
    /// Nil on older entries means the provider supplied its usage normally.
    var usageReported: Bool? = nil
}

nonisolated enum UsageMoney {
    static let referenceCaption = "参考单价来自 2026-10-15 的公开价格，单位是美元 / 百万 tokens，按未命中缓存计。可以改。改价只影响之后的记账，历史行不变。这里没有中文字和 token 的换算，也没有节省比例。"

    static func decimal(_ text: String) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX"))
    }

    static func text(_ value: Decimal, digits: Int = 6) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = digits
        formatter.roundingMode = .halfUp
        return formatter.string(from: value as NSDecimalNumber) ?? "0"
    }

    static func cost(promptTokens: Int, completionTokens: Int, promptRate: Decimal, completionRate: Decimal) -> Decimal {
        let million = Decimal(1_000_000)
        return (Decimal(promptTokens) * promptRate + Decimal(completionTokens) * completionRate) / million
    }

    static let startingPrices: [UsagePrice] = [
        UsagePrice(modelID: "deepseek-v4-flash", promptUSDPerMillion: "0.15", completionUSDPerMillion: "0.6", note: "非高峰参考；高峰另计"),
        UsagePrice(modelID: "deepseek-v4-pro", promptUSDPerMillion: "0.66", completionUSDPerMillion: "1.98", note: "非高峰参考；高峰另计")
    ]
}

nonisolated enum BudgetGate {
    enum Level: Equatable, Sendable {
        case clear, notice, stop
    }

    static func level(spent: Decimal, cap: Decimal?) -> Level {
        guard let cap, cap > 0 else { return .clear }
        if spent >= cap { return .stop }
        if spent >= cap * Decimal(8) / Decimal(10) { return .notice }
        return .clear
    }
}
