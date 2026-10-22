import Foundation
import PDFKit
import Testing
@testable import StoryMentor

@MainActor
struct ScreenplayToolsTests {
    private let sample = """
    内. 候车室 - 清晨

    林岚把红色车票交给陈默。

    林岚
    这张票是我的。

    陈默
    你怎么知道里面是车票？

    外. 站台 - 夜

    陈默走远了。
    """

    private func paragraphs(_ text: String) -> [ScreenplayResolvedParagraph] {
        ScreenplayElementResolver.paragraphs(in: text, assignments: [], styles: [])
    }

    @Test func findMatchesRespectElementFilterAndReplacesFromTheEnd() {
        let paras = paragraphs(sample)
        var query = ScreenplayFindQuery()
        query.find = "陈默"
        let all = ScreenplayFinder.matches(in: sample, query: query, paragraphs: paras)
        #expect(all.count >= 3)

        query.elements = [.dialogue]
        let dialogueOnly = ScreenplayFinder.matches(in: sample, query: query, paragraphs: paras)
        #expect(dialogueOnly.allSatisfy { $0.type == .dialogue })

        query.elements = []
        query.find = "陈默"
        query.replacement = "陈墨"
        let replaced = ScreenplayFinder.replacing(all, in: sample, with: query.replacement)
        #expect(!replaced.contains("陈默"))
        #expect(replaced.contains("陈墨"))
    }

    @Test func wholeWordDoesNotMatchInsideAsciiWords() {
        let text = "内. 房间 - 夜\n\nCAT and CATALOG\n"
        var query = ScreenplayFindQuery()
        query.find = "CAT"
        query.wholeWord = true
        let matches = ScreenplayFinder.matches(in: text, query: query, paragraphs: paragraphs(text))
        #expect(matches.count == 1)
    }

    @Test func renameChangesEveryPlaceIncludingMarkersAndExtensions() {
        let text = """
        内. 林岚家 - 夜

        林岚
        你好。

        @林岚 (V.O.)
        画外音。

        林岚把信放下。

        陈默
        林岚，等等。
        """
        let result = ScreenplayCharacterRenamer.rename("林岚", to: "林溪", in: text, paragraphs: paragraphs(text))
        #expect(result.count == 5)
        #expect(result.text.contains("内. 林溪家 - 夜"))
        #expect(result.text.contains("林溪\n你好。"))
        #expect(result.text.contains("@林溪 (V.O.)"))
        #expect(result.text.contains("林溪把信放下。"))
        #expect(result.text.contains("林溪，等等。"))
        #expect(!result.text.contains("林岚"))
    }

    @Test func renameLeavesLongerCharacterNamesWhole() {
        let text = """
        内. 房间 - 夜

        李明
        我先走了。

        李明亮
        李明，你等等。李明亮也去。
        """
        let speakers = ScreenplayReports.speakers(in: paragraphs(text))
        let result = ScreenplayCharacterRenamer.rename("李明", to: "张三", in: text, paragraphs: paragraphs(text),
                                                       protecting: speakers)
        #expect(result.count == 2)
        #expect(result.text.contains("张三\n我先走了。"))
        #expect(result.text.contains("李明亮\n张三，你等等。李明亮也去。"))
    }

    @Test func singleCharacterNamesChangeOnlyOnCueLines() {
        let text = """
        内. 房间 - 夜

        明
        明天见。

        明（画外音）
        天很明亮。
        """
        let result = ScreenplayCharacterRenamer.rename("明", to: "亮", in: text, paragraphs: paragraphs(text))
        #expect(result.count == 2)
        #expect(result.text.contains("亮\n明天见。"))
        #expect(result.text.contains("亮（画外音）\n天很明亮。"))
    }

    @Test func englishNamesMatchWholeWordsAndFollowEachPlacesCase() {
        let text = """
        INT. ROOM - NIGHT

        WILL
        I will go. Willa stays.

        Will leaves. Will's coat stays.
        """
        let result = ScreenplayCharacterRenamer.rename("WILL", to: "Bob", in: text, paragraphs: paragraphs(text))
        #expect(result.count == 3)
        #expect(result.text.contains("BOB\nI will go. Willa stays."))
        #expect(result.text.contains("Bob leaves. Bob's coat stays."))
    }

    @Test func caseTransformsApplyToLatinText() {
        #expect(ScreenplayCaseTransform.upper.apply("abc") == "ABC")
        #expect(ScreenplayCaseTransform.lower.apply("ABC") == "abc")
        #expect(ScreenplayCaseTransform.toggle.apply("aBc") == "AbC")
    }

    @Test func lineDiffAcceptAndRejectHunks() {
        let old = "one\ntwo\nthree"
        let new = "one\n2\nthree\nfour"
        let rows = ScreenplayLineDiff.rows(old: old, new: new)
        let hunks = Set(rows.compactMap(\.hunk))
        #expect(!hunks.isEmpty)
        // 拒绝全部改动，应当回到旧文字。
        #expect(ScreenplayLineDiff.current(rows, rejecting: hunks) == old)
        // 接受全部改动，应当得到新文字。
        #expect(ScreenplayLineDiff.baseline(rows, accepting: hunks) == new)
        // 只接受其中一处，另一处仍保持旧文字。
        if let first = hunks.min() {
            let accepted = ScreenplayLineDiff.baseline(rows, accepting: [first])
            #expect(accepted != old)
            #expect(accepted != new)
        }
    }

    @Test func formatAssistantFlagsCueWithoutDialogue() {
        let text = """
        内. 房间 - 夜

        林岚

        陈默
        好。
        """
        // 用显式的人物元素指定，避免依赖推断把“林岚”判成动作。
        let assignments = [ScreenplayParagraphElementAssignment(
            paragraphIndex: 2, elementStyleID: ScreenplayElementStyleID.character, textFingerprint: "林岚")]
        let resolved = ScreenplayElementResolver.paragraphs(
            in: text, assignments: assignments, styles: ScreenplayElementStyleDefinition.defaultStyles(for: .standard))
        let issues = ScreenplayFormatAssistant.issues(in: text, paragraphs: resolved)
        #expect(issues.contains { $0.message.contains("没有对白") })
    }

    @Test func reportsCountScenesAndCharacters() {
        let paras = paragraphs(sample)
        let scenes = ScreenplayScenes.split(paras)
        #expect(scenes.count == 2)
        let table = ScreenplayReports.table(.scenes, inputs: ScreenplayReportInputs(paragraphs: paras))
        #expect(table.rows.count == 2)
        let characters = ScreenplayReports.characterStats(scenes: scenes)
        let linda = characters.first { $0.name == "林岚" }
        #expect(linda?.lines == 1)
        #expect(linda?.scenes == [1])
    }

    @Test func quoteCheckFlagsSpeakerMismatchAndNewLines() {
        let source = """
        内. 房间 - 夜

        林岚
        你怎么知道里面是车票？

        陈默
        这张票是我的。
        """
        let candidate = "林岚说：“这张票是我的。”\n陈默说：“全新的一句话。”"
        let findings = CreativeOutputChecks.quoteFindings(candidate: candidate, sourceText: source)
        #expect(findings.contains { $0.kind == .speakerMismatch })
        #expect(findings.contains { $0.kind == .newQuote })
    }

    @Test func constraintChecksReadLengthAndEnding() {
        let instruction = "写 60 字内，末句必须“手机又响了。”"
        #expect(CreativeOutputChecks.lengthLimit(in: instruction) == 60)
        #expect(CreativeOutputChecks.requiredEnding(in: instruction) == "手机又响了。")
        let long = String(repeating: "字", count: 80) + "\n别的话。"
        let findings = CreativeOutputChecks.findings(candidate: long, original: "", sourceText: "", instruction: instruction)
        #expect(findings.contains { $0.kind == .length })
        #expect(findings.contains { $0.kind == .ending })
    }

    @Test func sanitizeReplacesInternalProtocolWords() {
        let text = "proposal 返回 null；参考了 storyNotes·planned 与 sourceManifest。"
        let cleaned = CreativeOutputChecks.sanitize(text)
        #expect(!cleaned.contains("proposal"))
        #expect(!cleaned.contains("storyNotes"))
        #expect(!cleaned.contains("sourceManifest"))
        #expect(!cleaned.contains("null"))
    }

    @Test func printedScriptContinuesDialogueAcrossPages() throws {
        // 同一个人物连续说的对白行紧接着排，中间不留空行。
        // 每句都很短，免得被推断成动作；160 句足以在一页之外继续。
        var text = "内. 房间 - 夜\n\n林岚\n"
        for index in 1...160 {
            text += "这是第\(index)句对白。\n"
        }
        let data = try #require(ScreenplayPrintRenderer.render(
            text: text,
            assignments: [],
            styles: ScreenplayElementStyleDefinition.defaultStyles(for: .standard),
            document: ScreenplayDocumentOptions(),
            production: .standard,
            settings: ScreenplayPrintRenderer.Settings()
        ))
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount >= 2)
        let printed = document.string ?? ""
        #expect(printed.contains("(MORE)"))
        #expect(printed.contains("(CONT'D)"))
    }

    @Test func printedScenePagesScopeKeepsOnlyRequestedPages() throws {
        let text = (1...3).map { "内. 房间\($0) - 夜\n\n动作第\($0)场。" }.joined(separator: "\n\n")
        var settings = ScreenplayPrintRenderer.Settings()
        settings.scope = .scenes([2])
        let data = try #require(ScreenplayPrintRenderer.render(
            text: text,
            assignments: [],
            styles: ScreenplayElementStyleDefinition.defaultStyles(for: .standard),
            document: ScreenplayDocumentOptions(),
            production: .standard,
            settings: settings
        ))
        let printed = try #require(PDFDocument(data: data)?.string)
        #expect(printed.contains("动作第2场"))
        #expect(!printed.contains("动作第1场"))
        #expect(!printed.contains("动作第3场"))
    }
}
