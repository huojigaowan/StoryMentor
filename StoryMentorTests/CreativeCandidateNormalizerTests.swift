import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct CreativeCandidateNormalizerTests {
    @Test func atSignInsideALineIsNotTreatedAsACharacterCue() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "她写下 old.example。\n结尾保留。")
        let range = CreativeTextRange((source.text as NSString).range(of: "old.example"))
        #expect(try CreativeCandidateNormalizer.replacement("@linqiao", range: range, source: source) == "@linqiao")
    }

    @Test func wholeLineCharacterCueIsCanonicalBeforeCandidateHashing() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "序场。\n\n她等候。\n\n尾声。")
        let range = CreativeTextRange((source.text as NSString).range(of: "她等候。"))
        let candidate = try CreativeCandidateNormalizer.replacement("@林乔\n我先走。", range: range, source: source)
        #expect(candidate == "林乔\n我先走。")
        let full = (source.text as NSString).replacingCharacters(in: range.nsRange, with: candidate)
        #expect(FountainParser.finalDraftEditorText(full).utf16.elementsEqual(full.utf16))
    }

    @Test func normalizationThatWouldTouchThePrefixIsRejected() {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "@林乔\n原句。\n尾声。")
        let range = CreativeTextRange((source.text as NSString).range(of: "原句"))
        #expect(throws: WorkbenchError.self) {
            try CreativeCandidateNormalizer.replacement("新句", range: range, source: source)
        }
    }

    @Test func insertionCannotAttachACombiningMarkToAnOutsideCharacter() {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "A尾")
        #expect(throws: WorkbenchError.self) {
            try CreativeCandidateNormalizer.replacement("\u{0301}",
                range: CreativeTextRange(location: 1, length: 0), source: source)
        }
    }

    @Test func continuationSeparatorsAreAddedOnceAndPreserveExistingNewlines() throws {
        for ending in ["", "\n", "\n\n", "\n\n\n"] {
            let source = CreativeDocumentSnapshot(documentID: UUID(), text: "她回头。" + ending)
            let range = CreativeTextRange(location: source.text.utf16.count, length: 0)
            let goal = CreativeWritingGoal(kind: .continuation)
            let first = try CreativeCandidateNormalizer.replacement("@林乔\n等一下。", range: range,
                source: source, writingGoal: goal)
            let second = try CreativeCandidateNormalizer.replacement(first, range: range, source: source, writingGoal: goal)
            #expect(first.utf16.elementsEqual(second.utf16))
            #expect((source.text + first).hasSuffix("\n\n林乔\n等一下。"))
            #expect((source.text + first).utf16.prefix(source.text.utf16.count).elementsEqual(source.text.utf16))
        }
    }
}
