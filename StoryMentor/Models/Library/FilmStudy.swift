import Foundation

/// 拉片: one film taken apart scene by scene, kept in the 文库's fixed 拉片
/// project. The sheet's Markdown stays the record (a profile table and one
/// table per scene), so saving, 正文历史, backup, search and export read it
/// as any sheet; this is the form the 拉片 editor fills in.
nonisolated struct FilmStudy: Equatable, Sendable {
    var title = ""
    var director = ""
    var writer = ""
    var year = ""
    var runtime = ""
    /// 一句话故事.
    var logline = ""
    /// 主角与欲望: who drives the film, and what they want.
    var protagonist = ""
    /// 核心戏剧问题: the question the whole film answers.
    var centralQuestion = ""
    /// 结局: the last domino, where 从结果倒退 starts.
    var ending = ""
    /// 拉片心得; text the form has no row for lands here too.
    var takeaways = ""
    var scenes: [FilmStudyScene] = []

    /// A new film: one empty scene to start filling in.
    static var blank: FilmStudy { FilmStudy(scenes: [FilmStudyScene()]) }

    /// The furthest time code reached, in seconds: how far the film has been taken apart.
    var reachedSeconds: Int? {
        scenes.compactMap { FilmStudyTimecode.seconds($0.end) ?? FilmStudyTimecode.seconds($0.start) }.max()
    }

    /// Scene IDs carry over by position, so reading the text again after
    /// another editor wrote it does not rebuild every card.
    func keepingIdentity(of previous: FilmStudy) -> FilmStudy {
        var result = self
        for index in result.scenes.indices where index < previous.scenes.count {
            result.scenes[index].id = previous.scenes[index].id
        }
        return result
    }
}

/// One scene of a 拉片: its physical place, the action (触发 and 堆积), the
/// desire, the conflict, the value it turns, the subtext and the hook.
nonisolated struct FilmStudyScene: Equatable, Identifiable, Sendable {
    var id = UUID()
    var start = ""
    var end = ""
    /// 内、外 or 内外.
    var setting = ""
    var place = ""
    /// 日、夜 and the like.
    var time = ""
    var characters = ""
    var trigger = ""
    var buildup = ""
    var want = ""
    var obstacle = ""
    var expectation = ""
    var outcome = ""
    /// The value at stake (安全、爱、真相…).
    var value = ""
    var valueBefore = FilmStudyCharge.unset
    var valueAfter = FilmStudyCharge.unset
    var surface = ""
    var intent = ""
    var subtext = ""
    var question = ""
    var notes = ""

    /// 内 · 赌场 · 夜.
    var location: String {
        [setting, place, time].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var turn: FilmStudyTurn {
        guard valueBefore != .unset, valueAfter != .unset else { return .unknown }
        if valueBefore == valueAfter { return .flat }
        return valueAfter == .positive ? .rising : .falling
    }

    /// Nothing written yet.
    var isEmpty: Bool { self == FilmStudyScene(id: id) }
}

/// A value's charge at the start or the end of a scene.
nonisolated enum FilmStudyCharge: String, CaseIterable, Sendable {
    case unset = ""
    case positive = "＋"
    case negative = "－"

    init(reading raw: String) {
        switch raw.trimmingCharacters(in: .whitespaces) {
        case "＋", "+", "正": self = .positive
        case "－", "-", "−", "—", "负": self = .negative
        default: self = .unset
        }
    }
}

/// How a scene turns its value: the change every scene owes the story.
nonisolated enum FilmStudyTurn: Sendable {
    case unknown, rising, falling, flat
}

/// Time codes as typed while watching: “1234” is 00:12:34, “1:02:03” is 01:02:03.
nonisolated enum FilmStudyTimecode {
    static func normalized(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: ".", with: ":")
        guard !value.isEmpty, let seconds = seconds(value) else { return raw.trimmingCharacters(in: .whitespaces) }
        return format(seconds)
    }

    /// Seconds from “h:mm:ss”, “m:ss” or bare digits (“5”, “134”, “11234”).
    static func seconds(_ raw: String) -> Int? {
        let value = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: ".", with: ":")
        guard !value.isEmpty, value.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ":") }) else { return nil }
        var parts: [Int]
        if value.contains(":") {
            let pieces = value.split(separator: ":", omittingEmptySubsequences: false)
            guard (2...3).contains(pieces.count), pieces.allSatisfy({ !$0.isEmpty && $0.count <= 3 }) else { return nil }
            parts = pieces.compactMap { Int($0) }
        } else {
            guard value.count <= 6, let number = Int(value) else { return nil }
            parts = [number / 10_000, number / 100 % 100, number % 100]
        }
        while parts.count < 3 { parts.insert(0, at: 0) }
        guard parts[1] < 60, parts[2] < 60 else { return nil }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }

    static func format(_ seconds: Int) -> String {
        String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    /// “2分45秒” between two time codes; nil unless both read and the end is later.
    static func duration(from start: String, to end: String) -> String? {
        guard let from = seconds(start), let to = seconds(end), to > from else { return nil }
        return spoken(to - from)
    }

    static func spoken(_ seconds: Int) -> String {
        let hours = seconds / 3600, minutes = seconds / 60 % 60, rest = seconds % 60
        if hours > 0 { return "\(hours)小时\(minutes)分" }
        if minutes > 0 { return rest > 0 ? "\(minutes)分\(rest)秒" : "\(minutes)分" }
        return "\(rest)秒"
    }

    /// The film's length from 片长: “132 分钟”, “132”, “2:12:00”.
    static func runtimeSeconds(_ raw: String) -> Int? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        if value.contains(":") || value.contains("：") { return seconds(value) }
        let digits = value.prefix { $0.isASCII && $0.isNumber }
        guard let minutes = Int(digits), minutes > 0 else { return nil }
        return minutes * 60
    }
}

/// The 拉片 Markdown: a title, a line of facts, the 影片档案 table, then one
/// heading and one two-column table per scene. Cells use the 文库's table
/// escapes (`\|`, `<br>` for a line break), so the editor, export and the
/// object popover read the same tables.
nonisolated enum FilmStudyMarkdown {
    static let profileHeading = "影片档案"
    /// The first line when the film has no title yet, so the sheet still has one.
    static let untitled = "未命名影片"

    private enum Profile: String, CaseIterable {
        case director = "导演", writer = "编剧", year = "年份", runtime = "片长"
        case logline = "一句话故事", protagonist = "主角与欲望", question = "核心戏剧问题"
        case ending = "结局", takeaways = "拉片心得"
    }

    private enum Row: String, CaseIterable {
        case timecode = "时间码", location = "场次与地点", characters = "人物"
        case trigger = "触发", buildup = "堆积", want = "谁想要什么", obstacle = "阻碍"
        case expectation = "期望", outcome = "结果", value = "价值变化"
        case surface = "表面", intent = "真实意图", subtext = "潜台词"
        case question = "观众的问题", notes = "备注"
    }

    static let settings = ["内", "外", "内外"]
    static let times = ["日", "夜", "晨", "昏", "黎明", "黄昏", "傍晚", "深夜", "连续", "稍后"]

    // MARK: Writing

    static func render(_ study: FilmStudy) -> String {
        var lines: [String] = []
        let title = study.title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        lines.append("# " + (title.isEmpty ? untitled : title))
        lines.append("")
        let facts = [study.director, study.year, study.runtime]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ") }
            .filter { !$0.isEmpty } + ["\(study.scenes.count) 场"]
        lines.append("> " + facts.joined(separator: " · "))
        lines.append("")
        lines.append("## " + profileHeading)
        lines.append("")
        let profile: [(Profile, String)] = [
            (.director, study.director), (.writer, study.writer), (.year, study.year), (.runtime, study.runtime),
            (.logline, study.logline), (.protagonist, study.protagonist), (.question, study.centralQuestion),
            (.ending, study.ending), (.takeaways, study.takeaways),
        ]
        lines += table(profile.map { ($0.0.rawValue, $0.1) })
        for (index, scene) in study.scenes.enumerated() {
            lines.append("")
            let location = scene.location
            lines.append("## 第 \(index + 1) 场" + (location.isEmpty ? "" : "　" + location.replacingOccurrences(of: "\n", with: " ")))
            lines.append("")
            let value: String
            if scene.value.isEmpty, scene.valueBefore == .unset, scene.valueAfter == .unset {
                value = ""
            } else {
                let before = scene.valueBefore == .unset ? "？" : scene.valueBefore.rawValue
                let after = scene.valueAfter == .unset ? "？" : scene.valueAfter.rawValue
                value = (scene.value.isEmpty ? "" : scene.value + "：") + before + " → " + after
            }
            let timecode = scene.start.isEmpty && scene.end.isEmpty ? "" : "\(scene.start) – \(scene.end)"
            let rows: [(Row, String)] = [
                (.timecode, timecode), (.location, location), (.characters, scene.characters),
                (.trigger, scene.trigger), (.buildup, scene.buildup), (.want, scene.want), (.obstacle, scene.obstacle),
                (.expectation, scene.expectation), (.outcome, scene.outcome), (.value, value),
                (.surface, scene.surface), (.intent, scene.intent), (.subtext, scene.subtext),
                (.question, scene.question), (.notes, scene.notes),
            ]
            lines += table(rows.map { ($0.0.rawValue, $0.1) })
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A new film's text.
    static var template: String { render(.blank) }

    /// The first pair is the header row, so no “项目 | 内容” row stands above every table.
    private static func table(_ pairs: [(String, String)]) -> [String] {
        var lines: [String] = []
        for (index, pair) in pairs.enumerated() {
            lines.append("| \(pair.0) | \(LibraryTextObject.escapeInlineText(pair.1, escaping: "|")) |")
            if index == 0 { lines.append("| --- | --- |") }
        }
        return lines
    }

    // MARK: Reading

    /// The 拉片 editor shows this sheet as a form: it is empty or has a 影片档案.
    /// Only the first lines are read, so a long sheet moved here costs nothing.
    static func isFilmStudy(_ markdown: String) -> Bool {
        var lines = 0
        var sawText = false
        var result = false
        // The heading sits in the first lines; a long text is never bridged whole for it.
        String(markdown.prefix(4_000)).enumerateLines { line, stop in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { sawText = true }
            if trimmed.hasPrefix("##"), heading(trimmed)?.text == profileHeading {
                result = true
                stop = true
            }
            lines += 1
            if lines >= 40 { stop = true }
        }
        return result || !sawText
    }

    /// Reads a 拉片 back. Rows it has no place for, and loose paragraphs, are
    /// kept in 备注 or 拉片心得 as “标签：内容”, so nothing written is lost.
    static func parse(_ markdown: String) -> FilmStudy {
        var study = FilmStudy()
        enum Section { case preamble, profile, scene, other }
        var section = Section.preamble
        var sawTitle = false
        var sceneHasLocation = false
        var headingLocation = ""
        var extras: [String] = []

        func flushScene() {
            guard section == .scene, !study.scenes.isEmpty, !sceneHasLocation, !headingLocation.isEmpty else { return }
            readLocation(headingLocation, into: &study.scenes[study.scenes.count - 1])
        }
        func keep(_ text: String) {
            if section == .scene, !study.scenes.isEmpty {
                append(text, to: &study.scenes[study.scenes.count - 1].notes)
            } else {
                extras.append(text)
            }
        }

        markdown.enumerateLines { line, _ in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return }
            if let heading = heading(trimmed) {
                if heading.level == 1, !sawTitle, section == .preamble {
                    sawTitle = true
                    study.title = heading.text == untitled ? "" : heading.text
                    return
                }
                flushScene()
                if heading.text == profileHeading {
                    section = .profile
                } else if let rest = sceneHeading(heading.text) {
                    section = .scene
                    study.scenes.append(FilmStudyScene())
                    sceneHasLocation = false
                    headingLocation = rest
                } else {
                    section = .other
                    keep(trimmed)
                }
                return
            }
            if let cells = LibraryTextObject.tableSourceCells(trimmed)?.map(LibraryTextObject.decodeInlineText) {
                if cells.allSatisfy({ $0.isEmpty || $0.allSatisfy { "-: ".contains($0) } }) { return }
                let label = cells[0].trimmingCharacters(in: .whitespaces)
                let value = cells.dropFirst().joined(separator: " | ")
                switch section {
                case .profile:
                    if !assign(label, value, to: &study), !value.isEmpty { keep(label + "：" + value) }
                case .scene:
                    if label == Row.location.rawValue { sceneHasLocation = true }
                    if !assign(label, value, to: &study.scenes[study.scenes.count - 1]), !value.isEmpty {
                        keep(label + "：" + value)
                    }
                case .preamble, .other:
                    keep(cells.joined(separator: " | "))
                }
                return
            }
            // The line of facts under the title is written from the profile.
            if section == .preamble, trimmed.hasPrefix(">") { return }
            keep(trimmed)
        }
        flushScene()
        if !extras.isEmpty {
            let kept = extras.joined(separator: "\n")
            study.takeaways = study.takeaways.isEmpty ? kept : study.takeaways + "\n" + kept
        }
        return study
    }

    private static func heading(_ line: String) -> (level: Int, text: String)? {
        let marks = line.prefix { $0 == "#" }
        guard (1...6).contains(marks.count) else { return nil }
        let rest = line.dropFirst(marks.count)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        return (marks.count, rest.trimmingCharacters(in: .whitespaces))
    }

    /// “第 3 场　内 · 赌场 · 夜” → “内 · 赌场 · 夜”; nil for any other heading.
    private static func sceneHeading(_ text: String) -> String? {
        guard text.hasPrefix("第") else { return nil }
        let afterMark = text.dropFirst().drop { $0 == " " }
        let digits = afterMark.prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        let rest = afterMark.dropFirst(digits.count).drop { $0 == " " }
        guard rest.hasPrefix("场") else { return nil }
        return rest.dropFirst().trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "　")))
    }

    private static func assign(_ label: String, _ value: String, to study: inout FilmStudy) -> Bool {
        guard let field = Profile(rawValue: label) else { return false }
        switch field {
        case .director: study.director = value
        case .writer: study.writer = value
        case .year: study.year = value
        case .runtime: study.runtime = value
        case .logline: study.logline = value
        case .protagonist: study.protagonist = value
        case .question: study.centralQuestion = value
        case .ending: study.ending = value
        case .takeaways: study.takeaways = value
        }
        return true
    }

    private static func assign(_ label: String, _ value: String, to scene: inout FilmStudyScene) -> Bool {
        guard let row = Row(rawValue: label) else { return false }
        switch row {
        case .timecode: readTimecode(value, into: &scene)
        case .location: readLocation(value, into: &scene)
        case .characters: scene.characters = value
        case .trigger: scene.trigger = value
        case .buildup: scene.buildup = value
        case .want: scene.want = value
        case .obstacle: scene.obstacle = value
        case .expectation: scene.expectation = value
        case .outcome: scene.outcome = value
        case .value: readValue(value, into: &scene)
        case .surface: scene.surface = value
        case .intent: scene.intent = value
        case .subtext: scene.subtext = value
        case .question: scene.question = value
        case .notes: append(value, to: &scene.notes)
        }
        return true
    }

    private static func readTimecode(_ value: String, into scene: inout FilmStudyScene) {
        let separators = ["–", "—", "~", "～", "至", " - "]
        guard let separator = separators.first(where: { value.contains($0) }),
              let range = value.range(of: separator) else {
            scene.start = value.trimmingCharacters(in: .whitespaces)
            return
        }
        scene.start = value[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        scene.end = value[range.upperBound...].trimmingCharacters(in: .whitespaces)
    }

    /// “内 · 赌场 · 夜”: 内外 and 时间 are read from the ends when they are words
    /// the form offers; the rest is the place.
    private static func readLocation(_ value: String, into scene: inout FilmStudyScene) {
        var parts = value.components(separatedBy: "·").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        scene.setting = ""
        scene.time = ""
        if let first = parts.first, settings.contains(first) {
            scene.setting = first
            parts.removeFirst()
        }
        if let last = parts.last, times.contains(last) {
            scene.time = last
            parts.removeLast()
        }
        scene.place = parts.joined(separator: " · ")
    }

    /// “财富：＋ → －”.
    private static func readValue(_ value: String, into scene: inout FilmStudyScene) {
        var rest = value
        scene.value = ""
        if let colon = rest.lastIndex(where: { $0 == "：" || $0 == ":" }) {
            scene.value = rest[..<colon].trimmingCharacters(in: .whitespaces)
            rest = String(rest[rest.index(after: colon)...])
        }
        let charges = rest.components(separatedBy: "→")
        guard charges.count == 2 else {
            scene.value = value.trimmingCharacters(in: .whitespaces)
            scene.valueBefore = .unset
            scene.valueAfter = .unset
            return
        }
        scene.valueBefore = FilmStudyCharge(reading: charges[0])
        scene.valueAfter = FilmStudyCharge(reading: charges[1])
    }

    private static func append(_ text: String, to field: inout String) {
        guard !text.isEmpty else { return }
        field = field.isEmpty ? text : field + "\n" + text
    }
}

extension LibrarySheet {
    /// A film in 拉片, written as the form writes it (or still empty). It
    /// only ever shows as the form, and is never glued or merged with others.
    var isFilmStudy: Bool {
        group?.root.kind == .filmStudy && FilmStudyMarkdown.isFilmStudy(text)
    }
}

extension Sequence<LibrarySheet> {
    /// The film a tab with these sheets shows as its form.
    var shownFilm: LibrarySheet? { first { $0.isFilmStudy } }
}
