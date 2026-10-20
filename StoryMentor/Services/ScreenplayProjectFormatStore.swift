import Foundation
import SwiftData

@MainActor
enum ScreenplayProjectFormatStore {
    static func configureIfNeeded(_ state: ScreenplayWorkspaceState, for format: StoryProjectFormat) throws {
        var options = state.documentOptionsData.isEmpty ? ScreenplayDocumentOptions()
            : try JSONDecoder().decode(ScreenplayDocumentOptions.self, from: state.documentOptionsData)
        guard options.projectFormat != format else { return }
        // Existing conventional documents keep their custom formatting.
        if options.projectFormat == nil, format == .standard { return }
        options.projectFormat = format
        let defaults = ScreenplayDocumentOptions()
        // 短剧和常规剧本共用 A4 纸张与 Final Draft 标准边距、元素缩进。
        // 短剧只改页眉和 MORE/CONTINUED，不另做一套字体。
        options.pageWidth = defaults.pageWidth
        options.pageHeight = defaults.pageHeight
        options.marginLeft = defaults.marginLeft
        options.marginRight = defaults.marginRight
        options.marginTop = defaults.marginTop
        options.marginBottom = defaults.marginBottom
        options.paperType = defaults.paperType
        options.lineSpacing = "Normal"
        options.automaticMores = format != .shortDrama
        options.automaticContinueds = format != .shortDrama
        options.automaticCharacterContinueds = format != .shortDrama
        options.targetScriptLength = Int(format.targetPages)
        if format == .shortDrama {
            options.headerFontName = "PingFang SC"
            options.headerFontSize = 12
            options.showHeaderOnFirstPage = true
            options.headerLeft = "短剧 · 一集一页"
            options.headerRight = "目标 1 分 30 秒"
        } else {
            options.headerFontName = defaults.headerFontName
            options.headerFontSize = defaults.headerFontSize
            options.showHeaderOnFirstPage = defaults.showHeaderOnFirstPage
            options.headerLeft = ""
            options.headerRight = "{page}"
        }
        state.documentOptionsData = try JSONEncoder().encode(options)
        // Element faces and which elements exist are shared by every project.
    }

    static var shortDramaStyles: [ScreenplayElementStyleDefinition] {
        ScreenplayElementStyleDefinition.defaultStyles
    }

    static func changeFormat(_ format: StoryProjectFormat, project: StoryProject, in context: ModelContext) throws {
        guard format != project.projectFormat else { return }
        ScreenplayEditorSync.flush(projectID: project.id)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        StoryEpisodeStore.captureCurrent(project: project)
        let documentIDs = Set(project.episodes.map(\.id))
        let states = try context.fetch(FetchDescriptor<ScreenplayWorkspaceState>()).filter { documentIDs.contains($0.projectID) }
        // Keep a restorable copy of each existing document's typography.
        for state in states {
            let text = project.episodes.first(where: { $0.id == state.projectID })?.bodyText ?? ""
            guard state.addRevision(title: "切换项目类型前", fountainText: text) else {
                throw NSError(domain: "ProjectFormat", code: 1, userInfo: [NSLocalizedDescriptionKey: state.lastVersionError ?? "无法保存切换前的版本"])
            }
        }
        try ProjectPersistenceStore.transaction(in: context) {
            project.projectFormat = format
            project.targetPages = format.targetPages
            for episode in project.episodes { episode.targetPages = format.targetPages }
            for state in states { try configureIfNeeded(state, for: format) }
            project.touch()
        }
    }
}

/// The episode's 字数 for the status bar: every Chinese (or other non-Latin)
/// character counts as one, a run of Latin letters or digits counts as one
/// word, and spaces and punctuation do not count. Scene headings and
/// character names are part of the episode, so they count too.
nonisolated enum ManuscriptWordCount {
    static func count(in text: String) -> Int {
        var total = 0
        var inWord = false
        for character in text {
            // An apostrophe inside an English word ("don't") keeps it one word.
            if inWord, character == "'" || character == "’" { continue }
            guard character.isLetter || character.isNumber else {
                inWord = false
                continue
            }
            if character.unicodeScalars.allSatisfy({ $0.isASCII }) {
                if !inWord { total += 1 }
                inWord = true
            } else {
                total += 1
                inWord = false
            }
        }
        return total
    }
}

@MainActor
enum ShortDramaLengthAssessment {
    struct Counts {
        let body: Int
        let dialogue: Int
        let englishDialogueWords: Int?
        var isLong: Bool {
            guard englishDialogueWords == nil else { return false }
            return body > ShortDramaSpecification.bodyCharacterRange.upperBound
                || dialogue > ShortDramaSpecification.dialogueCharacterRange.upperBound
        }

        var summary: String {
            if let englishDialogueWords {
                return "正文 \(body) 字符 / 英文对白 \(englishDialogueWords) 词"
            }
            return "正文 \(body) 字 / 对白 \(dialogue) 字\(isLong ? " · 篇幅偏长" : "")"
        }

        var guidance: String {
            englishDialogueWords == nil
                ? "创作目标：正文 500–800 字，对白 220–320 字。时长需结合表演与动作评估；纸面延长不会增加目标时长。"
                : "英文对白按词计数，保留原文台词；整集目标约 90 秒，结合英文朗读、动作与停顿评估，不套用中文对白字数目标。"
        }
    }

    static func counts(
        in text: String,
        assignments: [ScreenplayParagraphElementAssignment] = [],
        styles: [ScreenplayElementStyleDefinition] = []
    ) -> Counts {
        let catalog = styles.isEmpty ? ScreenplayElementStyleDefinition.defaultStyles : styles
        var body = 0
        var dialogue = 0
        var dialogueParts: [String] = []
        for paragraph in FountainParser.paragraphs(in: text) {
            let type = countedType(of: paragraph, assignments: assignments, styles: catalog)
            guard [.action, .dialogue, .parenthetical, .dualDialogue].contains(type) else { continue }
            let count = paragraph.trimmedText.filter { $0.isLetter || $0.isNumber }.count
            body += count
            if type == .dialogue || type == .dualDialogue {
                dialogue += count
                dialogueParts.append(paragraph.trimmedText)
            }
        }
        let dialogueText = dialogueParts.joined(separator: "\n")
        let englishWords: Int?
        let latinLetters = dialogueText.unicodeScalars.filter {
            (65...90).contains($0.value) || (97...122).contains($0.value)
        }.count
        let chineseCharacters = dialogueText.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count
        if latinLetters > 0 && latinLetters > chineseCharacters * 2 {
            let words = try! NSRegularExpression(pattern: "[A-Za-z]+(?:['’][A-Za-z]+)*")
            englishWords = words.numberOfMatches(in: dialogueText, range: NSRange(dialogueText.startIndex..., in: dialogueText))
        } else {
            englishWords = nil
        }
        return Counts(body: body, dialogue: dialogue, englishDialogueWords: englishWords)
    }

    private static func countedType(
        of paragraph: FountainParagraphSnapshot,
        assignments: [ScreenplayParagraphElementAssignment],
        styles: [ScreenplayElementStyleDefinition]
    ) -> FountainElementType {
        let fingerprint = paragraph.trimmedText
        guard let assignment = assignments.first(where: { item in
            item.paragraphIndex == paragraph.index
                && (item.textFingerprint == fingerprint || item.textFingerprint.isEmpty)
        }), let style = styles.first(where: { $0.id == assignment.elementStyleID }) else {
            return paragraph.inferredType
        }
        return style.baseType
    }
}
