import Foundation
import Testing
@testable import StoryMentor

struct AIUsageSummaryTests {
    @Test func missingUsageAndPricesRemainUnknownInMixedTotals() {
        let known = row(prompt: 10, completion: 20, usd: "0.25")
        let unreported = row(prompt: 900, completion: 800, usd: "123", usageReported: false)
        let unpriced = row(prompt: 30, completion: 40, usd: "0", unpriced: true)
        let result = AIUsageSummary(rows: [known, unreported, unpriced])

        #expect(result.callCount == 3)
        #expect(result.promptTokens == 40)
        #expect(result.completionTokens == 60)
        #expect(result.unmeasuredCallCount == 1)
        #expect(result.estimatedUSD == Decimal(string: "0.25"))
        #expect(result.estimatedCallCount == 1)
        #expect(result.unestimatedCallCount == 2)
        #expect(unreported.recordedEstimateUSD == nil)
        #expect(unpriced.recordedEstimateUSD == nil)
    }

    @Test func whollyUnknownCallsDoNotProduceZeroTotals() {
        let summary = AIUsageSummary(rows: [row(prompt: 0, completion: 0, usd: "0", usageReported: false)])
        #expect(summary.promptTokens == nil)
        #expect(summary.completionTokens == nil)
        #expect(summary.estimatedUSD == nil)
        #expect(summary.unestimatedCallCount == 1)
    }

    @Test func legacyMeasuredRowsAndRealZeroEstimateStayKnown() {
        let old = row(prompt: 2, completion: 3, usd: "0", usageReported: nil)
        let summary = AIUsageSummary(rows: [old])
        #expect(summary.promptTokens == 2)
        #expect(summary.completionTokens == 3)
        #expect(summary.estimatedUSD == .zero)
        #expect(summary.unestimatedCallCount == 0)
    }

    @Test func unusableRecordedEstimatesAreNotInventedFromRates() {
        let missing = row(prompt: 10, completion: 20, usd: "")
        let negative = row(prompt: 10, completion: 20, usd: "-0.25")
        let invalidCounts = row(prompt: -1, completion: 20, usd: "0.25")
        let summary = AIUsageSummary(rows: [missing, negative, invalidCounts])
        #expect(summary.promptTokens == 20)
        #expect(summary.estimatedUSD == nil)
        #expect(summary.unestimatedCallCount == 3)
    }

    @Test func groupingKeepsProviderAndUnassignedProjectsDistinct() {
        let project = UUID()
        var first = row(prompt: 1, completion: 2, usd: "0.1")
        first.projectID = project
        var second = first
        second.id = UUID()
        second.provider = "other"
        second.projectID = nil
        let modelGroups = AIUsageGroup.make(rows: [first, second], by: .model, projectNames: [:])
        #expect(modelGroups.count == 2)
        let projectGroups = AIUsageGroup.make(rows: [first, second], by: .project, projectNames: [project: "长河"])
        #expect(Set(projectGroups.map(\.title)) == ["长河", "未关联项目"])
        #expect(AIUsageGroup.projectTitle(project, names: [:]).contains(project.uuidString.prefix(8)))
    }

    @Test func recentPeriodUsesCalendarDaysAndRejectsFutureRows() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 24, hour: 12)))
        let firstDay = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 25)))
        #expect(AIUsagePeriod.last30Days.contains(firstDay, now: now, calendar: calendar))
        #expect(!AIUsagePeriod.last30Days.contains(firstDay.addingTimeInterval(-1), now: now, calendar: calendar))
        #expect(!AIUsagePeriod.today.contains(now.addingTimeInterval(1), now: now, calendar: calendar))
        #expect(AIUsagePeriod.today.contains(calendar.startOfDay(for: now), now: now, calendar: calendar))
    }

    private func row(prompt: Int, completion: Int, usd: String,
                     unpriced: Bool = false, usageReported: Bool? = true) -> UsageRow {
        UsageRow(id: UUID(), at: Date(timeIntervalSince1970: 1_792_800_000),
                 projectID: nil, provider: "deepSeek", model: "example", task: "试一笔",
                 promptTokens: prompt, completionTokens: completion,
                 promptUSDPerMillion: "2", completionUSDPerMillion: "3",
                 usd: usd, unpriced: unpriced, usageReported: usageReported)
    }
}
