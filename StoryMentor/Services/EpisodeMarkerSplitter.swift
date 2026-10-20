import Foundation

/// One episode sliced from a whole-script draft. `body` starts at that episode's
/// title line (episode 1 also keeps any preamble) and stops before the next title.
struct EpisodeMarkerPart: Equatable, Sendable {
    var ordinal: Int
    var title: String
    var body: String
    var sourceFileName: String
}

enum EpisodeSplitError: LocalizedError {
    case alreadyMultipleEpisodes

    var errorDescription: String? {
        "请先在编辑器打开整本，或从备份恢复"
    }
}

/// Splits a Fountain/plain-text draft on whole-line 「第N集」 titles.
/// Inline mentions such as 「第3集决赛」or「回到第2集的回忆」are body text.
enum EpisodeMarkerSplitter {
    private static let titleExpression = try! NSRegularExpression(
        pattern: #"^(?:#\s*)*(?:第\s*([0-9一二三四五六七八九十百零〇两]+)\s*集|(?:Episode|EP)\s*(\d+))\s*(?:[：:]\s*《[^》\n]+》)?\s*$"#,
        options: [.caseInsensitive]
    )
    private static let markdownWrapperExpression = try! NSRegularExpression(
        pattern: #"^((?:#\s*)*)(?:\*\*(.+)\*\*|__(.+)__)$"#,
        options: []
    )
    private static let episodeNumberExpression = try! NSRegularExpression(
        pattern: #"(?:第\s*([0-9一二三四五六七八九十百零〇两]+)\s*集|(?:Episode|EP)\s*(\d+))"#,
        options: [.caseInsensitive]
    )

    /// Parts in first-appearance order. Fewer than two title lines returns nil
    /// so the caller keeps the single-episode import.
    static func split(_ text: String) -> [EpisodeMarkerPart]? {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let hits = titleHits(in: normalized)
        guard hits.count >= 2 else { return nil }

        var parts: [EpisodeMarkerPart] = []
        parts.reserveCapacity(hits.count)
        for (index, hit) in hits.enumerated() {
            let start = index == 0 ? normalized.startIndex : hit.start
            let end = index + 1 < hits.count ? hits[index + 1].start : normalized.endIndex
            let body = String(normalized[start..<end])
            let title = hit.english ? "Episode \(hit.ordinal)" : "第\(hit.ordinal)集"
            let fileName = hit.english
                ? String(format: "Episode%02d.fountain", hit.ordinal)
                : String(format: "第%02d集.fountain", hit.ordinal)
            parts.append(EpisodeMarkerPart(
                ordinal: hit.ordinal,
                title: title,
                body: body,
                sourceFileName: fileName
            ))
        }
        return parts
    }

    /// Imports use appearance order as the new numbering. Keep every body,
    /// including duplicate old numbers, and rewrite only its heading line.
    static func renumber(_ part: EpisodeMarkerPart, ordinal: Int) -> EpisodeMarkerPart {
        var result = part
        var lines = part.body.components(separatedBy: "\n")
        if let index = lines.firstIndex(where: { titleHit(in: $0[...], at: $0.startIndex) != nil }) {
            let line = lines[index]
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            if let match = episodeNumberExpression.firstMatch(in: line, range: range),
               let numberRange = Range(match.range(at: 1), in: line) ?? Range(match.range(at: 2), in: line) {
                var rewritten = line
                rewritten.replaceSubrange(numberRange, with: String(ordinal))
                lines[index] = rewritten
            }
        }
        result.ordinal = ordinal
        result.title = "第\(ordinal)集"
        result.sourceFileName = String(format: "第%02d集.fountain", ordinal)
        result.body = lines.joined(separator: "\n")
        return result
    }

    private struct TitleHit {
        var start: String.Index
        var ordinal: Int
        var english: Bool
    }

    private static func titleHits(in text: String) -> [TitleHit] {
        var hits: [TitleHit] = []
        var lineStart = text.startIndex
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "\n" {
                if let hit = titleHit(in: text[lineStart..<index], at: lineStart) {
                    hits.append(hit)
                }
                index = text.index(after: index)
                lineStart = index
            } else {
                index = text.index(after: index)
            }
        }
        if let hit = titleHit(in: text[lineStart..<text.endIndex], at: lineStart) {
            hits.append(hit)
        }
        return hits
    }

    private static func titleHit(in line: Substring, at start: String.Index) -> TitleHit? {
        let trimmed = String(line.trimmingCharacters(in: .whitespaces))
        guard !trimmed.isEmpty else { return nil }
        let candidate = unwrappedMarkdownTitle(trimmed)
        let range = NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)
        guard let match = titleExpression.firstMatch(in: candidate, range: range) else { return nil }
        if let ordinal = ordinal(in: candidate, range: match.range(at: 1)) {
            return TitleHit(start: start, ordinal: ordinal, english: false)
        }
        if let ordinal = ordinal(in: candidate, range: match.range(at: 2)) {
            return TitleHit(start: start, ordinal: ordinal, english: true)
        }
        return nil
    }

    /// Markdown emphasis is presentation syntax, but the original line stays
    /// in each part's body. Only a complete line wrapper is removed for
    /// matching; inline emphasis can never become an episode marker.
    private static func unwrappedMarkdownTitle(_ line: String) -> String {
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = markdownWrapperExpression.firstMatch(in: line, range: range),
              let prefixRange = Range(match.range(at: 1), in: line),
              let boldRange = Range(match.range(at: 2), in: line) ?? Range(match.range(at: 3), in: line) else {
            return line
        }
        return String(line[prefixRange]) + String(line[boldRange])
    }

    private static func ordinal(in text: String, range: NSRange) -> Int? {
        guard let swiftRange = Range(range, in: text) else { return nil }
        let token = String(text[swiftRange])
        if let value = Int(token) { return value > 0 ? value : nil }
        let digits: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        var total = 0, digit = 0
        for char in token {
            if let value = digits[char] { digit = value }
            else if char == "十" { total += max(1, digit) * 10; digit = 0 }
            else if char == "百" { total += max(1, digit) * 100; digit = 0 }
            else { return nil }
        }
        let result = total + digit
        return result > 0 ? result : nil
    }
}

enum EpisodeMarkerSplitCheck {
    /// `EPISODE_SPLIT_SAMPLE` overrides the desktop folder. A sandboxed debug
    /// run cannot read `~/Desktop`, so the check skips that path on permission errors.
    private static var desktopSample: URL {
        if let override = ProcessInfo.processInfo.environment["EPISODE_SPLIT_SAMPLE"],
           !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return URL(fileURLWithPath: "/Users/liuyicheng/Desktop/剧核_整个剧本_按集拆分_20260922")
    }

    static func run() -> Bool {
        var failed = !runFixtures()
        if !runDesktopSample() { failed = true }
        if failed {
            fputs("EPISODE_SPLIT_CHECK_FAILED\n", stderr)
            return false
        }
        print("EPISODE_SPLIT_CHECK_PASSED")
        return true
    }

    @discardableResult
    static func runFixtures() -> Bool {
        var failed = false
        func expect(_ condition: Bool, _ message: String) {
            if condition {
                print("OK \(message)")
            } else {
                print("FAIL \(message)")
                failed = true
            }
        }

        let marked = """
        内. 场景 1 - 日

        第1集

        1-1. 夜
        ---
        # 第2集

        回到第2集的回忆
        第3集决赛还没开始
        ---
        # # 第3集

        三
        """
        let parts = EpisodeMarkerSplitter.split(marked)
        expect(parts?.count == 3, "three title lines split into three episodes")
        expect(parts?.map(\.ordinal) == [1, 2, 3], "ordinals follow first appearance")
        expect(parts?.first?.body.hasPrefix("内. 场景 1 - 日\n\n第1集\n") == true, "preamble merges into episode 1")
        expect(parts?.first?.body.contains("# 第2集") == false, "episode 1 stops before the next title")
        expect(parts?[1].body.hasPrefix("# 第2集\n") == true, "episode 2 starts at its title line")
        expect(parts?[1].body.contains("回到第2集的回忆") == true, "inline 第2集 mention stays in episode 2")
        expect(parts?[1].body.contains("第3集决赛还没开始") == true, "inline 第3集决赛 is not a title")
        expect(parts?[1].body.contains("# # 第3集") == false, "episode 2 stops before episode 3")
        expect(parts?[2].body.hasPrefix("# # 第3集\n") == true, "spaced hashes still mark a title")
        expect(parts?.map(\.sourceFileName) == ["第01集.fountain", "第02集.fountain", "第03集.fountain"], "source names are padded")
        expect(parts?[1].body.hasSuffix("---\n") == true, "separator before the next title stays on the previous episode")

        expect(EpisodeMarkerSplitter.split("内. 房间 - 日\n\n他回到第2集的回忆。\n") == nil, "no title line does not split")
        expect(EpisodeMarkerSplitter.split("第1集\n\n只有一集\n") == nil, "a single title line does not split")
        expect(
            EpisodeMarkerSplitter.split("第3集决赛\n回到第2集的回忆\n") == nil,
            "inline episode words are not titles"
        )

        let english = EpisodeMarkerSplitter.split("Episode 1\n\nhello\n# EP 2\n\nworld\n")
        expect(english?.map(\.ordinal) == [1, 2], "Episode and EP titles split")
        expect(english?.map(\.title) == ["Episode 1", "Episode 2"], "english titles keep Episode")
        expect(english?.last?.body.hasPrefix("# EP 2\n") == true, "english body starts at the title line")

        let spaced = EpisodeMarkerSplitter.split("第 1 集\n\n甲\n第 2 集\n\n乙\n")
        expect(spaced?.map(\.ordinal) == [1, 2], "spaces inside 第 N 集 still match")
        return !failed
    }

    @discardableResult
    static func runDesktopSample() -> Bool {
        let folder = desktopSample
        guard FileManager.default.fileExists(atPath: folder.path) else {
            print("SKIP desktop sample is not on this machine")
            return true
        }
        do {
            let chunks = try (1...43).map { index in
                let url = folder.appendingPathComponent(String(format: "第%02d集.fountain", index))
                return try String(contentsOf: url, encoding: .utf8)
            }
            let whole = chunks.joined(separator: "\n")
            guard let parts = EpisodeMarkerSplitter.split(whole) else {
                print("FAIL desktop sample did not split")
                return false
            }
            guard parts.count == 43, parts.map(\.ordinal) == Array(1...43) else {
                print("FAIL desktop sample count \(parts.count) ordinals \(parts.map(\.ordinal))")
                return false
            }
            for (index, part) in parts.enumerated() {
                let expected = chunks[index] + (index < chunks.count - 1 ? "\n" : "")
                guard part.body == expected else {
                    print("FAIL desktop boundary 第\(index + 1)集 got \(part.body.count) expected \(expected.count)")
                    return false
                }
            }
            let episodeOneCount = parts[0].body.count
            guard parts[0].body.hasPrefix("内. 场景 1 - 日\n\n第1集\n"),
                  (2_400...2_500).contains(episodeOneCount) else {
                print("FAIL episode 1 length \(episodeOneCount)")
                return false
            }
            print("OK desktop sample 43 episodes, episode 1 is \(episodeOneCount) characters")
            return true
        } catch {
            let nsError = error as NSError
            let denied = nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError
            if denied && ProcessInfo.processInfo.environment["EPISODE_SPLIT_SAMPLE"] == nil {
                print("SKIP desktop sample is outside the app sandbox")
                return true
            }
            print("FAIL desktop sample \(error.localizedDescription)")
            return false
        }
    }
}
