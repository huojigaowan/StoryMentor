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
    nonisolated static func wordCount(_ text: String) -> Int {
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

// MARK: - 替换

/// 正文里的一处替换。几处替换一起交给编辑器，是一次原生撤销；每一处只换自己那几个字，
/// 前后的段落和它们的元素指定不动。
struct ScreenplayTextReplacement: Hashable {
    let range: NSRange
    let replacement: String

    /// 两段文字不同的那一截。前后相同的部分不动，没改到的段落的元素样式就留在原处。
    static func difference(from old: String, to new: String) -> ScreenplayTextReplacement? {
        let a = old as NSString, b = new as NSString
        guard !a.isEqual(to: new) else { return nil }
        var prefix = 0
        let shorter = min(a.length, b.length)
        while prefix < shorter, a.character(at: prefix) == b.character(at: prefix) { prefix += 1 }
        // 不把一个由两个 UTF-16 单元组成的字切开。
        if prefix > 0, UTF16.isLeadSurrogate(a.character(at: prefix - 1)) { prefix -= 1 }
        var suffix = 0
        while suffix < shorter - prefix,
              a.character(at: a.length - 1 - suffix) == b.character(at: b.length - 1 - suffix) { suffix += 1 }
        if suffix > 0, UTF16.isTrailSurrogate(a.character(at: a.length - suffix)) { suffix -= 1 }
        return ScreenplayTextReplacement(
            range: NSRange(location: prefix, length: a.length - prefix - suffix),
            replacement: b.substring(with: NSRange(location: prefix, length: b.length - prefix - suffix))
        )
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

    /// 交给编辑器的替换，一次撤销。
    static func replacements(_ matches: [ScreenplayFindMatch], with replacement: String) -> [ScreenplayTextReplacement] {
        matches.map { ScreenplayTextReplacement(range: $0.range, replacement: replacement) }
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

/// 人物改名：正文里这个名字出现的每一处都改，人物行、对白、动作、场景标题都算。
/// 中文名逐字找，但不拆开更长的人物名（改“李明”不碰“李明亮”）；单字名只改人物行，
/// 单字在别的词里太常见。英文名只认整词，大小写跟着原处（JOHN → MIKE，John → Mike）。
enum ScreenplayCharacterRenamer {
    struct Occurrence: Equatable {
        let range: NSRange
        let paragraphIndex: Int
        let isCue: Bool
    }

    /// `others` 是全剧的人物名，其中包含这个名字的更长名字出现的地方不动。
    static func occurrences(
        of name: String,
        in text: String,
        paragraphs: [ScreenplayResolvedParagraph],
        protecting others: [String] = []
    ) -> [Occurrence] {
        let from = name.trimmingCharacters(in: .whitespaces)
        guard !from.isEmpty else { return [] }
        let value = text as NSString
        if isSingleIdeograph(from) {
            return paragraphs.compactMap { paragraph in
                guard paragraph.type == .character, ScreenplayCueName.name(from: paragraph.text) == from else { return nil }
                let raw = value.substring(with: clamped(paragraph.range, to: value.length))
                guard let inner = nameRange(inCue: raw, name: from) else { return nil }
                return Occurrence(range: NSRange(location: paragraph.range.location + inner.location, length: inner.length),
                                  paragraphIndex: paragraph.index, isCue: true)
            }
        }
        let length = (from as NSString).length
        let protected = others
            .filter { ($0 as NSString).length > length && $0.range(of: from, options: .caseInsensitive) != nil }
            .flatMap { ranges(of: $0, in: value) }
        return ranges(of: from, in: value).compactMap { range in
            guard !protected.contains(where: { NSIntersectionRange($0, range).length == range.length }),
                  let paragraph = paragraph(containing: range.location, in: paragraphs) else { return nil }
            return Occurrence(range: range, paragraphIndex: paragraph.index, isCue: paragraph.type == .character)
        }
    }

    static func rename(
        _ oldName: String,
        to newName: String,
        in text: String,
        paragraphs: [ScreenplayResolvedParagraph],
        protecting others: [String] = []
    ) -> (text: String, count: Int) {
        let edits = replacements(oldName, to: newName, in: text, paragraphs: paragraphs, protecting: others)
        let result = NSMutableString(string: text)
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
            result.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        return (result as String, edits.count)
    }

    /// 每一处要换掉的名字。新名字不能带换行，否则会多出段落。
    static func replacements(
        _ oldName: String,
        to newName: String,
        in text: String,
        paragraphs: [ScreenplayResolvedParagraph],
        protecting others: [String] = []
    ) -> [ScreenplayTextReplacement] {
        replacements([oldName], to: newName, in: text, paragraphs: paragraphs, protecting: others)
    }

    /// 几种写法（“沈青颜”“沈清晏”）一起改成同一个新名字。
    static func replacements(
        _ oldNames: [String],
        to newName: String,
        in text: String,
        paragraphs: [ScreenplayResolvedParagraph],
        protecting others: [String] = []
    ) -> [ScreenplayTextReplacement] {
        hits(oldNames, to: newName, in: text, paragraphs: paragraphs, protecting: others).map(\.edit)
    }

    /// 别的分集：按那一集自己的元素指定找段落，改完把改过的段落上的指定跟到新文字上，
    /// 免得手动指定的元素改名后掉回推断。
    static func renaming(
        _ oldNames: [String],
        to newName: String,
        in text: String,
        paragraphs: [ScreenplayResolvedParagraph]? = nil,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition],
        protecting others: [String] = []
    ) -> (text: String, assignments: [ScreenplayParagraphElementAssignment], count: Int) {
        let resolved = paragraphs ?? ScreenplayElementResolver.paragraphs(in: text, assignments: assignments, styles: styles)
        let found = hits(oldNames, to: newName, in: text, paragraphs: resolved, protecting: others)
        guard !found.isEmpty else { return (text, assignments, 0) }
        let result = NSMutableString(string: text)
        for hit in found.sorted(by: { $0.edit.range.location > $1.edit.range.location }) {
            result.replaceCharacters(in: hit.edit.range, with: hit.edit.replacement)
        }
        let renamed = result as String
        let renamedIndices = Set(found.map(\.paragraphIndex))
        let before = FountainParser.paragraphs(in: text)
        let after = Dictionary(FountainParser.paragraphs(in: renamed).map { ($0.index, $0.trimmedText) },
                               uniquingKeysWith: { first, _ in first })
        let lookup = ScreenplayParagraphAssignmentReconciler.AssignmentLookup(
            assignments: assignments,
            validStyleIDs: Set(styles.map(\.id)),
            prefixWindow: 2,
            liveFingerprints: Set(before.map(\.trimmedText))
        )
        var updated = assignments
        for paragraph in before where renamedIndices.contains(paragraph.index) {
            guard let match = lookup.match(paragraph),
                  let position = updated.firstIndex(where: { $0.id == match.id }),
                  let fingerprint = after[paragraph.index] else { continue }
            updated[position].paragraphIndex = paragraph.index
            updated[position].textFingerprint = fingerprint
        }
        return (renamed, updated, found.count)
    }

    static func renaming(
        _ oldName: String,
        to newName: String,
        in text: String,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition]
    ) -> (text: String, assignments: [ScreenplayParagraphElementAssignment], count: Int) {
        renaming([oldName], to: newName, in: text, assignments: assignments, styles: styles)
    }

    /// 英文名的大小写跟着原处：全大写的地方用全大写；别处作者打的若全是大写或全是小写，
    /// 就改成首字母大写。中文名照作者打的。
    static func adapted(_ newName: String, to matched: String) -> String {
        let letters = matched.filter { $0.isUppercase || $0.isLowercase }
        guard !letters.isEmpty else { return newName }
        if letters.count > 1, letters.allSatisfy(\.isUppercase) { return newName.uppercased() }
        if newName == newName.uppercased() || newName == newName.lowercased() { return newName.capitalized }
        return newName
    }

    private static func hits(
        _ oldNames: [String],
        to newName: String,
        in text: String,
        paragraphs: [ScreenplayResolvedParagraph],
        protecting others: [String]
    ) -> [(edit: ScreenplayTextReplacement, paragraphIndex: Int)] {
        let to = newName.trimmingCharacters(in: .whitespaces)
        guard !to.isEmpty, !to.contains(where: \.isNewline) else { return [] }
        let value = text as NSString
        var found: [(edit: ScreenplayTextReplacement, paragraphIndex: Int)] = []
        for name in oldNames {
            let from = name.trimmingCharacters(in: .whitespaces)
            guard !from.isEmpty, from != to else { continue }
            for occurrence in occurrences(of: from, in: text, paragraphs: paragraphs, protecting: others) {
                let matched = value.substring(with: occurrence.range)
                let replacement = adapted(to, to: matched)
                guard replacement != matched else { continue }
                found.append((ScreenplayTextReplacement(range: occurrence.range, replacement: replacement),
                              occurrence.paragraphIndex))
            }
        }
        // 几种写法在同一处重叠时只改先出现的那个。
        found.sort { $0.edit.range.location < $1.edit.range.location }
        var result: [(edit: ScreenplayTextReplacement, paragraphIndex: Int)] = []
        var end = 0
        for hit in found where hit.edit.range.location >= end {
            result.append(hit)
            end = NSMaxRange(hit.edit.range)
        }
        return result
    }

    /// 名字在全文的位置：照写的、全大写、首字母大写三种写法。
    private static func ranges(of name: String, in value: NSString) -> [NSRange] {
        var variants: [String] = []
        for variant in [name, name.uppercased(), name.capitalized] where !variants.contains(variant) {
            variants.append(variant)
        }
        var found = Set<NSRange>()
        for variant in variants {
            var location = 0
            while location < value.length {
                let range = value.range(of: variant, options: .literal,
                                        range: NSRange(location: location, length: value.length - location))
                guard range.location != NSNotFound, range.length > 0 else { break }
                if isWhole(range, in: value) { found.insert(range) }
                location = NSMaxRange(range)
            }
        }
        return found.sorted { $0.location < $1.location }
    }

    /// 名字两头若是英文这类用空格分词的字母，旁边不能紧挨着同类字母。
    private static func isWhole(_ range: NSRange, in value: NSString) -> Bool {
        let first = value.character(at: range.location)
        if isWordLetter(first), range.location > 0, isWordLetter(value.character(at: range.location - 1)) { return false }
        let end = NSMaxRange(range)
        if isWordLetter(value.character(at: end - 1)), end < value.length, isWordLetter(value.character(at: end)) { return false }
        return true
    }

    private static func isWordLetter(_ unit: unichar) -> Bool {
        guard unit < 0x2E80, let scalar = Unicode.Scalar(unit) else { return false }
        return CharacterSet.alphanumerics.contains(scalar)
    }

    private static func isSingleIdeograph(_ name: String) -> Bool {
        name.count == 1 && name.unicodeScalars.contains { $0.properties.isIdeographic }
    }

    /// 段落范围按顺序排、首尾相接（含换行），二分找到所在的那一段。
    private static func paragraph(containing location: Int,
                                  in paragraphs: [ScreenplayResolvedParagraph]) -> ScreenplayResolvedParagraph? {
        var low = 0
        var high = paragraphs.count - 1
        while low <= high {
            let middle = (low + high) / 2
            let range = paragraphs[middle].range
            if location < range.location {
                high = middle - 1
            } else if location >= NSMaxRange(range) {
                low = middle + 1
            } else {
                return paragraphs[middle]
            }
        }
        return nil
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

/// 改名面板打开时读一次：全剧每一集的文字和段落，当前这一集在前、用编辑器里最新的文字。
struct ScreenplayCharacterRenameSurvey {
    struct Episode {
        let isCurrent: Bool
        let text: String
        let paragraphs: [ScreenplayResolvedParagraph]
    }

    struct Count: Equatable {
        var current = 0
        var others = 0
        var otherEpisodes = 0
        var total: Int { current + others }
    }

    let episodes: [Episode]
    /// 全剧的人物：当前这一集的在前，其余按分集顺序。
    let speakers: [String]

    init(episodes: [Episode]) {
        self.episodes = episodes
        speakers = Self.speakers(in: episodes.map(\.paragraphs))
    }

    static func speakers(in episodes: [[ScreenplayResolvedParagraph]]) -> [String] {
        var seen = Set<String>()
        var names: [String] = []
        for paragraphs in episodes {
            for name in ScreenplayReports.speakers(in: paragraphs) where seen.insert(name).inserted {
                names.append(name)
            }
        }
        return names
    }

    func count(of name: String) -> Count {
        count(of: [name])
    }

    func count(of names: [String]) -> Count {
        var count = Count()
        for episode in episodes {
            let found = names.reduce(0) { total, name in
                total + ScreenplayCharacterRenamer.occurrences(
                    of: name, in: episode.text, paragraphs: episode.paragraphs, protecting: speakers).count
            }
            if episode.isCurrent {
                count.current += found
            } else if found > 0 {
                count.others += found
                count.otherEpisodes += 1
            }
        }
        return count
    }

    struct SoundAlike: Identifiable, Equatable {
        let name: String
        let count: Int
        /// 自己也上过人物行：多半是另一个人物，默认不一起改。
        let isSpeaker: Bool
        var id: String { name }
    }

    /// 同姓、读音相同（不计声调）的其他写法，例如“沈青颜”和“沈清晏”：AI 写的稿子里
    /// 同一个人常有几种写法。只看中文名，两个字以上。
    func soundAlikes(of name: String) -> [SoundAlike] {
        let from = name.trimmingCharacters(in: .whitespaces)
        let units = Array(from.utf16)
        guard units.count >= 2, from.unicodeScalars.count == units.count,
              from.unicodeScalars.allSatisfy(\.properties.isIdeographic) else { return [] }
        var reading = ChineseReading()
        let target = units.map { reading.syllable($0) }
        guard !target.contains(where: \.isEmpty) else { return [] }
        let surname = String(utf16CodeUnits: [units[0]], count: 1)
        var candidates = Set<String>()
        for episode in episodes {
            let value = episode.text as NSString
            var location = 0
            while location < value.length {
                let found = value.range(of: surname, options: .literal,
                                        range: NSRange(location: location, length: value.length - location))
                guard found.location != NSNotFound, found.location + units.count <= value.length else { break }
                location = found.location + 1
                var window = [units[0]]
                for offset in 1..<units.count {
                    let unit = value.character(at: found.location + offset)
                    guard unit == units[offset] || reading.syllable(unit) == target[offset] else { break }
                    window.append(unit)
                }
                if window.count == units.count, window != units {
                    candidates.insert(String(utf16CodeUnits: window, count: window.count))
                }
            }
        }
        return candidates
            .map { SoundAlike(name: $0, count: count(of: $0).total, isSpeaker: speakers.contains($0)) }
            .filter { $0.count > 0 }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }
}

/// 一个汉字不带声调的拼音，读过的记下来。
private struct ChineseReading {
    private var cache: [unichar: String] = [:]

    mutating func syllable(_ unit: unichar) -> String {
        if let known = cache[unit] { return known }
        var result = ""
        if let scalar = Unicode.Scalar(unit), scalar.properties.isIdeographic {
            result = String(Character(scalar)).applyingTransform(.mandarinToLatin, reverse: false)?
                .applyingTransform(.stripDiacritics, reverse: false)?.lowercased() ?? ""
        }
        cache[unit] = result
        return result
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
    /// 写了场景标题的场从 1 开始，和侧栏“这一集的场次”的序号一样。第一个场景标题之前的
    /// 文字（全文没有场景标题时就是整篇）编号为 0。
    let number: Int
    let heading: String
    let location: String?
    let paragraphs: [ScreenplayResolvedParagraph]

    var hasHeading: Bool { heading != FountainSceneSnapshot.untitledHeading }

    /// 列表里的名字：“第3场”，或“场景标题之前”。
    var title: String { Self.title(number) }

    static func title(_ number: Int) -> String {
        number == 0 ? "场景标题之前" : "第\(number)场"
    }

    /// 报告表格里的场号。
    static func cell(_ number: Int) -> String {
        number == 0 ? "—" : "\(number)"
    }
}

enum ScreenplayScenes {
    /// 每个场景标题开始新的一场。第一个标题之前有文字时，那些文字自成第 0 场，标题为占位；
    /// 只有空行时不算一场。
    static func split(_ paragraphs: [ScreenplayResolvedParagraph]) -> [ScreenplaySceneSlice] {
        var prelude: [ScreenplayResolvedParagraph] = []
        var groups: [(heading: String, body: [ScreenplayResolvedParagraph])] = []
        for paragraph in paragraphs {
            // 刚插进来、还没打字的场景标题行不开新场，和侧栏一致。
            if paragraph.type == .sceneHeading, !paragraph.text.isEmpty {
                groups.append((paragraph.text, []))
            }
            if groups.isEmpty {
                prelude.append(paragraph)
            } else {
                groups[groups.count - 1].body.append(paragraph)
            }
        }
        var slices: [ScreenplaySceneSlice] = []
        if prelude.contains(where: { !$0.text.isEmpty }) {
            slices.append(ScreenplaySceneSlice(
                number: 0, heading: FountainSceneSnapshot.untitledHeading, location: nil, paragraphs: prelude
            ))
        }
        for (offset, group) in groups.enumerated() {
            slices.append(ScreenplaySceneSlice(
                number: offset + 1,
                heading: group.heading,
                location: location(inHeading: group.heading),
                paragraphs: group.body
            ))
        }
        return slices
    }

    /// 场景标题里的地点：去掉内外景和时间。`1-1荒郊雪地 日 外`、`夜，符纸铺后灶。`、
    /// `顾府正厅 日 内` 这类中文写法交给解析器认；作者手动指定、又不像场景标题的段落，
    /// 整段文字就是地点。
    static func location(inHeading heading: String) -> String? {
        let display = FountainParser.displaySceneHeading(heading)
        if let components = FountainParser.sceneHeadingComponents(display),
           components.locationName != "未定地点" {
            return components.locationName
        }
        if let place = ScreenplaySmartType.location(inHeading: display) { return place }
        var place = display.trimmingCharacters(in: .whitespaces)
        while let last = place.last, "。.".contains(last) { place.removeLast() }
        place = place.trimmingCharacters(in: .whitespaces)
        return place.isEmpty ? nil : place
    }

    /// 作者的元素指定里和场次有关的部分，交给 `FountainParser.scenes(in:overrides:)`，
    /// 让侧栏、大纲和跳转按同样的场次走。
    static func headingOverrides(
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition]
    ) -> [FountainSceneHeadingOverride] {
        guard !assignments.isEmpty else { return [] }
        let types = Dictionary(styles.map { ($0.id, $0.baseType) }, uniquingKeysWith: { first, _ in first })
        return assignments.compactMap { assignment in
            guard let type = types[assignment.elementStyleID] else { return nil }
            return FountainSceneHeadingOverride(
                lineIndex: assignment.paragraphIndex,
                textFingerprint: assignment.textFingerprint.trimmingCharacters(in: .whitespacesAndNewlines),
                isSceneHeading: type == .sceneHeading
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
    /// 打印版的分页；场长和页数从这里读。没有时（如测试）按字数估算。
    var pagination: ScreenplayPrintRenderer.Pagination?
    var nonSpeakingCharacters: [String] = []
    var tags: [ProductionTag] = []
    var tagCategories: [ProductionTagCategory] = []
}

enum ScreenplayReports {
    static func table(_ kind: ScreenplayReportKind, inputs: ScreenplayReportInputs) -> ScreenplayReportTable {
        let scenes = ScreenplayScenes.split(inputs.paragraphs)
        switch kind {
        case .scenes:
            let lengthHeader = inputs.pagination == nil ? "估算篇幅" : "篇幅"
            return ScreenplayReportTable(title: kind.title, headers: ["场号", "场景标题", "地点", "人物", lengthHeader], rows: scenes.map { scene in
                let length: String
                if let pagination = inputs.pagination {
                    length = pagination.sceneEighths[scene.number].map(ScreenplayPrintRenderer.Pagination.pageLength) ?? "—"
                } else {
                    let lines = scene.paragraphs.reduce(0) { $0 + ScreenplayTextMetrics.estimatedLines(for: $1) + 1 }
                    length = String(format: "%.1f 页", Double(lines) / 55)
                }
                return [
                    ScreenplaySceneSlice.cell(scene.number),
                    scene.hasHeading ? scene.heading : "（未建立场景标题）",
                    scene.location ?? "—",
                    speakers(in: scene.paragraphs).joined(separator: "、"),
                    length
                ]
            })
        case .locations:
            // 同一地点只算一处：`MOTEL ROOM - DAY` 和 `MOTEL ROOM - LATER` 都是 MOTEL ROOM，
            // 英文不分大小写。显示第一次出现时的写法。
            var groups: [String: (name: String, scenes: [Int])] = [:]
            for scene in scenes where scene.hasHeading {
                let name = scene.location ?? "（未标地点）"
                let key = name.uppercased()
                groups[key, default: (name, [])].scenes.append(scene.number)
            }
            return ScreenplayReportTable(title: kind.title, headers: ["地点", "次数", "场次"], rows: groups.values
                .sorted { $0.name < $1.name }
                .map { [$0.name, "\($0.scenes.count)", sceneList($0.scenes)] })
        case .characters:
            let stats = characterStats(scenes: scenes)
            return ScreenplayReportTable(title: kind.title, headers: ["人物", "对白行数", "字数", "出场场次"], rows: stats
                .sorted { $0.lines == $1.lines ? $0.name < $1.name : $0.lines > $1.lines }
                .map { ["\($0.name)", "\($0.lines)", "\($0.words)", sceneList($0.scenes)] })
        case .cast:
            let stats = characterStats(scenes: scenes)
            var rows = stats.map { ["\($0.name)", "说话", sceneList($0.scenes)] }
            let speaking = Set(stats.map(\.name))
            for name in inputs.nonSpeakingCharacters where !speaking.contains(name) {
                rows.append([name, "无对白", "—"])
            }
            return ScreenplayReportTable(title: kind.title, headers: ["人物", "类别", "场次"], rows: rows)
        case .notes:
            var rows: [[String]] = []
            for scene in scenes {
                for paragraph in scene.paragraphs where paragraph.type == .note && !paragraph.text.isEmpty {
                    rows.append([ScreenplaySceneSlice.cell(scene.number), paragraph.text])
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
                inputs.pagination.map { ["页数（打印版）", "\($0.pages.count)"] }
                    ?? ["估算页数", String(format: "%.1f", ScreenplayTextMetrics.estimatedPages(paragraphs))]
            ])
        }
    }

    /// “1、2、5”；第一个场景标题之前的文字记作“标题前”。
    private static func sceneList(_ numbers: some Sequence<Int>) -> String {
        numbers.sorted().map { $0 == 0 ? "标题前" : "\($0)" }.joined(separator: "、")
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
