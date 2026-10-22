import SwiftData
import SwiftUI

/// Read-only account-local activity. No prompts, responses, endpoints or keys.
struct AIUsageSettings: View {
    @Query private var projects: [StoryProject]
    @Query private var libraryGroups: [LibraryGroup]
    @State private var ledger: StoryAIUsageLedger
    @State private var period = AIUsagePeriod.last30Days
    @State private var grouping = AIUsageGrouping.project
    @State private var now = Date.now

    init(ledger: StoryAIUsageLedger? = nil) {
        _ledger = State(initialValue: ledger ?? Self.defaultLedger)
    }

    private static var defaultLedger: StoryAIUsageLedger {
        // Isolated previews and UI tests must not display the author's real usage.
        if AppRuntime.usesIsolatedData {
            let id = UUID().uuidString
            return StoryAIUsageLedger(defaults: UserDefaults(suiteName: "storymentor.usage-preview." + id)!,
                                      directory: FileManager.default.temporaryDirectory.appendingPathComponent(id))
        }
        return .shared
    }

    private var projectNames: [UUID: String] {
        Dictionary(projects.map { ($0.id, $0.title) }
            + libraryGroups.filter { $0.parent == nil }.map { ($0.id, $0.title) },
            uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        let rows = ledger.rows.filter { period.contains($0.at, now: now) }
        let summary = AIUsageSummary(rows: rows)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("AI 用量").interfaceFont(.title2.weight(.semibold))
                Spacer()
                Button("刷新", systemImage: "arrow.clockwise") { now = .now }
                    .help("更新当前时间范围内的记录")
            }
            Text("本机已记录的写作调用；费用按调用时的参考单价估算，以服务商账单为准。")
                .interfaceFont(.callout).foregroundStyle(.secondary)
            HStack {
                Picker("时间范围", selection: $period) {
                    ForEach(AIUsagePeriod.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityLabel("用量时间范围")
                Picker("按", selection: $grouping) {
                    ForEach(AIUsageGrouping.allCases) { Text($0.title).tag($0) }
                }
                .frame(width: 135)
                .accessibilityLabel("用量分组方式")
            }
            summaryView(summary)
            if rows.isEmpty {
                ContentUnavailableView("这段时间没有用量记录", systemImage: "chart.bar.xaxis",
                                       description: Text("写作调用完成后会出现在这里。连接测试不计入。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(AIUsageGroup.make(rows: rows, by: grouping, projectNames: projectNames)) { group in
                        Section {
                            ForEach(group.rows) { row in
                                AIUsageActivityRow(row: row, projectTitle: AIUsageGroup.projectTitle(row.projectID, names: projectNames))
                            }
                        } header: {
                            HStack(alignment: .firstTextBaseline) {
                                Text(group.title).textSelection(.enabled)
                                Spacer()
                                Text(groupSummary(group.summary))
                                    .foregroundStyle(.secondary)
                            }
                            .interfaceFont(.caption)
                        }
                    }
                }
                .listStyle(.inset)
                .accessibilityIdentifier("settings.usage.activity")
            }
            Text("未回报用量或缺少参考单价的调用显示“未知”，不会按免费处理。这里只包含已记入账本的调用；失败、取消或重试的服务端收费可能未被记录。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .frame(width: 720, height: 640)
        .onAppear { now = .now }
        .onChange(of: ledger.rows.count) { _, _ in now = .now }
        .accessibilityIdentifier("settings.ai-usage")
    }

    private func summaryView(_ summary: AIUsageSummary) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 24) {
                    metric("已记录调用", value: "\(summary.callCount) 次")
                    metric("已回报输入", value: tokens(summary.promptTokens))
                    metric("已回报输出", value: tokens(summary.completionTokens))
                    metric("已估算费用", value: summary.estimatedUSD.map { UsageMoney.text($0) + " 美元" } ?? "未知")
                }
                if summary.unmeasuredCallCount > 0 || summary.unestimatedCallCount > 0 {
                    Text("\(summary.unmeasuredCallCount) 次未回报有效用量；\(summary.unestimatedCallCount) 次费用未知。以上合计只含已知部分。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                } else if summary.callCount > 0 {
                    Text("费用沿用调用时保存的估价，不会随之后的单价表变化。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).interfaceFont(.caption).foregroundStyle(.secondary)
            Text(value).interfaceFont(.callout.weight(.medium)).monospacedDigit()
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tokens(_ value: Int?) -> String {
        value.map { $0.formatted() + " token" } ?? "未知"
    }

    private func groupSummary(_ summary: AIUsageSummary) -> String {
        let amount = summary.estimatedUSD.map { UsageMoney.text($0) + " 美元（估算）" } ?? "费用未知"
        let missing = summary.estimatedUSD != nil && summary.unestimatedCallCount > 0
            ? " · 另 \(summary.unestimatedCallCount) 次费用未知" : ""
        return "\(summary.callCount) 次 · \(amount)\(missing)"
    }
}

private struct AIUsageActivityRow: View {
    let row: UsageRow
    let projectTitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.task.isEmpty ? "未标注任务" : row.task).interfaceFont(.body.weight(.medium))
                Spacer()
                Text(row.at.formatted(date: .abbreviated, time: .shortened))
                    .interfaceFont(.caption).foregroundStyle(.secondary)
            }
            Text(projectTitle + " · " + AIUsageGroup.providerTitle(row.provider) + " · "
                 + (row.model.isEmpty ? "未记录模型" : row.model))
                .interfaceFont(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text(row.hasReportedTokenCounts
                     ? "输入 \(row.promptTokens.formatted()) · 输出 \(row.completionTokens.formatted()) token"
                     : "用量未知 · 服务商未回报有效计量")
                Spacer()
                if let estimate = row.recordedEstimateUSD {
                    Text(UsageMoney.text(estimate) + " 美元（估算）")
                } else {
                    Text("费用未知 · " + (row.unknownEstimateReason ?? "未记录"))
                }
            }
            .interfaceFont(.caption).foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .textSelection(.enabled)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}
