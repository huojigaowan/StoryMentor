import Foundation
import Testing
@testable import StoryMentor

/// 一个来回, 首尾帧 and 写完本集: how far a stroke goes and what it is shown.
@MainActor
struct CreativeWritingReachTests {
    @Test func savedRoundsReadAndSaveUnchangedAndReachFitsItsKind() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Saved rounds are checked against their hash, so an old goal must encode as it was.
        let old = #"{"kind":"continuation","stopAt":"她挂断电话"}"#
        let decoded = try JSONDecoder().decode(CreativeWritingGoal.self, from: Data(old.utf8))
        #expect(decoded.reach == .exchange)
        #expect(String(decoding: try encoder.encode(decoded), as: UTF8.self) == old)
        let bridge = CreativeWritingGoal(kind: .insertion, stopAt: "不用", reach: .bridge)
        #expect(bridge.reach == .bridge)
        #expect(bridge.stopAt == nil)
        #expect(try JSONDecoder().decode(CreativeWritingGoal.self, from: encoder.encode(bridge)) == bridge)
        // 首尾帧 needs a place between two passages; 写完本集 never goes in the middle.
        #expect(CreativeWritingGoal(kind: .continuation, reach: .bridge).reach == .exchange)
        #expect(CreativeWritingGoal(kind: .insertion, reach: .episode).reach == .exchange)
        #expect(CreativeWritingGoal(kind: .continuation, reach: .episode).reach == .episode)
    }

    @Test func bridgingNeedsAnEndingAfterTheCaretAndShowsTheModelThatEnding() throws {
        let text = "她等待。\n\n尾声。"
        try CreativeWritingScopePolicy.validate(goal: .init(kind: .insertion, reach: .bridge),
            range: CreativeTextRange(location: "她等待。\n".utf16.count, length: 0), text: text)
        #expect(throws: WorkbenchError.self) {
            try CreativeWritingScopePolicy.validate(goal: .init(kind: .insertion, reach: .bridge),
                range: CreativeTextRange(location: text.utf16.count, length: 0), text: text)
        }
        let ending = String(repeating: "结尾。", count: 600)
        let document = CreativeDocumentSnapshot(documentID: UUID(), title: "第1集", text: "开头。\n" + ending)
        func after(_ reach: CreativeWritingGoal.Reach) throws -> String {
            let intent = CreativeIntent(projectID: UUID(), instruction: "补全中间",
                scope: [CreativeWriteScope(documentID: document.documentID,
                                           range: CreativeTextRange(location: "开头。\n".utf16.count, length: 0))],
                writingGoal: .init(kind: .insertion, reach: reach))
            let built = try CreativeWritingContextBuilder.make(intent: intent, sources: [document],
                                                              conversation: [], currentProposal: nil)
            let input = try #require(JSONSerialization.jsonObject(with: Data(built.input.utf8)) as? [String: Any])
            return try #require((input["insertionPoint"] as? [String: String])?["after"])
        }
        #expect(try after(.exchange).utf16.count == CreativeWritingContextBuilder.insertionPointUTF16 / 2)
        #expect(try after(.bridge) == ending)
    }
}
