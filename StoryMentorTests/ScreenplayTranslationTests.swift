import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct ScreenplayTranslationTests {
    private let script = "INT. ROOM - NIGHT\n\nLIN\n(softly)\nYou're back.\n\nMEI\nI never left.\n\nLIN\nYou're back.\n"

    private var paragraphs: [ScreenplayResolvedParagraph] {
        ScreenplayElementResolver.paragraphs(in: script, assignments: [],
                                             styles: ScreenplayElementStyleDefinition.defaultStyles)
    }

    private func key(_ type: FountainElementType, _ text: String) throws -> String {
        try #require(ScreenplayTranslationKey.key(for: type, text: text))
    }

    private func japanese() throws -> ScreenplayTranslation {
        var translation = ScreenplayTranslation(language: .japanese)
        translation.entries = [
            try key(.character, "LIN"): "リン",
            try key(.character, "MEI"): "メイ",
            try key(.parenthetical, "(softly)"): "（小声で）",
            try key(.dialogue, "You're back."): "おかえり。"
        ]
        return translation
    }

    @Test func unitsTranslateEachNameAndLineOnce() {
        let units = ScreenplayTranslationUnits.units(in: paragraphs, parts: [.names, .dialogue])
        #expect(units.filter { $0.kind == "character" }.map(\.text) == ["LIN", "MEI"])
        #expect(units.filter { $0.text == "You're back." }.count == 1)
        #expect(units.first { $0.text == "I never left." }?.speaker == "MEI")
        #expect(!units.contains { $0.kind == "sceneHeading" })
        let narrative = ScreenplayTranslationUnits.units(in: paragraphs, parts: [.narrative])
        #expect(narrative.map(\.kind) == ["sceneHeading"])
    }

    @Test func translatedPaperReplacesLinesAndDimsTheRest() throws {
        let layout = ScreenplayPrintRenderer.TranslationLayout(mode: .translated, translation: try japanese(),
                                                               parts: [.names, .dialogue])
        let preview = ScreenplayPrintRenderer.translationPreview(
            text: script, assignments: [], styles: ScreenplayElementStyleDefinition.defaultStyles,
            document: ScreenplayDocumentOptions(), layout: layout, ink: .black)
        let lines = preview.text.string.components(separatedBy: "\n").dropLast()
        #expect(lines.contains("リン"))
        #expect(lines.contains("おかえり。"))
        #expect(!lines.contains("You're back."))
        // Not translated yet: shown in the original, still there for review.
        #expect(lines.contains("I never left."))
        #expect(preview.segments.count == lines.count)
        let editable = preview.segments.compactMap { $0 }.map(\.key)
        #expect(editable.contains(try key(.dialogue, "You're back.")))
    }

    @Test func bilingualPaperKeepsOriginalAboveTranslation() throws {
        let layout = ScreenplayPrintRenderer.TranslationLayout(mode: .bilingual, translation: try japanese())
        let preview = ScreenplayPrintRenderer.translationPreview(
            text: script, assignments: [], styles: ScreenplayElementStyleDefinition.defaultStyles,
            document: ScreenplayDocumentOptions(), layout: layout, ink: .black)
        let lines = Array(preview.text.string.components(separatedBy: "\n").dropLast())
        let cue = try #require(lines.firstIndex(of: "LIN  リン"))
        #expect(lines[cue + 1] == "(softly)")
        #expect(lines[cue + 2] == "（小声で）")
        #expect(lines[cue + 3] == "You're back.")
        #expect(lines[cue + 4] == "おかえり。")
        let segment = try #require(preview.segments[cue])
        #expect(segment.prefix == ("LIN  " as NSString).length)
        #expect(preview.segments[cue + 3] == nil)
    }

    @Test func translatedAndBilingualVersionsPrint() throws {
        for mode in [ScreenplayPrintRenderer.TranslationLayout.Mode.translated, .bilingual] {
            let data = try #require(ScreenplayPrintRenderer.render(
                text: script, assignments: [], styles: ScreenplayElementStyleDefinition.defaultStyles,
                document: ScreenplayDocumentOptions(), production: .standard, settings: .init(),
                translation: .init(mode: mode, translation: try japanese())))
            let pdf = try #require(PDFDocument(data: data))
            let text = pdf.string ?? ""
            #expect(text.contains("おかえり"))
            #expect(text.contains("You're back") == (mode == .bilingual))
        }
    }

    @Test func capitalsFollowTheTargetLanguage() throws {
        var english = ScreenplayTranslation(language: .english)
        english.entries[try key(.character, "沈清晏（画外音）")] = "Shen Qingyan"
        #expect(ScreenplayTranslationKey.cue("沈清晏（画外音）").name == "沈清晏")
        #expect(ScreenplayTranslationKey.cueSuffix("（画外音）", language: .english) == "(V.O.)")
        #expect(ScreenplayTranslationKey.cueSuffix("（画外音）", language: .japanese) == "（画外音）")
        #expect(english.entries[try key(.character, "沈清晏")] == "Shen Qingyan")
    }

    @Test func namesInUntranslatedActionUseTheTranslatedName() {
        var english = ScreenplayTranslation(language: .english)
        english.entries["name:沈清"] = "Shen Qing"
        english.entries["name:沈清晏"] = "Shen Qingyan"
        english.entries["name:安若初"] = "An Ruochu"
        let names = ScreenplayTranslationKey.names(in: english)
        #expect(ScreenplayTranslationKey.substitutingNames(in: "沈清晏扣住安若初的手腕。", names: names, language: .english)
                == "Shen Qingyan 扣住 An Ruochu 的手腕。")
        #expect(ScreenplayTranslationKey.substitutingNames(in: "（沈清晏）", names: names, language: .english)
                == "（Shen Qingyan）")
        #expect(ScreenplayTranslationKey.substitutingNames(in: "沈清晏推门。", names: names, language: .japanese)
                == "Shen Qingyan推门。")
    }

    @Test func replyLinesDecodeWithNumericOrStringIDs() throws {
        let lines = try ScreenplayTranslationModel.decode(#"{"lines":[{"id":1,"text":"a"},{"id":"2","text":"b"}]}"#)
        #expect(lines == ["1": "a", "2": "b"])
        #expect(throws: (any Error).self) { try ScreenplayTranslationModel.decode("not json") }
    }

    @Test func splitPanesHandEditsToEachOtherAtOnce() throws {
        let box = TextBox(text: "INT. ROOM - DAY\n\n林乔\n你好。")
        let binding = Binding(get: { box.text }, set: { box.text = $0 })
        let first = FountainEditorController()
        let second = FountainEditorController()
        first.sibling = second
        second.sibling = first
        func make(_ controller: FountainEditorController) -> (NSScrollView, FountainTextEditor.Coordinator) {
            let editor = FountainTextEditor(text: binding, paragraphAssignments: .constant([]),
                                            cursorContext: .constant(.action),
                                            elementStyles: ScreenplayElementStyleDefinition.defaultStyles,
                                            controller: controller, focusSceneIndex: -1)
            let coordinator = editor.makeCoordinator()
            return (editor.makeEditorView(coordinator: coordinator), coordinator)
        }
        let (leftScroll, leftCoordinator) = make(first)
        let (rightScroll, rightCoordinator) = make(second)
        defer {
            FountainTextEditor.dismantleNSView(leftScroll, coordinator: leftCoordinator)
            FountainTextEditor.dismantleNSView(rightScroll, coordinator: rightCoordinator)
        }
        let left = try #require(leftScroll.documentView as? NSTextView)
        let right = try #require(rightScroll.documentView as? NSTextView)
        let end = (left.string as NSString).length
        left.insertText("再见。", replacementRange: NSRange(location: end, length: 0))
        // Asking the other pane for the text publishes this pane's typing first.
        let current = second.flushEditing()
        #expect(current?.hasSuffix("你好。再见。") == true)
        #expect(box.text == current)
        #expect(right.string == current)
    }

    private final class TextBox {
        var text: String
        init(text: String) { self.text = text }
    }
}
