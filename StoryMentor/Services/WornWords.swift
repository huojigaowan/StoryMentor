import Foundation

/// 用旧的词: descriptions the author keeps writing ("低下头" four times), so
/// words that have stopped being seen can be seen again. Counted from the
/// author's own text; no model, nothing changed, the same text always gives
/// the same list.
nonisolated enum WornWords {
    /// Where the words are read from: a board card, a 资料 entry, or 正文.
    nonisolated struct Source: Sendable {
        /// The card; nil for 正文.
        let id: UUID?
        let title: String
        let text: String
    }

    nonisolated struct Phrase: Identifiable, Equatable, Sendable {
        nonisolated struct Place: Equatable, Sendable {
            let id: UUID?
            let title: String
            let count: Int
        }
        let text: String
        let count: Int
        /// Where it is, in the order the sources were given.
        let places: [Place]
        var id: String { text }
    }

    static let minimumCount = 3
    static let limit = 15
    static let longest = 8

    /// Single characters that start or end filler rather than a description
    /// of the author's own: 的时候, 看着他, 有一个.
    static let edges: Set<String> = Set("的了着过是在和与及也就都又还把被给对向从而并很太更最这那哪他她它我你您们个一有得地之其或但却只才再已要会能可吗呢吧啊呀么".map(String.init))
    static let latinEdges: Set<String> = ["the", "a", "an", "to", "of", "and", "or", "in", "on", "at", "is", "was", "are",
                                          "his", "her", "he", "she", "it", "i", "you", "we", "they", "with", "for", "as", "but"]

    /// The phrases written at least three times, most often first. Of a
    /// phrase and a longer one holding it, only the more frequent stays
    /// (the longer on a tie). `names` (the cast) are never counted.
    static func find(in sources: [Source], ignoring names: Set<String> = []) -> [Phrase] {
        // A one-character name would cut every word it appears in.
        let names = names.filter { $0.count >= 2 }.sorted { $0.count > $1.count }
        var counts: [String: [Int: Int]] = [:]
        for (index, source) in sources.enumerated() {
            for run in runs(in: cleaned(source.text, names: names)) {
                guard run.count >= 2 else { continue }
                for start in run.indices {
                    for length in 2...longest where start + length <= run.count {
                        let units = run[start..<start + length]
                        guard isCounted(units) else { continue }
                        counts[joined(units), default: [:]][index, default: 0] += 1
                    }
                }
            }
        }
        let candidates = counts.compactMap { text, places -> (String, Int, [Int: Int])? in
            let total = places.values.reduce(0, +)
            return total >= minimumCount ? (text, total, places) : nil
        }.sorted {
            ($0.1, $0.0.count, $1.0) > ($1.1, $1.0.count, $0.0)
        }
        var kept: [Phrase] = []
        for (text, total, places) in candidates {
            guard !kept.contains(where: { $0.text.contains(text) || text.contains($0.text) }) else { continue }
            kept.append(Phrase(text: text, count: total, places: places.keys.sorted().map {
                Phrase.Place(id: sources[$0].id, title: sources[$0].title, count: places[$0] ?? 0)
            }))
            if kept.count == limit { break }
        }
        return kept
    }

    /// Field labels ("动机：") and the cast's names break the text: neither is a description.
    private static func cleaned(_ text: String, names: [String]) -> String {
        var lines = text.components(separatedBy: .newlines).map { line -> String in
            guard let colon = line.firstIndex(where: { $0 == "：" || $0 == ":" }),
                  line.distance(from: line.startIndex, to: colon) <= 12 else { return line }
            return String(line[line.index(after: colon)...])
        }.joined(separator: "\n")
        for name in names { lines = lines.replacingOccurrences(of: name, with: "\n") }
        return lines
    }

    /// Stretches of words between punctuation, digits and line ends. A Han
    /// character is one unit, a Latin word is one unit; spaces only separate.
    private static func runs(in text: String) -> [[String]] {
        var runs: [[String]] = []
        var run: [String] = []
        var word = ""
        func endWord() {
            if !word.isEmpty { run.append(word.lowercased()); word = "" }
        }
        func endRun() {
            endWord()
            if !run.isEmpty { runs.append(run); run = [] }
        }
        for character in text {
            if isHan(character) {
                endWord()
                run.append(String(character))
            } else if character.isLetter {
                word.append(character)
            } else if character == " " || character == "\t" || character == "'" || character == "’" {
                endWord()
            } else {
                endRun()
            }
        }
        endRun()
        return runs
    }

    /// Three Han characters, or two units with a Latin word, and no filler at either end.
    private static func isCounted(_ units: ArraySlice<String>) -> Bool {
        guard let first = units.first, let last = units.last else { return false }
        let latin = units.contains { !isHanUnit($0) }
        guard units.count >= (latin ? 2 : 3) else { return false }
        func filler(_ unit: String) -> Bool { isHanUnit(unit) ? edges.contains(unit) : latinEdges.contains(unit) }
        return !filler(first) && !filler(last)
    }

    private static func joined(_ units: ArraySlice<String>) -> String {
        var text = ""
        var previousLatin = false
        for unit in units {
            let latin = !isHanUnit(unit)
            if latin && previousLatin { text += " " }
            text += unit
            previousLatin = latin
        }
        return text
    }

    private static func isHanUnit(_ unit: String) -> Bool { unit.count == 1 && unit.first.map(isHan) == true }

    private static func isHan(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return false }
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2EBEF: return true
        default: return false
        }
    }
}
