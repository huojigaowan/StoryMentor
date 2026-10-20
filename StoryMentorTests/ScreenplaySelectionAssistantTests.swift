import AppKit
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
struct ScreenplaySelectionAssistantTests {
    @Test func unicodeMidSentenceReplacementOnlyChangesSelectedUTF16Range() throws {
        let original = "开场👩🏽‍⚕️。\n他说：不要走。她关门。\n保留结尾。"
        let range = (original as NSString).range(of: "不要走")
        let id = UUID()
        let snapshot = try ScreenplaySelectionSnapshot(documentID: id, title: "测试", text: original, range: range)
        #expect(snapshot.selectedText == "不要走")
        #expect(try snapshot.replacing(with: "等等\n好吗", documentID: id, text: original) == "开场👩🏽‍⚕️。\n他说：等等\n好吗。她关门。\n保留结尾。")
        #expect(throws: (any Error).self) { try snapshot.replacing(with: "改", documentID: UUID(), text: original) }
        #expect(throws: (any Error).self) { try snapshot.replacing(with: "改", documentID: id, text: "前面变了" + original) }
        #expect(throws: (any Error).self) { try snapshot.replacing(with: "改", documentID: id, text: original + "尾部变了") }
    }

    @Test func equivalentUnicodeWithDifferentOffsetsIsStillAChangedDocument() throws {
        let id = UUID()
        let original = "café。台词。"
        let changed = "cafe\u{0301}。台词。"
        #expect(original == changed)
        let snapshot = try ScreenplaySelectionSnapshot(documentID: id, title: "", text: original, range: (original as NSString).range(of: "台词"))
        #expect(throws: (any Error).self) { try snapshot.validate(documentID: id, text: changed) }
    }

    @Test func invalidOrOversizedSelectionIsRejectedAndContextIsBounded() throws {
        let id = UUID()
        for range in [NSRange(location: NSNotFound, length: 1), NSRange(location: 0, length: 0), NSRange(location: 2, length: Int.max), NSRange(location: 1, length: 1)] {
            #expect(throws: (any Error).self) { try ScreenplaySelectionSnapshot(documentID: id, title: "", text: "😀原文", range: range) }
        }
        let long = String(repeating: "前", count: 15_000) + "所选" + String(repeating: "后", count: 15_000)
        let snapshot = try ScreenplaySelectionSnapshot(documentID: id, title: "长剧本", text: long, range: (long as NSString).range(of: "所选"))
        #expect(snapshot.contextIsExcerpt)
        #expect(snapshot.contextBefore.count == 12_000)
        #expect(snapshot.contextAfter.count == 12_000)
        let input = try snapshot.input(conversation: [.init(role: "user", content: "只改所选")], proposal: "上次建议")
        let data = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        #expect(data["currentProposal"] as? String == "上次建议")
        #expect(data["selectedText"] as? String == "所选")
        #expect(throws: (any Error).self) { try ScreenplaySelectionSnapshot(documentID: id, title: "", text: long, range: NSRange(location: 0, length: 12_001)) }
    }

    @Test func replyDistinguishesDiscussionDeletionAndBrokenOutput() throws {
        #expect(try ScreenplaySelectionReply.decode(#"{"reply":"先讨论","proposal":null}"#).proposal == nil)
        #expect(try ScreenplaySelectionReply.decode(#"{"reply":"删除所选","proposal":""}"#).proposal == "")
        #expect(try ScreenplaySelectionReply.decode("```json\n{\"reply\":\"修改好了\",\"proposal\":\"\\n台词\\n\"}\n```").proposal == "\n台词\n")
        for bad in [#"{"reply":"没有正文"}"#, #"{"reply":"","proposal":"正文"}"#, #"{"reply":"截断","proposal":"正文""#] {
            #expect(throws: (any Error).self) { try ScreenplaySelectionReply.decode(bad) }
        }
    }

    @Test func selectionAssistantCallsClientOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let original = "内. 房间 - 日\n\n她没有回答。"
        let snapshot = try ScreenplaySelectionSnapshot(documentID: UUID(), title: "测试", text: original,
            range: (original as NSString).range(of: "她没有回答"))
        let client = SelectionAssistantClient()
        let result = try await ScreenplaySelectionAssistantService.respond(
            snapshot: snapshot, conversation: [.init(role: "user", content: "更克制")], proposal: nil,
            store: store, client: client)
        #expect(client.calls == 1)
        #expect(result.proposal == "修改后的段落")
    }

    @Test func selectionAssistantReportsRequestAndValidationStages() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let original = "内. 房间 - 日\n\n她没有回答。"
        let snapshot = try ScreenplaySelectionSnapshot(documentID: UUID(), title: "测试", text: original,
            range: (original as NSString).range(of: "她没有回答"))
        let recorder = SelectionProgressRecorder()
        _ = try await ScreenplaySelectionAssistantService.respond(
            snapshot: snapshot, conversation: [], proposal: nil, store: store,
            client: SelectionAssistantClient(), progress: { recorder.phases.append($0) })
        #expect(recorder.phases == ["正在请求模型，等待回复…", "正在校验修改建议…"])
    }

    @Test func liveEditorReplacementIsExactUndoableAndRejectsStaleSnapshot() throws {
        let original = "开场👩🏽‍⚕️。\n他说：不要走。\n保留结尾。"
        let state = SelectionEditorState(original)
        let controller = FountainEditorController()
        let editor = FountainTextEditor(text: Binding(get: { state.text }, set: { state.text = $0 }),
            paragraphAssignments: Binding(get: { state.assignments }, set: { state.assignments = $0 }),
            cursorContext: Binding(get: { state.cursor }, set: { state.cursor = $0 }),
            elementStyles: ScreenplayElementStyleDefinition.defaultStyles, controller: controller, focusSceneIndex: 0)
        let coordinator = editor.makeCoordinator()
        let view = ScreenplayPaperTextView.makeTextKit2(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
        coordinator.textView = view
        view.string = original
        view.delegate = coordinator
        view.allowsUndo = true
        coordinator.lastRepresentedText = original
        coordinator.paragraphCache.replaceAll(original)
        coordinator.applyStyles()
        let range = (original as NSString).range(of: "不要走")
        view.setSelectedRange(range)
        let id = UUID()
        let snapshot = try ScreenplaySelectionSnapshot(documentID: id, title: "", text: original, range: range)
        let undo = coordinator.screenplayUndoManager
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        try controller.applySelectionRevision(snapshot, proposal: "等等。\n@人物\n别走", documentID: id)
        undo.endUndoGrouping()
        let expected = try snapshot.replacing(with: "等等。\n@人物\n别走", documentID: id, text: original)
        #expect(view.string == expected)
        #expect(state.text == expected)
        #expect(undo.canUndo)
        #expect(throws: (any Error).self) { try controller.applySelectionRevision(snapshot, proposal: "过时稿", documentID: id) }
        #expect(view.string == expected)
        WorkspaceEditCommandRouter.perform(selector: NSSelectorFromString("undo:"), firstResponder: view)
        #expect(view.string == original)
        #expect(view.selectedRange() == range)
        WorkspaceEditCommandRouter.perform(selector: NSSelectorFromString("redo:"), firstResponder: view)
        #expect(view.string == expected)
        coordinator.cancelDeferredWork()
    }
}

@MainActor private final class SelectionEditorState {
    var text: String
    var assignments: [ScreenplayParagraphElementAssignment] = []
    var cursor = FountainCursorContext.action
    init(_ text: String) { self.text = text }
}

@MainActor private final class SelectionAssistantClient: StoryAICompleting {
    var calls = 0

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        calls += 1
        let content = #"{"reply":"可以，保留沉默的悬念。","proposal":"修改后的段落"}"#
        return StoryAICompletion(content: content, usage: .zero, task: task)
    }
}

@MainActor private final class SelectionProgressRecorder: Sendable {
    var phases: [String] = []
}
