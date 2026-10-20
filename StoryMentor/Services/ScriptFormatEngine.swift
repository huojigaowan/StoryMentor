import Foundation

public enum ScriptFormatEngine {
    
    // MARK: - Preprocessing

    /// Normalizes raw input text while preserving user prose.
    nonisolated public static func preprocess(rawText: String) -> String {
        var text = rawText
        
        // 1. Convert HTML line breaks <br/>, <br> to newlines
        text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        
        // 2. Remove common timestamp formats like [00:01:23] or 00:00:15 - 00:00:30
        text = text.replacingOccurrences(
            of: "(?m)^\\[?\\d{1,2}:\\d{2}(:\\d{2})?(\\]|\\s*-\\s*\\d{1,2}:\\d{2}(:\\d{2})?\\]?)\\s*",
            with: "",
            options: .regularExpression
        )
        
        // 3. Normalize non-standard carriage returns
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "\r", with: "\n")
        
        // 4. Collapse 3+ consecutive newlines into 2
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Pass 0: Global Entity Mining

    /// Fast O(n) scan that statistically extracts character name candidates
    /// from raw text. Solves CJK 2–4 character name ambiguity by building
    /// a known-names dictionary before the main classification pass.
    ///
    /// Checked: `String.components(separatedBy:)`, `NSRegularExpression` —
    /// Foundation, non-deprecated in macOS 27 SDK.
    nonisolated public static func mineCharacterNames(from rawText: String) -> Set<String> {
        let text = preprocess(rawText: rawText)
        let lines = text.components(separatedBy: .newlines)

        // Frequency map: candidate name → count of occurrences as a cue.
        var frequency: [String: Int] = [:]
        // Scene heading / structural label prefixes that must not become names.
        let structuralPrefixes: Set<String> = [
            "时间", "地点", "场景", "日期", "备注", "说明", "注",
            "内景", "外景", "内", "外", "日", "夜"
        ]

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            // 1. Colon-prefixed: `名字：台词` or `名字: 台词`
            if let sep = trimmed.firstIndex(where: { $0 == ":" || $0 == "：" }) {
                let candidate = trimmed[..<sep]
                    .trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty, candidate.count <= 20 {
                    let parts = candidate.split { $0 == "、" || $0 == "," }
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                    for part in parts where !part.isEmpty && part.count <= 10 {
                        if structuralPrefixes.contains(part) { continue }
                        if FountainParser.actionLikeCJKName(part) { continue }
                        if ScriptEntityTyping.isReservedNonCharacterToken(part) { continue }
                        frequency[part, default: 0] += 1
                    }
                }
            }

            // 2. @-prefixed: `@角色名`
            if trimmed.hasPrefix("@") || trimmed.hasPrefix("^@") {
                let name = FountainParser.strippedCharacterCueName(trimmed)
                if !name.isEmpty, name.count <= 20 {
                    frequency[name, default: 0] += 10  // Strong signal
                }
            }

            // 3. Bracket-wrapped: `【角色名】`
            if trimmed.hasPrefix("【"), let end = trimmed.range(of: "】") {
                let name = String(trimmed[trimmed.index(after: trimmed.startIndex)..<end.lowerBound])
                    .trimmingCharacters(in: .whitespaces)
                if !name.isEmpty, name.count <= 20 {
                    frequency[name, default: 0] += 10  // Strong signal
                }
            }
        }

        // Filter: keep candidates that appear ≥ 2 times as a cue,
        // or appear with @/【】 (already boosted to 10+).
        var mined: Set<String> = []
        for (name, count) in frequency where count >= 2 {
            // Final validation against existing plausibility checks.
            if FountainParser.isPlausibleCharacterName(name)
                || FountainParser.isSpeakerCueName(name) {
                mined.insert(name)
            }
        }
        return mined
    }

    // MARK: - Local Heuristic Parser (Offline & Fast Baseline)

    /// Heuristically converts raw text into standard script elements.
    public static func parseHeuristically(
        text: String,
        knownCharacterNames: Set<String> = []
    ) -> ScriptClassificationResult {
        let cleaned = preprocess(rawText: text)
        let lines = cleaned.components(separatedBy: .newlines)
        
        var elements: [ScriptElementItem] = []
        var warnings: [ScriptConversionWarning] = []
        var lastElementType: ScriptStandardElementType? = nil
        var lastCharacterWasForced = false
        var blanksSinceContent = 0
        var currentElementIndex = 0
        // Auto-mine character names when none are provided.
        let knownNames = knownCharacterNames.isEmpty
            ? mineCharacterNames(from: text).union(knownCharacterNames)
            : knownCharacterNames

        func addElement(_ type: ScriptStandardElementType, _ text: String) {
            let item = ScriptElementItem(index: currentElementIndex, type: type, text: text)
            elements.append(item)
            lastElementType = type
            currentElementIndex += 1
        }

        var i = 0
        while i < lines.count {
            let rawLine = lines[i]
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            
            guard !line.isEmpty else {
                blanksSinceContent += 1
                if blanksSinceContent >= 2 {
                    lastElementType = nil
                    lastCharacterWasForced = false
                }
                i += 1
                continue
            }
            let blanksBeforeLine = blanksSinceContent
            blanksSinceContent = 0

            // Check 1: Scene Heading
            if isSceneHeading(line) {
                let normalizedHeading = normalizeSceneHeading(line)
                addElement(.sceneHeading, normalizedHeading)
                i += 1
                continue
            }

            // Check 2: Transition
            if isTransition(line) {
                addElement(.transition, line)
                i += 1
                continue
            }

            // Check 3b: `名字:（情绪）台词` on one line, including顿号多人.
            if let cue = FountainParser.inlineScreenplayCue(line, knownNames: knownNames) {
                lastCharacterWasForced = true
                addElement(.character, cue.name)
                if let parenthetical = cue.parenthetical {
                    addElement(.parenthetical, parenthetical)
                }
                if let speech = cue.speech, !speech.isEmpty {
                    addElement(.dialogue, stripQuotes(speech))
                }
                i += 1
                continue
            }

            // Check 3: Parenthetical (alone on a line)
            if isParenthetical(line) {
                let inner = stripParentheses(line)
                if lastElementType == .character || lastElementType == .dialogue {
                    addElement(.parenthetical, "(\(inner))")
                    if inner.count > 30 {
                        warnings.append(ScriptConversionWarning(
                            index: currentElementIndex - 1,
                            message: "段落 \(currentElementIndex)：括号提示过长（\(inner.count) 字），建议拆分至动作描述"
                        ))
                    }
                    i += 1
                    continue
                }
            }

            // Check 4: Character followed by Dialogue (e.g. "NAME:" or "【NAME】" or standalone NAME)
            if let (charName, dialoguePart) = extractCharacterAndDialogue(line) {
                lastCharacterWasForced = true
                addElement(.character, charName)
                if let diag = dialoguePart, !diag.isEmpty {
                    addElement(.dialogue, diag)
                }
                i += 1
                continue
            }

            // Check 5: Quoted dialogue without explicit character.
            // A narration sentence that only contains quotes is not this case.
            if FountainParser.isStandaloneQuotedDialogue(line) {
                let dialogueText = stripQuotes(line)
                let continuesCue = (lastElementType == .character || lastElementType == .parenthetical)
                    && blanksBeforeLine <= 1
                if !continuesCue {
                    // Orphan dialogue: insert a placeholder character or infer from context
                    let placeholderName = inferCharacterName(from: elements) ?? "待定角色"
                    addElement(.character, placeholderName)
                    lastCharacterWasForced = false
                    warnings.append(ScriptConversionWarning(
                        index: currentElementIndex - 1,
                        message: "段落 \(currentElementIndex)：对白前补角色名，已标注为“\(placeholderName)”，请确认"
                    ))
                }
                addElement(.dialogue, dialogueText)
                i += 1
                continue
            }

            // Check 5b: （低声）“你好” is parenthetical + speech, never one parenthetical.
            if let split = FountainParser.parentheticalSpeechSplit(line) {
                let continuesCue = (lastElementType == .character || lastElementType == .parenthetical)
                    && blanksBeforeLine <= 1
                if !continuesCue {
                    let placeholderName = inferCharacterName(from: elements) ?? "待定角色"
                    addElement(.character, placeholderName)
                    lastCharacterWasForced = false
                    warnings.append(ScriptConversionWarning(
                        index: currentElementIndex - 1,
                        message: "段落 \(currentElementIndex)：对白前补角色名，已标注为“\(placeholderName)”，请确认"
                    ))
                }
                addElement(.parenthetical, split.parenthetical)
                addElement(.dialogue, stripQuotes(split.speech))
                i += 1
                continue
            }

            // Check 6: Standalone Character line if followed by dialogue or speech
            if isStandaloneCharacter(line, lines: lines, index: i, knownNames: knownNames),
               let cue = standaloneCue(line, lines: lines, index: i, knownNames: knownNames) {
                lastCharacterWasForced = cue.forced
                addElement(.character, cue.name)
                i += 1
                continue
            }

            // Check 7: Speech that still belongs to the open character cue.
            if continuesOpenSpeech(
                line,
                lastElementType: lastElementType,
                blanksBeforeLine: blanksBeforeLine,
                lastCharacterWasForced: lastCharacterWasForced
            ) {
                addElement(.dialogue, line)
                i += 1
                continue
            }

            // Default: Action
            addElement(.action, line)
            i += 1
        }

        // Apply L1 Post-Validation
        let repaired = enforceHardRules(elements: elements, existingWarnings: warnings)
        return repaired
    }

    // MARK: - L1 Hard Rules Validation & Repair

    /// Enforces L1 screenplay rules on elements:
    /// 1. Dialogue must follow Character.
    /// 2. Scene Heading must exist; if none, prefix with standard default.
    /// 3. Parenthetical must not exceed 40 characters without warning.
    public static func enforceHardRules(
        elements: [ScriptElementItem],
        existingWarnings: [ScriptConversionWarning] = []
    ) -> ScriptClassificationResult {
        var repairedElements: [ScriptElementItem] = []
        var allWarnings = existingWarnings
        var lastType: ScriptStandardElementType? = nil
        var newIndex = 0

        // Ensure at least one scene heading exists
        let hasSceneHeading = elements.contains { $0.type == .sceneHeading }
        if !hasSceneHeading && !elements.isEmpty {
            let defaultHeading = ScriptElementItem(index: newIndex, type: .sceneHeading, text: "内. 场景 1 - 日")
            repairedElements.append(defaultHeading)
            newIndex += 1
            lastType = .sceneHeading
            allWarnings.append(ScriptConversionWarning(
                index: 0,
                message: "原文缺少场景标题，已自动添加标准开场“内. 场景 1 - 日”"
            ))
        }

        for item in elements {
            var current = item
            current.index = newIndex

            switch current.type {
            case .dialogue:
                if lastType != .character && lastType != .parenthetical {
                    let looksLikeSpeech = isQuotedDialogue(current.text)
                    if looksLikeSpeech {
                        let orphanChar = ScriptElementItem(
                            index: newIndex,
                            type: .character,
                            text: "待定角色"
                        )
                        repairedElements.append(orphanChar)
                        newIndex += 1
                        allWarnings.append(ScriptConversionWarning(
                            index: newIndex - 1,
                            message: "段落 \(newIndex)：对白前缺少角色名，已补全“待定角色”占位"
                        ))
                    } else {
                        // 动作句被误标成对白时，不要再插一个假人物。
                        current.type = .action
                        current.index = newIndex
                        repairedElements.append(current)
                        newIndex += 1
                        lastType = .action
                        continue
                    }
                }
                current.index = newIndex
                repairedElements.append(current)
                newIndex += 1
                lastType = .dialogue

            case .parenthetical:
                if lastType != .character && lastType != .dialogue {
                    // Parenthetical without character: convert to action
                    current.type = .action
                    current.index = newIndex
                    repairedElements.append(current)
                    newIndex += 1
                    lastType = .action
                } else {
                    current.index = newIndex
                    repairedElements.append(current)
                    newIndex += 1
                    lastType = .parenthetical
                    
                    let inner = stripParentheses(current.text)
                    if inner.count > 30 {
                        allWarnings.append(ScriptConversionWarning(
                            index: newIndex - 1,
                            message: "段落 \(newIndex)：括号提示过长（\(inner.count) 字），建议拆分至动作描述"
                        ))
                    }
                }

            case .sceneHeading:
                current.text = normalizeSceneHeading(current.text)
                current.index = newIndex
                repairedElements.append(current)
                newIndex += 1
                lastType = .sceneHeading

            case .character:
                current.text = normalizeCharacterName(current.text)
                if FountainParser.isPlausibleCharacterName(current.text)
                    || FountainParser.isSpeakerCueName(current.text)
                    || isMultiSpeakerName(current.text) {
                    current.index = newIndex
                    repairedElements.append(current)
                    newIndex += 1
                    lastType = .character
                } else {
                    current.type = .action
                    current.index = newIndex
                    repairedElements.append(current)
                    newIndex += 1
                    lastType = .action
                    allWarnings.append(ScriptConversionWarning(
                        index: newIndex - 1,
                        message: "段落 \(newIndex)：动作句不能作为角色名，已改标为动作"
                    ))
                }

            case .action:
                current.index = newIndex
                repairedElements.append(current)
                newIndex += 1
                lastType = .action

            case .transition:
                current.index = newIndex
                repairedElements.append(current)
                newIndex += 1
                lastType = .transition
            }
        }

        return ScriptClassificationResult(elements: repairedElements, warnings: allWarnings)
    }

    // MARK: - Fountain & Assignment Generation

    struct FormattedScriptDelivery {
        let fountainText: String
        let assignments: [ScreenplayParagraphElementAssignment]
        let classification: ScriptClassificationResult
    }

    /// Converts classification result into editable Fountain text and explicit element assignments.
    static func assembleFountainScript(
        from classification: ScriptClassificationResult
    ) -> FormattedScriptDelivery {
        let dialogueGroup: Set<ScriptStandardElementType> = [.character, .parenthetical, .dialogue]
        let hasRealHeading = classification.elements.contains {
            $0.type == .sceneHeading
                && !FountainParser.isPlaceholderSceneHeading(normalizeSceneHeading($0.text))
        }
        var rendered: [String] = []
        var emitted: [(type: ScriptStandardElementType, line: String)] = []

        for element in classification.elements {
            let cleanText = element.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanText.isEmpty else { continue }

            var renderedLine = cleanText
            var assignmentType = element.type

            switch element.type {
            case .sceneHeading:
                renderedLine = normalizeSceneHeading(cleanText)
                if FountainParser.isPlaceholderSceneHeading(renderedLine), hasRealHeading {
                    continue
                }
            case .character:
                let name = normalizeCharacterName(cleanText)
                if isEpisodeTitleName(name) {
                    // Never emit @第N集 — keep as a section/title line.
                    assignmentType = .action
                    renderedLine = name
                    break
                }
                let keepAsCharacter = FountainParser.isPlausibleCharacterName(name)
                    || isMultiSpeakerName(name)
                    || FountainParser.isSpeakerCueName(name)
                    || FountainParser.isForcedCharacterCue(cleanText)
                if !keepAsCharacter {
                    assignmentType = .action
                    renderedLine = cleanText
                    break
                }
                renderedLine = name
            case .parenthetical:
                renderedLine = normalizeParenthetical(cleanText)
            case .dialogue:
                renderedLine = cleanText
            case .transition:
                if !cleanText.hasSuffix("TO:") && !cleanText.hasPrefix(">") {
                    renderedLine = "> \(cleanText)"
                }
            case .action:
                renderedLine = cleanText
            }

            if let previous = emitted.last {
                let grouped = dialogueGroup.contains(previous.type) && dialogueGroup.contains(assignmentType)
                rendered.append(grouped ? "\n" : "\n\n")
            }
            rendered.append(renderedLine)
            emitted.append((assignmentType, renderedLine))
        }

        let fountainText = rendered.joined()
        let snapshots = FountainParser.paragraphs(in: fountainText).filter { !$0.trimmedText.isEmpty }
        var assignments: [ScreenplayParagraphElementAssignment] = []
        assignments.reserveCapacity(min(snapshots.count, emitted.count))
        for (paragraph, element) in zip(snapshots, emitted) {
            guard paragraph.trimmedText == element.line.trimmingCharacters(in: .whitespacesAndNewlines) else { break }
            assignments.append(ScreenplayParagraphElementAssignment(
                paragraphIndex: paragraph.index,
                elementStyleID: element.type.elementStyleID,
                textFingerprint: paragraph.trimmedText
            ))
        }
        return FormattedScriptDelivery(
            fountainText: fountainText,
            assignments: assignments,
            classification: classification
        )
    }

    // MARK: - Helper Matchers

    private static func isSceneHeading(_ line: String) -> Bool {
        FountainParser.isSceneHeading(line)
    }

    private static func normalizeSceneHeading(_ line: String) -> String {
        if let localized = FountainParser.localizedSceneHeading(line) {
            return localized
        }
        return line.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isTransition(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let transitions = [
            "CUT TO:", "FADE IN:", "FADE OUT.", "DISSOLVE TO:",
            "SMASH CUT TO:", "MATCH CUT TO:", "切至：", "切至", "淡入", "淡出", "化至"
        ]
        return transitions.contains { trimmed.hasPrefix($0) || trimmed.hasSuffix($0) } || line.hasPrefix(">")
    }

    private static func isParenthetical(_ line: String) -> Bool {
        // （低声）"hello" is parenthetical + dialogue, not one parenthetical.
        FountainParser.isClosedParenthetical(line)
    }

    private static func stripParentheses(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if (text.hasPrefix("(") && text.hasSuffix(")")) || (text.hasPrefix("（") && text.hasSuffix("）")) {
            text = String(text.dropFirst().dropLast())
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Keep the author's bracket style; never rewrite （…） into ASCII (…).
    private static func normalizeParenthetical(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if (trimmed.hasPrefix("（") && trimmed.hasSuffix("）"))
            || (trimmed.hasPrefix("(") && trimmed.hasSuffix(")")) {
            return trimmed
        }
        let stripped = stripParentheses(trimmed)
        return "（" + stripped + "）"
    }

    private static func isEpisodeTitleName(_ name: String) -> Bool {
        name.range(of: #"^第\s*\d+\s*集$"#, options: .regularExpression) != nil
    }

    private static func isMultiSpeakerName(_ name: String) -> Bool {
        let parts = name
            .split { $0 == "、" || $0 == "," }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.count >= 2 && parts.allSatisfy { FountainParser.isPlausibleCharacterName($0) }
    }

    private static func isQuotedDialogue(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.hasPrefix("“") && trimmed.hasSuffix("”"))
            || (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""))
            || (trimmed.hasPrefix("「") && trimmed.hasSuffix("」"))
    }

    private static func stripQuotes(_ line: String) -> String {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairs: [(String, String)] = [("“", "”"), ("\"", "\""), ("「", "」")]
        for (open, close) in pairs {
            if text.hasPrefix(open) && text.hasSuffix(close) && text.count >= 2 {
                text = String(text.dropFirst(open.count).dropLast(close.count))
                break
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractCharacterAndDialogue(_ line: String) -> (String, String?)? {
        let separators = [":", "：", "——", " - "]
        for sep in separators {
            if let range = line.range(of: sep) {
                let namePart = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let diagPart = String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                let name = normalizeCharacterName(namePart)
                if ScriptEntityTyping.isCueCharacterName(name) {
                    return (name, diagPart.isEmpty ? nil : stripQuotes(diagPart))
                }
            }
        }
        // Check brackets like 【角色名】对白
        if line.hasPrefix("【"), let endRange = line.range(of: "】") {
            let namePart = String(line[line.index(after: line.startIndex)..<endRange.lowerBound])
            let restPart = String(line[endRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            let name = normalizeCharacterName(namePart)
            guard ScriptEntityTyping.isCueCharacterName(name) else { return nil }
            return (name, restPart.isEmpty ? nil : stripQuotes(restPart))
        }
        return nil
    }

    private static func isStandaloneCharacter(
        _ line: String,
        lines: [String],
        index: Int,
        knownNames: Set<String> = []
    ) -> Bool {
        standaloneCue(line, lines: lines, index: index, knownNames: knownNames) != nil
    }

    private static func standaloneCue(
        _ line: String,
        lines: [String],
        index: Int,
        knownNames: Set<String> = []
    ) -> (name: String, forced: Bool)? {
        if isQuotedDialogue(line) { return nil }
        let forced = FountainParser.isForcedCharacterCue(line)
        let name = normalizeCharacterName(line)
        guard FountainParser.isPlausibleCharacterName(name) else { return nil }
        if forced { return (name, true) }

        let allCaps = FountainParser.isAllCapsLatinToken(line)
        let known = FountainParser.isKnownCharacterName(name, extras: knownNames)
        guard known || FountainParser.isCharacterCue(line) || allCaps else { return nil }
        guard let upcoming = upcomingContent(in: lines, after: index) else {
            if allCaps { return nil }
            return known && !allCaps ? (name, false) : nil
        }
        if upcoming.blanks > 1 { return nil }
        if FountainParser.isOwnCharacterCue(upcoming.line) { return nil }
        let attaches = FountainParser.isDialogueStateLine(
            upcoming.line,
            acrossBlank: upcoming.blanks == 1
        ) || (allCaps && upcoming.blanks == 0 && !FountainParser.closesDialogue(upcoming.line))
        guard attaches else {
            if allCaps { return nil }
            return known && !allCaps ? (name, false) : nil
        }
        return (name, allCaps && upcoming.blanks == 0)
    }

    private static func upcomingContent(
        in lines: [String],
        after index: Int
    ) -> (line: String, blanks: Int)? {
        var blanks = 0
        var cursor = index + 1
        while cursor < lines.count {
            let trimmed = lines[cursor].trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                blanks += 1
                if blanks > 1 { return nil }
                cursor += 1
                continue
            }
            return (trimmed, blanks)
        }
        return nil
    }

    private static func continuesOpenSpeech(
        _ line: String,
        lastElementType: ScriptStandardElementType?,
        blanksBeforeLine: Int,
        lastCharacterWasForced: Bool
    ) -> Bool {
        guard lastElementType == .character || lastElementType == .parenthetical else {
            return false
        }
        guard blanksBeforeLine <= 1 else { return false }
        if FountainParser.closesDialogue(line) || FountainParser.isForcedCharacterCue(line) {
            return false
        }
        if isSceneHeading(line) || isTransition(line) { return false }
        if blanksBeforeLine == 1 {
            return FountainParser.isDialogueStateLine(line, acrossBlank: true)
        }
        if lastElementType == .parenthetical || lastCharacterWasForced {
            return true
        }
        return FountainParser.isDialogueStateLine(line, acrossBlank: false)
    }

    private static func normalizeCharacterName(_ name: String) -> String {
        var clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("@") {
            clean = String(clean.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        if clean.hasPrefix("【") && clean.hasSuffix("】") {
            clean = String(clean.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        // If English, uppercase it
        if clean.rangeOfCharacter(from: CharacterSet.letters) != nil && clean.unicodeScalars.allSatisfy({ $0.isASCII }) {
            return clean.uppercased()
        }
        return clean
    }

    /// Drops the single empty line between a cue and its speech, and gives an
    /// orphan quote a character cue. Returns nil when the paste needs no change.
    public static func tidyPastedScreenplay(
        _ raw: String,
        precedingCharacterName: String?
    ) -> String? {
        guard raw.contains("\n") || raw.contains("\r") else { return nil }
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let minedNames = mineCharacterNames(from: normalized)
        let lines = normalized.components(separatedBy: "\n")
        var output: [String] = []
        var pendingBlanks: [String] = []
        var lastKind: PasteKind = .other
        var lastName = precedingCharacterName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var changed = normalized != raw

        func emitBlanks() {
            output.append(contentsOf: pendingBlanks)
            pendingBlanks.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                pendingBlanks.append(line)
                continue
            }
            let quoted = FountainParser.isStandaloneQuotedDialogue(trimmed)
            let parenthetical = isParenthetical(trimmed)
            let parenSpeech = FountainParser.parentheticalSpeechSplit(trimmed) != nil
            let cue = FountainParser.isForcedCharacterCue(trimmed)
                || FountainParser.isCharacterCue(trimmed)
            let softSpeech = lastKind == .character
                && pendingBlanks.count == 1
                && (quoted || parenthetical || FountainParser.isDialogueStateLine(trimmed, acrossBlank: true))
            if softSpeech {
                pendingBlanks.removeAll()
                changed = true
            }
            emitBlanks()

            if let cue = FountainParser.inlineScreenplayCue(trimmed, knownNames: minedNames) {
                output.append(cue.name)
                if let parenthetical = cue.parenthetical {
                    output.append(parenthetical)
                }
                if let speech = cue.speech, !speech.isEmpty {
                    output.append(speech)
                }
                changed = true
                lastKind = .dialogue
                lastName = cue.name
                continue
            }

            if (quoted || parenSpeech) && lastKind != .character && lastKind != .parenthetical {
                let cueName = (lastName?.isEmpty == false ? lastName! : "待定角色")
                output.append(cueName)
                changed = true
                lastKind = .character
                lastName = cueName
            }

            if cue {
                let name = FountainParser.strippedCharacterCueName(trimmed)
                let rendered = trimmed.hasSuffix("^") ? "\(name) ^" : name
                output.append(rendered.isEmpty ? line : rendered)
                if rendered != trimmed { changed = true }
                lastKind = .character
                if !name.isEmpty { lastName = name }
            } else {
                output.append(line)
            }
            if !cue {
                if parenthetical && (lastKind == .character || lastKind == .dialogue) {
                    lastKind = .parenthetical
                } else if lastKind == .character || lastKind == .parenthetical {
                    lastKind = .dialogue
                } else {
                    lastKind = .other
                }
            }
        }
        output.append(contentsOf: pendingBlanks)
        guard changed else { return nil }
        return output.joined(separator: "\n")
    }

    /// Splits only the lines the element audit still flags: inline
    /// `名字:（）台词` (顿号群戏、中英冒号、弯直引号) and orphan
    /// `（画外音）…` / standalone quotes. Every other line stays put.
    /// Returns the original string when nothing needs a split.
    public static func tidyEpisodeElementText(_ raw: String) -> String {
        let mined = mineCharacterNames(from: raw)
        let paragraphs = FountainParser.paragraphs(in: raw, knownCharacterNames: mined)
        let flagged = ScriptElementFormatAudit.issues(paragraphs: paragraphs, knownNames: mined).filter {
            $0.kind == .inlineCue || $0.kind == .dialogueAsAction
        }
        guard !flagged.isEmpty else { return raw }
        let byIndex = Dictionary(uniqueKeysWithValues: paragraphs.map { ($0.index, $0) })
        var edits: [(NSRange, String)] = []
        var seen = Set<Int>()
        for issue in flagged {
            guard seen.insert(issue.paragraphIndex).inserted,
                  let paragraph = byIndex[issue.paragraphIndex] else { continue }
            guard let replacement = replacement(forFlaggedLine: paragraph.trimmedText, knownNames: mined) else { continue }
            edits.append((paragraph.utf16Range, replacement + lineTerminator(of: paragraph.rawText)))
        }
        guard !edits.isEmpty else { return raw }
        var text = raw
        for edit in edits.sorted(by: { $0.0.location > $1.0.location }) {
            guard let range = Range(edit.0, in: text) else { continue }
            text.replaceSubrange(range, with: edit.1)
        }
        return text
    }

    private static func replacement(forFlaggedLine line: String, knownNames: Set<String> = []) -> String? {
        if let cue = FountainParser.inlineScreenplayCue(line, knownNames: knownNames) {
            return renderedInlineCue(cue)
        }
        if let split = FountainParser.parentheticalSpeechSplit(line) {
            return ["待定角色", split.parenthetical, split.speech].joined(separator: "\n")
        }
        if FountainParser.isStandaloneQuotedDialogue(line) {
            return "待定角色\n\(line)"
        }
        return nil
    }

    private static func renderedInlineCue(_ cue: InlineScreenplayCue) -> String {
        var lines = [cue.name]
        if let parenthetical = cue.parenthetical, !parenthetical.isEmpty {
            lines.append(parenthetical)
        }
        if let speech = cue.speech, !speech.isEmpty {
            lines.append(speech)
        }
        return lines.joined(separator: "\n")
    }

    private static func lineTerminator(of rawLine: String) -> String {
        if rawLine.hasSuffix("\r\n") { return "\r\n" }
        if rawLine.hasSuffix("\n") { return "\n" }
        if rawLine.hasSuffix("\r") { return "\r" }
        return ""
    }

    private enum PasteKind {
        case other
        case character
        case parenthetical
        case dialogue
    }

    private static func inferCharacterName(from elements: [ScriptElementItem]) -> String? {
        // Find the last mentioned character
        for elem in elements.reversed() {
            if elem.type == .character {
                return elem.text
            }
        }
        return nil
    }
}

nonisolated public struct ScriptElementFormatIssue: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case dialogueAsAction = "dialogue_as_action"
        case softBlankAfterCue = "soft_blank_after_cue"
        case inlineCue = "inline_cue"
        case parentheticalAsAction = "parenthetical_as_action"
        case sceneAsAction = "scene_as_action"
        case atCueWrongType = "at_cue_wrong_type"
        case episodeTitleOdd = "episode_title_odd"
    }

    public var paragraphIndex: Int
    public var kind: Kind
    public var detail: String
    public var text: String
    public var elementType: String
}

/// Shared by the sidebar and the 43-episode audit. Narration that only
/// contains quotes is not a dialogue warning. A standalone quote with no cue
/// still is.
nonisolated public enum ScriptElementFormatAudit {
    public static func issues(in text: String) -> [ScriptElementFormatIssue] {
        let mined = ScriptFormatEngine.mineCharacterNames(from: text)
        return issues(paragraphs: FountainParser.paragraphs(in: text, knownCharacterNames: mined), knownNames: mined)
    }

    static func issues(
        paragraphs: [FountainParagraphSnapshot],
        knownNames: Set<String> = []
    ) -> [ScriptElementFormatIssue] {
        var softBlankIndices = Set<Int>()
        for index in paragraphs.indices {
            let paragraph = paragraphs[index]
            guard paragraph.inferredType == .character || paragraph.inferredType == .dualDialogue else { continue }
            var cursor = index + 1
            var blanks = 0
            while cursor < paragraphs.count && paragraphs[cursor].trimmedText.isEmpty {
                blanks += 1
                cursor += 1
            }
            guard cursor < paragraphs.count, blanks >= 1 else { continue }
            let next = paragraphs[cursor]
            guard next.inferredType == .action, isOrphanSpeech(next.trimmedText) else { continue }
            softBlankIndices.insert(next.index)
        }

        var issues: [ScriptElementFormatIssue] = []
        for paragraph in paragraphs {
            let text = paragraph.trimmedText
            guard !text.isEmpty else { continue }
            if paragraph.inferredType == .action, FountainParser.inlineScreenplayCue(text, knownNames: knownNames) != nil {
                issues.append(make(
                    paragraph,
                    kind: .inlineCue,
                    detail: "行内「名字:（）台词」仍是动作"
                ))
            } else if paragraph.inferredType == .action, isOrphanSpeech(text) {
                if softBlankIndices.contains(paragraph.index) {
                    issues.append(make(
                        paragraph,
                        kind: .softBlankAfterCue,
                        detail: "人物后的孤立对白掉成了动作"
                    ))
                } else {
                    issues.append(make(
                        paragraph,
                        kind: .dialogueAsAction,
                        detail: "孤立对白被识别为动作"
                    ))
                }
            }
            if paragraph.inferredType == .action,
               FountainParser.isClosedParenthetical(text),
               text.count <= 60 {
                issues.append(make(
                    paragraph,
                    kind: .parentheticalAsAction,
                    detail: "括号提示被识别为动作"
                ))
            }
            if paragraph.inferredType == .action, looksLikeSceneHeading(text) {
                issues.append(make(
                    paragraph,
                    kind: .sceneAsAction,
                    detail: "场景标题形态被识别为动作"
                ))
            }
            if text.hasPrefix("@"), !isCastListMeta(text),
               paragraph.inferredType != .character, paragraph.inferredType != .dualDialogue {
                issues.append(make(
                    paragraph,
                    kind: .atCueWrongType,
                    detail: "@人物提示未被识别为人物"
                ))
            }
            if isEpisodeTitle(text),
               ![FountainElementType.section, .action, .general, .synopsis].contains(paragraph.inferredType) {
                issues.append(make(
                    paragraph,
                    kind: .episodeTitleOdd,
                    detail: "集标题行元素类型异常"
                ))
            }
        }
        return issues
    }

    /// The 2026-09-23 audit treated any quote inside an action line as dialogue.
    /// Kept only so the v2 report can count how many of those were narration noise.
    public static func legacyQuotePresenceLooksLikeDialogue(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("“") || value.hasPrefix("\"") || value.hasPrefix("「") || value.hasPrefix("『") {
            return true
        }
        if value.contains("\"") && value.count > 2 { return true }
        if value.contains("“") && value.count > 2 { return true }
        return false
    }

    private static func isOrphanSpeech(_ line: String) -> Bool {
        if FountainParser.isNarrationWithEmbeddedQuotes(line) { return false }
        if FountainParser.inlineScreenplayCue(line) != nil { return false }
        if FountainParser.isStandaloneQuotedDialogue(line) { return true }
        return FountainParser.parentheticalSpeechSplit(line) != nil
    }

    private static func looksLikeSceneHeading(_ line: String) -> Bool {
        if FountainParser.isSceneHeading(line) { return true }
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.range(of: #"^\d+\s*-\s*\d+\.\s+"#, options: .regularExpression) != nil else {
            return false
        }
        return value.contains("内景") || value.contains("外景") || value.contains("内.") || value.contains("外.")
    }

    private static func isCastListMeta(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return value == "@人物" || value == "@角色" || value == "@出场"
    }

    private static func isEpisodeTitle(_ line: String) -> Bool {
        let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.range(of: #"^(?:#\s*)*第\s*\d+\s*集$"#, options: .regularExpression) != nil
    }

    private static func make(
        _ paragraph: FountainParagraphSnapshot,
        kind: ScriptElementFormatIssue.Kind,
        detail: String
    ) -> ScriptElementFormatIssue {
        ScriptElementFormatIssue(
            paragraphIndex: paragraph.index,
            kind: kind,
            detail: detail,
            text: String(paragraph.trimmedText.prefix(140)),
            elementType: paragraph.inferredType.rawValue
        )
    }
}
