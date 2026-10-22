import Foundation
import SwiftData

/// 智能过滤器, as Ulysses' filter form sets one up: sheets matching all, at
/// least one, or none of its conditions. Kept as JSON on a `.filter` group;
/// a filter inside a group searches that group, one at the top the whole 文库.
nonisolated struct LibraryFilter: Codable, Hashable, Sendable {
    enum Match: String, Codable, CaseIterable, Identifiable, Sendable {
        case all, any, none

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "所有"
            case .any: "至少一个"
            case .none: "没有"
            }
        }
    }

    enum Field: String, Codable, CaseIterable, Identifiable, Sendable {
        case text, keyword, modified, created, goal, material, favorite, notes, attachments

        var id: String { rawValue }

        var title: String {
            switch self {
            case .text: "文本"
            case .keyword: "关键字"
            case .modified: "修改日期"
            case .created: "创建日期"
            case .goal: "有目标"
            case .material: "为素材文稿"
            case .favorite: "为最爱文稿"
            case .notes: "有笔记"
            case .attachments: "有附件"
            }
        }

        var symbol: String {
            switch self {
            case .text: "text.alignleft"
            case .keyword: "tag"
            case .modified, .created: "calendar"
            case .goal: "target"
            case .material: "scribble.variable"
            case .favorite: "heart"
            case .notes: "text.bubble"
            case .attachments: "paperclip"
            }
        }

        var isDate: Bool { self == .modified || self == .created }
        /// Fields that are a yes or a no.
        var isFlag: Bool { !isDate && self != .text && self != .keyword }
    }

    enum TextOperator: String, Codable, CaseIterable, Identifiable, Sendable {
        case contains, lacks

        var id: String { rawValue }
        var title: String { self == .contains ? "包含" : "不包含" }
    }

    enum TextScope: String, Codable, CaseIterable, Identifiable, Sendable {
        case anywhere, title, notes

        var id: String { rawValue }

        var title: String {
            switch self {
            case .anywhere: "任意位置"
            case .title: "标题"
            case .notes: "文稿笔记"
            }
        }
    }

    enum DateOperator: String, Codable, CaseIterable, Identifiable, Sendable {
        case inLast, before, after, on

        var id: String { rawValue }

        var title: String {
            switch self {
            case .inLast: "最近"
            case .before: "早于"
            case .after: "晚于"
            case .on: "当天"
            }
        }
    }

    struct Condition: Codable, Hashable, Identifiable, Sendable {
        var id = UUID()
        var field: Field
        var textOperator: TextOperator = .contains
        var scope: TextScope = .anywhere
        var text = ""
        var dateOperator: DateOperator = .inLast
        var days = 7
        var date = Date.now
        /// For yes-or-no fields: 是 or 不是.
        var isTrue = true

        init(field: Field) { self.field = field }

        /// What one sheet looks like to a condition.
        struct Facts {
            var title: String
            var text: String
            var notes: [String]
            var keywords: [String]
            var modified: Date
            var created: Date
            var hasGoal: Bool
            var isMaterial: Bool
            var isFavorite: Bool
            var hasAttachments: Bool
        }

        func matches(_ facts: Facts, now: Date = .now, calendar: Calendar = .current) -> Bool {
            switch field {
            case .text:
                let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !needle.isEmpty else { return true }
                let haystacks: [String]
                switch scope {
                case .anywhere: haystacks = [facts.text] + facts.notes + facts.keywords
                case .title: haystacks = [facts.title]
                case .notes: haystacks = facts.notes
                }
                let found = haystacks.contains { $0.localizedCaseInsensitiveContains(needle) }
                return textOperator == .contains ? found : !found
            case .keyword:
                let needle = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !needle.isEmpty else { return textOperator == .contains ? !facts.keywords.isEmpty : facts.keywords.isEmpty }
                let found = facts.keywords.contains { $0.localizedCaseInsensitiveCompare(needle) == .orderedSame }
                return textOperator == .contains ? found : !found
            case .modified, .created:
                let value = field == .modified ? facts.modified : facts.created
                switch dateOperator {
                case .inLast:
                    let start = calendar.date(byAdding: .day, value: -max(0, days - 1), to: calendar.startOfDay(for: now)) ?? now
                    return value >= start
                case .before: return value < calendar.startOfDay(for: date)
                case .after:
                    let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? date
                    return value >= next
                case .on: return calendar.isDate(value, inSameDayAs: date)
                }
            case .goal: return facts.hasGoal == isTrue
            case .material: return facts.isMaterial == isTrue
            case .favorite: return facts.isFavorite == isTrue
            case .notes: return !facts.notes.isEmpty == isTrue
            case .attachments: return facts.hasAttachments == isTrue
            }
        }
    }

    var match: Match = .all
    var conditions: [Condition] = [Condition(field: .text)]

    init() {}

    func matches(_ facts: Condition.Facts, now: Date = .now) -> Bool {
        guard !conditions.isEmpty else { return true }
        switch match {
        case .all: return conditions.allSatisfy { $0.matches(facts, now: now) }
        case .any: return conditions.contains { $0.matches(facts, now: now) }
        case .none: return !conditions.contains { $0.matches(facts, now: now) }
        }
    }
}

/// 新建过滤器 and 编辑过滤器.
struct LibraryFilterFormRequest: Identifiable, Equatable {
    enum Kind: Equatable {
        case new(parent: UUID?)
        case edit(UUID)
    }

    let id = UUID()
    let kind: Kind
}

extension LibraryGroup {
    /// A filter's conditions; empty for every other kind of group.
    var filter: LibraryFilter {
        get {
            guard let filterData, !filterData.isEmpty else { return LibraryFilter() }
            return PersistentPayloadCodec.decode(LibraryFilter.self, from: filterData, default: LibraryFilter(),
                                                 label: "LibraryGroup.filter")
        }
        set {
            filterData = PersistentPayloadCodec.encode(newValue, preserving: filterData ?? Data(), label: "LibraryGroup.filter")
            touch()
        }
    }
}

extension LibrarySheet {
    /// What a filter reads of this sheet; written tags come from its digest.
    @MainActor
    var filterFacts: LibraryFilter.Condition.Facts {
        LibraryFilter.Condition.Facts(
            title: title, text: text, notes: notes.map(\.text),
            keywords: keywords + LibrarySheetDigests.shared.digest(for: self).tags,
            modified: updatedAt, created: createdAt, hasGoal: goal != nil, isMaterial: countsAsMaterial,
            isFavorite: isFavorite, hasAttachments: !attachments.isEmpty)
    }
}

extension LibraryStore {
    /// The sheets a filter lists, newest first: in its group when it sits in
    /// one, else in the whole 文库; never the trash.
    static func sheets(matching filterGroup: LibraryGroup, in context: ModelContext) -> [LibrarySheet] {
        sheets(matching: filterGroup, among: sheets(in: context))
    }

    /// The same, from sheets already at hand (a view's query).
    static func sheets(matching filterGroup: LibraryGroup, among all: [LibrarySheet]) -> [LibrarySheet] {
        let filter = filterGroup.filter
        let pool: [LibrarySheet]
        if let parent = filterGroup.parent {
            pool = parent.allSheets
        } else {
            pool = all.filter { sheet in
                guard !isInTrash(sheet), let group = sheet.group else { return false }
                return group.kind != .screenplay
            }
        }
        let now = Date.now
        return pool.filter { !isInTrash($0) && filter.matches($0.filterFacts, now: now) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// A new 智能过滤器 at the top of 笔记 or inside `parent`.
    @discardableResult
    static func createFilter(title: String, in parent: LibraryGroup?, filter: LibraryFilter, tint: LibraryTint = .standard,
                             symbolName: String = "", in context: ModelContext) -> LibraryGroup {
        let siblings = parent?.children.filter { !$0.isTrashed }
            ?? groups(in: context).filter { $0.parent == nil && $0.kind == .filter }
        let group = LibraryGroup(title: title, kind: .filter, ordinal: (siblings.map(\.ordinal).max() ?? 0) + 1,
                                 tint: tint, symbolName: symbolName)
        context.insert(group)
        group.parent = parent
        group.filter = filter
        parent?.touch()
        return group
    }
}
