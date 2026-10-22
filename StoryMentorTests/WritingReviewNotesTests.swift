import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WritingReviewNotesTests {
    @Test func anchorsFollowUnambiguousMovesButNeverGuessChangedOrDuplicateContexts() throws {
        let prefix = String(repeating: "前", count: 80)
        let suffix = String(repeating: "后", count: 80)
        let source = prefix + "目标原句" + suffix
        let range = CreativeTextRange((source as NSString).range(of: "目标原句"))
        let anchor = try WritingTextAnchor.capture(text: source, range: range)
        #expect(anchor.locate(in: source) == .exact(range))
        #expect(anchor.locate(in: "新增导言\n" + source) == .relocated(CreativeTextRange(location: range.location + 5, length: range.length)))
        #expect(anchor.locate(in: "全新上下文中的目标原句") == .needsReview)
        #expect(anchor.locate(in: "这里没有原句") == .missing)
        #expect(anchor.locate(in: source + "\n" + source) == .ambiguous)
    }

    @Test func quotesRemainExactAcrossEmojiAndCombiningCharacters() throws {
        let text = "前👨‍👩‍👧‍👦e\u{301}后"
        let range = CreativeTextRange((text as NSString).range(of: "👨‍👩‍👧‍👦e\u{301}"))
        let anchor = try WritingTextAnchor.capture(text: text, range: range)
        #expect(anchor.quote.utf16.elementsEqual("👨‍👩‍👧‍👦e\u{301}".utf16))
        #expect(anchor.locate(in: text).range == range)
        #expect(throws: (any Error).self) {
            try WritingTextAnchor.capture(text: text, range: CreativeTextRange(location: 2, length: 1))
        }
    }

    @Test func localRulesExcludeCodeAndObjectsAndReturnReviewableReplacements() throws {
        let text = "她的的书，。中文,标点和Ａ１２。\n“没有结束\n`的的 Ａ１２`\n[[的的Ａ１２]]\n```\n的的 Ａ１２\n```\n"
        let snapshot = UnifiedDocumentSnapshot(reference: .init(kind: .librarySheet, documentID: UUID()), title: "检查", text: text)
        let notes = try WritingReviewNotesService.suggestions(in: snapshot)
        #expect(notes.contains { $0.anchor.quote == "的的" && $0.suggestedReplacement == "的" })
        #expect(notes.contains { $0.anchor.quote == "," && $0.suggestedReplacement == "，" })
        #expect(notes.contains { $0.anchor.quote == "Ａ１２" && $0.suggestedReplacement == "A12" })
        #expect(notes.contains { $0.anchor.quote == "“" && $0.suggestedReplacement == nil })
        let codeStarts = (text as NSString).range(of: "`的的").location
        #expect(notes.allSatisfy { $0.anchor.originalRange.location < codeStarts })
        #expect(notes.allSatisfy { !$0.isResolved && $0.kind == .proofreading })
        #expect(snapshot.text == text)
    }

    @Test func pairedNestedPunctuationDoesNotGeneratePairingWarnings() throws {
        let snapshot = UnifiedDocumentSnapshot(reference: .init(kind: .librarySheet, documentID: UUID()), title: "正常", text: "她说：“请看《书名》与（说明）。”\n【第一章】「他回答：『好的。』」")
        let notes = try WritingReviewNotesService.suggestions(in: snapshot)
        #expect(!notes.contains { $0.body.contains("匹配") })
    }

    @Test func notePersistenceRejectsAStaleWindowAndRetainsResolutionAndAnchor() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let reference = UnifiedDocumentReference(kind: .librarySheet, documentID: UUID(), projectID: UUID())
        let anchor = try WritingTextAnchor.capture(text: "要核对的原句", range: .init(location: 0, length: 6))
        var initial = WritingReviewNotesDocument()
        initial.notes.append(WritingReviewNote(reference: reference, anchor: anchor, body: "这里需要更具体的动作。"))
        var saved = try WritingReviewNotesService.save(initial, reference: reference, store: store)
        #expect(throws: (any Error).self) { try WritingReviewNotesService.save(initial, reference: reference, store: store) }
        saved.notes[0].isResolved = true
        saved = try WritingReviewNotesService.save(saved, reference: reference, store: store)
        let reopened = try WritingReviewNotesService.load(reference: reference, store: store)
        #expect(reopened == saved)
        #expect(reopened.notes[0].anchor == anchor)
        #expect(reopened.notes[0].isResolved)
    }

    @Test func changedOriginalCannotOfferASilentReplacementRange() throws {
        let anchor = try WritingTextAnchor.capture(text: "正文的的内容", range: .init(location: 2, length: 2))
        #expect(anchor.locate(in: "正文的内容").range == nil)
        #expect(anchor.locate(in: "另一处的的文字").range == nil)
    }
}
