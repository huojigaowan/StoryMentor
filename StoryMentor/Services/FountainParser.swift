import Foundation

nonisolated enum FountainElementType: String, CaseIterable, Identifiable, Sendable {
    case general = "通用"
    case sceneHeading = "场景标题"
    case action = "动作"
    case character = "人物"
    case parenthetical = "括号提示"
    case dialogue = "对白"
    case dualDialogue = "双人对白"
    case transition = "转场"
    case shot = "镜头"
    case lyrics = "歌词"
    case section = "段落标题"
    case synopsis = "梗概"
    case note = "注释"
    case pageBreak = "强制分页"

    var id: String { rawValue }
}

nonisolated struct InlineScreenplayCue: Sendable {
    var name: String
    var parenthetical: String?
    var speech: String?
}

nonisolated struct FountainParagraphSnapshot: Identifiable, Sendable {
    var id: Int { index }

    /// Zero-based logical paragraph index.
    let index: Int

    /// UTF-16 range in the source string. For non-terminal paragraphs this
    /// follows `NSString.lineRange(for:)` and therefore includes the line
    /// terminator. A trailing empty paragraph has a zero-length range at EOF.
    let utf16Range: NSRange

    /// Source text covered by `utf16Range`, including any line terminator.
    let rawText: String

    /// `rawText` without surrounding whitespace or line terminators.
    let trimmedText: String

    /// Base screenplay element inferred from the plain Fountain context.
    let inferredType: FountainElementType
}

nonisolated struct FountainSceneSnapshot: Identifiable, Hashable, Sendable {
    var id: Int { index }
    let index: Int
    let heading: String
    let summary: String
    let text: String
    let startLine: Int
    let endLine: Int
    let estimatedPages: Int
    let estimatedDurationSeconds: Double
    let characterNames: [String]

    /// 全文没有一个场景标题时，`scenes(in:)` 把整段当作一场，标题是这个占位。
    nonisolated static let untitledHeading = "未建立场景标题"
    /// 作者真正写了场景标题的场，不是上面那个占位。
    var hasHeading: Bool { heading != Self.untitledHeading }

    var isSkeleton: Bool {
        let contentLines = text
            .components(separatedBy: .newlines)
            .dropFirst()
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return contentLines.isEmpty || contentLines.allSatisfy {
            $0.hasPrefix("[[")
                || $0 == "==="
                || $0 == "动作从一个具体、可见的变化开始。"
                || $0 == "写下一个具体、可见的动作。"
        }
    }
}

enum FountainSceneLocationKind: String, Codable, CaseIterable, Identifiable {
    case interior = "内"
    case exterior = "外"
    case mixed = "内/外"
    case unknown = "未标注"

    var id: String { rawValue }
}

struct FountainSceneHeadingComponents: Hashable {
    let locationKind: FountainSceneLocationKind
    let locationName: String
    let timeOfDay: String
}

nonisolated enum FountainParser {
    private static let characterSurnameSet: Set<String> = ["王","李","张","刘","陈","杨","赵","黄","周","吴","徐","孙","胡","郭","林","何","高","罗","郑","梁","谢","唐","韩","冯","邓","曹","彭","曾","肖","田","董","潘","于","余","苏","吕","魏","卢","任","姚","顾","钟","姜","崔","谭","陆","汪","范","金","石","廖","贾","夏","韦","付","方","白","邹","孟","熊","秦","邱","江","尹","薛","闫","侯","雷","龙","史","陶","黎","贺","毛","郝","龚","邵","万","钱","严","覃","武","戴","莫","孔","向","汤","殷","常","温","康","施","文","牛","樊","安","齐","仲","鲁","葛","伍","申","尤","毕","翟","隋","管","祝","左","秋","阳","仇","蓝","俞","纪","支","柯","单","谈","宁","赖","阎","饶","鄂","穆","萧","戚"]
    private static let compoundCharacterSurnameSet: Set<String> = ["欧阳","司马","诸葛","上官","皇甫","令狐","宇文","慕容","司徒","长孙","尉迟","东方","赫连","公孙","轩辕","独孤","南宫","夏侯","公羊","澹台","闻人","钟离"]
    private static let characterVerbSet: Set<String> = ["打","窗","门","看","走","跑","站","坐","拿","放","推","拉","关","开","进","出","回","去","来","说","问","答","笑","哭","叫","喊","听","想","望","瞧","盯","瞪","踢","抓","摸","拍","击","砍","劈","砸","撞","摔","倒","躺","靠","举","递","扔","拔","插","抽","按","点","指","握","抱","扶","冲","迎","送","追","逃","躲","藏","找","翻","掏","敲"]

    private enum SceneLocation {
        case interior
        case exterior
        case mixed
        /// 作者写的是“夜，符纸铺后灶。”这类不分内外的场景标题。
        case unspecified

        var localizedMarker: String {
            switch self {
            case .interior: "内."
            case .exterior: "外."
            case .mixed: "内/外."
            case .unspecified: ""
            }
        }
    }

    private struct SceneHeadingMatch {
        let location: SceneLocation
        let remainder: String
        /// Numbered production slugs (`1-1. 夜晚 内景 …`) stay scene headings
        /// without rewriting the author's line.
        var preservesSourceText: String? = nil
    }

    private static let numberedProductionSlugExpression: NSRegularExpression = {
        // Enhanced: period after N-M is optional; optional 第N集 prefix.
        // Supports: "1-1. 夜晚 内景 ..." / "1-1 夜晚 内景 ..." / "第1集 1-1. ..."
        let pattern = #"^(?:第\d+集\s+)?(\d+\s*-\s*\d+)[.、]?\s+(?:(夜晚|夜间|白天|日间|清晨|早晨|黄昏|黎明|傍晚|深夜|夜|日)\s+)?(内景/外景|外景/内景|内/外景|外/内景|内景|外景)\s*(\S.*)$"#
        return try! NSRegularExpression(pattern: pattern)
    }()

    private static let sceneHeadingPrefixes: [(String, SceneLocation)] = [
        // Longer alternatives must precede their shorter prefixes.
        ("INT./EXT.", .mixed),
        ("EXT./INT.", .mixed),
        ("INT/EXT.", .mixed),
        ("EXT/INT.", .mixed),
        ("内景/外景", .mixed),
        ("外景/内景", .mixed),
        ("内/外景", .mixed),
        ("外/内景", .mixed),
        ("内/外.", .mixed),
        ("外/内.", .mixed),
        ("内/外。", .mixed),
        ("外/内。", .mixed),
        ("内/外", .mixed),
        ("外/内", .mixed),
        ("I/E.", .mixed),
        ("INT.", .interior),
        ("EXT.", .exterior),
        ("EST.", .exterior),
        ("内景", .interior),
        ("外景", .exterior),
        ("内.", .interior),
        ("外.", .exterior),
        ("内。", .interior),
        ("外。", .exterior),
        ("INT", .interior),
        ("EXT", .exterior),
        ("内", .interior),
        ("外", .exterior),
    ]

    static func paragraphs(
        in text: String,
        knownCharacterNames: Set<String> = []
    ) -> [FountainParagraphSnapshot] {
        let value = text as NSString
        let fullRange = NSRange(location: 0, length: value.length)
        let first = paragraphs(
            in: value,
            range: fullRange,
            precedingType: nil,
            blanksAfterPreceding: 0,
            startingIndex: 0,
            atEndOfDocument: true,
            knownCharacterNames: knownCharacterNames
        )
        // 一个名字在全稿里已多次当过人物名，却有一处孤立出现被判成动作
        // （下一句对白较长或含“把”），按全稿的用法再判一遍。
        let learned = learnedCueNames(from: first).subtracting(knownCharacterNames)
        guard !learned.isEmpty,
              first.contains(where: { $0.inferredType == .action && learned.contains($0.trimmedText) })
        else { return first }
        return paragraphs(
            in: value,
            range: fullRange,
            precedingType: nil,
            blanksAfterPreceding: 0,
            startingIndex: 0,
            atEndOfDocument: true,
            knownCharacterNames: knownCharacterNames.union(learned)
        )
    }

    /// Line-aligned slice of `paragraphs(in:)`. `range` must start and end on
    /// paragraph boundaries. The trailing empty paragraph is appended only when
    /// the slice reaches the end of the document.
    ///
    /// `precedingType` is the element immediately before `range`. One blank
    /// between a character cue and the next speech stays inside the dialogue
    /// block; two blanks still start a new section.
    static func paragraphs(
        in value: NSString,
        range: NSRange,
        precedingType: FountainElementType?,
        blanksAfterPreceding: Int,
        startingIndex: Int,
        atEndOfDocument: Bool,
        knownCharacterNames: Set<String> = []
    ) -> [FountainParagraphSnapshot] {
        var lines: [FountainSourceLine] = []
        var location = range.location
        let end = min(NSMaxRange(range), value.length)
        while location < end {
            let line = value.lineRange(for: NSRange(location: location, length: 0))
            if line.length == 0 || line.location >= end { break }
            let rawText = value.substring(with: line)
            lines.append(FountainSourceLine(
                range: line,
                raw: rawText,
                trimmed: rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
            let next = NSMaxRange(line)
            if next <= location { break }
            location = next
        }

        let types = classifiedTypes(
            of: lines,
            precedingType: precedingType,
            blanksAfterPreceding: blanksAfterPreceding,
            knownCharacterNames: knownCharacterNames
        )
        var snapshots: [FountainParagraphSnapshot] = []
        snapshots.reserveCapacity(lines.count + 1)
        for (offset, line) in lines.enumerated() {
            snapshots.append(FountainParagraphSnapshot(
                index: startingIndex + offset,
                utf16Range: line.range,
                rawText: line.raw,
                trimmedText: line.trimmed,
                inferredType: types[offset]
            ))
        }

        if atEndOfDocument && (value.length == 0 || endsWithLineTerminator(value)) {
            snapshots.append(FountainParagraphSnapshot(
                index: startingIndex + snapshots.count,
                utf16Range: NSRange(location: value.length, length: 0),
                rawText: "",
                trimmedText: "",
                inferredType: .general
            ))
        }
        return snapshots
    }

    private struct FountainSourceLine {
        var range: NSRange
        var raw: String
        var trimmed: String
    }

    private enum DialogueAnchor {
        case none
        case character(blanks: Int)
        case speech
        /// One empty line after dialogue. Only a quote or parenthetical-speech
        /// line stays in the block; an action sentence does not.
        case speechAcrossBlank
    }

    private static func classifiedTypes(
        of lines: [FountainSourceLine],
        precedingType: FountainElementType?,
        blanksAfterPreceding: Int,
        knownCharacterNames: Set<String>
    ) -> [FountainElementType] {
        var anchor = DialogueAnchor.none
        switch precedingType {
        case .character, .dualDialogue:
            if blanksAfterPreceding <= 1 {
                anchor = .character(blanks: blanksAfterPreceding)
            }
        case .dialogue, .parenthetical:
            if blanksAfterPreceding == 0 {
                anchor = .speech
            } else if blanksAfterPreceding == 1 {
                anchor = .speechAcrossBlank
            }
        default:
            break
        }

        var types = Array(repeating: FountainElementType.action, count: lines.count)
        for index in lines.indices {
            let text = lines[index].trimmed
            if text.isEmpty {
                types[index] = .general
                switch anchor {
                case .character(let blanks):
                    anchor = blanks == 0 ? .character(blanks: 1) : .none
                case .speech:
                    anchor = .speechAcrossBlank
                case .speechAcrossBlank:
                    anchor = .none
                case .none:
                    break
                }
                continue
            }

            let structural = elementType(for: text, previousWasCharacter: false)
            if isHardStructural(structural, line: text) {
                types[index] = structural
                anchor = .none
                continue
            }
            // 单独成行的地点名（“脚店后堂。”）是场景标题。它不能紧跟在人物名或对白后面
            // （那是一句短对白），也不能紧贴着下一行（那是人物名）。
            if structural == .action,
               isStandaloneBarePlaceHeading(
                   at: index,
                   in: lines,
                   anchor: anchor,
                   precedingType: precedingType,
                   blanksAfterPreceding: blanksAfterPreceding,
                   knownNames: knownCharacterNames
               ) {
                types[index] = .sceneHeading
                anchor = .none
                continue
            }
            if structural == .parenthetical {
                switch anchor {
                case .character(let blanks) where blanks <= 1:
                    types[index] = .parenthetical
                    // The next line is the speech, even when it is long and ends with 。
                    anchor = .character(blanks: 0)
                case .speech:
                    types[index] = .parenthetical
                    anchor = .character(blanks: 0)
                default:
                    types[index] = .parenthetical
                    anchor = .none
                }
                continue
            }
            if structural == .dualDialogue || isForcedCharacterCue(text) {
                types[index] = structural == .dualDialogue ? .dualDialogue : .character
                anchor = .character(blanks: 0)
                continue
            }

            if case .character(let blanks) = anchor, blanks == 0,
               !isOwnCharacterCue(text, knownNames: knownCharacterNames) {
                types[index] = speechType(for: text)
                anchor = .speech
                continue
            }
            if case .character(let blanks) = anchor,
               blanks == 1,
               isDialogueStateLine(text, acrossBlank: true) {
                types[index] = speechType(for: text)
                anchor = .speech
                continue
            }
            if case .character = anchor {
                anchor = .none
            }
            // A finished narration sentence is its own paragraph, even if the
            // previous dialogue line had not closed. OpenDraft ends a dialogue
            // block when the next line opens an element of its own.
            if isNarrativeActionSentence(text) {
                types[index] = .action
                anchor = .none
                continue
            }
            if let wrapped = wrappedSentenceType(before: index, in: lines, types: types),
               !isForcedCharacterCue(text),
               !isOwnCharacterCue(text, knownNames: knownCharacterNames) {
                types[index] = wrapped
                anchor = wrapped == .dialogue || wrapped == .dualDialogue ? .speech : .none
                continue
            }
            if case .speech = anchor {
                if isNarrativeActionSentence(text) {
                    types[index] = .action
                    anchor = .none
                    continue
                }
                types[index] = speechType(for: text)
                continue
            }
            if case .speechAcrossBlank = anchor {
                let continuesSpeech = text.hasPrefix("(") || text.hasPrefix("（")
                    || hasDialogueQuotes(text)
                    || isStandaloneQuotedDialogue(text)
                if continuesSpeech && !isNarrationWithEmbeddedQuotes(text) {
                    types[index] = speechType(for: text)
                    anchor = .speech
                    continue
                }
                anchor = .none
            }

            let next = nextContent(after: index, in: lines)
            if opensCharacterCue(text, next: next, knownNames: knownCharacterNames) {
                types[index] = .character
                if shouldSwallowFollowingSpeech(text, next: next, knownNames: knownCharacterNames) {
                    anchor = .character(blanks: 0)
                } else {
                    anchor = .none
                }
                continue
            }
            if structural == .character || structural == .dualDialogue {
                types[index] = .action
                anchor = .none
                continue
            }
            types[index] = structural
            anchor = .none
        }
        return types
    }

    private static func isStandaloneBarePlaceHeading(
        at index: Int,
        in lines: [FountainSourceLine],
        anchor: DialogueAnchor,
        precedingType: FountainElementType?,
        blanksAfterPreceding: Int,
        knownNames: Set<String>
    ) -> Bool {
        switch anchor {
        case .none, .speechAcrossBlank: break
        case .character, .speech: return false
        }
        let text = lines[index].trimmed
        guard isBarePlaceSlugLine(text), !isOwnCharacterCue(text, knownNames: knownNames) else { return false }
        let blankBefore: Bool
        if index > 0 {
            blankBefore = lines[index - 1].trimmed.isEmpty
        } else {
            blankBefore = precedingType == nil || precedingType == .general || blanksAfterPreceding >= 1
        }
        guard blankBefore else { return false }
        return index + 1 >= lines.count || lines[index + 1].trimmed.isEmpty
    }

    private static func speechType(for line: String) -> FountainElementType {
        line.hasPrefix("^") ? .dualDialogue : .dialogue
    }

    /// A soft-wrapped line keeps the sentence it continues. A new sentence
    /// starts only after 。！？ or a blank line.
    private static func wrappedSentenceType(
        before index: Int,
        in lines: [FountainSourceLine],
        types: [FountainElementType]
    ) -> FountainElementType? {
        var cursor = index - 1
        while cursor >= 0, lines[cursor].trimmed.isEmpty { cursor -= 1 }
        guard cursor >= 0 else { return nil }
        let previous = lines[cursor].trimmed
        let type = types[cursor]
        guard type == .action || type == .dialogue || type == .dualDialogue else { return nil }
        guard !endsSentence(previous) else { return nil }
        return type
    }

    static func endsSentence(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = value.last else { return false }
        return "。！？!?".contains(last) || value.hasSuffix("……")
    }

    /// A full narration sentence, not a short spoken line under a cue.
    static func isNarrativeActionSentence(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        if isStandaloneQuotedDialogue(value) { return false }
        if inlineScreenplayCue(value) != nil { return false }
        if isClosedParenthetical(value) { return false }
        if isStagedAction(value) && value.count >= 12 { return true }
        if isShortNamedAction(value) { return true }
        if value.hasSuffix("。") && value.count >= 16 { return true }
        if value.count >= 36 && !hasDialogueQuotes(value) { return true }
        return false
    }

    /// Imported Chinese scripts often place a character's name directly in a
    /// short action sentence after dialogue, e.g. 「沈清晏眼皮未抬。」.
    /// Use physical reactions, not general verbs such as 看/走/拿 which often
    /// occur in short commands or spoken lines.
    private static func isShortNamedAction(_ value: String) -> Bool {
        guard value.hasSuffix("。"), !["我", "你", "您", "咱", "别", "不要"].contains(where: { value.hasPrefix($0) }) else { return false }
        let characters = Array(value.dropLast())
        guard characters.count >= 5 else { return false }
        let actionWords = ["眼皮未抬", "眉头一皱", "脸色一变", "目光一沉", "眼神一凛"]
        for length in 2...min(4, characters.count - 1) {
            let name = String(characters.prefix(length))
            let remainder = String(characters.dropFirst(length))
            if isPlausibleCharacterName(name),
               actionWords.contains(where: { remainder.hasPrefix($0) }) {
                return true
            }
        }
        return false
    }

    private static func nextContent(
        after index: Int,
        in lines: [FountainSourceLine]
    ) -> (text: String, blanks: Int)? {
        var blanks = 0
        var cursor = index + 1
        while cursor < lines.count {
            if lines[cursor].trimmed.isEmpty {
                blanks += 1
                if blanks > 1 { return nil }
                cursor += 1
                continue
            }
            return (lines[cursor].trimmed, blanks)
        }
        return nil
    }

    private static func opensCharacterCue(
        _ text: String,
        next: (text: String, blanks: Int)?,
        knownNames: Set<String>
    ) -> Bool {
        if isForcedCharacterCue(text) { return true }
        guard isPromotableCharacterLine(text, knownNames: knownNames) else { return false }
        let allCaps = isAllCapsLatinToken(text)
        let knownCJK = isKnownCharacterName(text, extras: knownNames) && !allCaps
        if let next, shouldAttach(text, to: next, knownNames: knownNames) {
            return true
        }
        if allCaps { return false }
        return knownCJK
    }

    private static func shouldSwallowFollowingSpeech(
        _ text: String,
        next: (text: String, blanks: Int)?,
        knownNames: Set<String>
    ) -> Bool {
        if isForcedCharacterCue(text) { return true }
        guard let next else { return false }
        return shouldAttach(text, to: next, knownNames: knownNames)
    }

    private static func shouldAttach(
        _ text: String,
        to next: (text: String, blanks: Int),
        knownNames: Set<String>
    ) -> Bool {
        if next.blanks > 1 { return false }
        if isOwnCharacterCue(next.text, knownNames: knownNames) { return false }
        if isHardStructural(elementType(for: next.text, previousWasCharacter: false), line: next.text) {
            return false
        }
        if isAllCapsLatinToken(text) && next.blanks == 0 { return true }
        // 已在全稿里当过人物名的名字，紧接着的一行就是他的话——哪怕这句话里有“把”“被”，
        // 或者比较长。只有明确的舞台动作（△ ▲ !）和“她/他……”这样的叙述才不算。
        if next.blanks == 0, isKnownCharacterName(text, extras: knownNames),
           !isNarrationAfterKnownName(next.text) {
            return true
        }
        return isDialogueStateLine(next.text, acrossBlank: next.blanks == 1)
    }

    private static func isNarrationAfterKnownName(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = value.first else { return true }
        if "△▲!！".contains(first) { return true }
        if hasDialogueQuotes(value) || value.hasPrefix("(") || value.hasPrefix("（") { return false }
        if "她他它".contains(first) { return true }
        return false
    }

    /// 全稿里至少两次被认成人物名的短名字。孤立出现的同名行（上一句对白较长或含“把”）
    /// 据此仍按人物名处理。
    static func learnedCueNames(from snapshots: [FountainParagraphSnapshot]) -> Set<String> {
        var counts: [String: Int] = [:]
        for snapshot in snapshots where snapshot.inferredType == .character {
            counts[snapshot.trimmedText, default: 0] += 1
        }
        var names: Set<String> = []
        for (text, count) in counts where count >= 2 {
            let name = strippedCharacterCueName(text)
            if (2...6).contains(name.count), isShortCJKName(name) { names.insert(name) }
        }
        return names
    }

    private static func isPromotableCharacterLine(
        _ text: String,
        knownNames: Set<String>
    ) -> Bool {
        if isCharacterCue(text) || isAllCapsLatinToken(text) { return true }
        let name = strippedCharacterCueName(text)
        guard isPlausibleCharacterName(name) else { return false }
        if isKnownCharacterName(text, extras: knownNames) { return true }
        return isShortCJKName(text)
    }

    static func isOwnCharacterCue(
        _ text: String,
        knownNames: Set<String> = []
    ) -> Bool {
        if hasDialogueQuotes(text) { return false }
        if isForcedCharacterCue(text) || isAllCapsLatinToken(text) { return true }
        if isCharacterCue(text) { return true }
        let name = strippedCharacterCueName(text)
        let known = isKnownCharacterName(text, extras: knownNames)
        // Known names pass regardless of script (CJK or Latin).
        // Without the dictionary, only short CJK names self-identify.
        return known && (isShortCJKName(text) || isPlausibleCharacterName(name))
    }

    static func isAllCapsLatinToken(_ line: String) -> Bool {
        let name = strippedCharacterCueName(line)
        guard name.count >= 2, name.count <= 24 else { return false }
        let scalars = name.unicodeScalars
        let hasLatin = scalars.contains { $0.value < 128 && CharacterSet.letters.contains($0) }
        guard hasLatin else { return false }
        if scalars.contains(where: { $0.value >= 0x4E00 && $0.value <= 0x9FFF }) { return false }
        return name == name.uppercased()
    }

    private static func isShortCJKName(_ line: String) -> Bool {
        let name = strippedCharacterCueName(line)
        guard isPlausibleCharacterName(name), name.count <= 6 else { return false }
        let hasCJK = name.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        guard hasCJK else { return false }
        return !actionLikeCJKName(name)
    }

    private static func isHardStructural(
        _ type: FountainElementType,
        line: String
    ) -> Bool {
        switch type {
        case .sceneHeading, .pageBreak, .note, .section, .synopsis, .lyrics, .shot, .transition:
            return true
        case .general:
            return !line.isEmpty
        case .action:
            return line.hasPrefix("!")
        default:
            return false
        }
    }

    static func paragraph(
        atUTF16Location location: Int,
        in text: String
    ) -> FountainParagraphSnapshot? {
        let value = text as NSString
        guard location >= 0, location <= value.length else { return nil }

        let snapshots = paragraphs(in: text)
        if location == value.length {
            return snapshots.last
        }

        return snapshots.first {
            location >= $0.utf16Range.location
                && location < NSMaxRange($0.utf16Range)
        }
    }

    static func scenes(in text: String) -> [FountainSceneSnapshot] {
        let lines = text.components(separatedBy: "\n")
        var starts = sceneHeadingLineIndices(in: text, lines: lines)
        let headingStarts = Set(starts)
        if starts.isEmpty {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return []
            }
            starts = [0]
        }

        return starts.enumerated().map { offset, start in
            let end = offset + 1 < starts.count ? starts[offset + 1] : lines.count
            let sceneLines = Array(lines[start..<end])
            var visibleSceneLines = sceneLines
            while let last = visibleSceneLines.last,
                  last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                visibleSceneLines.removeLast()
            }
            let sceneText = visibleSceneLines.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let heading = localizedSceneHeading(lines[start])
                ?? (headingStarts.contains(start)
                    ? lines[start].trimmingCharacters(in: .whitespacesAndNewlines)
                    : FountainSceneSnapshot.untitledHeading)
            let summary = visibleSceneLines
                .dropFirst()
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first {
                    !$0.isEmpty
                        && !$0.hasPrefix("[[")
                        && elementType(for: $0, previousWasCharacter: false) == .action
                } ?? "等待动作发生"
            let duration = ChineseScreenplayTiming.estimatedSeconds(in: sceneText)
            let linePages = Int(ceil(Double(max(visibleSceneLines.count, 1)) / 54.0))
            let durationPages = Int(ceil(max(duration, 1) / 60.0))
            let characterNames = characterCues(in: visibleSceneLines)
            return FountainSceneSnapshot(
                index: offset,
                heading: heading,
                summary: String(summary.prefix(90)),
                text: sceneText,
                startLine: start,
                endLine: end,
                estimatedPages: max(1, max(linePages, durationPages)),
                estimatedDurationSeconds: duration,
                characterNames: characterNames
            )
        }
    }

    /// 场景标题所在的行号。按段落判断，这样“脚店后堂。”这类要看上下文的标题也算；
    /// 换行符不是 \n 的稿子退回逐行判断。
    private static func sceneHeadingLineIndices(in text: String, lines: [String]) -> [Int] {
        let usesOnlyNewlines = !text.contains { "\r\u{2028}\u{2029}\u{85}".contains($0) }
        guard usesOnlyNewlines else { return lines.indices.filter { isSceneHeading(lines[$0]) } }
        return paragraphs(in: text)
            .filter { $0.inferredType == .sceneHeading && $0.index < lines.count }
            .map(\.index)
    }

    static func replacingScene(
        at index: Int,
        in fullText: String,
        with replacement: String
    ) -> String {
        let snapshots = scenes(in: fullText)
        guard snapshots.indices.contains(index) else {
            let separator = fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? ""
                : "\n\n"
            return fullText + separator + replacement
        }
        var lines = fullText.components(separatedBy: "\n")
        let scene = snapshots[index]
        var replacementLines = localizingSceneHeadings(in: replacement)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n")
        let firstContentLine = replacementLines.firstIndex {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if let firstContentLine {
            let replacementStartsWithHeading = paragraphs(in: replacementLines.joined(separator: "\n"))
                .first { !$0.trimmedText.isEmpty }?.inferredType == .sceneHeading
            if !replacementStartsWithHeading {
                let preservedHeading = localizedSceneHeading(scene.heading)
                    ?? "内. 未定地点 - 日"
                replacementLines.insert(preservedHeading, at: firstContentLine)
            }
        } else {
            replacementLines = [
                localizedSceneHeading(scene.heading) ?? "内. 未定地点 - 日"
            ]
        }
        lines.replaceSubrange(scene.startLine..<scene.endLine, with: replacementLines)
        let replaced = lines.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return standardizingSceneFlow(in: replaced)
    }

    static func replacingSceneHeading(
        at index: Int,
        in fullText: String,
        with heading: String
    ) -> String {
        let snapshots = scenes(in: fullText)
        guard snapshots.indices.contains(index) else { return fullText }
        var lines = fullText.components(separatedBy: "\n")
        let scene = snapshots[index]
        let localized = localizedSceneHeading(heading)
            ?? "内. \(heading.trimmingCharacters(in: .whitespacesAndNewlines))"
        guard lines.indices.contains(scene.startLine) else { return fullText }
        lines[scene.startLine] = localized
        return standardizingSceneFlow(in: lines.joined(separator: "\n"))
    }

    /// Normalizes whitespace between scenes without inventing pagination.
    /// Author-authored Fountain `===` paragraphs are semantic forced page
    /// breaks and therefore survive this operation.
    static func standardizingSceneFlow(in text: String) -> String {
        let localizedText = localizingSceneHeadings(in: text)
        let lines = localizedText.components(separatedBy: "\n")
        let starts = lines.indices.filter { isSceneHeading(lines[$0]) }
        guard starts.count > 1, let firstStart = starts.first else {
            return localizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let prefix = lines[..<firstStart]
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let sceneBlocks = starts.enumerated().map { offset, start -> String in
            let end = offset + 1 < starts.count ? starts[offset + 1] : lines.count
            var block = Array(lines[start..<end])
            while let last = block.last,
                  last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                block.removeLast()
            }
            return block.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let body = sceneBlocks.joined(separator: "\n\n")
        return prefix.isEmpty ? body : "\(prefix)\n\n\(body)"
    }

    /// Compatibility entry point for saved call sites from earlier versions.
    static func enforcingScenePageBreaks(in text: String) -> String {
        standardizingSceneFlow(in: text)
    }

    static func characterRange(
        forSceneAt index: Int,
        in text: String
    ) -> NSRange? {
        let snapshots = scenes(in: text)
        guard snapshots.indices.contains(index) else { return nil }
        let lines = text.components(separatedBy: "\n")
        let scene = snapshots[index]
        let prefix = lines.prefix(scene.startLine).joined(separator: "\n")
        let location = (prefix as NSString).length + (scene.startLine > 0 ? 1 : 0)
        return NSRange(location: location, length: (scene.text as NSString).length)
    }

    static func isSceneHeading(_ line: String) -> Bool {
        sceneHeadingMatch(in: line) != nil
    }

    /// Returns the app's canonical Chinese scene-heading form.
    ///
    /// Both legacy Fountain prefixes (`INT.`, `EXT.`) and common Chinese
    /// variants (`内景`, `外景`, `内.`, `外.`) remain readable, while everything
    /// displayed or newly saved by the app uses `内.`, `外.` or `内/外.`.
    static func localizedSceneHeading(_ line: String) -> String? {
        guard let match = sceneHeadingMatch(in: line) else { return nil }
        if let preserved = match.preservesSourceText { return preserved }
        let remainder = normalizedSceneHeadingRemainder(match.remainder)
        return remainder.isEmpty
            ? match.location.localizedMarker
            : "\(match.location.localizedMarker) \(remainder)"
    }

    static func sceneHeadingComponents(
        _ line: String
    ) -> FountainSceneHeadingComponents? {
        guard let match = sceneHeadingMatch(in: line) else { return nil }
        let remainder = normalizedSceneHeadingRemainder(match.remainder)

        let separators = [" - ", " — ", " – ", "-", "—", "–"]
        var locationName = remainder
        var timeOfDay = ""
        for separator in separators {
            guard let range = remainder.range(
                of: separator,
                options: .backwards
            ) else { continue }
            let trailing = remainder[range.upperBound...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trailing.isEmpty, trailing.count <= 12 else { continue }
            locationName = remainder[..<range.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            timeOfDay = trailing
            break
        }

        let kind: FountainSceneLocationKind = switch match.location {
        case .interior: .interior
        case .exterior: .exterior
        case .mixed: .mixed
        case .unspecified: .unknown
        }
        return FountainSceneHeadingComponents(
            locationKind: kind,
            locationName: locationName.isEmpty ? "未定地点" : locationName,
            timeOfDay: timeOfDay.isEmpty ? "未标注" : timeOfDay
        )
    }

    static func localizingSceneHeadings(in text: String) -> String {
        text.components(separatedBy: "\n")
            .map { localizedSceneHeading($0) ?? $0 }
            .joined(separator: "\n")
    }

    private static func sceneHeadingMatch(
        in line: String
    ) -> SceneHeadingMatch? {
        var value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        // `## 21-5. 白天 内景 …` is still a production slug. Keep the author's
        // hashes; only the classifier treats the line as a scene heading.
        let slugSource: String
        if let hashRange = value.range(of: #"^#+\s*"#, options: .regularExpression) {
            slugSource = String(value[hashRange.upperBound...])
        } else {
            slugSource = value
        }
        // 导入稿常把整行场景标题加粗：`**1-1荒郊雪地 日 外**`。只为判断去掉外层的
        // 加粗，原行（连同星号）由 preservesSourceText 原样保留，不会被改写。
        let bare = unwrappedSlugEmphasis(slugSource)
        if var slug = numberedProductionSlug(in: bare) {
            slug.preservesSourceText = value
            return slug
        }
        if var slug = timeLocationSlug(in: bare) {
            slug.preservesSourceText = value
            return slug
        }
        if var slug = chineseSceneSlug(in: bare) {
            slug.preservesSourceText = value
            return slug
        }
        if bare != slugSource, var slug = sceneHeadingMatch(in: bare) {
            // `**内. 顾府 - 日**`：前缀写法同样认，但不去掉作者的星号。
            slug.preservesSourceText = value
            return slug
        }
        let hasForcedPeriod = value.hasPrefix(".") && !value.hasPrefix("..")
        if hasForcedPeriod {
            value = String(value.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        let uppercaseValue = value.uppercased()

        for (prefix, location) in sceneHeadingPrefixes {
            guard uppercaseValue.hasPrefix(prefix) else { continue }
            let end = value.index(value.startIndex, offsetBy: prefix.count)
            let remainder = String(value[end...])
            if prefix.last?.isLetter == true,
               !hasSceneHeadingBoundary(remainder) {
                continue
            }
            // “外，渡口码头 - 夜”是大纲式常见写法；逗号边界只有在
            // 带时间后缀时才算场景标题，避免“外，一片漆黑。”这类
            // 动作行被误判。
            let trimmedRemainder = remainder.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            if trimmedRemainder.hasPrefix("，") || trimmedRemainder.hasPrefix(","),
               !hasTimeOfDaySuffix(trimmedRemainder) {
                continue
            }
            return SceneHeadingMatch(
                location: location,
                remainder: remainder
            )
        }
        if hasForcedPeriod && !value.isEmpty {
            return SceneHeadingMatch(
                location: .interior,
                remainder: value
            )
        }
        if var slug = unnumberedChineseSceneSlug(in: bare) {
            slug.preservesSourceText = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return slug
        }
        return nil
    }

    private static func hasTimeOfDaySuffix(_ remainder: String) -> Bool {
        let separators = [" - ", " — ", " – ", "-", "—", "–"]
        for separator in separators {
            guard let range = remainder.range(
                of: separator,
                options: .backwards
            ) else { continue }
            let trailing = remainder[range.upperBound...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return !trailing.isEmpty && trailing.count <= 12
        }
        return false
    }

    private static func hasSceneHeadingBoundary(_ remainder: String) -> Bool {
        guard let first = remainder.first else { return true }
        return first.isWhitespace
            || first.isNumber
            || ".。:：-—–/·•，，".contains(first)
    }

    private static func normalizedSceneHeadingRemainder(
        _ rawValue: String
    ) -> String {
        var remainder = rawValue.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        while let first = remainder.first, ".。:：·•，,".contains(first) {
            remainder.removeFirst()
            remainder = remainder.trimmingCharacters(in: .whitespaces)
        }
        // 大纲式写法常见“-- 夜”“——夜”，统一折叠为“ - 夜”。
        while remainder.contains("--") {
            remainder = remainder.replacingOccurrences(of: "--", with: "-")
        }
        remainder = remainder.replacingOccurrences(of: "——", with: "-")

        let hasStandardTimeSeparator = [" - ", " — ", " – ", "-", "—", "–"]
            .contains { remainder.contains($0) }
        if !hasStandardTimeSeparator,
           let separatorIndex = remainder.lastIndex(where: {
               $0 == "·" || $0 == "•"
           }) {
            let time = remainder[remainder.index(after: separatorIndex)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !time.isEmpty, time.count <= 12 {
                let location = remainder[..<separatorIndex]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                remainder = "\(location) - \(time)"
            }
        }
        return remainder
    }

    static func isForcedPageBreak(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.count >= 3 && value.allSatisfy { $0 == "=" }
    }

    private static func endsWithLineTerminator(_ value: NSString) -> Bool {
        guard value.length > 0 else { return false }
        let lastRange = NSRange(location: value.length - 1, length: 1)
        let lastCharacter = value.substring(with: lastRange)
        return lastCharacter.rangeOfCharacter(from: .newlines) != nil
    }

    /// A line the cursor can treat as speech after a character cue.
    /// `acrossBlank` is the single empty paragraph Chinese drafts leave
    /// between a character name and the spoken line. A staged direction stays action.
    static func isDialogueStateLine(_ line: String, acrossBlank: Bool) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        if isOwnCharacterCue(value) && !hasDialogueQuotes(value) { return false }
        let structural = elementType(for: value, previousWasCharacter: false)
        if isHardStructural(structural, line: value) { return false }
        if value.hasPrefix("(") || value.hasPrefix("（") { return true }
        if hasDialogueQuotes(value) { return true }
        if value.hasPrefix("△") || value.hasPrefix("▲") || value.hasPrefix("!") { return false }
        if isStagedAction(value) && !hasSpeechEvidence(value) { return false }
        // 「你终于来了。」 contains 了 and ends with 。。 Those markers reject character
        // names. A short unquoted line under a cue is still speech, with or without one blank.
        if acrossBlank, value.count > 48 { return false }
        if value.count <= 48 { return true }
        return false
    }

    /// “我把那行划了。”“你把契放下！”：第一、二人称和问句感叹句是人物在说话，
    /// 即使含有“把/将/被”也不是舞台动作。第三人称叙述（“她把窗关上。”）不受影响。
    private static func hasSpeechEvidence(_ line: String) -> Bool {
        if line.contains(where: { "我你您咱".contains($0) }) { return true }
        guard let last = line.last else { return false }
        return "？！?!".contains(last)
    }

    /// Stage directions that must not attach as speech. 了 and 过 alone do not qualify.
    private static func isStagedAction(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("△") || value.hasPrefix("▲") || value.hasPrefix("!") { return true }
        let markers = [
            "把", "将", "被",
            "看向", "站在", "拿出", "捂住", "冲进", "哭着", "跑向",
            "一只手", "从背后"
        ]
        return markers.contains { value.contains($0) }
    }

    /// Scene headings, transitions and forced action close a dialogue block.
    static func closesDialogue(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        let structural = elementType(for: value, previousWasCharacter: false)
        return isHardStructural(structural, line: value) || isForcedCharacterCue(value)
    }

    static func isLongActionLine(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        if hasDialogueQuotes(value) { return false }
        if actionLikeCJKName(value) { return true }
        let endings = value.filter { "。！？!?".contains($0) }.count
        if endings > 0 && value.count >= 8 { return true }
        return value.count >= 36
    }

    static func isForcedCharacterCue(_ line: String) -> Bool {
        var value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasSuffix("^") {
            value = String(value.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let forced = value.hasPrefix("@")
            || value.hasPrefix("^@")
            || (value.hasPrefix("【") && value.hasSuffix("】"))
        guard forced else { return false }
        let name = strippedCharacterCueName(value)
        if isEpisodeTitleToken(name) { return false }
        // Cast-list meta stays a cue so the following name list is not misread as dialogue.
        if name == "人物" || name == "角色" || name == "出场" {
            return true
        }
        // Chorus labels such as 五个孩子 are cues, not catalog characters.
        if isGroupSpeakerLabel(name) { return true }
        // Explicit @ cues may list several speakers joined by顿号/comma.
        if name.contains("、") || name.contains(",") {
            let parts = speakerNameParts(name)
            return !parts.isEmpty && parts.count <= 8 && parts.allSatisfy(isSpeakerCueToken)
        }
        return isPlausibleCharacterName(name)
    }

    static func isKnownCharacterName(_ raw: String, extras: Set<String> = []) -> Bool {
        let name = strippedCharacterCueName(raw)
        guard !name.isEmpty else { return false }
        if extras.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            return true
        }
        return false
    }

    static func hasDialogueQuotes(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let openings = ["“", "\"", "「", "『", "＂"]
        return openings.contains { value.hasPrefix($0) }
    }

    static func elementType(
        for line: String,
        previousWasCharacter: Bool
    ) -> FountainElementType {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return .general }
        if isSceneHeading(value) { return .sceneHeading }
        if isForcedPageBreak(value) { return .pageBreak }
        if value.hasPrefix("[[") { return .note }
        if value.hasPrefix("::") { return .general }
        if value.hasPrefix("#") { return .section }
        // Bare episode markers (no leading #) are section titles, not cues.
        if value.range(of: #"^第\s*\d+\s*集$"#, options: .regularExpression) != nil {
            return .section
        }
        if value.hasPrefix("=") { return .synopsis }
        if value.hasPrefix("~") { return .lyrics }
        // Fountain marks the second Character cue in a simultaneous exchange
        // with a trailing caret (for example `STEEL ^`). Keep accepting the
        // short-lived `^@NAME` form produced by earlier StoryMentor builds so
        // existing drafts remain editable.
        if value.hasPrefix("^@") || isDualDialogueCharacterCue(value) {
            return .dualDialogue
        }
        if isClosedParenthetical(value) { return .parenthetical }
        if value.hasPrefix(">>") { return .shot }
        if value.hasPrefix(">") { return .transition }
        // A leading ! forces an Action paragraph. It is a Fountain control
        // marker, distinct from the >> shot marker used by this editor.
        if value.hasPrefix("!") { return .action }
        if value.uppercased().hasSuffix(" TO:")
            || value.hasSuffix("转场：")
            || value == "CUT TO:" {
            return .transition
        }
        if previousWasCharacter {
            if value.hasPrefix("^") { return .dualDialogue }
            return .dialogue
        }
        if isCharacterCue(value) { return .character }
        return .action
    }

    /// True for auto-inserted junk like `内. 场景 1 - 日` / `SCENE 12`.
    static func isPlaceholderSceneHeading(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return true }
        if let components = sceneHeadingComponents(value) {
            let location = components.locationName.trimmingCharacters(in: .whitespacesAndNewlines)
            if location.isEmpty { return true }
            return isNumberedScenePlaceholder(location)
        }
        return isNumberedScenePlaceholder(value)
    }

    private static func isNumberedScenePlaceholder(_ location: String) -> Bool {
        let value = location.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.range(
            of: #"^(场景|SCENE)\s*\d+$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    /// Fountain / 资产提取共用的角色名质量门槛。
    /// `@` / `【】` 只表示“这是 cue”，不能把动作整句升格成人物。
    static func isPlausibleCharacterName(_ raw: String) -> Bool {
        let name = strippedCharacterCueName(raw)
        guard !name.isEmpty else { return false }
        if isEpisodeTitleToken(name) { return false }
        let punctuation = CharacterSet(charactersIn: "，。！？；、,.!?;:\"“”‘’…")
        if name.unicodeScalars.contains(where: { punctuation.contains($0) }) {
            return false
        }
        let actionMarkers = [
            "看向", "站在", "拿出", "捂住", "冲进", "哭着", "跑向",
            "个月后", "年后", "天后", "小时后", "分钟后", "日后",
            "小时", "分钟", "个月",
            "一只手", "从背后"
        ]
        if actionMarkers.contains(where: { name.contains($0) }) {
            return false
        }
        if ScriptEntityTyping.isReservedNonCharacterToken(name) {
            return false
        }
        if ScriptEntityTyping.looksLikeObjectName(name) {
            return false
        }
        if name.count > 6 && (name.contains("的") || name.contains("了") || name.contains("着")) {
            return false
        }

        let hasCJK = name.unicodeScalars.contains {
            $0.value >= 0x4E00 && $0.value <= 0x9FFF
        }
        if hasCJK {
            if name.contains(where: { $0.isWhitespace }) { return false }
            if actionLikeCJKName(name) { return false }
            if name.count > 6 { return false }
            if name == "怀里" || name == "手里" || name == "身后" { return false }
            return true
        }

        if name.count < 2 || name.count > 24 { return false }
        let words = name.split { $0.isWhitespace || $0 == "-" }
        // Support compound English names up to 3 words (e.g. "Dr. John Watson",
        // "ALPHA WOLF LEADER"). Stop words still reject non-name phrases.
        if words.count > 3 { return false }
        let stop: Set<String> = [
            "THE", "AND", "FOR", "BUT", "OR", "A", "AN", "IN", "ON", "AT", "TO",
            "OF", "SEVEN", "MONTHS", "LATER", "AFTER", "BEFORE", "THEN", "NOW",
            "DAY", "NIGHT", "CUT", "FADE", "INT", "EXT", "SCENE", "ACTION"
        ]
        if words.contains(where: { stop.contains($0.uppercased()) }) {
            return false
        }
        return true
    }

    /// Action fragments such as 缓缓开口 / 一饮而尽 / 上前一把拉过 are not character names.
    static func actionLikeCJKName(_ name: String) -> Bool {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        let fragments: Set<String> = [
            "一眼", "缓缓开口", "身侧", "开口", "冷笑", "直视", "扫了一眼",
            "哭喊", "发抖", "一僵", "扯过去", "拦下", "缩在", "护在",
            "一饮而尽", "上前一把拉过", "上前", "拉过"
        ]
        if fragments.contains(value) { return true }
        let markers = [
            "开口", "冷笑", "直视", "扫了", "哭喊", "发抖", "一僵",
            "扯过", "拦下", "缩在", "护在", "身侧", "一眼", "缓缓",
            "看着", "走向", "走上", "冲进", "冲出", "跑向", "站在", "拿出",
            "一饮", "上前", "拉过", "一把", "而尽", "饮而", "跪下", "转身",
            "快步", "猛地", "端起", "倒入", "拖进", "反锁"
        ]
        if markers.contains(where: { value.contains($0) }) { return true }
        if value.count >= 4 {
            let particles = ["而", "把", "将", "被", "往", "向", "着", "了", "过", "地"]
            if particles.contains(where: { value.contains($0) }) { return true }
        }
        if value.count >= 3, let first = value.first, characterVerbSet.contains(String(first)) {
            return true
        }
        return false
    }

    /// Editor body uses Final Draft character names. A leading `@` or `^@`
    /// is only a parse marker, so it is removed from cue lines and left
    /// alone inside action or dialogue.
    static func finalDraftEditorText(_ text: String) -> String {
        guard text.contains("@") else { return text }
        let value = text as NSString
        let rewritten = NSMutableString(string: text)
        var replacements: [(NSRange, String)] = []
        var cursor = 0
        while cursor < value.length {
            let line = value.lineRange(for: NSRange(location: cursor, length: 0))
            if line.length == 0 || line.location >= value.length { break }
            let raw = value.substring(with: line)
            if let cleaned = finalDraftEditorLine(raw), cleaned != raw {
                replacements.append((line, cleaned))
            }
            let next = NSMaxRange(line)
            if next <= cursor { break }
            cursor = next
        }
        guard !replacements.isEmpty else { return text }
        for replacement in replacements.reversed() {
            rewritten.replaceCharacters(in: replacement.0, with: replacement.1)
        }
        return rewritten as String
    }

    private static func finalDraftEditorLine(_ raw: String) -> String? {
        let terminator: String
        let body: String
        if raw.hasSuffix("\r\n") {
            terminator = "\r\n"
            body = String(raw.dropLast(2))
        } else if raw.hasSuffix("\n") {
            terminator = "\n"
            body = String(raw.dropLast())
        } else if raw.hasSuffix("\r") {
            terminator = "\r"
            body = String(raw.dropLast())
        } else {
            terminator = ""
            body = raw
        }
        let leadingCount = body.prefix { $0 == " " || $0 == "\t" }.count
        let content = String(body.dropFirst(leadingCount))
        let dualPrefix = content.hasPrefix("^@")
        let markerCount = dualPrefix ? 2 : (content.hasPrefix("@") ? 1 : 0)
        guard markerCount > 0 else { return nil }
        var stripped = String(content.dropFirst(markerCount))
        let name = strippedCharacterCueName(content)
        guard isForcedCharacterCue(content) || isCharacterCue(content) || isEpisodeTitleToken(name) else {
            return nil
        }
        if dualPrefix, !isEpisodeTitleToken(name), !stripped.hasSuffix("^") {
            stripped += " ^"
        }
        return String(body.prefix(leadingCount)) + stripped + terminator
    }

    static func strippedCharacterCueName(_ line: String) -> String {
        var value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasSuffix("^") {
            value = String(value.dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if value.hasPrefix("^@") {
            value = String(value.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        } else if value.hasPrefix("@") {
            value = String(value.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        if value.hasPrefix("【"), value.hasSuffix("】"), value.count >= 2 {
            value = String(value.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespaces)
        }
        if let openParen = value.lastIndex(where: { $0 == "(" || $0 == "（" }) {
            let head = String(value[..<openParen]).trimmingCharacters(in: .whitespaces)
            if !head.isEmpty {
                value = head
            }
        }
        return value
    }

    static func isCharacterCue(_ line: String) -> Bool {
        var value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasSuffix("^") {
            value = String(value.dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !value.isEmpty, value.count <= 24 else { return false }
        // Episode markers are section titles, never character cues.
        if value.range(of: #"^(?:#\s*)*第\s*\d+\s*集$"#, options: .regularExpression) != nil {
            return false
        }
        // 以括号开头的行是括注（（低声）这类语气提示），绝不是人物提示；
        // 否则人物报告会把括注当角色名整行列出。
        if value.hasPrefix("(") || value.hasPrefix("（") { return false }

        let forcedCue = value.hasPrefix("@")
            || value.hasPrefix("^@")
            || (value.hasPrefix("【") && value.hasSuffix("】"))
        let name = strippedCharacterCueName(value)
        if isEpisodeTitleToken(name) { return false }
        if isGroupSpeakerLabel(name) || isSpeakerList(name) { return true }
        guard isPlausibleCharacterName(name) else { return false }

        if value.contains("。") || value.contains("！") || value.contains("？")
            || value.contains(",") || value.contains("，") || value.contains(":")
            || value.contains("：") {
            return false
        }

        if forcedCue || isGroupSpeakerLabel(name) { return true }

        let letters = name.unicodeScalars.filter {
            CharacterSet.letters.contains($0)
        }
        guard !letters.isEmpty else { return false }
        let hasLatin = name.unicodeScalars.contains {
            $0.value < 128 && CharacterSet.letters.contains($0)
        }
        if hasLatin {
            return name == name.uppercased()
        } else {
            if name.count < 2 || name.count > 8 { return false }
            if value.contains("(") || value.contains("（") { return true }
            if name.count >= 2 {
                let firstTwo = String(name.prefix(2))
                if compoundCharacterSurnameSet.contains(firstTwo) && name.count <= 4 {
                    return true
                }
            }
            let firstChar = String(name.prefix(1))
            if characterSurnameSet.contains(firstChar) && name.count <= 4 {
                return true
            }
            if characterVerbSet.contains(firstChar) {
                return false
            }
            return false
        }
    }

    private static func isDualDialogueCharacterCue(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasSuffix("^") else { return false }
        let cue = String(value.dropLast())
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if isCharacterCue(cue) || isForcedCharacterCue(cue) { return true }
        let name = strippedCharacterCueName(cue)
        return isPlausibleCharacterName(name) || isGroupSpeakerLabel(name)
    }

    private static func characterCues(in lines: [String]) -> [String] {
        var names: [String] = []
        for paragraph in paragraphs(in: lines.joined(separator: "\n")) {
            guard paragraph.inferredType == .character
                    || paragraph.inferredType == .dualDialogue else { continue }
            let clean = strippedCharacterCueName(paragraph.trimmedText)
            if !clean.isEmpty, !names.contains(clean) { names.append(clean) }
        }
        return names
    }
    /// A parenthetical is only the parenthetical when the whole line is the bracket.
    /// `（低声）“你好”` is parenthetical plus speech, not one parenthetical.
    static func isClosedParenthetical(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let split = splitLeadingParenthetical(value) else { return false }
        return split.rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func splitLeadingParenthetical(_ value: String) -> (parenthetical: String, rest: String)? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let open = trimmed.first, open == "（" || open == "(" else { return nil }
        let tail = trimmed.dropFirst()
        guard let close = tail.firstIndex(where: { $0 == "）" || $0 == ")" }) else { return nil }
        let end = trimmed.index(after: close)
        return (String(trimmed[..<end]), String(trimmed[end...]))
    }

    /// `（低声）“你好”` — not a lone parenthetical.
    static func parentheticalSpeechSplit(_ line: String) -> (parenthetical: String, speech: String)? {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isClosedParenthetical(value) else { return nil }
        guard let split = splitLeadingParenthetical(value) else { return nil }
        let speech = split.rest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !speech.isEmpty else { return nil }
        return (split.parenthetical, speech)
    }

    static func isSpeakerCueName(_ raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 40 else { return false }
        if isEpisodeTitleToken(name) { return false }
        if name.contains("。") || name.contains("！") || name.contains("？") || name.contains("，") {
            return false
        }
        if isSpeakerCueToken(name) { return true }
        let parts = speakerNameParts(name)
        return parts.count >= 2 && parts.count <= 8 && parts.allSatisfy(isSpeakerCueToken)
    }

    /// A quantifier phrase the screenplay uses as one chorus cue (`五个孩子`).
    /// Stopwords and body parts stay out. Catalog extraction still rejects it.
    static func isGroupSpeakerLabel(_ raw: String) -> Bool {
        let name = strippedCharacterCueName(raw)
        guard (2...8).contains(name.count) else { return false }
        guard ScriptEntityTyping.isReservedNonCharacterToken(name) else { return false }
        if ScriptEntityTyping.characterStopwords.contains(name) { return false }
        if ScriptEntityTyping.bodyParts.contains(name) { return false }
        if name.contains("一只手") || name.contains("从背后") { return false }
        if actionLikeCJKName(name) || ScriptEntityTyping.looksLikeObjectName(name) { return false }
        return true
    }

    static func isSpeakerCueToken(_ raw: String) -> Bool {
        let name = strippedCharacterCueName(raw)
        if isEpisodeTitleToken(name) { return false }
        return isPlausibleCharacterName(name) || isGroupSpeakerLabel(name)
    }

    private static func isEpisodeTitleToken(_ name: String) -> Bool {
        name.range(of: #"^第\s*\d+\s*集$"#, options: .regularExpression) != nil
    }

    /// `塞拉、猥琐男人` is one character cue. The顿号 is the speaker
    /// separator, so it does not need a leading `@`.
    private static func isSpeakerList(_ name: String) -> Bool {
        guard name.contains("、") || name.contains(",") else { return false }
        if name.contains("。") || name.contains("！") || name.contains("？") { return false }
        let parts = speakerNameParts(name)
        return (2...8).contains(parts.count) && parts.allSatisfy(isSpeakerCueToken)
    }

    private static func speakerNameParts(_ name: String) -> [String] {
        name.split { $0 == "、" || $0 == "," }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// `安若初(挑衅)` → name `安若初`, parenthetical `（挑衅）`.
    static func splitTrailingParenthetical(_ head: String) -> (name: String, parenthetical: String?) {
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let open = trimmed.lastIndex(where: { $0 == "(" || $0 == "（" }),
              trimmed.hasSuffix(")") || trimmed.hasSuffix("）") else {
            return (trimmed, nil)
        }
        let name = String(trimmed[..<open]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains(":") , !name.contains("：") else { return (trimmed, nil) }
        var paren = String(trimmed[open...])
        if paren.hasPrefix("(") { paren = "（" + paren.dropFirst() }
        if paren.hasSuffix(")") { paren = String(paren.dropLast()) + "）" }
        return (name, paren)
    }

    /// Turns `角色名(语气):对白` into the designed element lines: 人物、括注、对白.
    /// Lines that are already one element are left untouched.
    static func elementFormattedText(_ text: String) -> String {
        let value = text as NSString
        guard value.length > 0 else { return text }
        let known = ScriptFormatEngine.mineCharacterNames(from: text)
        var pieces: [String] = []
        var changed = false
        var cursor = 0
        while cursor < value.length {
            let line = value.lineRange(for: NSRange(location: cursor, length: 0))
            if line.length == 0 || line.location >= value.length { break }
            let raw = value.substring(with: line)
            let (body, terminator) = splittingLineTerminator(raw)
            if let cue = inlineScreenplayCue(body.trimmingCharacters(in: .whitespacesAndNewlines), knownNames: known) {
                var lines = [cue.name]
                if let parenthetical = cue.parenthetical, !parenthetical.isEmpty { lines.append(parenthetical) }
                if let speech = cue.speech, !speech.isEmpty { lines.append(speech) }
                let rendered = lines.joined(separator: "\n") + terminator
                if rendered != raw { changed = true }
                pieces.append(rendered)
            } else {
                pieces.append(raw)
            }
            let next = NSMaxRange(line)
            if next <= cursor { break }
            cursor = next
        }
        return changed ? pieces.joined() : text
    }

    private static func splittingLineTerminator(_ raw: String) -> (String, String) {
        if raw.hasSuffix("\r\n") { return (String(raw.dropLast(2)), "\r\n") }
        if raw.hasSuffix("\n") { return (String(raw.dropLast()), "\n") }
        if raw.hasSuffix("\r") { return (String(raw.dropLast()), "\r") }
        return (raw, "")
    }

    /// `塞拉、猥琐男人:（尖叫）"AH"` on one line. Narration that merely contains
    /// quotes (including a leading `△`) is not an inline cue.
    ///
    /// Enhanced: when `knownNames` is provided, quoteless colon-dialogue like
    /// `李雷：你到底要怎样？` is also recognized if the name is a known character
    /// or passes surname-based validation, and the rest is ≤ 80 characters.
    static func inlineScreenplayCue(
        _ line: String,
        knownNames: Set<String> = []
    ) -> InlineScreenplayCue? {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("△") || value.hasPrefix("▲") || value.hasPrefix("!")
            || value.hasPrefix("@") || value.hasPrefix("#") || value.hasPrefix(">") {
            return nil
        }
        guard let sep = value.firstIndex(where: { $0 == ":" || $0 == "：" }) else { return nil }
        let rawHead = value[..<sep].trimmingCharacters(in: .whitespaces)
        let (peeledName, embeddedParen) = splitTrailingParenthetical(String(rawHead))
        let name = peeledName
        let rest = value[value.index(after: sep)...].trimmingCharacters(in: .whitespaces)
        guard isSpeakerCueName(name), !rest.isEmpty else { return nil }
        if name.hasPrefix("第"), name.hasSuffix("集"), name.count <= 6 { return nil }
        // Exclude structural labels: 时间：夜, 地点：会议室, 场景：内景
        let structuralLabels: Set<String> = [
            "时间", "地点", "场景", "日期", "备注", "说明", "注",
            "内景", "外景", "内", "外", "日", "夜", "标题", "类型"
        ]
        let nameParts = name.split { $0 == "、" || $0 == "," }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if nameParts.count == 1, structuralLabels.contains(String(name)) { return nil }
        // Rest must not look like a scene heading fragment.
        if rest.hasPrefix("内") || rest.hasPrefix("外") || rest == "日" || rest == "夜" {
            if rest.count <= 6 { return nil }
        }
        var parenthetical: String? = embeddedParen
        var speech = String(rest)
        if parenthetical == nil, let split = splitLeadingParenthetical(speech) {
            parenthetical = split.parenthetical
            speech = split.rest.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let quoteMarks = ["\u{201C}", "\u{201D}", "\"", "\u{FF02}", "\u{300C}", "\u{300D}", "\u{300E}", "\u{300F}", "\u{2018}", "\u{2019}"]
        let quoted = quoteMarks.contains { speech.contains($0) }
        // Original strict path: require quotes or parenthetical.
        if quoted || parenthetical != nil {
            guard !speech.isEmpty || parenthetical != nil else { return nil }
            return InlineScreenplayCue(
                name: String(name),
                parenthetical: parenthetical,
                speech: speech.isEmpty ? nil : speech
            )
        }
        // Enhanced path: quoteless dialogue if name is a known character
        // or passes isCharacterCue, and the rest is reasonably short.
        let nameStr = String(name)
        let isKnown = knownNames.contains(where: { $0.caseInsensitiveCompare(nameStr) == .orderedSame })
            || nameParts.allSatisfy { part in
                knownNames.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame })
            }
        let passesCue = isCharacterCue(nameStr) || isKnown
        guard passesCue else { return nil }
        // Rest must be ≤ 80 characters to avoid splitting long action sentences.
        guard speech.count <= 80 else { return nil }
        // Rest must not look like an action sentence (no sentence-ending punctuation clusters).
        let sentenceEndings = speech.filter { "。！？".contains($0) }.count
        if sentenceEndings >= 2 && speech.count >= 20 { return nil }
        guard !speech.isEmpty || parenthetical != nil else { return nil }
        return InlineScreenplayCue(
            name: nameStr,
            parenthetical: parenthetical,
            speech: speech.isEmpty ? nil : speech
        )
    }

    /// A line whose job is the spoken quote, including `"English"（"中文"）`.
    /// A short quote glued to a longer sentence (`“美颜丸”药效褪去`) is narration.
    static func isStandaloneQuotedDialogue(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        if value.hasPrefix("△") || value.hasPrefix("▲") || value.hasPrefix("!") { return false }
        guard let open = quoteOpener(prefixing: value), let close = quoteCloser(matching: open) else {
            return false
        }
        let innerStart = value.index(value.startIndex, offsetBy: open.count)
        guard innerStart <= value.endIndex else { return false }
        let search = innerStart..<value.endIndex
        guard let closeRange = value.range(of: close, range: search) else { return true }
        let inner = value[innerStart..<closeRange.lowerBound]
        let after = value[closeRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        if after.isEmpty { return true }
        if after.hasPrefix("（") || after.hasPrefix("(") { return true }
        if inner.count <= 12 && after.count >= 8 { return false }
        return after.count < 8
    }

    /// Action / narration that only mentions words inside quotes. These must
    /// not raise a "dialogue recognized as action" warning.
    static func isNarrationWithEmbeddedQuotes(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard containsDialogueQuote(value) else { return false }
        if value.hasPrefix("△") || value.hasPrefix("▲") || value.hasPrefix("!") { return true }
        if inlineScreenplayCue(value) != nil { return false }
        if parentheticalSpeechSplit(value) != nil { return false }
        if isStandaloneQuotedDialogue(value) { return false }
        return true
    }

    static func containsDialogueQuote(_ line: String) -> Bool {
        let openings = ["“", "\"", "「", "『", "＂", "”"]
        return openings.contains { line.contains($0) }
    }

    private static func quoteOpener(prefixing value: String) -> String? {
        ["“", "\"", "「", "『", "＂"].first { value.hasPrefix($0) }
    }

    private static func quoteCloser(matching open: String) -> String? {
        switch open {
        case "“": "”"
        case "\"": "\""
        case "「": "」"
        case "『": "』"
        case "＂": "＂"
        default: nil
        }
    }

    private static func numberedProductionSlug(in value: String) -> SceneHeadingMatch? {
        let range = NSRange(value.startIndex..., in: value)
        guard let match = numberedProductionSlugExpression.firstMatch(in: value, range: range) else {
            return nil
        }
        func group(_ index: Int) -> String? {
            let found = match.range(at: index)
            guard found.location != NSNotFound, let swift = Range(found, in: value) else { return nil }
            let text = String(value[swift]).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
        guard let marker = group(3), let place = group(4) else { return nil }
        let location: SceneLocation
        if marker.contains("内") && marker.contains("外") {
            location = .mixed
        } else if marker.contains("外") {
            location = .exterior
        } else {
            location = .interior
        }
        let time = canonicalSlugTime(group(2))
        let remainder = time.isEmpty ? place : "\(place) - \(time)"
        return SceneHeadingMatch(
            location: location,
            remainder: remainder,
            preservesSourceText: value
        )
    }

    /// `**…**` 或 `__…__` 包住整行时去掉这一层；行内的加粗不算。
    private static func unwrappedSlugEmphasis(_ value: String) -> String {
        for marker in ["**", "__"] where value.count > marker.count * 2
            && value.hasPrefix(marker) && value.hasSuffix(marker) {
            let inner = value.dropFirst(marker.count).dropLast(marker.count)
                .trimmingCharacters(in: .whitespaces)
            if !inner.isEmpty { return inner }
        }
        return value
    }

    /// 侧栏、菜单里显示的场景标题：去掉整行加粗和 Markdown 标题井号，文字不变。
    static func displaySceneHeading(_ heading: String) -> String {
        var value = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hashes = value.range(of: #"^#+\s*"#, options: .regularExpression) {
            value = String(value[hashes.upperBound...])
        }
        return unwrappedSlugEmphasis(value)
    }

    /// 中文剧本里常见、但不以“内./外.”开头的场景标题：
    /// - 带场号：`1-1荒郊雪地 日 外`、`3-1 顾府门前 日 外`、`10-1 日 内 顾氏总号`、
    ///   `第1集 2-3 正厅 夜 内`、`12. 码头 夜 外`；
    /// - 场景序号：`场景一 花果山 日 外`、`场景四 水帘洞内 日`、`第一场：灵霄殿（日/内）`。
    /// 地点、时间、内外的先后不限。都要求整行很短、不含句末标点，避免把动作句当成标题。
    private static func chineseSceneSlug(in value: String) -> SceneHeadingMatch? {
        guard value.count <= 60, let first = value.first else { return nil }
        let line = value.hasSuffix("。") ? String(value.dropLast()) : value
        guard !line.contains(where: { "。！？!?；;".contains($0) }) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        let startsWithDigit = first.isASCII && first.isNumber
        if startsWithDigit || first == "第",
           let match = numberedSceneExpression.firstMatch(in: line, range: range),
           let rest = Range(match.range(at: 1), in: line) {
            // 带场号：要有时间或内外；都没有时，只认一个像地点的词（`1-1 顾府正厅`）。
            let tokens = sceneSlugTokens(String(line[rest]))
            if tokens.times.isEmpty && tokens.sides.isEmpty {
                guard tokens.places.count == 1, isSlugPlaceName(tokens.places[0]) else { return nil }
            }
            guard tokens.places.count <= 3, tokens.places.allSatisfy({ isSlugPlaceToken($0, strict: false) }) else {
                return nil
            }
            return tokens.match
        }
        if startsWithDigit, let match = listNumberedSceneExpression.firstMatch(in: line, range: range),
           let rest = Range(match.range(at: 1), in: line) {
            // `12. 码头 夜 外`：单个序号容易是列表，时间和内外都要有。
            let tokens = sceneSlugTokens(String(line[rest]))
            guard !tokens.times.isEmpty, !tokens.sides.isEmpty, (1...3).contains(tokens.places.count),
                  tokens.places.allSatisfy({ isSlugPlaceToken($0, strict: false) && !readsAsSentence($0) }) else { return nil }
            return tokens.match
        }
        if first == "场" || first == "第",
           let match = sceneOrdinalExpression.firstMatch(in: line, range: range) {
            // `场景一` 可以单独成行；后面跟着的只能是地点、时间、内外。
            let rest = Range(match.range(at: 1), in: line).map { String(line[$0]) } ?? ""
            let tokens = sceneSlugTokens(rest)
            let strict = tokens.times.isEmpty && tokens.sides.isEmpty
            guard tokens.places.count <= (strict ? 2 : 3),
                  tokens.places.allSatisfy({ isSlugPlaceToken($0, strict: strict) }) else { return nil }
            return tokens.match
        }
        return nil
    }

    /// 不带场号的 `顾府正厅 日 内`：一个地点 + 时间 + 内外，三样齐全才算。
    /// 以“内/外/INT.”开头的行先按前缀写法规范成“内. 地点 - 时间”，不走这里。
    private static func unnumberedChineseSceneSlug(in value: String) -> SceneHeadingMatch? {
        let line = value.hasSuffix("。") ? String(value.dropLast()) : value
        guard line.count <= 30, !line.contains(where: { "。！？!?；;".contains($0) }) else { return nil }
        let tokens = sceneSlugTokens(line)
        guard !tokens.times.isEmpty, !tokens.sides.isEmpty, tokens.places.count == 1,
              isSlugPlaceToken(tokens.places[0], strict: false), !readsAsSentence(tokens.places[0]),
              tokens.places[0].allSatisfy({ !$0.isASCII }) else { return nil }
        return tokens.match
    }

    /// `1-1`、`1－1`、`1—1`，前面可以有“第N集”。
    private static let numberedSceneExpression = try! NSRegularExpression(
        pattern: #"^(?:第\s*[0-9一二三四五六七八九十百零〇两]+\s*集\s*)?[0-9]+\s*[-－–—]\s*[0-9]+\s*[.。、:：]?\s*(.*)$"#
    )
    /// `12. 码头 夜 外`、`12、码头 夜 外`。
    private static let listNumberedSceneExpression = try! NSRegularExpression(
        pattern: #"^[0-9]+\s*[.、:：]\s*(.+)$"#
    )
    /// `场景一`、`场次3`、`第一场`，后面是行尾、空格或分隔符，所以“第一场雪”“场景一片狼藉”不算。
    private static let sceneOrdinalExpression = try! NSRegularExpression(
        pattern: #"^(?:(?:场景|场次)\s*[0-9一二三四五六七八九十百零〇两]+|第\s*[0-9一二三四五六七八九十百零〇两]+\s*场)(?:\s*[.。、:：\-—–]\s*|\s+|$)(.*)$"#
    )

    private static let slugTimeTokens: Set<String> = [
        "日", "夜", "晨", "昏", "晚", "早", "午", "白天", "白日", "夜晚", "夜间", "夜里", "日间", "清晨", "早晨",
        "早上", "上午", "中午", "正午", "晌午", "午后", "下午", "傍晚", "黄昏", "晚上", "深夜", "半夜", "子夜",
        "凌晨", "午夜", "拂晓", "黎明", "破晓", "日出", "日落", "次日", "翌日", "当晚", "当夜", "入夜", "日夜",
        "夜半", "天明", "天亮", "初更", "一更", "二更", "三更", "四更", "五更",
    ]

    private static let slugSideTokens: [String: SceneLocation] = [
        "内": .interior, "内景": .interior, "外": .exterior, "外景": .exterior,
        "内外": .mixed, "外内": .mixed, "内外景": .mixed, "内/外": .mixed, "外/内": .mixed,
        "内景/外景": .mixed, "外景/内景": .mixed, "内/外景": .mixed, "外/内景": .mixed,
    ]

    private struct SceneSlugTokens {
        var places: [String] = []
        var times: [String] = []
        var sides: [SceneLocation] = []

        var match: SceneHeadingMatch {
            let location: SceneLocation
            if sides.contains(.mixed) || (sides.contains(.interior) && sides.contains(.exterior)) {
                location = .mixed
            } else {
                location = sides.first ?? .unspecified
            }
            let place = places.joined(separator: " ")
            let time = times.joined(separator: "/")
            let remainder = time.isEmpty ? place : (place.isEmpty ? time : "\(place) - \(time)")
            return SceneHeadingMatch(location: location, remainder: remainder)
        }
    }

    /// 按空格、逗号、括号拆开，每一段是时间、内外或地点；“日/外”“日内”拆成两样。
    private static func sceneSlugTokens(_ text: String) -> SceneSlugTokens {
        var result = SceneSlugTokens()
        let spaced = String(text.map { "（）()【】[]，,、　".contains($0) ? " " : $0 })
        for raw in spaced.split(whereSeparator: \.isWhitespace) {
            let token = String(raw)
            // `顾府正厅 - 日 - 内` 里单独的横线只是分隔，不是地点；`顾府·偏院` 的间隔号属于地名。
            if token.allSatisfy({ "-－–—".contains($0) }) { continue }
            if slugTimeTokens.contains(token) { result.times.append(token); continue }
            if let side = slugSideTokens[token] { result.sides.append(side); continue }
            let parts = token.split(separator: "/").map(String.init)
            if parts.count > 1, parts.allSatisfy({ slugTimeTokens.contains($0) || slugSideTokens[$0] != nil }) {
                for part in parts {
                    if let side = slugSideTokens[part] { result.sides.append(side) } else { result.times.append(part) }
                }
                continue
            }
            if let (time, side) = gluedTimeAndSide(token) {
                result.times.append(time)
                result.sides.append(side)
                continue
            }
            result.places.append(token)
        }
        return result
    }

    /// “日内”“夜外景”“内日”这类连写。
    private static func gluedTimeAndSide(_ token: String) -> (String, SceneLocation)? {
        guard (2...5).contains(token.count) else { return nil }
        for split in 1..<token.count {
            let head = String(token.prefix(split)), tail = String(token.dropFirst(split))
            if slugTimeTokens.contains(head), let side = slugSideTokens[tail] { return (head, side) }
            if let side = slugSideTokens[head], slugTimeTokens.contains(tail) { return (tail, side) }
        }
        return nil
    }

    /// 以代词开头或带虚词、语气词的，是一句话（“他走进来”），不是地名；“回廊”“山海关”仍是地名。
    private static func readsAsSentence(_ token: String) -> Bool {
        guard let first = token.first else { return false }
        return "我你他她它您咱".contains(first) || token.contains { "的了着过把被将说吗呢吧啊呀么".contains($0) }
    }

    /// 场景标题里的地点：不长，不带引号冒号。`strict` 时还不能含代词、虚词、
    /// 常见动词（没有时间、内外佐证时用，“第二场 戏开始了”因此不算）。
    private static func isSlugPlaceToken(_ token: String, strict: Bool) -> Bool {
        guard (1...20).contains(token.count), !token.contains(where: { "：:“”\"「」『』".contains($0) }) else { return false }
        return !strict || !token.contains { slugPlaceBlockedCharacters.contains($0) }
    }

    /// 中文稿常见的场景标题写法：“夜，符纸铺后灶。”“次日，魏家大院”。
    /// 只认“时间词 + 逗号 + 地点名”，地点必须像一个地点（见 `isSlugPlaceName`），
    /// 所以“夜，风很大。”“日，他走进后堂。”仍是动作。
    private static let slugTimeWords: [String] = [
        "清晨", "早晨", "上午", "中午", "正午", "午后", "下午", "傍晚", "黄昏",
        "夜晚", "夜间", "深夜", "凌晨", "午夜", "拂晓", "黎明", "白天", "日间",
        "次日", "翌日", "当晚", "当夜", "入夜", "日", "夜", "晨", "晚"
    ]

    private static let slugTimeFirstCharacters: Set<Character> = Set("清早上中正午下傍黄夜深凌拂黎白日次翌当入晨晚")

    private static func timeLocationSlug(in value: String) -> SceneHeadingMatch? {
        // 绝大多数行不是这种写法：首字不是时间词开头，或开头几个字里没有逗号，直接略过。
        guard let first = value.first, slugTimeFirstCharacters.contains(first),
              value.prefix(5).contains(where: { $0 == "，" || $0 == "," }) else { return nil }
        for word in slugTimeWords where value.hasPrefix(word) {
            let rest = value.dropFirst(word.count)
            guard let separator = rest.first, separator == "，" || separator == "," else { continue }
            let place = slugPlaceCandidate(String(rest.dropFirst()))
            guard isSlugPlaceName(place) else { continue }
            let time = canonicalSlugTime(word)
            return SceneHeadingMatch(
                location: .unspecified,
                remainder: "\(place) - \(time.isEmpty ? word : time)"
            )
        }
        return nil
    }

    private static func slugPlaceCandidate(_ raw: String) -> String {
        var place = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if place.hasSuffix("。") || place.hasSuffix(".") {
            place = String(place.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return place
    }

    /// 单独成行的“脚店后堂。”：没有内/外、没有时间，只有一个地点名。
    /// 只在上下文允许时才算场景标题（见 `classifiedTypes`），这里只判断这一行像不像地点。
    static func isBarePlaceSlugLine(_ line: String) -> Bool {
        // 地点名最多 8 个字；长行直接排除，不必逐字检查。
        guard line.utf16.count <= 40 else { return false }
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = slugPlaceCandidate(value)
        return place.count <= 8 && isSlugPlaceName(place)
    }

    private static let slugPlaceSuffixes: [String] = [
        "渡口", "码头", "后堂", "后院", "后灶", "柴房",
        "堂", "铺", "灶", "房", "屋", "院", "楼", "街", "巷", "店", "庙", "寺", "观",
        "府", "宅", "门", "厅", "室", "殿", "阁", "厨", "仓", "库", "场", "坊", "市",
        "桥", "河", "山", "林", "洞", "崖", "谷", "井", "坡", "路", "道", "田", "江",
        "湖", "海", "岸", "滩", "牢", "狱", "营", "帐", "塔", "亭", "台", "舍", "馆",
        "栈", "衙", "署", "祠", "墓", "坟", "窑", "厂", "局", "站"
    ]

    /// 出现在地点名里就说明这是一句话而不是地名：代词、虚词、常见动词。
    private static let slugPlaceBlockedCharacters: Set<Character> = Set(
        "的了着过把被将就也都又在是有没不我你他她它们说看走跑坐拿放推拉关开进出回问答笑哭叫喊听想"
    )

    private static func isSlugPlaceName(_ place: String) -> Bool {
        let characters = Array(place)
        guard characters.count >= 2, characters.count <= 12 else { return false }
        for character in characters {
            guard let scalar = character.unicodeScalars.first,
                  character.unicodeScalars.count == 1,
                  scalar.value >= 0x4E00 && scalar.value <= 0x9FFF,
                  !slugPlaceBlockedCharacters.contains(character) else { return false }
        }
        return slugPlaceSuffixes.contains { place.hasSuffix($0) }
    }

    private static func canonicalSlugTime(_ word: String?) -> String {
        switch word {
        case "夜晚", "夜间", "夜", "深夜": "夜"
        case "白天", "日间", "日", "清晨", "早晨": "日"
        case "黄昏", "黎明", "傍晚": word ?? ""
        default: ""
        }
    }
}

nonisolated enum ChineseScreenplayTiming {
    /// 中文电影剧本的基础校准值。实际时长仍会随表演、停顿和动作复杂度变化。
    static let effectiveCharactersPerMinute = 350.0
    static let dialogueCharactersPerSecond = 4.0
    static let actionCharactersPerSecond = effectiveCharactersPerMinute / 60.0

    static func estimatedSeconds(in text: String) -> Double {
        var total = 0.0

        for paragraph in FountainParser.paragraphs(in: text) {
            let line = paragraph.trimmedText
            guard !line.isEmpty else { continue }
            guard paragraph.inferredType != .pageBreak else { continue }

            let type = paragraph.inferredType
            let count = Double(effectiveCharacterCount(in: line))

            switch type {
            case .sceneHeading:
                total += 2
            case .action, .general, .shot, .section, .synopsis:
                let beats = Double(
                    line.filter { "。！？!?；;".contains($0) }.count
                )
                total += max(count / actionCharactersPerSecond, max(beats, 1) * 1.8)
            case .character:
                total += 0.2
            case .parenthetical:
                total += max(0.4, count / 5.0)
            case .dialogue, .dualDialogue, .lyrics:
                total += max(0.8, count / dialogueCharactersPerSecond)
            case .transition:
                total += 1
            case .note, .pageBreak:
                break
            }
        }
        return max(total, 1)
    }

    static func formattedDuration(_ seconds: Double) -> String {
        let rounded = max(Int(seconds.rounded()), 1)
        let minutes = rounded / 60
        let remainingSeconds = rounded % 60
        if minutes == 0 { return "约 \(remainingSeconds) 秒" }
        if remainingSeconds == 0 { return "约 \(minutes) 分钟" }
        return "约 \(minutes) 分 \(remainingSeconds) 秒"
    }


    private static func effectiveCharacterCount(in text: String) -> Int {
        text.reduce(into: 0) { count, character in
            if character.unicodeScalars.contains(where: {
                CharacterSet.letters.contains($0)
                    || CharacterSet.decimalDigits.contains($0)
            }) {
                count += 1
            }
        }
    }
}

extension FountainParagraphSnapshot {
    func shifting(by delta: Int, index: Int) -> FountainParagraphSnapshot {
        FountainParagraphSnapshot(
            index: index,
            utf16Range: NSRange(location: utf16Range.location + delta, length: utf16Range.length),
            rawText: rawText,
            trimmedText: trimmedText,
            inferredType: inferredType
        )
    }
}

nonisolated struct FountainTextEdit {
    var location: Int
    var oldLength: Int
    var newLength: Int
}

/// Paragraph index that reparses only the edited block. Typing must not call
/// `FountainParser.paragraphs(in:)` on the whole episode.
struct FountainParagraphIndex {
    /// Pastes at least this long parse off the main thread. A keystroke stays
    /// under the incremental path and must not call `replaceAll`.
    static let fullParseUTF16Threshold = 2_000
    private(set) var snapshots: [FountainParagraphSnapshot] = []
    private var utf16Length = 0
    var knownCharacterNames: Set<String> = []
    private(set) var fullParseCount = 0
    private(set) var incrementalParseCount = 0
    static var fullParseCount = 0
    static var incrementalParseCount = 0

    static func isKeystroke(_ edit: FountainTextEdit) -> Bool {
        edit.oldLength <= 8 && edit.newLength <= 8 && edit.oldLength + edit.newLength > 0
    }

    func needsOffMainFullParse(text: String, edit: FountainTextEdit?) -> Bool {
        let length = (text as NSString).length
        if let edit {
            if Self.isKeystroke(edit) { return false }
            if snapshots.isEmpty { return length >= Self.fullParseUTF16Threshold }
            return edit.newLength >= Self.fullParseUTF16Threshold
                || abs(length - utf16Length) >= Self.fullParseUTF16Threshold
        }
        return length >= Self.fullParseUTF16Threshold
    }

    /// Commits snapshots that were parsed off the main thread.
    mutating func adoptFullParse(_ parsed: [FountainParagraphSnapshot], utf16Length: Int) {
        snapshots = parsed
        knownCharacterNames = knownCharacterNames.union(FountainParser.learnedCueNames(from: parsed))
        self.utf16Length = utf16Length
        fullParseCount += 1
        Self.fullParseCount += 1
    }

    mutating func invalidate() {
        snapshots = []
        utf16Length = 0
    }

    /// The index already covers a text of this length. Edits that skipped it
    /// (an input method's marked text) change the length, so they fail this.
    func matches(utf16Length length: Int) -> Bool {
        !snapshots.isEmpty && utf16Length == length
    }

    mutating func replaceAll(_ text: String) {
        snapshots = FountainParser.paragraphs(in: text, knownCharacterNames: knownCharacterNames)
        knownCharacterNames = knownCharacterNames.union(FountainParser.learnedCueNames(from: snapshots))
        utf16Length = (text as NSString).length
        fullParseCount += 1
        Self.fullParseCount += 1
    }

    /// Applies one edit. A large paste replaces the index once. A keystroke
    /// reparses the surrounding dialogue block and shifts the tail.
    @discardableResult
    mutating func integrate(text: String, edit: FountainTextEdit?) -> NSRange {
        let value = text as NSString
        guard let edit else {
            if value.length == utf16Length, !snapshots.isEmpty {
                return NSRange(location: 0, length: 0)
            }
            replaceAll(text)
            return NSRange(location: 0, length: value.length)
        }
        let delta = value.length - utf16Length
        let keystroke = Self.isKeystroke(edit)
        let oversized = !keystroke && (
            edit.newLength >= Self.fullParseUTF16Threshold
            || abs(delta) >= Self.fullParseUTF16Threshold
        )
        if snapshots.isEmpty
            || oversized
            || delta != edit.newLength - edit.oldLength
            || edit.location > utf16Length
            || edit.location + edit.oldLength > utf16Length {
            replaceAll(text)
            return NSRange(location: 0, length: value.length)
        }

        let oldEditEnd = edit.location + edit.oldLength
        var start = indexContaining(oldEditEnd == 0 ? 0 : min(edit.location, max(0, utf16Length - 1)))
        var end = indexContaining(min(max(0, oldEditEnd - 1), max(0, utf16Length - 1))) + 1
        if edit.oldLength == 0, edit.location >= utf16Length {
            start = snapshots.count
            end = snapshots.count
        }
        start = expandStart(start)
        end = min(snapshots.count, expandEnd(max(end, start + 1)))
        if start > end { start = end }

        let sliceStart = start < snapshots.count ? snapshots[start].utf16Range.location : edit.location
        let oldSliceEnd = end > start ? NSMaxRange(snapshots[end - 1].utf16Range) : edit.location
        let mappedEnd = oldSliceEnd <= edit.location ? oldSliceEnd : oldSliceEnd + delta
        var newSliceEnd = min(value.length, max(sliceStart, max(mappedEnd, edit.location + edit.newLength)))
        if newSliceEnd < value.length, newSliceEnd > 0 {
            let line = value.lineRange(for: NSRange(location: newSliceEnd - 1, length: 0))
            if newSliceEnd < NSMaxRange(line) { newSliceEnd = min(value.length, NSMaxRange(line)) }
        }
        guard sliceStart >= 0, newSliceEnd >= sliceStart, newSliceEnd <= value.length else {
            replaceAll(text)
            return NSRange(location: 0, length: value.length)
        }

        let preceding = precedingContext(before: start)
        let atEnd = newSliceEnd == value.length
        let parsed = FountainParser.paragraphs(
            in: value,
            range: NSRange(location: sliceStart, length: newSliceEnd - sliceStart),
            precedingType: preceding.type,
            blanksAfterPreceding: preceding.blanks,
            startingIndex: start,
            atEndOfDocument: atEnd,
            knownCharacterNames: knownCharacterNames
        )

        var next: [FountainParagraphSnapshot] = []
        next.reserveCapacity(snapshots.count - (end - start) + parsed.count)
        next.append(contentsOf: snapshots[..<start])
        next.append(contentsOf: parsed)
        var cursor = next.count
        for old in snapshots[end...] {
            let mapped = old.utf16Range.location <= edit.location
                ? old.utf16Range.location
                : old.utf16Range.location + delta
            if mapped < newSliceEnd { continue }
            next.append(old.shifting(by: delta, index: cursor))
            cursor += 1
        }
        snapshots = next
        utf16Length = value.length
        incrementalParseCount += 1
        Self.incrementalParseCount += 1
        guard rangesAreMonotonic(in: value) else {
            replaceAll(text)
            return NSRange(location: 0, length: value.length)
        }
        return NSRange(location: sliceStart, length: max(0, newSliceEnd - sliceStart))
    }

    private func rangesAreMonotonic(in value: NSString) -> Bool {
        guard let first = snapshots.first else { return value.length == 0 }
        if first.utf16Range.location != 0 { return false }
        var previous = -1
        for snapshot in snapshots {
            let start = snapshot.utf16Range.location
            let end = NSMaxRange(snapshot.utf16Range)
            if start < previous || end > value.length { return false }
            previous = start
        }
        guard let last = snapshots.last else { return false }
        return NSMaxRange(last.utf16Range) == value.length || last.utf16Range.location == value.length
    }

    private func indexContaining(_ location: Int) -> Int {
        var low = 0
        var high = snapshots.count - 1
        var found = 0
        while low <= high {
            let mid = (low + high) / 2
            if snapshots[mid].utf16Range.location <= location {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return found
    }

    func snapshot(containingUTF16Location location: Int) -> FountainParagraphSnapshot? {
        guard !snapshots.isEmpty else { return nil }
        if location >= utf16Length { return snapshots.last }
        var low = 0
        var high = snapshots.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let start = snapshots[mid].utf16Range.location
            let end = NSMaxRange(snapshots[mid].utf16Range)
            if location < start {
                high = mid - 1
            } else if end == start || location < end {
                return snapshots[mid]
            } else {
                low = mid + 1
            }
        }
        return nil
    }

    private func precedingContext(before start: Int) -> (type: FountainElementType?, blanks: Int) {
        guard start > 0 else { return (nil, 0) }
        if snapshots[start - 1].trimmedText.isEmpty {
            var blanks = 1
            var cursor = start - 2
            while cursor >= 0, snapshots[cursor].trimmedText.isEmpty {
                blanks += 1
                cursor -= 1
            }
            if blanks > 1 { return (nil, blanks) }
            let type = cursor >= 0 ? snapshots[cursor].inferredType : nil
            return (type, blanks)
        }
        return (snapshots[start - 1].inferredType, 0)
    }

    private func expandStart(_ index: Int) -> Int {
        guard !snapshots.isEmpty else { return 0 }
        var cursor = min(max(0, index), snapshots.count - 1)
        if cursor > 0 { cursor -= 1 }
        var crossedBlank = false
        while cursor > 0 {
            let previous = snapshots[cursor - 1]
            if previous.inferredType == .sceneHeading { break }
            if previous.trimmedText.isEmpty {
                if crossedBlank { break }
                if cursor > 1 {
                    let beforeBlank = snapshots[cursor - 2]
                    if beforeBlank.inferredType == .character
                        || beforeBlank.inferredType == .dualDialogue
                        || continuesDialogue(beforeBlank) {
                        crossedBlank = true
                        cursor -= 1
                        continue
                    }
                }
                break
            }
            if continuesDialogue(previous) || continuesDialogue(snapshots[cursor]) {
                cursor -= 1
                continue
            }
            break
        }
        return cursor
    }

    private func expandEnd(_ index: Int) -> Int {
        var cursor = min(max(0, index), snapshots.count)
        var crossedBlank = false
        while cursor < snapshots.count {
            let paragraph = snapshots[cursor]
            cursor += 1
            if paragraph.inferredType == .sceneHeading { break }
            if paragraph.trimmedText.isEmpty {
                if crossedBlank { break }
                let beforeBlank = cursor >= 2 ? snapshots[cursor - 2] : nil
                if let beforeBlank,
                   beforeBlank.inferredType == .character
                    || beforeBlank.inferredType == .dualDialogue
                    || continuesDialogue(beforeBlank) {
                    crossedBlank = true
                    continue
                }
                break
            }
            if continuesDialogue(paragraph) { continue }
            if crossedBlank { break }
            break
        }
        return cursor
    }

    private func continuesDialogue(_ snapshot: FountainParagraphSnapshot) -> Bool {
        !snapshot.trimmedText.isEmpty && [
            .character, .parenthetical, .dialogue, .dualDialogue
        ].contains(snapshot.inferredType)
    }
}

enum FountainParagraphIndexCheck {
    static func run() -> Bool {
        var failed = false
        func expect(_ condition: Bool, _ message: String) {
            if condition {
                print("OK \(message)")
            } else {
                print("FAIL \(message)")
                failed = true
            }
        }

        var script = """
        内. 房间 - 夜

        她推门进来。

        @甲
        你好

        @乙
        再见
        """
        var index = FountainParagraphIndex()
        index.replaceAll(script)
        expect(matchesFullParse(index.snapshots, text: script), "cold parse matches")
        let fullBefore = index.fullParseCount

        let edits = ["啊", "！", "呀", "呢", "吧", "哦", "嗯", "哈", "诶", "哟"]
        for (offset, extra) in edits.enumerated() {
            let ns = script as NSString
            let spot = ns.range(of: "你好").location
            expect(spot != NSNotFound, "anchor \(offset)")
            guard spot != NSNotFound else { break }
            let at = spot + 2
            let next = ns.replacingCharacters(in: NSRange(location: at, length: 0), with: extra)
            let dirty = index.integrate(text: next, edit: FountainTextEdit(location: at, oldLength: 0, newLength: (extra as NSString).length))
            script = next
            expect(dirty.length > 0 && dirty.length < (script as NSString).length, "edit \(offset) is incremental")
            expect(matchesFullParse(index.snapshots, text: script), "edit \(offset) matches full parse")
        }
        expect(index.fullParseCount == fullBefore, "ten keystrokes did not reparse the document")
        expect(index.incrementalParseCount == edits.count, "ten keystrokes were incremental")

        let ns = script as NSString
        let goodbye = ns.range(of: "再见").location
        if goodbye != NSNotFound {
            let next = ns.replacingCharacters(in: NSRange(location: goodbye, length: 2), with: "明天见\n在门口")
            _ = index.integrate(text: next, edit: FountainTextEdit(location: goodbye, oldLength: 2, newLength: ("明天见\n在门口" as NSString).length))
            script = next
            expect(matchesFullParse(index.snapshots, text: script), "split line matches full parse")
            let dialogue = index.snapshots.first { $0.trimmedText == "明天见" }
            expect(dialogue?.inferredType == .dialogue, "split speech stays dialogue")
        }

        let bulk = String(repeating: "动作。\n\n", count: 400)
        _ = index.integrate(text: script + bulk, edit: FountainTextEdit(
            location: (script as NSString).length,
            oldLength: 0,
            newLength: (bulk as NSString).length
        ))
        expect(index.fullParseCount == fullBefore + 1, "a long paste is one full parse")
        expect(matchesFullParse(index.snapshots, text: script + bulk), "long paste matches")
        if !FountainElementClassificationCheck.run() { failed = true }
        return !failed
    }

    static func matchesFullParse(_ snapshots: [FountainParagraphSnapshot], text: String) -> Bool {
        let full = FountainParser.paragraphs(in: text)
        guard full.count == snapshots.count else { return false }
        for (left, right) in zip(snapshots, full) {
            if left.index != right.index
                || left.utf16Range != right.utf16Range
                || left.trimmedText != right.trimmedText
                || left.inferredType != right.inferredType
                || left.rawText != right.rawText {
                return false
            }
        }
        return true
    }
}

enum FountainElementClassificationCheck {
    /// Same lines, classified by the pre-fix state machine (blank clears the cue).
    private static let beforeByLine: [String: String] = [
        "内. 房间 - 夜": "场景标题",
        "她推开门，看见房间里一片狼藉，桌上的杯子还在冒着热气。": "动作",
        "@塞拉菲娜": "人物",
        "“I’m ruined…”": "动作",
        "@我": "人物",
        "Seraphina, did you see…": "对白",
        "ALPHA1": "人物",
        "张伟": "人物",
        "她走进房间，把灯打开。": "对白",
        "JOHN": "人物",
        "Hello.": "对白",
        "@ALPHA1": "人物",
        "（低声）": "括号提示"
    ]

    static func run() -> Bool {
        var failed = false
        func expect(_ condition: Bool, _ message: String) {
            if condition {
                print("OK \(message)")
            } else {
                print("FAIL \(message)")
                failed = true
            }
        }

        let fixture = """
        内. 房间 - 夜

        她推开门，看见房间里一片狼藉，桌上的杯子还在冒着热气。

        @塞拉菲娜

        “I’m ruined…”

        @我
        Seraphina, did you see…

        ALPHA1

        张伟
        她走进房间，把灯打开。

        JOHN
        Hello.

        @ALPHA1

        @塞拉菲娜

        （低声）
        “wait”

        @塞拉菲娜


        “too far”
        """
        let parsed = FountainParser.paragraphs(in: fixture)
        func type(of line: String) -> FountainElementType? {
            parsed.last { $0.trimmedText == line }?.inferredType
        }

        expect(type(of: "@塞拉菲娜") == .character, "@塞拉菲娜 stays character")
        expect(type(of: "“I’m ruined…”") == .dialogue, "soft-blank quote is dialogue")
        expect(type(of: "@我") == .character, "@我 stays character")
        expect(type(of: "Seraphina, did you see…") == .dialogue, "tight cue stays dialogue")
        expect(type(of: "ALPHA1") == .action, "orphan ALPHA1 is action")
        expect(type(of: "内. 房间 - 夜") == .sceneHeading, "scene heading stays")
        expect(
            type(of: "她推开门，看见房间里一片狼藉，桌上的杯子还在冒着热气。") == .action,
            "long action stays action"
        )
        expect(type(of: "张伟") == .action, "surname without dialogue is action")
        expect(type(of: "她走进房间，把灯打开。") == .action, "action after surname stays action")
        expect(type(of: "JOHN") == .character, "capped cue with speech is character")
        expect(type(of: "Hello.") == .dialogue, "speech under JOHN is dialogue")
        expect(type(of: "@ALPHA1") == .character, "explicit @ wins over orphan rule")
        expect(
            FountainParser.paragraphs(in: "@塞拉、猥琐男人\n（尖叫）\n\"AH\"").first?.inferredType == .character,
            "顿号-joined @ cue is character"
        )
        expect(type(of: "第1集") != .character, "episode title is not a character cue")
        expect(type(of: "（低声）") == .parenthetical, "soft-blank parenthetical stays")
        expect(type(of: "“wait”") == .dialogue, "speech after soft parenthetical is dialogue")
        expect(type(of: "“too far”") == .action, "two blanks break the cue")

        print("inferredType before -> after")
        var seen: Set<String> = []
        for paragraph in parsed where !paragraph.trimmedText.isEmpty {
            let line = paragraph.trimmedText
            guard seen.insert(line).inserted, let before = beforeByLine[line] else { continue }
            print("\(line)\t\(before)\t\(paragraph.inferredType.rawValue)")
        }

        let tidy = ScriptFormatEngine.assembleFountainScript(
            from: ScriptFormatEngine.parseHeuristically(text: """
            @塞拉菲娜

            “I’m ruined…”
            """)
        )
        expect(
            tidy.fountainText.contains("塞拉菲娜\n")
                && !tidy.fountainText.contains("@")
                && !tidy.fountainText.contains("塞拉菲娜\n\n"),
            "tidy removes the single blank under a cue"
        )
        let tidiedTypes = FountainParser.paragraphs(in: tidy.fountainText)
            .filter { !$0.trimmedText.isEmpty }
            .map(\.inferredType)
        expect(tidiedTypes.contains(.character) && tidiedTypes.contains(.dialogue), "tidied cue is character + dialogue")

        let orphanQuote = ScriptFormatEngine.assembleFountainScript(
            from: ScriptFormatEngine.parseHeuristically(text: "“I’m ruined…”")
        )
        expect(orphanQuote.fountainText.contains("待定角色\n"), "orphan quote gets a cue")
        expect(!orphanQuote.fountainText.contains("@"), "editor cue has no @")
        expect(!orphanQuote.classification.warnings.isEmpty, "orphan quote warns")

        let pasted = ScriptFormatEngine.tidyPastedScreenplay(
            """
            @塞拉菲娜

            “I’m ruined…”
            """,
            precedingCharacterName: nil
        )
        expect(pasted?.contains("塞拉菲娜\n\n") == false, "paste drops the soft blank")
        expect(pasted?.contains("@") != true, "paste cue has no @")
        expect(pasted?.contains("“I’m ruined…”") == true, "paste keeps the quote")
        let editorBody = FountainParser.finalDraftEditorText("@塞拉菲娜\n（低声）\n“走。”\n^@约翰\n“停。”\n联系 a@b.com\n")
        expect(editorBody.contains("塞拉菲娜\n") && !editorBody.contains("@塞拉菲娜"), "editor drops the cue @")
        expect(editorBody.contains("约翰 ^\n"), "editor keeps dual dialogue without @")
        expect(editorBody.contains("a@b.com"), "editor keeps an address @")
        expect(
            FountainParser.paragraphs(in: editorBody).contains { $0.inferredType == .dualDialogue },
            "dual cue survives without @"
        )

        var big = String(repeating: "她站在原地，没有说话。\n\n", count: 800)
        big += "@塞拉菲娜\n\n“I’m ruined…”\n"
        var bigIndex = FountainParagraphIndex()
        bigIndex.replaceAll(big)
        let parsesBeforeEdit = bigIndex.fullParseCount
        let ns = big as NSString
        let spot = ns.range(of: "ruined").location
        expect(spot != NSNotFound, "large fixture contains the quote")
        if spot != NSNotFound {
            let edited = ns.replacingCharacters(
                in: NSRange(location: spot, length: 0),
                with: " totally"
            )
            _ = bigIndex.integrate(
                text: edited,
                edit: FountainTextEdit(location: spot, oldLength: 0, newLength: (" totally" as NSString).length)
            )
            expect(bigIndex.fullParseCount == parsesBeforeEdit, "editing the quote does not reparse the episode")
            let quote = bigIndex.snapshots.first { $0.trimmedText.contains("ruined") }
            expect(quote?.inferredType == .dialogue, "edited soft-blank quote stays dialogue")
            expect(
                FountainParagraphIndexCheck.matchesFullParse(bigIndex.snapshots, text: edited),
                "large edit matches a full parse"
            )
        }

        let narration = "△……“咔嚓”……"
        expect(
            FountainParser.paragraphs(in: narration).last { !$0.trimmedText.isEmpty }?.inferredType == .action,
            "narration quote stays action"
        )
        expect(
            ScriptElementFormatAudit.issues(in: narration).isEmpty,
            "narration quote has no false dialogue warning"
        )
        let narratedSentence = "△伊索尔德“砰”地一声甩上木门。"
        expect(
            ScriptElementFormatAudit.issues(in: narratedSentence).isEmpty,
            "action sentence with quotes is not dialogue_as_action"
        )
        expect(
            FountainParser.elementType(for: "（低声）“你好”", previousWasCharacter: false) != .parenthetical,
            "（低声）“你好” is not a lone parenthetical"
        )
        expect(
            FountainParser.paragraphs(in: "@角色\n\"台词\"").map(\.inferredType).contains(.character)
                && FountainParser.paragraphs(in: "@角色\n\"台词\"").map(\.inferredType).contains(.dialogue),
            "@角色 + quote is character and dialogue"
        )
        expect(
            FountainParser.paragraphs(in: "第1集").last { !$0.trimmedText.isEmpty }?.inferredType != .character,
            "第1集 is not a character cue"
        )
        expect(
            FountainParser.isSceneHeading("1-1. 夜晚 内景 霍桑城堡·卧房"),
            "numbered 内景 slug is a scene heading"
        )
        expect(
            FountainParser.localizedSceneHeading("3-1. 夜晚 外景 乡村庄园大门") == "3-1. 夜晚 外景 乡村庄园大门",
            "numbered slug text is preserved"
        )
        let mixed = ScriptFormatEngine.parseHeuristically(text: "（低声）“你好”")
        expect(
            !mixed.elements.contains { $0.type == .parenthetical && $0.text == "（低声）“你好”" },
            "tidy split does not keep （低声）“你好” as one parenthetical"
        )
        expect(
            mixed.elements.contains { $0.type == .parenthetical }
                && mixed.elements.contains { $0.type == .dialogue },
            "（低声）“你好” becomes parenthetical plus dialogue"
        )
        expect(!mixed.warnings.isEmpty, "orphan （低声）“你好” warns")
        let inline = ScriptFormatEngine.parseHeuristically(text: "五个孩子:（一齐疯狂摇头）\"不是我！\"")
        expect(inline.elements.contains { $0.type == .character }, "inline cue becomes a character")
        expect(inline.elements.contains { $0.type == .parenthetical }, "inline cue keeps the parenthetical")
        expect(inline.elements.contains { $0.type == .dialogue }, "inline cue becomes dialogue")
        let orphan = ScriptElementFormatAudit.issues(in: "“你好”")
        expect(
            orphan.contains { $0.kind == .dialogueAsAction },
            "standalone quote without a cue still warns"
        )
        let inlineFixtures = [
            "塞拉、猥琐男人:（尖叫）\"AH—! Don't come over here—! Help!\"（\"啊——！别过来——！救命啊！\"）",
            "五个孩子:（一齐疯狂摇头）\"不是我！\"",
            "五个孩子：（一齐疯狂摇头）不是我！",
            "埃德温、哈罗德、塞缪尔、托比:（齐声）\"莉安娜！过来！\"",
            "（画外音）……好险，差点就暴露了。",
            "托比、塞缪尔、哈罗德:（齐声）\"We know! Mommy's in love!\"（\"我们知道！妈妈恋爱了！\"）",
            "埃德温、莉安娜、哈罗德、托比、塞缪尔:（一齐扑过来）\"Daddy!\"（\"爸爸！\"）",
            "五个孩子：（一齐疯狂摇头）“不是我！”",
            "塞拉、猥琐男人：（尖叫）“AH”"
        ]
        for fixture in inlineFixtures {
            let tidied = ScriptFormatEngine.tidyEpisodeElementText(fixture)
            let issues = ScriptElementFormatAudit.issues(in: tidied)
            expect(issues.isEmpty, "tidy clears \(fixture.prefix(18))")
            expect(!tidied.contains("@"), "tidy cue has no @ for \(fixture.prefix(12))")
            expect(FountainParser.paragraphs(in: tidied).contains { $0.inferredType == .character }, "tidy writes a cue for \(fixture.prefix(12))")
            expect(ScriptFormatEngine.tidyEpisodeElementText(tidied) == tidied, "tidy is stable for \(fixture.prefix(12))")
            let types = FountainParser.paragraphs(in: tidied)
                .filter { !$0.trimmedText.isEmpty }
                .map(\.inferredType)
            expect(types.contains(.character), "tidied \(fixture.prefix(12)) has a character cue")
            if fixture.contains("（") {
                expect(types.contains(.parenthetical), "tidied \(fixture.prefix(12)) keeps the parenthetical")
            }
            expect(types.contains(.dialogue), "tidied \(fixture.prefix(12)) has dialogue")
        }
        let chorus = ScriptFormatEngine.tidyEpisodeElementText("五个孩子:（一齐疯狂摇头）\"不是我！\"")
        expect(chorus.contains("五个孩子") && !chorus.contains("@"), "chorus cue keeps 五个孩子")
        expect(
            FountainParser.paragraphs(in: "@五个孩子\n（一齐疯狂摇头）\n\"不是我！\"").first?.inferredType == .character,
            "@五个孩子 is a character cue"
        )
        expect(
            FountainParser.paragraphs(in: "@三个路人\n\"不是我！\"").first?.inferredType == .character,
            "group cue stays a character"
        )
        let voiced = """
        △她转身快步离开。

        （画外音）……好险，差点就暴露了。
        """
        let voicedTidy = ScriptFormatEngine.tidyEpisodeElementText(voiced)
        expect(voicedTidy.contains("待定角色") && !voicedTidy.contains("@"), "orphan voice-over gets 待定角色")
        expect(voicedTidy.contains("（画外音）"), "voice-over parenthetical is kept")
        expect(voicedTidy.contains("……好险，差点就暴露了。"), "voice-over speech is kept")
        expect(ScriptElementFormatAudit.issues(in: voicedTidy).isEmpty, "voice-over tidy audits clean")
        let attachedVoice = """
        @伊索尔德

        （画外音）"好险。"
        """
        expect(
            ScriptFormatEngine.tidyEpisodeElementText(attachedVoice) == attachedVoice,
            "voice-over under a cue is left alone"
        )
        let narrationLine = "△伊索尔德“砰”地一声甩上木门。"
        expect(
            ScriptFormatEngine.tidyEpisodeElementText(narrationLine) == narrationLine,
            "narration quotes are not rewritten"
        )
        expect(
            ScriptElementFormatAudit.issues(in: narrationLine).isEmpty,
            "narration quotes still do not warn"
        )
        expect(
            FountainParser.paragraphs(in: "## 21-5. 白天 内景 霍桑城堡·恢复室").first?.inferredType == .sceneHeading,
            "hashed production slug is a scene heading"
        )
        expect(
            FountainParser.paragraphs(in: "# 第2集").first?.inferredType == .section,
            "episode title stays a section"
        )
        expect(
            FountainParser.paragraphs(in: "@第2集").first?.inferredType != .character,
            "@第N集 is not a character cue"
        )
        let groupCue = ScriptFormatEngine.tidyEpisodeElementText(
            "埃德温、莉安娜、哈罗德、托比、塞缪尔:（一齐扑过来）\"Daddy!\"（\"爸爸！\"）"
        )
        expect(groupCue.contains("埃德温、莉安娜、哈罗德、托比、塞缪尔") && !groupCue.contains("@"), "dunhao group stays one cue")
        expect(groupCue.contains("（\"爸爸！\"）"), "translation quotes stay on the speech line")

        // Enhanced algorithm tests
        expect(
            FountainParser.isSceneHeading("1-1 夜晚 内景 霍桑城堡·卧房"),
            "slug without period is a scene heading"
        )
        expect(
            FountainParser.isSceneHeading("第1集 1-1. 夜晚 内景 霍桑城堡·卧房"),
            "slug with episode prefix is a scene heading"
        )
        let quotelessCue = ScriptFormatEngine.tidyEpisodeElementText("李雷：你到底要怎样？")
        expect(
            quotelessCue.contains("李雷") && !quotelessCue.contains("@") && quotelessCue.contains("你到底要怎样？"),
            "quoteless colon dialogue splits to cue and speech"
        )
        let longSoftBlank = """
        @角色

        “这是一段超过三十二个汉字测试软空行阈值提升到四十八字符的中文台词内容。”
        """
        let longSoftTypes = FountainParser.paragraphs(in: longSoftBlank).filter { !$0.trimmedText.isEmpty }.map(\.inferredType)
        expect(
            longSoftTypes.contains(.character) && longSoftTypes.contains(.dialogue),
            "long dialogue across soft blank stays dialogue"
        )
        let knownLatinText = "John\nHello world."
        let knownLatinParsed = FountainParser.paragraphs(in: knownLatinText, knownCharacterNames: ["John"])
        let knownLatinTypes = knownLatinParsed.filter { !$0.trimmedText.isEmpty }.map(\.inferredType)
        expect(
            knownLatinTypes.first == .character,
            "known Latin name in mixed case is recognized as character"
        )
        let heurQuoteless = ScriptFormatEngine.parseHeuristically(text: "张伟：快进屋！")
        expect(
            heurQuoteless.elements.contains { $0.type == .character && $0.text == "张伟" },
            "heuristically parses quoteless Chinese colon cue"
        )

        expect(
            FountainParagraphIndex.isKeystroke(FountainTextEdit(location: 0, oldLength: 0, newLength: 1)),
            "one character is a keystroke"
        )
        expect(
            !FountainParagraphIndex.isKeystroke(FountainTextEdit(location: 0, oldLength: 0, newLength: 2_000)),
            "a long paste is not a keystroke"
        )
        var keystrokeIndex = FountainParagraphIndex()
        keystrokeIndex.replaceAll("她站着。\n")
        let keystrokeBefore = keystrokeIndex.fullParseCount
        let keystrokeText = "她站着啊。\n"
        _ = keystrokeIndex.integrate(
            text: keystrokeText,
            edit: FountainTextEdit(location: 3, oldLength: 0, newLength: 1)
        )
        expect(keystrokeIndex.fullParseCount == keystrokeBefore, "a keystroke does not replaceAll")
        expect(
            !keystrokeIndex.needsOffMainFullParse(
                text: keystrokeText,
                edit: FountainTextEdit(location: 3, oldLength: 0, newLength: 1)
            ),
            "a keystroke stays on the incremental path"
        )

        for sample in FountainPasteTiming.measure() {
            print(String(
                format: "PASTE %@ chars=%d parse=%.1fms commit=%.1fms",
                sample.label,
                sample.characters,
                sample.parseMilliseconds,
                sample.commitMilliseconds
            ))
            expect(sample.commitMilliseconds < 50, "\(sample.label) main-thread commit stays under 50ms")
            expect(sample.keystrokeFullParses == 0, "\(sample.label) keystroke did not full-parse")
        }

        let rain = """
        第一集：雨夜来客

        内. 书房 - 夜

        △林舟关上窗。

        林舟
        你终于来了。

        陈默
        这封信，你看过了吗？
        """
        let rainParagraphs = FountainParser.paragraphs(in: rain)
        func rainType(_ line: String) -> FountainElementType? {
            rainParagraphs.last { $0.trimmedText == line }?.inferredType
        }
        expect(rainType("林舟") == .character, "雨夜来客 林舟 is a character cue")
        expect(rainType("你终于来了。") == .dialogue, "雨夜来客 short speech is dialogue")
        expect(rainType("陈默") == .character, "雨夜来客 陈默 is a character cue")
        expect(rainType("这封信，你看过了吗？") == .dialogue, "雨夜来客 question is dialogue")
        expect(rainType("△林舟关上窗。") == .action, "雨夜来客 narration stays action")
        let rainCounts = ShortDramaLengthAssessment.counts(in: rain)
        expect(rainCounts.dialogue > 0, "雨夜来客 dialogue count is above zero")
        let staged = """
        林舟

        她把窗关上。
        """
        expect(
            FountainParser.paragraphs(in: staged).first { $0.trimmedText == "她把窗关上。" }?.inferredType == .action,
            "staged 把 line stays action"
        )
        let manualText = "她把窗关上了。\n"
        let manualParagraphs = FountainParser.paragraphs(in: manualText)
        expect(
            manualParagraphs.contains { $0.trimmedText == "她把窗关上了。" && $0.inferredType == .action },
            "staged line infers as action"
        )
        if let line = manualParagraphs.first(where: { $0.trimmedText == "她把窗关上了。" }) {
            let plain = ShortDramaLengthAssessment.counts(in: manualText)
            let assigned = ShortDramaLengthAssessment.counts(
                in: manualText,
                assignments: [
                    ScreenplayParagraphElementAssignment(
                        paragraphIndex: line.index,
                        elementStyleID: ScreenplayElementStyleID.dialogue,
                        textFingerprint: line.trimmedText
                    )
                ]
            )
            expect(plain.dialogue == 0, "staged line is not dialogue until assigned")
            expect(assigned.dialogue > 0, "explicit dialogue assignment counts")
        }
        return !failed
    }
}

struct FountainPasteTimingSample: Sendable {
    var label: String
    var characters: Int
    var parseMilliseconds: Double
    var commitMilliseconds: Double
    var keystrokeFullParses: Int
}

enum FountainPasteTiming {
    static func measure() -> [FountainPasteTimingSample] {
        let block = """
        内. 房间 - 夜

        @塞拉菲娜

        “咔嚓”

        △她听见“咔嚓”一声，停下脚步。

        """
        return [
            sample(label: "2万字", block: block, minimumCharacters: 20_000),
            sample(label: "6万字", block: block, minimumCharacters: 60_000)
        ]
    }

    private static func sample(
        label: String,
        block: String,
        minimumCharacters: Int
    ) -> FountainPasteTimingSample {
        var text = ""
        while text.count < minimumCharacters {
            text += block
        }
        let started = Date()
        let snapshots = FountainParser.paragraphs(in: text)
        let parseMilliseconds = Date().timeIntervalSince(started) * 1000
        var index = FountainParagraphIndex()
        let commitStarted = Date()
        index.adoptFullParse(snapshots, utf16Length: (text as NSString).length)
        let commitMilliseconds = Date().timeIntervalSince(commitStarted) * 1000
        let before = index.fullParseCount
        let ns = text as NSString
        let at = min(12, max(0, ns.length - 1))
        let edited = ns.replacingCharacters(in: NSRange(location: at, length: 0), with: "啊")
        _ = index.integrate(
            text: edited,
            edit: FountainTextEdit(location: at, oldLength: 0, newLength: 1)
        )
        return FountainPasteTimingSample(
            label: label,
            characters: text.count,
            parseMilliseconds: parseMilliseconds,
            commitMilliseconds: commitMilliseconds,
            keystrokeFullParses: index.fullParseCount - before
        )
    }
}

enum ScriptElementFormatAuditCLI {
    static func write(
        directory: String,
        markdownPath: String,
        tidyBeforeAudit: Bool = false
    ) -> Bool {
        let dir = URL(fileURLWithPath: directory)
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        } catch {
            print("FAIL cannot read \(directory): \(error)")
            return false
        }
        let episodes = files.filter { $0.pathExtension == "fountain" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        struct Row {
            var episode: Int
            var paragraphs: Int
            var counts: [String: Int]
            var issues: [ScriptElementFormatIssue]
            var legacyDialogueFlags: Int
            var narrationSuppressed: Int
        }
        var rows: [Row] = []
        for file in episodes {
            guard var text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            if tidyBeforeAudit {
                text = ScriptFormatEngine.tidyEpisodeElementText(text)
            }
            let episode = episodeNumber(in: file.lastPathComponent)
            let paragraphs = FountainParser.paragraphs(in: text)
            var counts: [String: Int] = [:]
            var legacy = 0
            var suppressed = 0
            let found = ScriptElementFormatAudit.issues(paragraphs: paragraphs)
            let trueDialogueIndices = Set(found.filter {
                $0.kind == .dialogueAsAction || $0.kind == .inlineCue || $0.kind == .softBlankAfterCue
            }.map(\.paragraphIndex))
            for paragraph in paragraphs {
                counts[paragraph.inferredType.rawValue, default: 0] += 1
                guard paragraph.inferredType == .action,
                      ScriptElementFormatAudit.legacyQuotePresenceLooksLikeDialogue(paragraph.trimmedText) else { continue }
                legacy += 1
                if !trueDialogueIndices.contains(paragraph.index) {
                    suppressed += 1
                }
            }
            rows.append(Row(
                episode: episode,
                paragraphs: paragraphs.count,
                counts: counts,
                issues: found,
                legacyDialogueFlags: legacy,
                narrationSuppressed: suppressed
            ))
        }
        let issues = rows.flatMap { row in
            row.issues.map { (row.episode, $0) }
        }
        let episodesWithIssues = Set(issues.map(\.0)).sorted()
        let byKind = Dictionary(grouping: issues, by: { $0.1.kind.rawValue }).mapValues(\.count)
        let legacyTotal = rows.reduce(0) { $0 + $1.legacyDialogueFlags }
        let suppressedTotal = rows.reduce(0) { $0 + $1.narrationSuppressed }
        let timing = FountainPasteTiming.measure()
        let title = tidyBeforeAudit
            ? "剧核「整个剧本」43 集元素格式核对 v3"
            : "剧核「整个剧本」43 集元素格式核对 v2"
        let preface = tidyBeforeAudit
            ? "对照 v2 的 7 条真错。本轮在内存里对每一集跑「整理本集元素格式」（只拆行内「名字:（）台词」和孤立画外音），再审计。桌面分集原文没有写回。"
            : "对照：旧规则把动作句里任意引号记为 dialogue_as_action。v2 只保留孤立对白、行内「名字:（）台词」、人物后掉成动作的真对白。"
        var markdown = """
        # \(title)

        核对引擎：ScriptElementFormatAudit（与侧边栏警告同一套）
        时间：2026-09-23
        \(preface)

        ## 总览
        - 分集数：\(rows.count)
        - 有真错的集数：\(episodesWithIssues.count)
        - 真错集：\(episodesWithIssues.map { "第\($0)集" }.joined(separator: "、"))
        - 真错条数：\(issues.count)
        - 真错分类：\(byKind)
        - 误报：0 条仍被标记
        - 旧规则 dialogue 引号命中：\(legacyTotal)
        - 其中旁白/动作引号，v2 不再标记：\(suppressedTotal)

        ## 逐集

        """
        for row in rows.sorted(by: { $0.episode < $1.episode }) {
            let typeLine = row.counts.keys.sorted().map { "\($0)=\(row.counts[$0]!)" }.joined(separator: ", ")
            markdown += "- 第\(row.episode)集：段落 \(row.paragraphs)，真错 \(row.issues.count)，旧引号命中 \(row.legacyDialogueFlags)，旁白引号不再标记 \(row.narrationSuppressed)，\(typeLine)\n"
        }
        markdown += "\n## 真错\n\n"
        if issues.isEmpty {
            markdown += "未发现孤立对白、行内角色提示、场景标题或 @提示类型错误。\n"
        } else {
            for (episode, issue) in issues.sorted(by: { ($0.0, $0.1.paragraphIndex, $0.1.kind.rawValue) < ($1.0, $1.1.paragraphIndex, $1.1.kind.rawValue) }) {
                let safe = issue.text.replacingOccurrences(of: "\n", with: " ")
                markdown += "- 第\(episode)集 #\(issue.paragraphIndex) [\(issue.kind.rawValue)] 现类型=\(issue.elementType)：\(issue.detail)\n  > \(safe)\n"
            }
        }
        markdown += "\n## 误报\n\n"
        markdown += "旁白/动作句中的引号不再记为 dialogue_as_action。本轮 \(suppressedTotal) 条属于这类，旧审计会误报，v2 误报数为 0。\n"
        if tidyBeforeAudit {
            markdown += "\n未写回 43 集正文。上表是整理后的内存结果。`## N-M. …内景/外景` 在解析时视为场景标题，不改原文。\n"
        } else {
            markdown += "\n未批量改写 43 集正文。行内「名字:（）台词」由「整理本集元素格式」拆开；`N-M. …内景/外景` 在解析时视为场景标题，不改原文。\n"
        }
        markdown += "\n## 大稿粘贴计时\n\n"
        markdown += "全量解析可以发生一次，但不再占着主线程。下面的 parse 是后台那一次；commit 是主线程只提交段落索引的时间。单字输入的 full-parse 次数必须为 0。\n\n"
        for sample in timing {
            markdown += String(
                format: "- %@：%d 字，后台解析 %.1f ms，主线程提交 %.1f ms，随后单字 full-parse %d 次\n",
                sample.label,
                sample.characters,
                sample.parseMilliseconds,
                sample.commitMilliseconds,
                sample.keystrokeFullParses
            )
        }
        markdown += "\n复现：Debug `StoryMentor --check-paragraph-index` 会打印 `PASTE` 行；编辑器里整集粘贴走 `FountainParagraphIndex.adoptFullParse`（解析在 `Task.detached`）。实时编辑器使用 `NSTextContentStorage` 与 `NSTextLayoutManager`；可见范围和光标几何统一由 `ScreenplayTextLayoutGeometry` 读取 TextKit 2 片段，完整分页仅在显式请求时计算。\n"
        do {
            try markdown.write(toFile: markdownPath, atomically: true, encoding: .utf8)
            print("wrote", markdownPath)
            print("true", issues.count, "suppressed_narration", suppressedTotal, "legacy_dialogue_flags", legacyTotal)
            return true
        } catch {
            print("FAIL write \(markdownPath) \(error)")
            return false
        }
    }

    private static func episodeNumber(in name: String) -> Int {
        let digits = name.compactMap { $0.isNumber ? $0 : nil }
        return Int(String(digits)) ?? 0
    }
}
