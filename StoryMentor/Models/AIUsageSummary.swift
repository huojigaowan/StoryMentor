import Foundation

/// Presentation totals use the recorded estimate, never today's price table.
/// A missing measurement or price remains unknown instead of becoming a zero.
nonisolated struct AIUsageSummary: Equatable, Sendable {
    let callCount: Int
    let measuredCallCount: Int
    let estimatedCallCount: Int
    let promptTokens: Int?
    let completionTokens: Int?
    let estimatedUSD: Decimal?

    var unmeasuredCallCount: Int { callCount - measuredCallCount }
    var unestimatedCallCount: Int { callCount - estimatedCallCount }

    init(rows: [UsageRow]) {
        callCount = rows.count
        let measured = rows.filter(\.hasReportedTokenCounts)
        measuredCallCount = measured.count
        promptTokens = measured.isEmpty ? nil : measured.reduce(0) { $0 + $1.promptTokens }
        completionTokens = measured.isEmpty ? nil : measured.reduce(0) { $0 + $1.completionTokens }
        let estimates = rows.compactMap(\.recordedEstimateUSD)
        estimatedCallCount = estimates.count
        estimatedUSD = estimates.isEmpty ? nil : estimates.reduce(Decimal.zero, +)
    }
}

nonisolated extension UsageRow {
    /// Older rows omitted the flag when provider usage was reported normally.
    var hasReportedTokenCounts: Bool {
        usageReported != false && promptTokens >= 0 && completionTokens >= 0
    }

    var recordedEstimateUSD: Decimal? {
        guard hasReportedTokenCounts, !unpriced,
              let value = UsageMoney.decimal(usd), !value.isNaN, value >= 0 else { return nil }
        return value
    }

    var unknownEstimateReason: String? {
        if !hasReportedTokenCounts { return "服务商未回报有效用量" }
        if unpriced { return "缺少参考单价" }
        if recordedEstimateUSD == nil { return "未保存有效估价" }
        return nil
    }
}

nonisolated enum AIUsageGrouping: String, CaseIterable, Identifiable, Sendable {
    case project, task, model
    var id: Self { self }
    var title: String {
        switch self {
        case .project: "项目"
        case .task: "任务"
        case .model: "模型"
        }
    }
}

nonisolated enum AIUsagePeriod: String, CaseIterable, Identifiable, Sendable {
    case today, last30Days, all
    var id: Self { self }
    var title: String {
        switch self {
        case .today: "今天"
        case .last30Days: "近 30 天"
        case .all: "全部记录"
        }
    }

    func contains(_ date: Date, now: Date, calendar: Calendar = .current) -> Bool {
        guard self != .all else { return true }
        let today = calendar.startOfDay(for: now)
        let start = self == .today ? today : calendar.date(byAdding: .day, value: -29, to: today) ?? today
        return date >= start && date <= now
    }
}

nonisolated struct AIUsageGroup: Identifiable, Sendable {
    let id: String
    let title: String
    let rows: [UsageRow]
    var summary: AIUsageSummary { AIUsageSummary(rows: rows) }

    static func make(rows: [UsageRow], by grouping: AIUsageGrouping,
                     projectNames: [UUID: String]) -> [AIUsageGroup] {
        let grouped = Dictionary(grouping: rows) { row in
            switch grouping {
            case .project: row.projectID?.uuidString ?? "unassigned"
            case .task: row.task
            case .model: row.provider + "\u{1f}" + row.model
            }
        }
        return grouped.map { key, rows in
            let ordered = rows.sorted { $0.at == $1.at ? $0.id.uuidString < $1.id.uuidString : $0.at > $1.at }
            let first = ordered[0]
            let title: String
            switch grouping {
            case .project: title = projectTitle(first.projectID, names: projectNames)
            case .task: title = first.task.isEmpty ? "未标注任务" : first.task
            case .model:
                title = (first.model.isEmpty ? "未记录模型" : first.model) + " · " + providerTitle(first.provider)
            }
            return AIUsageGroup(id: key, title: title, rows: ordered)
        }.sorted { lhs, rhs in
            let left = lhs.rows.first?.at ?? .distantPast
            let right = rhs.rows.first?.at ?? .distantPast
            return left == right ? lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending : left > right
        }
    }

    static func projectTitle(_ id: UUID?, names: [UUID: String]) -> String {
        guard let id else { return "未关联项目" }
        if let name = names[id], !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return name }
        return "未找到的项目 · " + id.uuidString.prefix(8)
    }

    static func providerTitle(_ raw: String) -> String {
        AIProvider(rawValue: raw)?.displayName ?? (raw.isEmpty ? "未记录连接" : raw)
    }
}
