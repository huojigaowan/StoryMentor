import AppKit
import Foundation

/// 一段正文在纸面上的样子：作者手动指定的元素优先，否则用解析推断的类型。
struct ScreenplayResolvedParagraph: Identifiable, Hashable {
    var id: Int { index }
    let index: Int
    /// UTF-16 范围，含行尾换行符。
    let range: NSRange
    /// 去掉首尾空白的段落文字。
    let text: String
    let type: FountainElementType
    /// 决定元素的手动指定；推断出来的为 nil。
    let styleID: String?
}

/// 查找、改名、报告、格式检查、打印共用的段落视图，和纸面上看到的元素保持一致。
enum ScreenplayElementResolver {
    static func paragraphs(
        in text: String,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition]
    ) -> [ScreenplayResolvedParagraph] {
        let snapshots = FountainParser.paragraphs(in: text)
        let lookup = ScreenplayParagraphAssignmentReconciler.AssignmentLookup(
            assignments: assignments,
            validStyleIDs: Set(styles.map(\.id)),
            prefixWindow: 2,
            liveFingerprints: Set(snapshots.map(\.trimmedText))
        )
        let stylesByID = Dictionary(styles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return snapshots.map { paragraph in
            let style = lookup.match(paragraph).flatMap { stylesByID[$0.elementStyleID] }
            return ScreenplayResolvedParagraph(
                index: paragraph.index,
                range: paragraph.utf16Range,
                text: paragraph.trimmedText,
                type: style?.baseType ?? paragraph.inferredType,
                styleID: style?.id
            )
        }
    }
}

/// 人物行的名字：去掉 `@` 标记和 (V.O.)、（画外音）这类扩展。
enum ScreenplayCueName {
    static func name(from cue: String) -> String {
        var value = cue.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("^@") {
            value.removeFirst(2)
        } else if value.hasPrefix("@") {
            value.removeFirst()
        }
        if let cut = value.firstIndex(where: { $0 == "(" || $0 == "（" }) {
            value = String(value[..<cut])
        }
        return value.trimmingCharacters(in: .whitespaces)
    }
}

/// 字数与估算篇幅。字数规则与状态栏一致：中文每字计 1，英文每词计 1。
enum ScreenplayTextMetrics {
    static func wordCount(_ text: String) -> Int {
        var count = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            if scalar.properties.isIdeographic {
                count += 1
                inWord = false
            } else if CharacterSet.alphanumerics.contains(scalar) {
                if !inWord { count += 1 }
                inWord = true
            } else {
                inWord = false
            }
        }
        return count
    }

    /// 按每行能放下的字数估算行数，只用于报告和统计，不替代真实分页。
    static func estimatedLines(for paragraph: ScreenplayResolvedParagraph) -> Int {
        guard !paragraph.text.isEmpty else { return 1 }
        let perLine: Int
        switch paragraph.type {
        case .dialogue, .dualDialogue: perLine = 35
        case .parenthetical: perLine = 25
        case .character, .sceneHeading, .transition, .shot, .section: perLine = 60
        default: perLine = 60
        }
        return max(1, Int((Double(paragraph.text.count) / Double(perLine)).rounded(.up)))
    }

    /// 一页约 55 行（Final Draft 标准版式）。
    static func estimatedPages(_ paragraphs: [ScreenplayResolvedParagraph]) -> Double {
        let lines = paragraphs.reduce(0) { $0 + estimatedLines(for: $1) + 1 }
        return Double(lines) / 55
    }
}

// MARK: - 查找替换

struct ScreenplayFindQuery: Equatable {
    var find = ""
    var replacement = ""
    /// 空集合表示所有元素。
    var elements: Set<FountainElementType> = []
    var caseSensitive = false
    var wholeWord = false
}

struct ScreenplayFindMatch: Identifiable, Hashable {
    var id: Int { range.location }
    let range: NSRange
    let type: FountainElementType
    let paragraphIndex: Int
    let context: String
}

enum ScreenplayFinder {
    static func matches(
        in text: String,
        query: ScreenplayFindQuery,
        paragraphs: [ScreenplayResolvedParagraph]
    ) -> [ScreenplayFindMatch] {
        guard !query.find.isEmpty else { return [] }
        let value = text as NSString
        var options: NSString.CompareOptions = []
        if !query.caseSensitive { options.insert(.caseInsensitive) }
        var result: [ScreenplayFindMatch] = []
        for paragraph in paragraphs where query.elements.isEmpty || query.elements.contains(paragraph.type) {
            let end = min(NSMaxRange(paragraph.range), value.length)
            var cursor = min(paragraph.range.location, end)
            while cursor < end {
                let found = value.range(
                    of: query.find,
                    options: options,
                    range: NSRange(location: cursor, length: end - cursor)
                )
                guard found.location != NSNotFound, found.length > 0 else { break }
                if !query.wholeWord || isWholeWord(found, in: value) {
                    result.append(ScreenplayFindMatch(
                        range: found,
                        type: paragraph.type,
                        paragraphIndex: paragraph.index,
                        context: paragraph.text
                    ))
                }
                cursor = NSMaxRange(found)
            }
        }
        return result
    }

    /// 整词只对 ASCII 字母和数字生效；中文没有空格分词，按子串匹配。
    private static func isWholeWord(_ range: NSRange, in value: NSString) -> Bool {
        func isWordUnit(_ unit: unichar) -> Bool {
            guard let scalar = Unicode.Scalar(unit), scalar.isASCII else { return false }
            return CharacterSet.alphanumerics.contains(scalar)
        }
        if range.location > 0, isWordUnit(value.character(at: range.location - 1)) { return false }
        let after = NSMaxRange(range)
        if after < value.length, isWordUnit(value.character(at: after)) { return false }
        return true
    }

    /// 从后往前替换，前面的范围不会因为后面的替换而移动。
    static func replacing(_ matches: [ScreenplayFindMatch], in text: String, with replacement: String) -> String {
        let result = NSMutableString(string: text)
        for match in matches.sorted(by: { $0.range.location > $1.range.location }) {
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }
}

// MARK: - 角色全局改名

enum ScreenplayCharacterRenamer {
    /// 只改人物行上的名字，对白和动作里出现的同名字不动。
    static func rename(
        _ oldName: String,
        to newName: String,
        in text: String,
        paragraphs: [ScreenplayResolvedParagraph]
    ) -> (text: String, count: Int) {
        let from = oldName.trimmingCharacters(in: .whitespaces)
        let to = newName.trimmingCharacters(in: .whitespaces)
        guard !from.isEmpty, !to.isEmpty, from != to else { return (text, 0) }
        let value = text as NSString
        var ranges: [NSRange] = []
        for paragraph in paragraphs where paragraph.type == .character {
            let raw = value.substring(with: clamped(paragraph.range, to: value.length))
            guard let inner = nameRange(inCue: raw, name: from) else { continue }
            ranges.append(NSRange(location: paragraph.range.location + inner.location, length: inner.length))
        }
        let result = NSMutableString(string: text)
        for range in ranges.sorted(by: { $0.location > $1.location }) {
            result.replaceCharacters(in: range, with: to)
        }
        return (result as String, ranges.count)
    }

    /// 人物行开头的名字（可带 `@` 标记），名字后面只能是空白或括号扩展。
    static func nameRange(inCue line: String, name: String) -> NSRange? {
        let value = line as NSString
        var start = 0
        if value.hasPrefix("^@") {
            start = 2
        } else if value.hasPrefix("@") {
            start = 1
        }
        while start < value.length, value.character(at: start) == 0x20 {
            start += 1
        }
        guard start < value.length else { return nil }
        let found = value.range(
            of: name,
            options: [.anchored],
            range: NSRange(location: start, length: value.length - start)
        )
        guard found.location != NSNotFound else { return nil }
        let after = NSMaxRange(found)
        if after < value.length {
            let next = value.substring(with: NSRange(location: after, length: 1))
            let isBoundary = next.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
                || next == "(" || next == "（"
            guard isBoundary else { return nil }
        }
        return found
    }

    fileprivate static func clamped(_ range: NSRange, to length: Int) -> NSRange {
        let start = min(max(0, range.location), length)
        return NSRange(location: start, length: min(range.length, length - start))
    }
}

// MARK: - 大小写

enum ScreenplayCaseTransform: String, CaseIterable, Identifiable {
    case upper, lower, capitalized, toggle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .upper: "全部大写"
        case .lower: "全部小写"
        case .capitalized: "首字母大写"
        case .toggle: "切换大小写"
        }
    }

    func apply(_ value: String) -> String {
        switch self {
        case .upper: value.uppercased()
        case .lower: value.lowercased()
        case .capitalized: value.capitalized
        case .toggle: value.map { $0.isUppercase ? $0.lowercased() : $0.uppercased() }.joined()
        }
    }
}

// MARK: - 场次

struct ScreenplaySceneSlice: Identifiable {
    var id: Int { number }
    /// 从 1 开始。
    let number: Int
    let heading: String
    let location: String?
    let paragraphs: [ScreenplayResolvedParagraph]

    var hasHeading: Bool { heading != FountainSceneSnapshot.untitledHeading }
}

enum ScreenplayScenes {
    /// 每个场景标题开始新的一场；第一个标题之前的内容自成一场，标题为占位。
    static func split(_ paragraphs: [ScreenplayResolvedParagraph]) -> [ScreenplaySceneSlice] {
        var groups: [(heading: String?, body: [ScreenplayResolvedParagraph])] = []
        for paragraph in paragraphs {
            if paragraph.type == .sceneHeading || groups.isEmpty {
                groups.append((paragraph.type == .sceneHeading ? paragraph.text : nil, []))
            }
            groups[groups.count - 1].body.append(paragraph)
        }
        return groups.enumerated().map { offset, group in
            ScreenplaySceneSlice(
                number: offset + 1,
                heading: group.heading ?? FountainSceneSnapshot.untitledHeading,
                location: group.heading.flatMap { ScreenplaySmartType.location(inHeading: $0) },
                paragraphs: group.body
            )
        }
    }

    /// 光标所在的那一场。
    static func sceneContaining(_ location: Int, in scenes: [ScreenplaySceneSlice]) -> ScreenplaySceneSlice? {
        scenes.last { scene in
            guard let first = scene.paragraphs.first, let last = scene.paragraphs.last else { return false }
            return location >= first.range.location && location < NSMaxRange(last.range)
        } ?? scenes.first
    }

    /// 一整场的文字范围，含结尾换行。
    static func range(of scene: ScreenplaySceneSlice) -> NSRange? {
        guard let first = scene.paragraphs.first, let last = scene.paragraphs.last else { return nil }
        return NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
    }
}

// MARK: - 报告

enum ScreenplayReportKind: String, CaseIterable, Identifiable {
    case scenes, locations, characters, cast, notes, tags, statistics

    var id: String { rawValue }

    var title: String {
        switch self {
        case .scenes: "场景报告"
        case .locations: "地点报告"
        case .characters: "人物报告"
        case .cast: "演员表报告"
        case .notes: "注释报告"
        case .tags: "标签报告"
        case .statistics: "统计报告"
        }
    }
}

struct ScreenplayReportTable: Equatable {
    let title: String
    let headers: [String]
    let rows: [[String]]

    /// 报告导出为 PDF 时的 Markdown 文本，一行一条记录。
    var markdown: String {
        guard !rows.isEmpty else { return "没有可列出的内容。" }
        return rows.map { row in row.joined(separator: "　·　") }.joined(separator: "\n")
    }
}

struct ScreenplayReportInputs {
    var paragraphs: [ScreenplayResolvedParagraph]
    var nonSpeakingCharacters: [String] = []
    var tags: [ProductionTag] = []
    var tagCategories: [ProductionTagCategory] = []
}

enum ScreenplayReports {
    static func table(_ kind: ScreenplayReportKind, inputs: ScreenplayReportInputs) -> ScreenplayReportTable {
        let scenes = ScreenplayScenes.split(inputs.paragraphs)
        switch kind {
        case .scenes:
            return ScreenplayReportTable(title: kind.title, headers: ["场号", "场景标题", "地点", "人物", "估算篇幅"], rows: scenes.map { scene in
                let lines = scene.paragraphs.reduce(0) { $0 + ScreenplayTextMetrics.estimatedLines(for: $1) + 1 }
                return [
                    "\(scene.number)",
                    scene.hasHeading ? scene.heading : "（未建立场景标题）",
                    scene.location ?? "—",
                    speakers(in: scene.paragraphs).joined(separator: "、"),
                    String(format: "%.1f 页", Double(lines) / 55)
                ]
            })
        case .locations:
            var groups: [String: [Int]] = [:]
            for scene in scenes {
                groups[scene.location ?? "（未标地点）", default: []].append(scene.number)
            }
            return ScreenplayReportTable(title: kind.title, headers: ["地点", "次数", "场次"], rows: groups
                .sorted { $0.key < $1.key }
                .map { [$0.key, "\($0.value.count)", $0.value.map(String.init).joined(separator: "、")] })
        case .characters:
            let stats = characterStats(scenes: scenes)
            return ScreenplayReportTable(title: kind.title, headers: ["人物", "对白行数", "字数", "出场场次"], rows: stats
                .sorted { $0.lines == $1.lines ? $0.name < $1.name : $0.lines > $1.lines }
                .map { ["\($0.name)", "\($0.lines)", "\($0.words)", $0.scenes.sorted().map(String.init).joined(separator: "、")] })
        case .cast:
            let stats = characterStats(scenes: scenes)
            var rows = stats.map { ["\($0.name)", "说话", $0.scenes.sorted().map(String.init).joined(separator: "、")] }
            let speaking = Set(stats.map(\.name))
            for name in inputs.nonSpeakingCharacters where !speaking.contains(name) {
                rows.append([name, "无对白", "—"])
            }
            return ScreenplayReportTable(title: kind.title, headers: ["人物", "类别", "场次"], rows: rows)
        case .notes:
            var rows: [[String]] = []
            for scene in scenes {
                for paragraph in scene.paragraphs where paragraph.type == .note && !paragraph.text.isEmpty {
                    rows.append(["\(scene.number)", paragraph.text])
                }
            }
            return ScreenplayReportTable(title: kind.title, headers: ["场号", "注释"], rows: rows)
        case .tags:
            let categoryNames = Dictionary(inputs.tagCategories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            let rows = inputs.tags.map { tag in
                [categoryNames[tag.categoryID] ?? "未分类", tag.name, tag.linkedCharacter ?? "—"]
            }
            return ScreenplayReportTable(title: kind.title, headers: ["类别", "标签", "关联人物"], rows: rows)
        case .statistics:
            let paragraphs = inputs.paragraphs
            let text = paragraphs.map(\.text).joined(separator: "\n")
            let dialogueChars = paragraphs.filter { $0.type == .dialogue || $0.type == .dualDialogue }
                .reduce(0) { $0 + $1.text.count }
            let totalChars = max(1, paragraphs.reduce(0) { $0 + $1.text.count })
            let names = Set(characterStats(scenes: scenes).map(\.name))
            return ScreenplayReportTable(title: kind.title, headers: ["项目", "数值"], rows: [
                ["字数", "\(ScreenplayTextMetrics.wordCount(text))"],
                ["场景数", "\(scenes.filter(\.hasHeading).count)"],
                ["人物数", "\(names.count)"],
                ["对白行数", "\(paragraphs.filter { $0.type == .dialogue }.count)"],
                ["动作段落数", "\(paragraphs.filter { $0.type == .action }.count)"],
                ["对白占比", String(format: "%.0f%%", Double(dialogueChars) * 100 / Double(totalChars))],
                ["估算页数", String(format: "%.1f", ScreenplayTextMetrics.estimatedPages(paragraphs))]
            ])
        }
    }

    /// 出现过对白的人物，按第一次说话的顺序。
    static func speakers(in paragraphs: [ScreenplayResolvedParagraph]) -> [String] {
        var seen: [String] = []
        for paragraph in paragraphs where paragraph.type == .character {
            let name = ScreenplayCueName.name(from: paragraph.text)
            if !name.isEmpty, !seen.contains(name) { seen.append(name) }
        }
        return seen
    }

    struct CharacterStat {
        let name: String
        var lines = 0
        var words = 0
        var scenes: Set<Int> = []
    }

    static func characterStats(scenes: [ScreenplaySceneSlice]) -> [CharacterStat] {
        var stats: [String: CharacterStat] = [:]
        for scene in scenes {
            var cue: String?
            for paragraph in scene.paragraphs {
                switch paragraph.type {
                case .character:
                    let name = ScreenplayCueName.name(from: paragraph.text)
                    cue = name.isEmpty ? nil : name
                    if let cue {
                        var stat = stats[cue] ?? CharacterStat(name: cue)
                        stat.scenes.insert(scene.number)
                        stats[cue] = stat
                    }
                case .dialogue, .dualDialogue:
                    guard let cue else { continue }
                    var stat = stats[cue] ?? CharacterStat(name: cue)
                    stat.lines += 1
                    stat.words += ScreenplayTextMetrics.wordCount(paragraph.text)
                    stats[cue] = stat
                case .parenthetical:
                    continue
                default:
                    cue = nil
                }
            }
        }
        return Array(stats.values)
    }
}

// MARK: - 格式助手

struct ScreenplayFormatIssue: Identifiable, Hashable {
    let id = UUID()
    let paragraphIndex: Int
    let range: NSRange
    let message: String
}

enum ScreenplayFormatAssistant {
    static func issues(in text: String, paragraphs: [ScreenplayResolvedParagraph]) -> [ScreenplayFormatIssue] {
        let value = text as NSString
        var issues: [ScreenplayFormatIssue] = []
        let dialogueTypes: Set<FountainElementType> = [.dialogue, .dualDialogue, .parenthetical]
        let nonEmpty = paragraphs.filter { !$0.text.isEmpty }
        for (position, paragraph) in nonEmpty.enumerated() {
            let next = position + 1 < nonEmpty.count ? nonEmpty[position + 1] : nil
            let previous = position > 0 ? nonEmpty[position - 1] : nil
            func add(_ message: String) {
                issues.append(ScreenplayFormatIssue(paragraphIndex: paragraph.index, range: paragraph.range, message: message))
            }
            if paragraph.type == .character, !(next.map { dialogueTypes.contains($0.type) } ?? false) {
                add("人物名后面没有对白")
            }
            if paragraph.type == .dialogue || paragraph.type == .dualDialogue {
                let hasCue = previous.map { $0.type == .character || $0.type == .parenthetical || $0.type == .dialogue || $0.type == .dualDialogue } ?? false
                if !hasCue { add("对白前缺少人物名") }
            }
            if paragraph.type == .sceneHeading {
                let upper = paragraph.text.uppercased()
                let hasPlace = upper.contains("INT") || upper.contains("EXT") || upper.contains("I/E")
                    || paragraph.text.contains("内") || paragraph.text.contains("外")
                if !hasPlace { add("场景标题缺少内/外") }
            }
            if paragraph.type == .parenthetical, !(paragraph.text.hasPrefix("(") || paragraph.text.hasPrefix("（")) {
                add("括注没有括号")
            }
            let raw = value.substring(with: paragraph.range)
            if raw.hasPrefix(" ") || raw.hasPrefix("\t") { add("段首有多余空白") }
        }
        // 两个以上连续空行只算一次，报在空行之后的第一段上。
        var previousIndex = -1
        var blanks = 0
        for paragraph in paragraphs {
            if paragraph.text.isEmpty {
                blanks += 1
                continue
            }
            if blanks >= 2, previousIndex >= 0 {
                issues.append(ScreenplayFormatIssue(paragraphIndex: paragraph.index, range: paragraph.range, message: "连续多个空行"))
            }
            blanks = 0
            previousIndex = paragraph.index
        }
        return issues.sorted { $0.range.location < $1.range.location }
    }
}

// MARK: - 拼写检查

enum ScreenplaySpelling {
    /// 只检查英文单词。中文没有可靠的系统拼写检查，不在这里假装检查。
    static func misspellings(in text: String) -> [(range: NSRange, word: String)] {
        guard let expression = try? NSRegularExpression(pattern: "[A-Za-z]{2,}") else { return [] }
        let value = text as NSString
        let checker = NSSpellChecker.shared
        return expression.matches(in: text, range: NSRange(location: 0, length: value.length)).compactMap { match in
            let word = value.substring(with: match.range)
            let misspelled = checker.checkSpelling(of: word, startingAt: 0)
            guard misspelled.location != NSNotFound else { return nil }
            return (match.range, word)
        }
    }
}

// MARK: - 行级对比（跟踪更改与稿件比较）

struct ScreenplayLineRow: Identifiable, Equatable {
    enum Kind: Equatable { case same, removed, added }
    let id: Int
    let kind: Kind
    let text: String
    /// 同一处改动的增删行共享编号；相同行为 nil。
    let hunk: Int?
}

enum ScreenplayLineDiff {
    static func rows(old: String, new: String) -> [ScreenplayLineRow] {
        let oldLines = old.components(separatedBy: "\n")
        let newLines = new.components(separatedBy: "\n")
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in newLines.difference(from: oldLines) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var rows: [ScreenplayLineRow] = []
        var hunk = -1
        var inHunk = false
        var i = 0
        var j = 0
        func emit(_ kind: ScreenplayLineRow.Kind, _ text: String) {
            if kind == .same {
                inHunk = false
                rows.append(ScreenplayLineRow(id: rows.count, kind: kind, text: text, hunk: nil))
                return
            }
            if !inHunk {
                hunk += 1
                inHunk = true
            }
            rows.append(ScreenplayLineRow(id: rows.count, kind: kind, text: text, hunk: hunk))
        }
        while i < oldLines.count || j < newLines.count {
            if i < oldLines.count, removed.contains(i) {
                emit(.removed, oldLines[i])
                i += 1
            } else if j < newLines.count, inserted.contains(j) {
                emit(.added, newLines[j])
                j += 1
            } else if i < oldLines.count, j < newLines.count {
                emit(.same, newLines[j])
                i += 1
                j += 1
            } else if i < oldLines.count {
                emit(.removed, oldLines[i])
                i += 1
            } else {
                emit(.added, newLines[j])
                j += 1
            }
        }
        return rows
    }

    /// 接受某些改动后的基线：被接受的改动取新文字，其余保持旧文字。
    static func baseline(_ rows: [ScreenplayLineRow], accepting hunks: Set<Int>) -> String {
        var lines: [String] = []
        for row in rows {
            switch row.kind {
            case .same: lines.append(row.text)
            case .removed:
                if !hunks.contains(row.hunk ?? -1) { lines.append(row.text) }
            case .added:
                if hunks.contains(row.hunk ?? -1) { lines.append(row.text) }
            }
        }
        return lines.joined(separator: "\n")
    }

    /// 拒绝某些改动后的正文：被拒绝的改动恢复旧文字，其余保持新文字。
    static func current(_ rows: [ScreenplayLineRow], rejecting hunks: Set<Int>) -> String {
        var lines: [String] = []
        for row in rows {
            switch row.kind {
            case .same: lines.append(row.text)
            case .removed:
                if hunks.contains(row.hunk ?? -1) { lines.append(row.text) }
            case .added:
                if !hunks.contains(row.hunk ?? -1) { lines.append(row.text) }
            }
        }
        return lines.joined(separator: "\n")
    }
}
