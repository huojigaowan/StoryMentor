import Foundation
import SwiftData

/// Reads a script the author wants to rework into 资料: the line that says
/// what kind of work it is, each person, the synopsis, the outline and every
/// episode's synopsis. 正文 is not touched: the author redesigns the entries
/// and writes the episodes again from them. Nothing here calls a model, and
/// the same text always gives the same entries.
enum ScriptMaterialImport {
    struct Entry: Equatable, Sendable {
        var area: WorkshopArea
        var title: String
        var text: String
        var episode = 1
    }

    struct Plan: Equatable, Sendable {
        var entries: [Entry] = []
        /// Episode numbers the source gave more than one synopsis for. Both are
        /// kept, one after the other, in that episode's entry.
        var repeatedEpisodes: [Int] = []
        /// Synopses past the last episode a project can hold. Not imported.
        var droppedEpisodes: [Int] = []
        /// The highest episode the entries are for.
        var episodeCount: Int { entries.filter(\.area.usesEpisode).map(\.episode).max() ?? 0 }
    }

    struct Report: Equatable, Sendable {
        var addedByGroup: [StoryMaterialGroup: Int] = [:]
        /// Entries the 资料 already had under the same type and title.
        var skipped = 0
        /// The project's planned episode count, raised when the source has more.
        var raisedEpisodeCountTo: Int?
        var repeatedEpisodes: [Int] = []
        var droppedEpisodes: [Int] = []
        var added: Int { addedByGroup.values.reduce(0, +) }
    }

    static let maximumEpisode = 120

    // MARK: - Reading the text

    private enum Section: Equatable {
        case genre, premise, synopsis, outline, theme, world, relationships, characters, episodes, ending
        /// A heading the source has that none of the above names.
        case other(String)
        case typed(WorkshopArea)

        var area: WorkshopArea {
            switch self {
            case .genre: .genre
            case .premise: .premise
            case .synopsis: .synopsis
            case .outline: .storyline
            case .theme: .theme
            case .world: .world
            case .relationships: .relationships
            case .characters: .characters
            case .episodes: .outline
            case .ending: .ending
            case .other: .events
            case .typed(let area): area
            }
        }
    }

    /// Checked in order, so 分集梗概 is not read as 梗概, nor 人物关系 as 人物.
    private static let sectionKeywords: [(Section, [String])] = [
        (.episodes, ["分集梗概", "分集大纲", "分集剧情", "分集简介", "分集概要", "分集故事", "每集梗概", "每集大纲", "分集"]),
        (.typed(.conflict), ["对抗力量与人物网", "对抗力量", "冲突设计"]),
        (.relationships, ["人物网", "人物关系"]),
        (.typed(.structure), ["整体结构", "戏剧结构与因果事件链"]),
        (.typed(.events), ["因果事件"]),
        (.typed(.sequence), ["序列"]),
        (.typed(.scenes), ["分场"]),
        (.typed(.information), ["信息与伏笔", "秘密与信息披露"]),
        (.typed(.timeline), ["时间事实"]),
        (.typed(.viewpoint), ["叙事视角"]),
        (.typed(.rule), ["世界规则"]),
        (.typed(.location), ["地点"]),
        (.typed(.prop), ["关键物件"]),
        (.typed(.expression), ["对白与表达"]),
        (.outline, ["主线与支线"]),
        (.characters, ["核心人物与欲望脊柱", "欲望脊柱", "人物小传", "人物介绍", "人物设定", "人物简介", "人物档案", "人物表", "主要人物", "角色介绍", "角色设定", "角色", "人设", "人物"]),
        (.synopsis, ["故事梗概", "剧情梗概", "全剧梗概", "故事简介", "剧情简介", "作品简介", "故事概要", "剧情概要", "梗概", "简介", "概要", "概述"]),
        (.outline, ["戏剧结构与因果事件链", "因果事件链", "戏剧结构", "故事大纲", "剧情大纲", "全剧大纲", "大纲"]),
        (.premise, ["一句话", "故事核", "核心创意", "故事前提", "戏剧前提", "前提", "logline"]),
        (.theme, ["主题", "控制观念", "道德论证"]),
        (.world, ["世界与社会组织", "故事世界与戏剧情境", "故事世界", "戏剧情境", "世界观", "世界设定", "背景设定", "时代背景", "故事背景", "背景"]),
        (.ending, ["结局"]),
        (.genre, ["作品规格", "故事类型", "作品类型", "类型", "题材", "风格", "基调"]),
    ]

    /// Words that say a short opening line is about the kind of work.
    private static let genreHints = ["短剧", "竖屏", "电影", "剧集", "网剧", "电视剧", "连续剧", "游戏", "动画", "漫剧",
                                     "舞台剧", "话剧", "小说", "类型", "题材", "集"]

    private static let numeral = "[0-9一二三四五六七八九十百零〇两]+"
    private static let standaloneEpisodeExpression = try! NSRegularExpression(
        pattern: "^第\\s*(\(numeral))\\s*集\\s*(?:[：:]\\s*《[^》]+》)?\\s*$")
    private static let episodeLineExpression = try! NSRegularExpression(
        pattern: "^第\\s*(\(numeral))\\s*集(?:\\s*[：:．.、\\-—–]\\s*|\\s+|$)(.*)$")
    private static let listMarkerExpression = try! NSRegularExpression(
        pattern: "^(?:[0-9]{1,3}\\s*[.、．)）]|[（(][0-9一二三四五六七八九十]{1,3}[)）]|[一二三四五六七八九十]{1,3}\\s*[、.．]|[-*•·●▪◆])\\s*(.+)$")
    private static let sectionNumberingExpression = try! NSRegularExpression(
        pattern: "^(?:第\\s*\(numeral)\\s*[部章节篇][分]?|[一二三四五六七八九十壹贰叁肆伍陆柒捌玖拾]{1,3}\\s*[、.．]|[0-9]{1,2}\\s*[、.．]|[（(][一二三四五六七八九十0-9]{1,2}[)）]|part\\s*[0-9]+)\\s*[：:]?\\s*",
        options: [.caseInsensitive])
    private static let arabicNumberingExpression = try! NSRegularExpression(pattern: "^[0-9]{1,2}\\s*[、.．]")
    /// Where the script itself starts without a 「第N集」 line: a numbered
    /// production heading or a standard one, never a sentence in an outline.
    private static let scriptStartExpression = try! NSRegularExpression(
        pattern: "^(?:[0-9]+\\s*[-－–—]\\s*[0-9]+|内[.．\\s景外/]|外[.．\\s景]|INT[.\\s/]|EXT[.\\s]|I/E)",
        options: [.caseInsensitive])
    private static let roleLabelExpression = try! NSRegularExpression(
        pattern: "^(?:女主|男主|女一|男一|女二|男二|女三|男三|反派|主角|配角|女配|男配|主要人物)(?:[：:]\\s*|\\s+)")
    private static let nameLabelExpression = try! NSRegularExpression(
        pattern: "^([^\\s：:，,。、（()）]{2,6})\\s*[：:]\\s*(.+)$")
    private static let rosterExpression = try! NSRegularExpression(pattern: "^(?:出场)?人物\\s*[：:]\\s*(.+)$")

    private struct Heading {
        var text: String
        /// `#` count for a Markdown heading; nil for a bold line or 「一、…」.
        var markdownLevel: Int?
        /// 「一、人物小传」, 「第一部分：…」, 【…】: numbered the way sections are.
        /// 「1.」 counts only on a bold or `#` line; bare, it is a list item.
        var numbered: Bool
    }

    private struct Line {
        var raw: String
        /// The line with Markdown emphasis and heading marks taken off.
        var text: String
        var heading: Heading?
    }

    static func plan(text raw: String) -> Plan {
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n").map(readLine)

        var preamble: [Line] = []
        var sections: [(section: Section, title: String, level: Int?, lines: [Line])] = []
        var body: [Line] = []
        var inBody = false
        var maxSynopsisEpisode = 0
        var inlineSynopsisSeen = false

        for line in lines {
            if inBody { body.append(line); continue }
            let current = sections.last?.section
            if let ordinal = standaloneEpisode(line.text) {
                if current == .episodes, !inlineSynopsisSeen, ordinal > maxSynopsisEpisode {
                    // 分集梗概 written as a heading per episode.
                    maxSynopsisEpisode = ordinal
                    sections[sections.count - 1].lines.append(line)
                    continue
                }
                inBody = true
                body.append(line)
                continue
            }
            if current == .episodes, let (ordinal, rest) = episodeLine(line.text) {
                if !rest.isEmpty { inlineSynopsisSeen = true }
                maxSynopsisEpisode = max(maxSynopsisEpisode, ordinal)
                sections[sections.count - 1].lines.append(line)
                continue
            }
            if !sections.isEmpty, match(scriptStartExpression, in: line.text) != nil,
               FountainParser.isSceneHeading(line.text) {
                // The script itself has started.
                inBody = true
                body.append(line)
                continue
            }
            if let heading = line.heading {
                if let section = classify(heading.text) {
                    sections.append((section, cleanedTitle(heading.text), heading.markdownLevel, []))
                    continue
                }
                let level = sections.last?.level
                let outranks = heading.markdownLevel != nil && level != nil && heading.markdownLevel! <= level!
                // Inside 人物, a numbered line nothing names is the next person.
                let startsSection = outranks || (heading.numbered && current != .characters)
                if startsSection, !sections.isEmpty {
                    let title = cleanedTitle(heading.text)
                    sections.append((.other(title), title, heading.markdownLevel, []))
                    continue
                }
            }
            if sections.isEmpty { preamble.append(line) } else { sections[sections.count - 1].lines.append(line) }
        }
        if sections.isEmpty {
            // No sections: a plain script. Its opening lines before the first
            // episode or scene are a title page at most.
            body = preamble + body
            preamble = Array(body.prefix { line in
                standaloneEpisode(line.text) == nil && !FountainParser.isSceneHeading(line.text)
            })
            body.removeFirst(preamble.count)
        }

        let names = knownNames(in: body)
        let wholeText = lines.map(\.text).joined(separator: "\n")
        var plan = Plan()
        var genreText = joined(preamble)
        if !genreText.isEmpty, genreText.count > 300 || !(sections.contains { $0.section != .genre } || genreHints.contains { genreText.contains($0) }) {
            // A long opening is not a statement of what kind of work this is.
            if genreText.count > 300 { plan.entries.append(Entry(area: .premise, title: "原稿开头", text: genreText)) }
            genreText = ""
        }
        var genreParts = genreText.isEmpty ? [] : [genreText]

        for section in sections {
            switch section.section {
            case .characters:
                plan.entries += characterEntries(section.lines, names: names, wholeText: wholeText)
            case .episodes:
                let parsed = episodeEntries(section.lines)
                plan.entries += parsed.entries
                plan.repeatedEpisodes += parsed.repeated
                plan.droppedEpisodes += parsed.dropped
            case .genre:
                let text = joined(section.lines)
                if !text.isEmpty { genreParts.append(text) }
            default:
                let text = joined(section.lines)
                guard !text.isEmpty else { continue }
                plan.entries.append(Entry(area: section.section.area, title: section.title, text: text))
            }
        }
        if !genreParts.isEmpty {
            plan.entries.insert(Entry(area: .genre, title: WorkshopArea.genre.title,
                                      text: genreParts.joined(separator: "\n\n")), at: 0)
        }

        // Without a 人物 section, the people are the ones who speak or are
        // listed in the scenes; without 分集梗概, each episode's scene list.
        let parts = bodyParts(body)
        if !sections.contains(where: { $0.section == .characters }) {
            plan.entries += fallbackCharacters(parts)
        }
        if !sections.contains(where: { $0.section == .episodes }) {
            for (offset, part) in parts.enumerated() {
                let headings = FountainParser.scenes(in: part).filter(\.hasHeading)
                    .map { FountainParser.displaySceneHeading($0.heading) }
                guard !headings.isEmpty else { continue }
                let episode = offset + 1
                guard episode <= maximumEpisode else { plan.droppedEpisodes.append(episode); continue }
                plan.entries.append(Entry(area: .outline, title: "第\(episode)集梗概",
                                          text: "原稿场次：\n" + headings.joined(separator: "\n"), episode: episode))
            }
        }
        plan.repeatedEpisodes = Array(Set(plan.repeatedEpisodes)).sorted()
        plan.droppedEpisodes = Array(Set(plan.droppedEpisodes)).sorted()
        return plan
    }

    // MARK: - Lines and headings

    private static func readLine(_ raw: String) -> Line {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        var text = trimmed
        var level: Int?
        if text.hasPrefix("#") {
            let hashes = text.prefix { $0 == "#" }.count
            if hashes <= 6 { level = hashes; text = String(text.dropFirst(hashes)).trimmingCharacters(in: .whitespaces) }
        }
        var wrapped = false
        for mark in ["**", "__"] where text.count > mark.count * 2 && text.hasPrefix(mark) && text.hasSuffix(mark) {
            text = String(text.dropFirst(mark.count).dropLast(mark.count)).trimmingCharacters(in: .whitespaces)
            wrapped = true
        }
        var bracketed = false
        if text.hasPrefix("【"), text.hasSuffix("】"), text.count > 2, text.count <= 30 {
            text = String(text.dropFirst().dropLast()); bracketed = true
        }
        text = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
        let arabic = match(arabicNumberingExpression, in: text) != nil
        let numbered = match(sectionNumberingExpression, in: text) != nil && text.count <= 30 && !endsAsSentence(text)
            && (!arabic || wrapped || level != nil)
        var heading: Heading?
        if (level != nil || wrapped || bracketed || numbered), !text.isEmpty, text.count <= 60 {
            heading = Heading(text: text, markdownLevel: level, numbered: numbered || bracketed)
        }
        return Line(raw: raw, text: text, heading: heading)
    }

    private static func endsAsSentence(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        return "。！？!?；;".contains(last)
    }

    /// Numbering and a trailing （修订版） taken off: 「二、故事梗概（修订版）」 is 「故事梗概」.
    private static func cleanedTitle(_ heading: String) -> String {
        var text = heading
        if let range = match(sectionNumberingExpression, in: text)?.range, let swift = Range(range, in: text) {
            text.removeSubrange(swift)
        }
        while let open = text.lastIndex(where: { $0 == "（" || $0 == "(" }),
              text.last == "）" || text.last == ")", text.distance(from: open, to: text.endIndex) <= 12 {
            text = String(text[..<open])
        }
        let clean = text.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "：:")))
        return clean.isEmpty ? heading : clean
    }

    private static func classify(_ heading: String) -> Section? {
        let title = cleanedTitle(heading)
        // 「人物：沈清晏」 is a label and a value, not a section.
        guard title.count <= 14, !title.contains("："), !title.contains(":") else { return nil }
        let lower = title.lowercased()
        return sectionKeywords.first { _, words in words.contains { lower.contains($0) } }?.0
    }

    private static func standaloneEpisode(_ text: String) -> Int? {
        guard let found = match(standaloneEpisodeExpression, in: text) else { return nil }
        return number(group(found, 1, in: text))
    }

    private static func episodeLine(_ text: String) -> (Int, String)? {
        guard let found = match(episodeLineExpression, in: text), let ordinal = number(group(found, 1, in: text)) else { return nil }
        return (ordinal, group(found, 2, in: text).trimmingCharacters(in: .whitespaces))
    }

    private static func joined(_ lines: [Line]) -> String {
        lines.map(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n\n\n+", with: "\n\n", options: .regularExpression)
    }

    // MARK: - Episodes

    private static func episodeEntries(_ lines: [Line]) -> (entries: [Entry], repeated: [Int], dropped: [Int]) {
        var order: [Int] = []
        var texts: [Int: [String]] = [:]
        var repeated: [Int] = []
        var current: Int?
        var buffer: [String] = []
        func flush() {
            guard let episode = current else { return }
            let text = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if texts[episode] == nil { order.append(episode); texts[episode] = [] } else { repeated.append(episode) }
            if !text.isEmpty { texts[episode]?.append(text) }
        }
        for line in lines {
            if let ordinal = standaloneEpisode(line.text) {
                flush(); current = ordinal; buffer = []
            } else if let (ordinal, rest) = episodeLine(line.text) {
                flush(); current = ordinal; buffer = rest.isEmpty ? [] : [rest]
            } else if current != nil {
                buffer.append(line.text)
            }
        }
        flush()
        var entries: [Entry] = []
        var dropped: [Int] = []
        for episode in order {
            let text = (texts[episode] ?? []).joined(separator: "\n\n")
            guard !text.isEmpty else { continue }
            guard episode <= maximumEpisode else { dropped.append(episode); continue }
            entries.append(Entry(area: .outline, title: "第\(episode)集梗概", text: text, episode: episode))
        }
        return (entries.sorted { $0.episode < $1.episode }, repeated, dropped)
    }

    // MARK: - People

    private static func characterEntries(_ lines: [Line], names: [String], wholeText: String) -> [Entry] {
        let subHeadings = lines.filter { $0.heading != nil }.count
        let listed = lines.filter { match(listMarkerExpression, in: $0.text) != nil }.count
        let labelled = lines.filter { match(nameLabelExpression, in: $0.text) != nil }.count
        var items: [(name: String?, lines: [String])] = []
        func start(_ name: String?, _ first: String?) { items.append((name, first.map { [$0] } ?? [])) }
        func add(_ text: String) {
            if items.isEmpty { start(nil, nil) }
            items[items.count - 1].lines.append(text)
        }
        if subHeadings >= 2 {
            for line in lines {
                if let heading = line.heading { start(cleanedName(heading.text), nil) } else { add(line.text) }
            }
        } else if listed >= 2 {
            for line in lines {
                if let found = match(listMarkerExpression, in: line.text) { start(nil, group(found, 1, in: line.text)) }
                else { add(line.text) }
            }
        } else if labelled >= 2 {
            for line in lines {
                if let found = match(nameLabelExpression, in: line.text) {
                    start(group(found, 1, in: line.text), line.text)
                } else { add(line.text) }
            }
        } else {
            var paragraph: [String] = []
            for line in lines + [Line(raw: "", text: "", heading: nil)] {
                if line.text.isEmpty {
                    if !paragraph.isEmpty { items.append((nil, paragraph)); paragraph = [] }
                } else { paragraph.append(line.text) }
            }
        }

        var entries: [Entry] = []
        var indexByName: [String: Int] = [:]
        for item in items {
            let text = item.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let name = item.name ?? personName(in: item.lines.first ?? "", names: names, wholeText: wholeText)
            if let name, let index = indexByName[name] {
                entries[index].text += "\n\n" + text
                continue
            }
            let title = name ?? "人物\(entries.count + 1)"
            if let name { indexByName[name] = entries.count }
            entries.append(Entry(area: .characters, title: title, text: text))
        }
        return entries
    }

    /// The name an entry in a 人物 list starts with. Names the scenes list or
    /// give lines to come first; then the words before the first （ or ，;
    /// then the longest start of the line that recurs through the script as a
    /// word of its own (裴靖 in 「裴靖一品军侯」).
    private static func personName(in line: String, names: [String], wholeText: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespaces)
        if let label = match(roleLabelExpression, in: text), let range = Range(label.range, in: text) {
            text.removeSubrange(range)
        }
        if let known = names.filter({ text.hasPrefix($0) }).max(by: { $0.count < $1.count }) { return known }
        let stops = CharacterSet(charactersIn: "（(，,、：:。；; ").union(.whitespaces)
        if let stop = text.unicodeScalars.firstIndex(where: { stops.contains($0) }) {
            let head = String(text.unicodeScalars[..<stop])
            if (1...5).contains(head.count), !head.contains(where: \.isNumber) { return head }
        }
        func count(_ word: String) -> Int { wholeText.components(separatedBy: word).count - 1 }
        for length in stride(from: 4, through: 2, by: -1) where text.count >= length {
            let candidate = String(text.prefix(length))
            guard candidate.allSatisfy({ $0.isLetter }) else { continue }
            let found = count(candidate)
            let longer = text.count > length ? count(String(text.prefix(length + 1))) : 0
            if found >= 3, longer * 3 <= found { return candidate }
        }
        return nil
    }

    private static func cleanedName(_ heading: String) -> String? {
        var text = cleanedTitle(heading)
        for label in ["姓名：", "姓名:", "人物：", "人物:", "角色：", "角色:"] where text.hasPrefix(label) {
            text = String(text.dropFirst(label.count))
        }
        if let open = text.firstIndex(where: { $0 == "（" || $0 == "(" }) { text = String(text[..<open]) }
        let clean = text.trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : clean
    }

    // MARK: - The script body

    private static func bodyParts(_ body: [Line]) -> [String] {
        let text = body.map(\.raw).joined(separator: "\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return EpisodeMarkerSplitter.split(text)?.map(\.body) ?? [text]
    }

    /// People named in the scenes: 「人物：甲，乙」 lines and the names over dialogue.
    private static func knownNames(in body: [Line]) -> [String] {
        var seen: [String] = []
        for line in body { for name in names(on: line.text) where !seen.contains(name) { seen.append(name) } }
        return seen
    }

    private static func names(on text: String) -> [String] {
        if let roster = match(rosterExpression, in: text) {
            return group(roster, 1, in: text)
                .components(separatedBy: CharacterSet(charactersIn: "，,、/／").union(.whitespaces))
                .map { name -> String in
                    guard let open = name.firstIndex(where: { $0 == "（" || $0 == "(" }) else { return name }
                    return String(name[..<open])
                }
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { (1...6).contains($0.count) }
        }
        if FountainParser.isCharacterCue(text) {
            let name = FountainParser.strippedCharacterCueName(text).trimmingCharacters(in: .whitespaces)
            return (1...6).contains(name.count) ? [name] : []
        }
        if let mark = text.firstIndex(where: { $0 == "：" || $0 == ":" }) {
            let head = String(text[..<mark]).trimmingCharacters(in: .whitespaces)
            if FountainParser.isCharacterCue(head) {
                let name = FountainParser.strippedCharacterCueName(head).trimmingCharacters(in: .whitespaces)
                return (1...6).contains(name.count) ? [name] : []
            }
        }
        return []
    }

    private static let extraMarks = ["甲", "乙", "丙", "丁", "群", "众", "若干", "路人", "某", "们"]

    private static func fallbackCharacters(_ parts: [String]) -> [Entry] {
        var episodes: [String: Set<Int>] = [:]
        var sceneCounts: [String: Int] = [:]
        var order: [String] = []
        for (offset, part) in parts.enumerated() {
            for scene in FountainParser.scenes(in: part) {
                var found = scene.characterNames
                for raw in scene.text.components(separatedBy: "\n") {
                    for name in names(on: readLine(raw).text) where !found.contains(name) { found.append(name) }
                }
                for name in found where (1...6).contains(name.count) && !extraMarks.contains(where: { name.contains($0) }) {
                    if sceneCounts[name] == nil { order.append(name) }
                    sceneCounts[name, default: 0] += 1
                    episodes[name, default: []].insert(offset + 1)
                }
            }
        }
        // Someone in a single scene is usually passing through; a script
        // that short keeps everyone it names.
        var kept = order.filter { (sceneCounts[$0] ?? 0) >= 2 }
        if kept.isEmpty { kept = order }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return kept.sorted { lhs, rhs in
            let left = sceneCounts[lhs] ?? 0, right = sceneCounts[rhs] ?? 0
            return left != right ? left > right : (rank[lhs] ?? 0) < (rank[rhs] ?? 0)
        }.prefix(20).map { name in
            let list = EpisodeListFormatting.ranges(Array(episodes[name] ?? []))
            return Entry(area: .characters, title: name, text: "原稿中第\(list)集出场。")
        }
    }

    // MARK: - Writing the entries

    /// Adds the entries the 资料 does not have yet, each with an 「导入」
    /// version so the original stays one click away after it is redesigned.
    /// Entries already there (same type, title and episode) are left as they are.
    @discardableResult
    static func apply(_ plan: Plan, fileName: String, to session: WorkshopSession,
                      store: LockedBundleStore) throws -> Report {
        var report = Report(repeatedEpisodes: plan.repeatedEpisodes, droppedEpisodes: plan.droppedEpisodes)
        var created: [WorkshopCard] = []
        try session.change { document in
            let needed = min(maximumEpisode, plan.episodeCount)
            if needed > document.spec.episodeCount {
                document.spec.episodeCount = needed
                report.raisedEpisodeCountTo = needed
            }
            var existing = Set(document.cards.filter { !$0.archived }.map { key($0.area, $0.title, $0.episodeOrdinal) })
            for entry in plan.entries {
                let episode = entry.area.usesEpisode ? entry.episode : 1
                guard existing.insert(key(entry.area, entry.title, episode)).inserted else {
                    report.skipped += 1
                    continue
                }
                var card = WorkshopCard(area: entry.area, title: entry.title, episodeOrdinal: episode)
                card.draft = entry.text
                document.cards.append(card)
                created.append(card)
                report.addedByGroup[entry.area.materialGroup, default: 0] += 1
            }
        }
        for card in created {
            try MaterialHistoryStore.record(entryID: card.id, title: card.title, text: card.draft,
                                            source: .imported, note: "从「\(fileName)」导入", store: store)
        }
        return report
    }

    private static func key(_ area: WorkshopArea, _ title: String, _ episode: Int) -> String {
        "\(area.rawValue)|\(title.trimmingCharacters(in: .whitespacesAndNewlines))|\(area.usesEpisode ? episode : 0)"
    }

    /// What became of 正文 in an import.
    enum TextOutcome: Equatable, Sendable {
        /// Left as it was: the author redesigns the 资料 and writes again.
        case untouched
        /// It was empty, and the author asked for the episodes to go in.
        case filled
        /// The author asked for the episodes, but 正文 already had text.
        case keptExisting
    }

    struct Outcome: Equatable, Sendable {
        var report: Report
        var text: TextOutcome
        var summary: String
    }

    /// The whole import: the source kept in the project folder (导入稿拆解
    /// reads it there), the 资料 added, and 正文 filled only when asked and
    /// empty.
    static func importScript(_ source: String, fileName: String, plan given: Plan? = nil, fillingEmptyText: Bool,
                             cleaningSymbols: Bool = false,
                             project: StoryProject, context: ModelContext,
                             session: WorkshopSession, store: LockedBundleStore) throws -> Outcome {
        let document = ScriptIntake.analyze(fileName: fileName, text: source, cleaningSymbols: cleaningSymbols)
        try ScriptIntake.keepSource(document, original: source, store: store)
        try session.reload()
        let report = try apply(given ?? plan(text: source), fileName: fileName, to: session, store: store)
        var text = TextOutcome.untouched
        if fillingEmptyText {
            text = try ScriptIntake.fillEmptyText(document.parts, project: project, context: context,
                sourceFormat: cleaningSymbols ? .fountain : .plainText, sourceFileName: fileName) ? .filled : .keptExisting
        }
        let summary = summary(report, fileName: fileName, text: text)
        try store.write(summary, to: ScriptIntake.statusPath)
        return Outcome(report: report, text: text, summary: summary)
    }

    /// 「故事类型 1 条、人物 13 条」: what a plan would add, by 资料 group.
    static func contents(_ plan: Plan) -> String {
        var counts: [StoryMaterialGroup: Int] = [:]
        for entry in plan.entries { counts[entry.area.materialGroup, default: 0] += 1 }
        return counted(counts)
    }

    private static func counted(_ counts: [StoryMaterialGroup: Int]) -> String {
        StoryMaterialGroup.allCases.compactMap { group -> String? in
            guard let count = counts[group], count > 0 else { return nil }
            return "\(group.title) \(count) 条"
        }.joined(separator: "、")
    }

    /// 「已读入 X。资料新增：故事类型 1 条、人物 13 条……正文没有改动。」
    static func summary(_ report: Report, fileName: String, text: TextOutcome) -> String {
        var parts = ["已读入 \(fileName)。"]
        let groups = counted(report.addedByGroup)
        parts.append(groups.isEmpty ? "资料里没有新增条目。" : "资料新增：" + groups + "。")
        if report.skipped > 0 { parts.append("已有同名资料 \(report.skipped) 条，没有覆盖。") }
        if let count = report.raisedEpisodeCountTo { parts.append("全剧计划集数改为 \(count) 集。") }
        if !report.repeatedEpisodes.isEmpty {
            parts.append("原稿里第\(EpisodeListFormatting.ranges(report.repeatedEpisodes))集的梗概出现了不止一次，都放进了那一集。")
        }
        if !report.droppedEpisodes.isEmpty {
            parts.append("超过 \(maximumEpisode) 集的梗概没有导入。")
        }
        switch text {
        case .untouched: parts.append("正文没有改动。")
        case .filled: parts.append("各集原文已放进正文。")
        case .keptExisting: parts.append("正文里已经有内容，原文没有放进去。")
        }
        return parts.joined()
    }

    // MARK: - Small helpers

    private static func match(_ expression: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
    }

    private static func group(_ result: NSTextCheckingResult, _ index: Int, in text: String) -> String {
        guard let range = Range(result.range(at: index), in: text) else { return "" }
        return String(text[range])
    }

    /// 「12」 or 「十二」.
    static func number(_ token: String) -> Int? {
        if let value = Int(token) { return value > 0 ? value : nil }
        let digits: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
                                        "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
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
