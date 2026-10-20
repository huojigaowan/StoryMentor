import AppKit
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
struct ProposalProjectionTests {
    private let baseline = "INT. ROOM - DAY\n她等待。\n他看着窗外。\nEXT. ROAD - NIGHT\n尾声。"

    private func makeProjection(of selected: String, in text: String? = nil) throws -> ProposalProjection {
        let source = text ?? baseline
        let range = (source as NSString).range(of: selected)
        return try ProposalProjection(branchID: UUID(), revisionID: UUID(), baseline: source,
                                      range: CreativeTextRange(range))
    }

    @Test func formalTextAroundTheTrialStaysByteForByte() throws {
        let projection = try makeProjection(of: "她等待。\n他看着窗外。\n")
        let candidate = "她把钥匙放在桌上。\n他没有回头。\n"
        let projected = projection.text(candidate: candidate)
        #expect(projected == "INT. ROOM - DAY\n" + candidate + "EXT. ROAD - NIGHT\n尾声。")
        #expect(projection.candidate(in: projected) == candidate)
        #expect(projection.window(in: projected) == NSRange(location: "INT. ROOM - DAY\n".utf16.count,
                                                             length: candidate.utf16.count))
        #expect(projection.candidate(in: projected.replacingOccurrences(of: "尾声。", with: "尾声！")) == nil)
        #expect(projection.candidate(in: projected.replacingOccurrences(of: "INT.", with: "EXT.")) == nil)
        #expect(projection.original == "她等待。\n他看着窗外。\n")
    }

    @Test func emojiAndCombiningMarksStayOnCharacterBoundaries() throws {
        let text = "她牵着 👨‍👩‍👧‍👦 路过。\ncafe\u{0301} 门口。\n"
        let projection = try makeProjection(of: "cafe\u{0301} 门口。\n", in: text)
        let candidate = "🐈 跳上 cafe\u{0301} 的招牌。\n"
        let projected = projection.text(candidate: candidate)
        #expect(projection.candidate(in: projected)?.utf16.elementsEqual(candidate.utf16) == true)
        #expect(projected.hasPrefix("她牵着 👨‍👩‍👧‍👦 路过。\n"))
        #expect(throws: WorkbenchError.self) {
            // Half of the family emoji is not a writable boundary.
            try ProposalProjection(branchID: UUID(), revisionID: UUID(), baseline: text,
                                   range: CreativeTextRange(location: 5, length: 1))
        }
    }

    @Test func hunksLocateChangedLinesAndKeepingOneLeavesTheRestAsWritten() {
        let original = "甲：你来了。\n乙：嗯。\n甲：坐吧。\n乙：不用。\n"
        let candidate = "甲：你来了。\n乙：（不看她）嗯。\n甲：坐吧。\n乙：我站着就好。\n"
        let hunks = ProposalDiff.hunks(original: original, candidate: candidate)
        #expect(hunks.count == 2)
        let first = hunks[0]
        #expect((candidate as NSString).substring(with: first.candidateRange) == "乙：（不看她）嗯。\n")
        #expect((original as NSString).substring(with: first.originalRange) == "乙：嗯。\n")
        #expect(ProposalDiff.keepingOnly(first, original: original, candidate: candidate)
            == "甲：你来了。\n乙：（不看她）嗯。\n甲：坐吧。\n乙：不用。\n")
        #expect(ProposalDiff.keepingOnly(hunks[1], original: original, candidate: candidate)
            == "甲：你来了。\n乙：嗯。\n甲：坐吧。\n乙：我站着就好。\n")
        #expect(ProposalDiff.hunk(at: hunks[1].candidateRange.location + 2, in: hunks) == hunks[1])
        #expect(ProposalDiff.hunk(at: 0, in: hunks) == nil)
    }

    @Test func pureDeletionsAndAdditionsAreSeparateMarks() {
        let hunks = ProposalDiff.hunks(original: "a\nb\nc\n", candidate: "a\nc\nd\n")
        #expect(hunks.count == 2)
        #expect(hunks[0].isPureDeletion)
        #expect(hunks[0].candidateRange == NSRange(location: 2, length: 0))
        #expect(hunks[0].originalRange == NSRange(location: 2, length: 2))
        #expect(!hunks[1].isPureDeletion)
        #expect(ProposalDiff.hunks(original: "same\n", candidate: "same\n").isEmpty)
        #expect(ProposalDiff.hunks(original: "", candidate: "new\n").count == 1)
    }

    @Test func formalElementAssignmentsShiftPastTheTrialAndDropInsideIt() throws {
        let projection = try makeProjection(of: "她等待。\n他看着窗外。\n")
        let formal = [
            ScreenplayParagraphElementAssignment(paragraphIndex: 0, elementStyleID: ScreenplayElementStyleID.sceneHeading,
                                                 textFingerprint: "INT. ROOM - DAY"),
            ScreenplayParagraphElementAssignment(paragraphIndex: 2, elementStyleID: ScreenplayElementStyleID.character,
                                                 textFingerprint: "他看着窗外。"),
            ScreenplayParagraphElementAssignment(paragraphIndex: 4, elementStyleID: ScreenplayElementStyleID.transition,
                                                 textFingerprint: "尾声。"),
        ]
        let mapped = projection.projectedAssignments(formal, candidate: "一。\n二。\n三。\n")
        #expect(mapped.map(\.paragraphIndex) == [0, 5])
        #expect(mapped.map(\.elementStyleID) == [ScreenplayElementStyleID.sceneHeading, ScreenplayElementStyleID.transition])
    }

    @Test func explicitElementsAreOffsetsInsideTheWindowOnly() throws {
        let projection = try makeProjection(of: "她等待。\n他看着窗外。\n")
        let candidate = "林乔\n我不走。\n"
        let projected = projection.text(candidate: candidate)
        let assignments = [
            ScreenplayParagraphElementAssignment(paragraphIndex: 0, elementStyleID: ScreenplayElementStyleID.sceneHeading,
                                                 textFingerprint: "INT. ROOM - DAY"),
            ScreenplayParagraphElementAssignment(paragraphIndex: 1, elementStyleID: ScreenplayElementStyleID.character,
                                                 textFingerprint: "林乔"),
            ScreenplayParagraphElementAssignment(paragraphIndex: 2, elementStyleID: ScreenplayElementStyleID.dialogue,
                                                 textFingerprint: "我不走。"),
        ]
        #expect(projection.explicitElements(in: projected, assignments: assignments) == [
            ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character),
            ProposalElementChoice(offset: "林乔\n".utf16.count, elementStyleID: ScreenplayElementStyleID.dialogue),
        ])
    }

    @Test func unchangedLinesInsideTheTrialKeepTheirFormalElements() throws {
        let text = "INT. ROOM - DAY\n她等待。\n林乔\n他看着窗外。\nEXT. ROAD - NIGHT\n尾声。"
        let projection = try makeProjection(of: "她等待。\n林乔\n他看着窗外。\n", in: text)
        let formal = [
            ScreenplayParagraphElementAssignment(paragraphIndex: 1, elementStyleID: ScreenplayElementStyleID.action,
                                                 textFingerprint: "她等待。"),
            ScreenplayParagraphElementAssignment(paragraphIndex: 2, elementStyleID: ScreenplayElementStyleID.character,
                                                 textFingerprint: "林乔"),
            ScreenplayParagraphElementAssignment(paragraphIndex: 5, elementStyleID: ScreenplayElementStyleID.transition,
                                                 textFingerprint: "尾声。"),
        ]
        // The first and last lines change; 林乔 is the same line on the trial.
        let candidate = "她等待。（停顿）\n林乔\n她转身离开。\n多出的一行。\n"
        let mapped = projection.projectedAssignments(formal, candidate: candidate)
        #expect(mapped.map(\.paragraphIndex) == [2, 6])
        #expect(mapped.map(\.elementStyleID) == [ScreenplayElementStyleID.character, ScreenplayElementStyleID.transition])
        // The formal elements inside the range, as offsets into the excerpt.
        #expect(projection.originalElements(formal) == [
            ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.action),
            ProposalElementChoice(offset: "她等待。\n".utf16.count, elementStyleID: ScreenplayElementStyleID.character),
        ])
    }

    @Test func reopeningATrialRestoresTheAuthorsElementsInsideTheWindowOnly() throws {
        let projection = try makeProjection(of: "她等待。\n他看着窗外。\n")
        let candidate = "林乔\n我不走。\n"
        let formal = [
            ScreenplayParagraphElementAssignment(paragraphIndex: 0, elementStyleID: ScreenplayElementStyleID.sceneHeading,
                                                 textFingerprint: "INT. ROOM - DAY"),
            ScreenplayParagraphElementAssignment(paragraphIndex: 3, elementStyleID: ScreenplayElementStyleID.sceneHeading,
                                                 textFingerprint: "EXT. ROAD - NIGHT"),
            ScreenplayParagraphElementAssignment(paragraphIndex: 4, elementStyleID: ScreenplayElementStyleID.transition,
                                                 textFingerprint: "尾声。"),
        ]
        let carried = projection.projectedAssignments(formal, candidate: candidate)
        let choices = [ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character),
                       ProposalElementChoice(offset: "林乔\n".utf16.count, elementStyleID: ScreenplayElementStyleID.dialogue)]
        let reopened = projection.assignments(carried, replacingWindowWith: choices, candidate: candidate)
        #expect(reopened.map(\.paragraphIndex) == [0, 1, 2, 3, 4])
        #expect(reopened.map(\.elementStyleID) == [ScreenplayElementStyleID.sceneHeading, ScreenplayElementStyleID.character,
                                                    ScreenplayElementStyleID.dialogue, ScreenplayElementStyleID.sceneHeading,
                                                    ScreenplayElementStyleID.transition])
        // Reading the reopened paper back gives the same choices: a round trip.
        let projected = projection.text(candidate: candidate)
        #expect(projection.explicitElements(in: projected, assignments: reopened) == choices)
        // An empty window starts on the formal line after it; that one stays formal.
        let emptyCarried = projection.projectedAssignments(formal, candidate: "")
        #expect(emptyCarried.map(\.paragraphIndex) == [0, 1, 2])
        let empty = projection.assignments(emptyCarried, replacingWindowWith: [], candidate: "")
        #expect(empty == emptyCarried)
    }

    @Test func keepingOnlyOneChangeBringsItsElementAndKeepsTheFormalOnesAround() throws {
        let original = "她等待。\n林乔\n他看着窗外。\n"
        let candidate = "她等待。（停顿）\n林乔\n她转身离开。\n"
        let hunks = ProposalDiff.hunks(original: original, candidate: candidate)
        #expect(hunks.count == 2)
        let formal = [ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.action),
                      ProposalElementChoice(offset: 5, elementStyleID: ScreenplayElementStyleID.character)]
        let trial = [ProposalElementChoice(offset: 9, elementStyleID: ScreenplayElementStyleID.character),
                     ProposalElementChoice(offset: 12, elementStyleID: ScreenplayElementStyleID.transition)]

        let second = ProposalDiff.keepingOnly(hunks[1], original: original, candidate: candidate)
        #expect(second == "她等待。\n林乔\n她转身离开。\n")
        #expect(ProposalDiff.keepingOnlyElements(hunks[1], original: formal, candidate: trial) == [
            ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.action),
            ProposalElementChoice(offset: 5, elementStyleID: ScreenplayElementStyleID.character),
            ProposalElementChoice(offset: 8, elementStyleID: ScreenplayElementStyleID.transition),
        ])
        // Keeping the first change moves the formal 林乔 down with it.
        let first = ProposalDiff.keepingOnly(hunks[0], original: original, candidate: candidate)
        #expect(first == "她等待。（停顿）\n林乔\n他看着窗外。\n")
        #expect(ProposalDiff.keepingOnlyElements(hunks[0], original: formal, candidate: trial) == [
            ProposalElementChoice(offset: 9, elementStyleID: ScreenplayElementStyleID.character),
        ])
    }

    @Test func elementChoicesFollowLinesThroughNormalizationAndDropOnChangedLines() {
        let choices = [ProposalElementChoice(offset: 2, elementStyleID: ScreenplayElementStyleID.character),
                       ProposalElementChoice(offset: 5, elementStyleID: ScreenplayElementStyleID.dialogue)]
        // An in-place stroke loses a padding line at the top.
        #expect(ProposalElementChoice.carried(choices, from: "\n\n林乔\n我不走。\n\n\n", to: "\n林乔\n我不走。\n\n") == [
            ProposalElementChoice(offset: 1, elementStyleID: ScreenplayElementStyleID.character),
            ProposalElementChoice(offset: 4, elementStyleID: ScreenplayElementStyleID.dialogue),
        ])
        // The editor drops a forced cue marker; the line is still the same line.
        let forced = [ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character),
                      ProposalElementChoice(offset: 4, elementStyleID: ScreenplayElementStyleID.dialogue)]
        #expect(ProposalElementChoice.carried(forced, from: "@林乔\n我不走。\n", to: "林乔\n我不走。\n") == [
            ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character),
            ProposalElementChoice(offset: 3, elementStyleID: ScreenplayElementStyleID.dialogue),
        ])
        // A rewritten line has no element to inherit.
        let plain = [ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character),
                     ProposalElementChoice(offset: 3, elementStyleID: ScreenplayElementStyleID.dialogue)]
        #expect(ProposalElementChoice.carried(plain, from: "林乔\n我不走。\n", to: "林乔\n我走。\n") == [
            ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character),
        ])
        let bound = CreativeCandidateElements(candidate: "林乔\n我不走。\n", choices: plain)
        #expect(bound.refers(to: "林乔\n我不走。\n"))
        #expect(!bound.refers(to: "林乔\n我走。\n"))
        #expect(bound.carried(from: "别的文字\n", to: "林乔\n") == nil)
    }

    @Test func anInPlaceStrokeGoesAfterTheCaretsParagraph() throws {
        let text = "INT. ROOM - DAY\n她等待。\n\n尾声。"
        let inside = (text as NSString).range(of: "等待").location
        #expect(try CreativeWritingScopePolicy.insertionRange(after: inside, in: text)
            == NSRange(location: "INT. ROOM - DAY\n她等待。\n".utf16.count, length: 0))
        let blank = "INT. ROOM - DAY\n她等待。\n".utf16.count
        #expect(try CreativeWritingScopePolicy.insertionRange(after: blank, in: text)
            == NSRange(location: blank, length: 0))
        #expect(try CreativeWritingScopePolicy.insertionRange(after: text.utf16.count, in: text)
            == NSRange(location: text.utf16.count, length: 0))
        let lastLine = (text as NSString).range(of: "尾声").location
        #expect(try CreativeWritingScopePolicy.insertionRange(after: lastLine, in: text)
            == NSRange(location: text.utf16.count, length: 0))
        #expect(throws: WorkbenchError.self) {
            try CreativeWritingScopePolicy.validate(goal: .init(kind: .insertion),
                range: CreativeTextRange(location: inside, length: 0), text: text)
        }
        #expect(throws: WorkbenchError.self) {
            try CreativeWritingScopePolicy.insertionRange(after: 0, in: "  \n")
        }
        let captured = try CreativeScopeCapture.range(in: text, selection: NSRange(location: inside, length: 0),
                                                      scope: .insertion)
        #expect(captured.location == "INT. ROOM - DAY\n她等待。\n".utf16.count)
    }

    @Test func anInPlaceStrokeShowsTheModelBothSidesOfTheCaret() throws {
        let text = "INT. ROOM - DAY\n\n她等待。\n\n尾声。"
        let document = CreativeDocumentSnapshot(documentID: UUID(), title: "第1集", text: text)
        func packet(at location: Int) throws -> [String: String]? {
            let intent = CreativeIntent(projectID: UUID(), instruction: "这里缺一个回应",
                scope: [CreativeWriteScope(documentID: document.documentID,
                                           range: CreativeTextRange(location: location, length: 0))],
                writingGoal: .init(kind: .insertion))
            let built = try CreativeWritingContextBuilder.make(intent: intent, sources: [document],
                                                              conversation: [], currentProposal: nil)
            let input = try JSONSerialization.jsonObject(with: Data(built.input.utf8)) as? [String: Any]
            return input?["insertionPoint"] as? [String: String]
        }
        let middle = "INT. ROOM - DAY\n\n她等待。\n".utf16.count
        #expect(try packet(at: middle) == ["before": "INT. ROOM - DAY\n\n她等待。\n", "after": "\n尾声。"])
        // An empty side stays empty instead of borrowing the next character.
        let start = CreativeDocumentSnapshot(documentID: UUID(), text: "\n她等待。")
        let intent = CreativeIntent(projectID: UUID(), instruction: "开场",
            scope: [CreativeWriteScope(documentID: start.documentID, range: CreativeTextRange(location: 0, length: 0))],
            writingGoal: .init(kind: .insertion))
        let built = try CreativeWritingContextBuilder.make(intent: intent, sources: [start], conversation: [], currentProposal: nil)
        let input = try JSONSerialization.jsonObject(with: Data(built.input.utf8)) as? [String: Any]
        #expect((input?["insertionPoint"] as? [String: String])?["before"] == "")
    }

    @Test func anInPlaceStrokeIsItsOwnFountainBlock() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "A\nB")
        let middle = try CreativeCandidateNormalizer.replacement("\n\nX\n\n\n", range: CreativeTextRange(location: 2, length: 0),
            source: source, writingGoal: .init(kind: .insertion))
        #expect(middle == "\nX\n\n")
        let end = CreativeDocumentSnapshot(documentID: UUID(), text: "A")
        let atEnd = try CreativeCandidateNormalizer.replacement("X", range: CreativeTextRange(location: 1, length: 0),
            source: end, writingGoal: .init(kind: .insertion))
        #expect(atEnd == "\n\nX")
        // Existing blank lines count; no extra empty paragraphs are added.
        let spaced = CreativeDocumentSnapshot(documentID: UUID(), text: "她等待。\n\n尾声。")
        let between = try CreativeCandidateNormalizer.replacement("林乔\n我不走。",
            range: CreativeTextRange(location: "她等待。\n".utf16.count, length: 0),
            source: spaced, writingGoal: .init(kind: .insertion))
        #expect(between == "\n林乔\n我不走。\n")
        #expect(("她等待。\n" + between + "\n尾声。") == "她等待。\n\n林乔\n我不走。\n\n尾声。")
        // Normalizing again is a no-op, so hand edits keep their receipt hash.
        #expect(try CreativeCandidateNormalizer.replacement(middle, range: CreativeTextRange(location: 2, length: 0),
            source: source, writingGoal: .init(kind: .insertion)) == middle)
    }

    @Test func theTrialPaperRefusesEditsToTheFormalTextAroundIt() throws {
        let projection = try makeProjection(of: "她等待。\n他看着窗外。\n")
        let candidate = "她把钥匙放在桌上。\n"
        let projected = projection.text(candidate: candidate)
        final class Box { var text = ""; var refusals = 0; var cursor = FountainCursorContext.action; var assignments: [ScreenplayParagraphElementAssignment] = [] }
        let box = Box()
        box.text = projected
        let editor = FountainTextEditor(text: Binding(get: { box.text }, set: { box.text = $0 }),
            paragraphAssignments: Binding(get: { box.assignments }, set: { box.assignments = $0 }),
            cursorContext: Binding(get: { box.cursor }, set: { box.cursor = $0 }),
            elementStyles: ScreenplayElementStyleDefinition.defaultStyles, controller: FountainEditorController(),
            focusSceneIndex: -1,
            proposalFrame: ProposalEditingFrame(prefixUTF16: projection.prefixUTF16,
                suffixUTF16: projection.suffixUTF16, original: projection.original),
            onRefusedEdit: { box.refusals += 1 })
        let coordinator = editor.makeCoordinator()
        let view = ScreenplayPaperTextView.makeTextKit2(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
        coordinator.textView = view
        view.string = projected
        view.delegate = coordinator
        coordinator.lastRepresentedText = projected
        coordinator.paragraphCache.replaceAll(projected)
        let window = projection.window(in: projected)

        #expect(!coordinator.textView(view, shouldChangeTextIn: NSRange(location: 0, length: 1), replacementString: "X"))
        #expect(!coordinator.textView(view, shouldChangeTextIn: NSRange(location: NSMaxRange(window), length: 1),
                                      replacementString: ""))
        #expect(!coordinator.textView(view, shouldChangeTextIn: NSRange(location: window.location - 1, length: 2),
                                      replacementString: "X"))
        #expect(box.refusals == 3)
        #expect(coordinator.textView(view, shouldChangeTextIn: NSRange(location: window.location, length: 0),
                                     replacementString: "她"))
        #expect(coordinator.textView(view, shouldChangeTextIn: NSRange(location: NSMaxRange(window), length: 0),
                                     replacementString: "又"))
        #expect(coordinator.textView(view, shouldChangeTextIn: NSRange(location: window.location + 1, length: 2),
                                     replacementString: "放下"))
        #expect(box.refusals == 3)

        coordinator.updateProposalMarks()
        #expect(view.proposalMarks?.window == window)
        #expect(view.proposalMarks?.changed.count == 1)
        #expect(view.proposalMarks?.deletions.count == 0)
        coordinator.cancelDeferredWork()
    }
}
