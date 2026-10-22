import Foundation
import SwiftUI

/// What a group is to the 文库. Where a group sits (笔记 or 项目) follows from
/// its top-level ancestor; nested groups are always `.group`.
nonisolated enum LibraryGroupKind: String, Codable, CaseIterable, Sendable {
    /// 收件箱: where new notes land until the author files them.
    case inbox
    /// A top-level group under 笔记.
    case notes
    /// A long-form project (小说、长文) with its own groups.
    case project
    /// The 文库 row of a screenplay project; it opens the screenplay window.
    case screenplay
    /// A group inside a notes group or a project.
    case group
    /// 智能过滤器: lists the sheets matching its conditions, holds none.
    case filter
    /// 拉片: the fixed project at the top of 项目, one sheet per film, each
    /// filled in through the 拉片 form (`FilmStudy`).
    case filmStudy

    var defaultSymbol: String {
        switch self {
        case .inbox: "tray.and.arrow.down"
        case .notes: "folder"
        case .project: "book.closed"
        case .screenplay: "film"
        case .group: "folder"
        case .filter: "line.3.horizontal.decrease.circle"
        case .filmStudy: "film.stack"
        }
    }

    /// Top-level kinds listed under 项目.
    var isProject: Bool { self == .project || self == .screenplay }
}

/// The twelve colours of Ulysses' project, group and filter forms.
nonisolated enum LibraryTint: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard, red, orange, yellow, green, cyan, blue, indigo, purple, pink, brown, gray

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: "默认"
        case .red: "红色"
        case .orange: "橙色"
        case .yellow: "黄色"
        case .green: "绿色"
        case .cyan: "青色"
        case .blue: "蓝色"
        case .indigo: "靛蓝"
        case .purple: "紫色"
        case .pink: "粉色"
        case .brown: "棕色"
        case .gray: "灰色"
        }
    }

    /// `.standard` follows the system accent colour, as Ulysses' 默认 does.
    @MainActor var color: Color {
        switch self {
        case .standard: .accentColor
        case .red: .red
        case .orange: .orange
        case .yellow: .yellow
        case .green: .green
        case .cyan: .cyan
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .brown: .brown
        case .gray: .gray
        }
    }

    /// The swatch in the colour row; 默认 is drawn light grey with a ring.
    @MainActor var swatch: Color {
        self == .standard ? Color(nsColor: .tertiaryLabelColor) : color
    }
}

/// How a sheet list orders a group's sheets (排序).
nonisolated enum LibrarySortOrder: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual, title, modified, created

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: "手动"
        case .title: "按标题"
        case .modified: "按修改日期"
        case .created: "按创建日期"
        }
    }
}

nonisolated enum LibraryOrdering {
    static func groups(_ lhs: LibraryGroup, _ rhs: LibraryGroup) -> Bool {
        if lhs.ordinal != rhs.ordinal { return lhs.ordinal < rhs.ordinal }
        return lhs.createdAt < rhs.createdAt
    }

    static func sheets(_ sheets: [LibrarySheet], by order: LibrarySortOrder) -> [LibrarySheet] {
        switch order {
        case .manual:
            sheets.sorted {
                $0.ordinal != $1.ordinal ? $0.ordinal < $1.ordinal : $0.createdAt < $1.createdAt
            }
        case .title:
            sheets.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .modified:
            sheets.sorted { $0.updatedAt > $1.updatedAt }
        case .created:
            sheets.sorted { $0.createdAt > $1.createdAt }
        }
    }
}

/// A target for a sheet, a group or a project (目标), as in Ulysses: about,
/// at least, at most, or per day, in any counting unit, with an optional
/// deadline.
nonisolated struct WritingGoal: Codable, Hashable, Sendable {
    enum Comparison: String, Codable, CaseIterable, Identifiable, Sendable {
        case about, atLeast, atMost, perDay
        var id: String { rawValue }
        var title: String {
            switch self {
            case .about: "大约"
            case .atLeast: "最少"
            case .atMost: "最多"
            case .perDay: "每天"
            }
        }
    }

    enum State: Equatable, Sendable {
        /// Still short of the target.
        case underway
        /// Within reach of the target (大约: ±10%), or past it (最少、每天).
        case reached
        /// Over a 最多 target, or more than 10% over an 大约 one.
        case exceeded
    }

    var comparison: Comparison = .about
    var target: Int
    var unit: TextStatisticUnit = .words
    var deadline: Date?
    /// 每天: the count when today's writing began, and which day that was.
    var dayStamp: String?
    var dayBaseline: Int?

    init(comparison: Comparison = .about, target: Int, unit: TextStatisticUnit = .words, deadline: Date? = nil) {
        self.comparison = comparison
        self.target = max(1, target)
        self.unit = unit
        self.deadline = deadline
    }

    static func dayStamp(for date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The count this goal measures: today's growth for 每天, the whole otherwise.
    func measured(_ value: Int, on date: Date = .now) -> Int {
        guard comparison == .perDay else { return value }
        guard dayStamp == Self.dayStamp(for: date), let baseline = dayBaseline else { return 0 }
        return max(0, value - baseline)
    }

    /// 0…1 for the ring; over 1 is drawn full.
    func progress(_ value: Int, on date: Date = .now) -> Double {
        Double(measured(value, on: date)) / Double(max(1, target))
    }

    func state(_ value: Int, on date: Date = .now) -> State {
        let measured = Double(measured(value, on: date))
        let target = Double(max(1, self.target))
        switch comparison {
        case .about:
            if measured > target * 1.1 { return .exceeded }
            return measured >= target * 0.9 ? .reached : .underway
        case .atLeast, .perDay:
            return measured >= target ? .reached : .underway
        case .atMost:
            return measured > target ? .exceeded : .reached
        }
    }

    /// For 每天 goals: remembers where today began. Call before the count
    /// changes; returns nil when nothing needs saving.
    func startingDay(with currentValue: Int, on date: Date = .now) -> WritingGoal? {
        guard comparison == .perDay, dayStamp != Self.dayStamp(for: date) else { return nil }
        var next = self
        next.dayStamp = Self.dayStamp(for: date)
        next.dayBaseline = currentValue
        return next
    }

    /// With a deadline: how much is left to write each remaining day, today included.
    func dailyQuota(_ value: Int, on date: Date = .now) -> Int? {
        guard let deadline, comparison != .perDay, comparison != .atMost else { return nil }
        let calendar = Calendar.current
        let days = (calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                            to: calendar.startOfDay(for: deadline)).day ?? 0) + 1
        guard days > 0 else { return nil }
        let left = max(0, target - value)
        return Int((Double(left) / Double(days)).rounded(.up))
    }

    /// “大约 95,000 字”.
    var summary: String {
        "\(comparison.title) \(target.formatted()) \(unit.goalTitle)"
    }
}
