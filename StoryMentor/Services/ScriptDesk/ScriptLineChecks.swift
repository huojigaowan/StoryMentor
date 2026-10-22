import Foundation

/// One thing the paper's line checks found: a line a camera cannot shoot,
/// two speeches with no action between them, a sentence of dialogue that runs
/// long, or a prop the ledger says is gone. Counted by rule, no model; the
/// marks go on the paper as rendering attributes and never into the text.
nonisolated struct ScriptLineIssue: Identifiable, Equatable, Sendable {
    nonisolated enum Kind: String, Sendable {
        /// 红线：动作行里写了镜头拍不出的心理活动。
        case innerLife
        /// 黄线：两段对白之间没有动作行。
        case bareExchange
        /// 黄线：一句台词超过 `ScriptLineChecks.longSentence` 字。
        case longLine
        /// 红线：账本里已损毁或遗失的道具又出现了，或已死的人又开口。
        case continuity

        var isRed: Bool { self == .innerLife || self == .continuity }

        var title: String {
            switch self {
            case .innerLife: "镜头拍不出"
            case .bareExchange: "对白之间没有动作"
            case .longLine: "台词太长"
            case .continuity: "穿帮"
            }
        }
    }

    let kind: Kind
    /// What is marked on the paper, UTF-16.
    let range: NSRange
    /// The paragraph it is in: its text without the line break, and where that is.
    let paragraphRange: NSRange
    let paragraphText: String
    /// For `bareExchange`: the speech paragraph a new action line goes after.
    let insertAfter: NSRange?
    /// One line for the author: 「心中」 · 镜头拍不出心里的事。
    let message: String
    /// 第K场 (from the scene heading before it), or 开场之前.
    let scene: Int
    /// Stays the same while the author writes elsewhere: the kind, the
    /// paragraph's words, where in it, and which of the same it is.
    var id = ""
}

/// The checks behind the paper's red and yellow lines.
enum ScriptLineChecks {
    /// A sentence of dialogue past this many characters gets a yellow line.
    nonisolated static let longSentence = 25

    /// Words that put a thought, a feeling or a decision into an action line:
    /// none of them is something a camera sees.
    nonisolated static let innerWords = [
        "心中", "心里", "心想", "心头", "心底", "内心", "暗自", "暗想", "暗暗", "暗忖", "意识到", "知道", "决定",
        "明白了", "感到", "感觉到", "觉得", "想起", "回想", "回忆起", "以为", "打算", "盘算", "将计就计", "不禁",
        "不由得", "仿佛", "似乎", "一丝", "五味杂陈", "百感交集", "眼中闪过", "若有所思", "思绪",
    ]

    /// Every issue on the episode's paper, in reading order.
    static func issues(in text: String, paragraphs: [ScreenplayResolvedParagraph],
                       gone: [ScriptLedger.GoneProp] = [], departed: [ScriptLedger.Departed] = []) -> [ScriptLineIssue] {
        let value = text as NSString
        var found: [ScriptLineIssue] = []
        var scene = 0
        /// The last paragraph with words, and whether it ended a speech.
        var lastSpeech: ScreenplayResolvedParagraph?
        for paragraph in paragraphs {
            let content = contentRange(of: paragraph, in: value)
            if paragraph.text.isEmpty { continue }
            switch paragraph.type {
            case .sceneHeading:
                scene += 1
                lastSpeech = nil
            case .action, .general:
                lastSpeech = nil
                if let hit = innerWord(in: paragraph.text) {
                    found.append(ScriptLineIssue(
                        kind: .innerLife, range: content, paragraphRange: content, paragraphText: value.substring(with: content),
                        insertAfter: nil, message: "「\(hit)」：镜头拍不出心里的事，换成拍得到的动作、物件或停顿。",
                        scene: scene))
                }
            case .character:
                if let speech = lastSpeech {
                    found.append(ScriptLineIssue(
                        kind: .bareExchange, range: content, paragraphRange: content, paragraphText: value.substring(with: content),
                        insertAfter: contentRange(of: speech, in: value),
                        message: "「\(ScreenplayCueName.name(from: paragraph.text))」接着上一段对白开口，中间没有动作反馈。",
                        scene: scene))
                }
                lastSpeech = nil
            case .dialogue, .dualDialogue:
                lastSpeech = paragraph
                for sentence in sentences(in: paragraph.text) where ScreenplayTextMetrics.wordCount(sentence.text) > longSentence {
                    let offset = (value.substring(with: content) as NSString).range(of: sentence.text)
                    let range = offset.location == NSNotFound
                        ? content : NSRange(location: content.location + offset.location, length: offset.length)
                    found.append(ScriptLineIssue(
                        kind: .longLine, range: range, paragraphRange: content, paragraphText: value.substring(with: content),
                        insertAfter: nil,
                        message: "这一句 \(ScreenplayTextMetrics.wordCount(sentence.text)) 字，超过 \(longSentence) 字。",
                        scene: scene))
                }
            case .parenthetical:
                if lastSpeech != nil { lastSpeech = paragraph }
            default:
                lastSpeech = nil
            }
        }
        found += continuity(in: text, paragraphs: paragraphs, gone: gone)
        found += speakingDead(in: text, paragraphs: paragraphs, departed: departed)
        var seen: [String: Int] = [:]
        return found.sorted { $0.range.location < $1.range.location }.map { issue in
            var issue = issue
            let key = "\(issue.kind.rawValue):\(issue.range.location - issue.paragraphRange.location):\(issue.paragraphText)"
            seen[key, default: 0] += 1
            issue.id = key + "#\(seen[key]!)"
            return issue
        }
    }

    /// The paragraph's words, without its line break.
    static func contentRange(of paragraph: ScreenplayResolvedParagraph, in value: NSString) -> NSRange {
        var length = paragraph.range.length
        while length > 0 {
            let unit = value.character(at: paragraph.range.location + length - 1)
            guard unit == 0x0A || unit == 0x0D else { break }
            length -= 1
        }
        return NSRange(location: paragraph.range.location, length: length)
    }

    nonisolated static func innerWord(in text: String) -> String? {
        innerWords.first { text.contains($0) }
    }

    /// Dialogue split after 。！？… and their Latin forms; each piece keeps its mark.
    nonisolated static func sentences(in text: String) -> [(text: String, offset: Int)] {
        let ends: Set<Character> = ["。", "！", "？", "!", "?", "…", "；", ";"]
        var pieces: [(String, Int)] = []
        var current = ""
        var start = 0
        var offset = 0
        for character in text {
            if current.isEmpty { start = offset }
            current.append(character)
            offset += character.utf16.count
            if ends.contains(character) {
                pieces.append((current, start))
                current = ""
            }
        }
        if !current.isEmpty { pieces.append((current, start)) }
        // 连着的句号、问号算上一句的结尾，不单独成一句。
        return pieces.filter { !$0.0.trimmingCharacters(in: .whitespaces).allSatisfy { ends.contains($0) } }
            .map { (text: $0.0.trimmingCharacters(in: .whitespaces), offset: $0.1) }
    }

    /// A prop the ledger says was destroyed or lost, named again later on this
    /// paper: after the line it went in, if that line is in this episode;
    /// anywhere, if it went in an earlier one.
    static func continuity(in text: String, paragraphs: [ScreenplayResolvedParagraph],
                           gone: [ScriptLedger.GoneProp]) -> [ScriptLineIssue] {
        guard !gone.isEmpty else { return [] }
        let value = text as NSString
        var found: [ScriptLineIssue] = []
        for prop in gone {
            var from = 0
            if prop.sameEpisode {
                let quote = prop.quote.trimmingCharacters(in: .whitespacesAndNewlines)
                let at = quote.isEmpty ? NSRange(location: NSNotFound, length: 0) : value.range(of: quote)
                guard at.location != NSNotFound else { continue }
                from = NSMaxRange(at)
            }
            var scene = 0
            for paragraph in paragraphs where !paragraph.text.isEmpty {
                if paragraph.type == .sceneHeading { scene += 1 }
                let content = contentRange(of: paragraph, in: value)
                guard content.location >= from, paragraph.type != .sceneHeading else { continue }
                let local = (paragraph.text as NSString).range(of: prop.name)
                guard local.location != NSNotFound else { continue }
                let lead = (value.substring(with: content) as NSString).range(of: prop.name)
                let range = lead.location == NSNotFound
                    ? content : NSRange(location: content.location + lead.location, length: lead.length)
                found.append(ScriptLineIssue(
                    kind: .continuity, range: range, paragraphRange: content, paragraphText: value.substring(with: content),
                    insertAfter: nil,
                    message: "道具「\(prop.name)」在\(prop.place)已\(prop.state)（原文：\(prop.quote)）。",
                    scene: scene))
                break
            }
        }
        return found
    }
}

extension ScriptLineChecks {
    /// A person the ledger says is dead, speaking again: a cue with their
    /// name after the line they died in (this episode), or anywhere (an
    /// earlier one). Others may still talk about them.
    static func speakingDead(in text: String, paragraphs: [ScreenplayResolvedParagraph],
                             departed: [ScriptLedger.Departed]) -> [ScriptLineIssue] {
        guard !departed.isEmpty else { return [] }
        let value = text as NSString
        var found: [ScriptLineIssue] = []
        for person in departed {
            var from = 0
            if person.sameEpisode {
                let quote = person.quote.trimmingCharacters(in: .whitespacesAndNewlines)
                let at = quote.isEmpty ? NSRange(location: NSNotFound, length: 0) : value.range(of: quote)
                guard at.location != NSNotFound else { continue }
                from = NSMaxRange(at)
            }
            var scene = 0
            for paragraph in paragraphs where !paragraph.text.isEmpty {
                if paragraph.type == .sceneHeading { scene += 1 }
                let content = contentRange(of: paragraph, in: value)
                guard content.location >= from, paragraph.type == .character,
                      ScreenplayCueName.name(from: paragraph.text) == person.name else { continue }
                found.append(ScriptLineIssue(
                    kind: .continuity, range: content, paragraphRange: content, paragraphText: value.substring(with: content),
                    insertAfter: nil,
                    message: "「\(person.name)」在\(person.place)已经死了（原文：\(person.quote)），这里又开口。",
                    scene: scene))
                break
            }
        }
        return found
    }
}

/// 本集自检：a sheet of counts over the episode, by rule. It says what is on
/// the paper — never whether the episode is good.
struct ScriptEpisodeCheckup: Equatable {
    struct Row: Identifiable, Equatable {
        let title: String
        let value: String
        /// Whether the paper meets the rule; nil when the row only counts.
        let passes: Bool?
        var id: String { title }
    }

    let rows: [Row]

    static func make(text: String, paragraphs: [ScreenplayResolvedParagraph], issues: [ScriptLineIssue],
                     props: [String], openSetups: [ScriptLedger.Setup] = []) -> ScriptEpisodeCheckup {
        var rows: [Row] = []
        let written = paragraphs.filter { !$0.text.isEmpty }
        // 开场第一段：场景标题之后的第一段有字的段落。
        let firstHeading = written.firstIndex { $0.type == .sceneHeading }
        let opening = written.dropFirst((firstHeading ?? -1) + 1).first { $0.type != .sceneHeading }
        if let opening {
            let isAction = opening.type == .action || opening.type == .general
            let inner = ScriptLineChecks.innerWord(in: opening.text)
            let passes = isAction && inner == nil
            let what = isAction ? (inner.map { "动作行，但写了「\($0)」" } ?? "动作行") : "\(opening.type.rawValue)，不是动作"
            rows.append(Row(title: "首△抓眼", value: "开场第一段是\(what)", passes: passes))
        } else {
            rows.append(Row(title: "首△抓眼", value: "还没有开场的段落", passes: nil))
        }
        let speeches = written.filter { $0.type == .dialogue || $0.type == .dualDialogue }
        let sentences = speeches.flatMap { ScriptLineChecks.sentences(in: $0.text) }
        let long = issues.filter { $0.kind == .longLine }.count
        rows.append(Row(title: "台词含水率",
                        value: "\(sentences.count) 句台词，超过 \(ScriptLineChecks.longSentence) 字的 \(long) 句",
                        passes: long == 0))
        let inner = issues.filter { $0.kind == .innerLife }.count
        rows.append(Row(title: "拍不出的动作行", value: "\(inner) 行", passes: inner == 0))
        let bare = issues.filter { $0.kind == .bareExchange }.count
        rows.append(Row(title: "对白间没有动作", value: "\(bare) 处", passes: bare == 0))
        let actions = written.filter { $0.type == .action }.count
        rows.append(Row(title: "动作与对白", value: "\(actions) 段动作 · \(speeches.count) 段对白", passes: nil))
        if !props.isEmpty {
            let used = props.filter { text.contains($0) }
            rows.append(Row(title: "账本道具", value: "账本里 \(props.count) 件，本集写到 \(used.count) 件", passes: nil))
        }
        let slips = issues.filter { $0.kind == .continuity }.count
        rows.append(Row(title: "穿帮", value: slips == 0 ? "没有" : "\(slips) 处", passes: slips == 0))
        if !openSetups.isEmpty {
            let first = openSetups.compactMap(\.at).min { ($0.episode, $0.scene) < ($1.episode, $1.scene) }
            rows.append(Row(title: "没回收的伏笔",
                            value: "\(openSetups.count) 条" + (first.map { "，最早埋在\($0.label)" } ?? ""), passes: nil))
        }
        if let tension = ScriptTension(paragraphs: written) {
            rows.append(Row(title: "三段冲突词", value: tension.conflict.map(String.init).joined(separator: " · "), passes: nil))
            rows.append(Row(title: "三段情绪词", value: tension.feeling.map(String.init).joined(separator: " · ")
                            + "；起伏 " + String(format: "%.2f", tension.swing), passes: nil))
            rows.append(Row(title: "末段", value: "转折词 \(tension.turnsAtEnd) 处，问句 \(tension.questionsAtEnd) 句", passes: nil))
            rows.append(Row(title: "台词平均句长",
                            value: tension.sentenceLength.map { $0 == 0 ? "—" : String(format: "%.0f", $0) }.joined(separator: " · ") + " 字",
                            passes: nil))
        }
        return ScriptEpisodeCheckup(rows: rows)
    }
}

/// The episode's action and dialogue cut into three equal stretches by
/// length (开端、中段、末段) and counted: words of conflict (anger, fear,
/// disgust), words of feeling (those and joy), how much the feeling swings
/// across the three (standard deviation over the mean), turn words and
/// questions in the last stretch, and the mean length of a spoken sentence.
/// After the LIWC three-act measures in the TV-script study the author
/// brought (2026-10-31); counted by rule and never a verdict.
struct ScriptTension: Equatable {
    static let conflictWords = [
        "怒", "吼", "骂", "滚", "杀", "恨", "砸", "摔", "撕", "掐", "扇", "踹", "逼", "威胁", "闭嘴", "住手", "凭什么",
        "怕", "恐惧", "慌", "抖", "尖叫", "救命", "血", "死", "逃", "躲", "恶心", "呸", "脏", "滚开",
    ]
    static let joyWords = ["笑", "开心", "高兴", "甜", "抱", "亲", "赢", "谢谢", "喜欢", "爱", "好啊", "太好了"]
    static let turnWords = ["但", "可是", "却", "不过", "竟然", "没想到", "原来", "其实", "偏偏", "突然", "忽然"]

    let conflict: [Int]
    let feeling: [Int]
    let swing: Double
    let turnsAtEnd: Int
    let questionsAtEnd: Int
    let sentenceLength: [Double]

    /// nil when there are too few words to cut in three.
    init?(paragraphs: [ScreenplayResolvedParagraph]) {
        let lines = paragraphs.filter { [.action, .general, .dialogue, .dualDialogue].contains($0.type) }
        let total = lines.reduce(0) { $0 + $1.text.count }
        guard total >= 90 else { return nil }
        var thirds: [[ScreenplayResolvedParagraph]] = [[], [], []]
        var seen = 0
        for line in lines {
            let middle = seen + line.text.count / 2
            thirds[min(2, middle * 3 / total)].append(line)
            seen += line.text.count
        }
        func count(_ words: [String], in text: String) -> Int {
            words.reduce(0) { $0 + text.components(separatedBy: $1).count - 1 }
        }
        let conflict = thirds.map { part in count(Self.conflictWords, in: part.map(\.text).joined(separator: "\n")) }
        let feeling = thirds.enumerated().map { index, part in
            conflict[index] + count(Self.joyWords, in: part.map(\.text).joined(separator: "\n"))
        }
        let mean = Double(feeling.reduce(0, +)) / 3
        let spread = (feeling.map { pow(Double($0) - mean, 2) }.reduce(0, +) / 3).squareRoot()
        self.conflict = conflict
        self.feeling = feeling
        swing = mean > 0 ? spread / mean : 0
        let end = thirds[2].map(\.text).joined(separator: "\n")
        turnsAtEnd = count(Self.turnWords, in: end)
        questionsAtEnd = end.filter { $0 == "？" || $0 == "?" }.count
        sentenceLength = thirds.map { part in
            let sentences = part.filter { $0.type == .dialogue || $0.type == .dualDialogue }
                .flatMap { ScriptLineChecks.sentences(in: $0.text) }
            guard !sentences.isEmpty else { return 0 }
            return Double(sentences.reduce(0) { $0 + ScreenplayTextMetrics.wordCount($1.text) }) / Double(sentences.count)
        }
    }
}
