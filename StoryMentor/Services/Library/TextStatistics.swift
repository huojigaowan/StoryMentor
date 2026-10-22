import Foundation
import Synchronization

/// The units a counter, a goal or the 统计 panel can show (Ulysses' list).
nonisolated enum TextStatisticUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case characters
    case charactersExcludingSpaces
    case words
    case sentences
    case paragraphs
    case lines
    case pages
    case slowReading
    case averageReading
    case fastReading
    case speaking

    var id: String { rawValue }

    /// The name in a goal's unit menu.
    var goalTitle: String {
        switch self {
        case .characters: "字符"
        case .charactersExcludingSpaces: "字符（不含空格）"
        case .words: "字"
        case .sentences: "句"
        case .paragraphs: "段落"
        case .lines: "行"
        case .pages: "页"
        case .slowReading: "慢速阅读时间"
        case .averageReading: "平均阅读时间"
        case .fastReading: "快速阅读时间"
        case .speaking: "朗读时间"
        }
    }

    /// The label in the 进度 panel and the counter.
    var shortTitle: String {
        switch self {
        case .characters: "字符"
        case .charactersExcludingSpaces: "不计空格"
        case .words: "字"
        case .sentences: "句"
        case .paragraphs: "段落"
        case .lines: "行"
        case .pages: "页面"
        case .slowReading: "慢"
        case .averageReading: "平均"
        case .fastReading: "快"
        case .speaking: "朗读"
        }
    }

    var isReadingTime: Bool {
        switch self {
        case .slowReading, .averageReading, .fastReading, .speaking: true
        default: false
        }
    }

    /// Words per minute behind each reading time; Ulysses' panel gives the
    /// same seconds for the same count.
    var wordsPerMinute: Double? {
        switch self {
        case .slowReading: 180
        case .averageReading: 240
        case .fastReading: 300
        case .speaking: 120
        default: nil
        }
    }
}

/// Counts of a sheet's text, with Ulysses' rules: markup and comments are
/// not counted; 字 counts each Chinese character and each run of letters or
/// digits once (the 状态栏 rule of the screenplay); a line holds 60
/// characters and a page 30 lines, blank lines included.
nonisolated struct TextStatistics: Equatable, Sendable {
    static let charactersPerLine = 60
    static let linesPerPage = 30

    var characters = 0
    var charactersExcludingSpaces = 0
    var words = 0
    var sentences = 0
    var paragraphs = 0
    var lines = 0

    init() {}

    /// Counts Markdown as written in a sheet.
    init(markdown: String) {
        self.init(plainLines: MarkdownXL.countableLines(markdown))
    }

    /// Counts lines that are already plain text; an empty line is a blank line.
    init(plainLines: [String]) {
        for line in plainLines {
            let length = line.count
            lines += max(1, Int((Double(length) / Double(Self.charactersPerLine)).rounded(.up)))
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            paragraphs += 1
            characters += length
            charactersExcludingSpaces += line.unicodeScalars.reduce(0) {
                $0 + (CharacterSet.whitespaces.contains($1) ? 0 : 1)
            }
            words += ScreenplayTextMetrics.wordCount(line)
            sentences += Self.sentenceCount(line)
        }
    }

    static func + (lhs: TextStatistics, rhs: TextStatistics) -> TextStatistics {
        var sum = TextStatistics()
        sum.characters = lhs.characters + rhs.characters
        sum.charactersExcludingSpaces = lhs.charactersExcludingSpaces + rhs.charactersExcludingSpaces
        sum.words = lhs.words + rhs.words
        sum.sentences = lhs.sentences + rhs.sentences
        sum.paragraphs = lhs.paragraphs + rhs.paragraphs
        sum.lines = lhs.lines + rhs.lines
        return sum
    }

    var pages: Double { Double(lines) / Double(Self.linesPerPage) }

    var wordsPerSentence: Double { sentences == 0 ? 0 : Double(words) / Double(sentences) }

    /// Seconds to read (or read aloud) the text, rounded down as Ulysses shows them.
    func seconds(_ unit: TextStatisticUnit) -> Int {
        guard let wpm = unit.wordsPerMinute else { return 0 }
        return Int(Double(words) / wpm * 60)
    }

    /// The whole-number value a goal compares: reading times in minutes,
    /// pages rounded down.
    func value(_ unit: TextStatisticUnit) -> Int {
        switch unit {
        case .characters: characters
        case .charactersExcludingSpaces: charactersExcludingSpaces
        case .words: words
        case .sentences: sentences
        case .paragraphs: paragraphs
        case .lines: lines
        case .pages: Int(pages)
        case .slowReading, .averageReading, .fastReading, .speaking: seconds(unit) / 60
        }
    }

    /// As the counter and the panel show it: “118”, “0.7”, “2 分钟 21 秒”.
    func display(_ unit: TextStatisticUnit) -> String {
        switch unit {
        case .pages:
            return pages.formatted(.number.precision(.fractionLength(1)))
        case .slowReading, .averageReading, .fastReading, .speaking:
            return Self.duration(seconds(unit))
        default:
            return value(unit).formatted()
        }
    }

    static func duration(_ seconds: Int) -> String {
        let hours = seconds / 3600, minutes = seconds % 3600 / 60, rest = seconds % 60
        if hours > 0 { return minutes > 0 ? "\(hours) 小时 \(minutes) 分钟" : "\(hours) 小时" }
        if minutes > 0 { return rest > 0 ? "\(minutes) 分钟 \(rest) 秒" : "\(minutes) 分钟" }
        return "\(rest) 秒"
    }

    private static let terminators: Set<Character> = ["。", "！", "？", "!", "?", "…", "．"]
    private static let closers: Set<Character> = ["”", "’", "」", "』", "）", ")", "\"", "'", "》", "】", "〉"]

    /// Sentences end at 。！？!?… and at a full stop before a space or the end
    /// of the line (3.14 stays one number). A closing quote after the end
    /// belongs to that sentence; text after the last end is one more
    /// sentence, unless it is blank.
    static func sentenceCount(_ line: String) -> Int {
        let characters = Array(line)
        var count = 0
        var hasContent = false
        var afterEnd = false
        for (index, character) in characters.enumerated() {
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            let endsSentence = terminators.contains(character)
                || (character == "." && (next == nil || next!.isWhitespace || closers.contains(next!)))
            if endsSentence {
                if hasContent { count += 1 }
                hasContent = false
                afterEnd = true
            } else if afterEnd && (closers.contains(character) || character == ".") {
                continue
            } else {
                afterEnd = false
                if !character.isWhitespace { hasContent = true }
            }
        }
        return hasContent ? count + 1 : count
    }
}

/// Counts one text again and again as it is edited — a sheet, or the
/// selection — recounting only the lines whose text or block changed
/// (`MarkdownLineMemo`). Gives what `TextStatistics(markdown:)` gives.
/// Safe to use from any thread; a long sheet is counted off the main one.
nonisolated final class TextStatisticsMemo: Sendable {
    /// Up to this many characters a text is counted where it is edited;
    /// a longer one is counted in the background and its counts follow.
    static let inlineLimit = 150_000

    private let state = Mutex(MarkdownLineMemo<TextStatistics>())

    init() {}

    func statistics(of markdown: String) -> TextStatistics {
        let markup = LibraryMarkupRegistry.active
        return state.withLock { memo in
            memo.read(markdown as NSString, markup: markup, value: Self.counts)
            // `countableLines` leaves out the empty line after a final "\n".
            let lines = markdown.isEmpty || markdown.hasSuffix("\n") ? memo.values.dropLast() : memo.values[...]
            return lines.reduce(TextStatistics(), +)
        }
    }

    private static func counts(of block: MarkdownXL.Block, in text: NSString) -> TextStatistics {
        switch block.kind {
        case .commentBlock, .codeFence, .divider: TextStatistics()
        case .blank: TextStatistics(plainLines: [""])
        default: TextStatistics(plainLines: [MarkdownXL.plainContent(of: block, in: text, keepingEscapes: true)])
        }
    }
}
