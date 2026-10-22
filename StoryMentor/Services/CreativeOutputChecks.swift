import Foundation

/// 试稿生成后的程序校验。不相信模型的自述：字数、末句、台词与说话人、改动范围，
/// 都直接对照正文和作者写下的要求去核对。结果只作提示，不改动候选，也不阻止采用。
enum CreativeOutputChecks {
    struct Finding: Identifiable, Equatable {
        enum Kind: Equatable {
            /// 台词不在原文里逐字出现：可能是新写的台词，需要作者核对。
            case newQuote
            /// 台词在原文里出现过，但这次归给了别的人物。
            case speakerMismatch
            case length
            case ending
            /// 作者要求小改，但改动覆盖的段落太多。
            case changeScope
        }

        let id = UUID()
        let kind: Kind
        let message: String
    }

    /// 要求中的字数上限，例如“60字内”“不超过 80 字”。
    static func lengthLimit(in instruction: String) -> Int? {
        firstMatch(#"(?:不超过|不多于|最多|最长)\s*(\d+)\s*字|(\d+)\s*字\s*(?:以内|之内|内|以下)"#, in: instruction)
            .flatMap { Int($0) }
    }

    /// 要求中指定的末句，例如“末句必须“手机又响了。””。
    static func requiredEnding(in instruction: String) -> String? {
        firstMatch(#"末句\s*(?:必须|要|应|需要)?\s*(?:是|为|写成|落在)?\s*[“"]([^”"]+)[”"]"#, in: instruction)
    }

    static func isMinimalChangeRequest(_ instruction: String) -> Bool {
        ["小改", "只改", "最小修改", "只动", "最少改动", "不要重写"].contains { instruction.contains($0) }
    }

    static func findings(
        candidate: String,
        original: String,
        sourceText: String,
        instruction: String
    ) -> [Finding] {
        var result: [Finding] = []
        result += quoteFindings(candidate: candidate, sourceText: sourceText)
        if let limit = lengthLimit(in: instruction) {
            let count = ScreenplayTextMetrics.wordCount(candidate)
            if count > limit {
                result.append(Finding(kind: .length, message: "候选 \(count) 字，超过要求的 \(limit) 字。"))
            }
        }
        if let ending = requiredEnding(in: instruction) {
            let last = candidate
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .last { !$0.isEmpty } ?? ""
            if !last.hasSuffix(ending) {
                result.append(Finding(kind: .ending, message: "末句不是要求的“\(ending)”。"))
            }
        }
        if isMinimalChangeRequest(instruction), !original.isEmpty {
            let hunks = Set(ScreenplayLineDiff.rows(old: original, new: candidate).compactMap(\.hunk)).count
            if hunks > 3 {
                result.append(Finding(kind: .changeScope, message: "要求小改，但候选在 \(hunks) 处改动，超出最小修改。"))
            }
        }
        return result
    }

    /// 台词核对：候选里“…”中的话，若原文里没有，记为新台词；若原文里有，而候选把它归给了别人，记为说话人不符。
    static func quoteFindings(candidate: String, sourceText: String) -> [Finding] {
        let speakers = dialogueSpeakers(in: sourceText)
        let knownNames = Set(speakers.values.flatMap { $0 })
        var result: [Finding] = []
        var reported = Set<String>()
        for (quote, attributed) in quotesWithSpeakers(in: candidate, knownNames: knownNames) {
            let line = quote.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !reported.contains(line) else { continue }
            if let known = speakers[line] {
                if let attributed, !known.contains(attributed) {
                    reported.insert(line)
                    result.append(Finding(kind: .speakerMismatch,
                        message: "“\(line)”在原文里是\(known.sorted().joined(separator: "、"))说的，这里归给了\(attributed)。"))
                }
            } else if sourceText.contains(line) == false {
                reported.insert(line)
                result.append(Finding(kind: .newQuote, message: "“\(line)”不在原文里，是新写的台词，请核对。"))
            }
        }
        return result
    }

    /// 原文里每句对白 → 说这句话的人物（按人物行判定）。
    static func dialogueSpeakers(in text: String) -> [String: Set<String>] {
        var speakers: [String: Set<String>] = [:]
        var cue: String?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if FountainParser.isCharacterCue(line) {
                let name = ScreenplayCueName.name(from: line)
                cue = name.isEmpty ? nil : name
                continue
            }
            if let cue, line.count >= 2, !FountainParser.isSceneHeading(line) {
                let quoted = quotedText(in: line) ?? line
                speakers[quoted, default: []].insert(cue)
            } else {
                cue = nil
            }
        }
        return speakers
    }

    /// 候选中的每句引语，以及引语前面紧挨着的人物名（只认原文里已知的人物名，认不出则为 nil）。
    /// 中文没有可靠的分词，所以不从文字里猜名字，只看引号前能否接上一个已知人物名。
    static func quotesWithSpeakers(in text: String, knownNames: Set<String>) -> [(quote: String, speaker: String?)] {
        guard let expression = try? NSRegularExpression(pattern: #"[“"]([^”"\n]+)[”"]"#) else { return [] }
        let value = text as NSString
        let verbs = ["低声说", "轻声说", "冷笑着说", "笑道", "叹道", "说", "问", "答", "道", "喊"]
        let punctuation = CharacterSet(charactersIn: "：:，,。 \t")
        return expression.matches(in: text, range: NSRange(location: 0, length: value.length)).compactMap { match in
            guard match.numberOfRanges >= 2 else { return nil }
            let quote = value.substring(with: match.range(at: 1))
            let before = value.substring(to: match.range.location)
            var lead = String(before.suffix(30)).trimmingCharacters(in: punctuation)
            if let verb = verbs.first(where: { lead.hasSuffix($0) }) {
                lead.removeLast(verb.count)
                lead = lead.trimmingCharacters(in: punctuation)
            }
            let speaker = knownNames.filter { !$0.isEmpty && lead.hasSuffix($0) }.max { $0.count < $1.count }
            return (quote, speaker)
        }
    }

    /// 作者看到的文字里不能出现内部协议词。模型偶尔会把这些词写进说明里，这里统一改成中文。
    static func sanitize(_ text: String) -> String {
        var result = text
        let replacements: [(String, String)] = [
            ("storyNotes·planned", "未来计划"),
            ("storyNotes·question", "待定问题"),
            ("storyNotes", "故事记忆"),
            ("sourceManifest", "原文清单"),
            ("proposal", "候选")
        ]
        for (token, replacement) in replacements {
            result = result.replacingOccurrences(of: token, with: replacement)
        }
        if let expression = try? NSRegularExpression(pattern: #"\bnull\b"#) {
            result = expression.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: (result as NSString).length), withTemplate: "无")
        }
        return result
    }

    private static func quotedText(in line: String) -> String? {
        firstMatch(#"[“"]([^”"]+)[”"]"#, in: line)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
        let value = text as NSString
        guard let match = expression.firstMatch(in: text, range: NSRange(location: 0, length: value.length)) else { return nil }
        for index in 1..<max(1, match.numberOfRanges) {
            let range = match.range(at: index)
            if range.location != NSNotFound { return value.substring(with: range) }
        }
        return nil
    }
}
