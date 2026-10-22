import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct LibraryAIServiceTests {
    @Test func longManuscriptSendsOnlyTheSelectedPassageAndBoundedUnicodeContext() throws {
        let prefix = "未提供的远处秘密。" + String(repeating: "前文👩🏽‍⚕️。", count: 2_000)
        let selected = "她說：cafe\u{0301} 裡的燈熄了。"
        let suffix = String(repeating: "后文😀。", count: 2_000) + "未提供的最后一章。"
        let text = prefix + selected + suffix
        let request = try prepare(.rewrite, text: text, range: (text as NSString).range(of: selected))
        #expect(request.selectedText.utf16.elementsEqual(selected.utf16))
        #expect(request.before.utf16.count <= LibraryAIService.maximumBeforeUTF16)
        #expect(request.after.utf16.count <= LibraryAIService.maximumAfterUTF16)
        #expect(Range(request.beforeRange.nsRange, in: text) != nil)
        #expect(Range(request.afterRange.nsRange, in: text) != nil)
        #expect(request.omittedBeforeUTF16 > 0)
        #expect(request.omittedAfterUTF16 > 0)
        #expect(request.sourceHash == LockedBundleStore.hash(text))
        let input = try LibraryAIService.encodedInput(request: request)
        #expect(!input.contains("未提供的远处秘密"))
        #expect(!input.contains("未提供的最后一章"))
        let stored = try JSONEncoder().encode(request)
        let restored = try JSONDecoder().decode(LibraryAIRequest.self, from: stored)
        #expect(restored == request)
        #expect(stored.count < text.utf8.count)
    }

    @Test func invalidOrOversizedSelectionsAreRejectedRatherThanSilentlyTruncated() throws {
        for range in [NSRange(location: NSNotFound, length: 1),
                      NSRange(location: 1, length: Int.max),
                      NSRange(location: 1, length: 1)] {
            #expect(throws: (any Error).self) {
                try prepare(.rewrite, text: "😀文字", range: range)
            }
        }
        #expect(throws: (any Error).self) {
            try prepare(.rewrite, text: String(repeating: "字", count: 12_001))
        }
        #expect(throws: (any Error).self) {
            try prepare(.continueWriting, text: "不要替换这一句。")
        }
    }

    @Test func feedbackWithoutSelectionNamesItsLocalParagraphAndCannotReturnADraft() throws {
        let text = "前面的段落。\n\n她没有回头。\n\n后面的段落。"
        let caret = (text as NSString).range(of: "没有").location
        let request = try prepare(.feedback, text: text, range: NSRange(location: caret, length: 0))
        #expect(request.range.length > 0)
        #expect(request.selectedText.contains("她没有回头"))
        #expect(!request.selectedText.contains("前面的段落"))
        let response = try LibraryAIService.decode(content: json(reply: "原句里的动机尚不清楚。", proposal: nil), request: request)
        #expect(response.proposal == nil)
        #expect(response.request.range == request.range)
        #expect(throws: (any Error).self) {
            try LibraryAIService.decode(content: json(reply: "改好了。", proposal: "她回头了。"), request: request)
        }
    }

    @Test func objectSyntaxIsHiddenBehindTokensThenRestoredExactly() throws {
        let objects = "[[旧友|她]] ![画像](attachment:original-image) [^不能更动的脚注] [地址](https://example.invalid/a)"
        let request = try prepare(.rewrite, text: "她看见 " + objects + "。")
        #expect(request.protectedObjects.count == 4)
        let input = try LibraryAIService.encodedInput(request: request)
        #expect(!input.contains("attachment:original-image"))
        #expect(!input.contains("不能更动的脚注"))
        #expect(request.maskedSelection.contains("⟦保留对象:"))
        let candidate = request.maskedSelection.replacingOccurrences(of: "她看见", with: "她终于看见")
        let reply = try LibraryAIService.decode(content: json(reply: "收紧了动词。", proposal: candidate), request: request)
        #expect(reply.proposal == "她终于看见 " + objects + "。")
        #expect(!(reply.proposal ?? "").contains("⟦保留对象:"))
        let stored = try JSONEncoder().encode(reply)
        #expect(try JSONDecoder().decode(LibraryAIReply.self, from: stored) == reply)
    }

    @Test func missingDuplicatedAndReorderedObjectsAreRejected() throws {
        let request = try prepare(.rewrite, text: "先看 [[甲]]，再看 [[乙]]。")
        let first = request.protectedObjects[0].token
        let second = request.protectedObjects[1].token
        for candidate in ["先看她。", first + first + second, second + first] {
            #expect(throws: (any Error).self) {
                try LibraryAIService.decode(content: json(reply: "修改说明。", proposal: candidate), request: request)
            }
        }
    }

    @Test func fabricatedLinksAndObjectsCannotEnterAPlainProseCandidate() throws {
        let request = try prepare(.rewrite, text: "她等着。")
        for candidate in ["她看见 [[新人物]]。", "![图](attachment:made-up)", "她想起 [^新脚注]。",
                          "[无来源链接](https://example.invalid)"] {
            #expect(throws: (any Error).self) {
                try LibraryAIService.decode(content: json(reply: "说明。", proposal: candidate), request: request)
            }
        }
    }

    @Test func editedCandidateMustKeepObjectsBeforeItCanBeRetried() throws {
        let request = try prepare(.expand, text: "她看着 [[旧友]]。")
        let current = "她久久看着 [[旧友]]，没有开口。"
        let encoded = try LibraryAIService.encodedInput(request: request, currentProposal: current)
        #expect(encoded.contains("她久久看着"))
        #expect(encoded.contains(request.protectedObjects[0].token))
        #expect(!encoded.contains("[[旧友]]"))
        #expect(throws: (any Error).self) {
            try LibraryAIService.encodedInput(request: request, currentProposal: "她久久看着 [[新人物]]。")
        }
    }

    @Test func selectionAndCaretCannotCutAnExistingObject() throws {
        let text = "门外是 [[旧友|他]]。"
        let inside = (text as NSString).range(of: "旧友")
        #expect(throws: (any Error).self) { try prepare(.rewrite, text: text, range: inside) }
        #expect(throws: (any Error).self) {
            try prepare(.continueWriting, text: text, range: NSRange(location: inside.location, length: 0))
        }
    }

    @Test func codeFenceContentsAreRejectedInsteadOfBecomingLiveWikiLinks() throws {
        let text = "她看着屏幕。\n```text\n[[这不是双链]]\n```\n她关掉屏幕。"
        let code = (text as NSString).range(of: "[[这不是双链]]")
        #expect(throws: (any Error).self) { try prepare(.rewrite, text: text, range: code) }
        #expect(throws: (any Error).self) {
            try prepare(.continueWriting, text: text, range: NSRange(location: code.location, length: 0))
        }
        #expect(throws: (any Error).self) {
            try prepare(.feedback, text: text, range: NSRange(location: code.location + 3, length: 0))
        }
        #expect(throws: (any Error).self) { try prepare(.rewrite, text: text) }
        let prose = (text as NSString).range(of: "她关掉屏幕。")
        #expect(try prepare(.rewrite, text: text, range: prose).selectedText == "她关掉屏幕。")
    }

    @Test func novelPromptBypassesUnrelatedScreenplayStoresAndPreservesSourceLanguage() throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.write("damaged screenplay plan", to: SeriesStoryPlanStore.path)
        let prompt = try PromptAssembler.prepare(task: .libraryWriting, input: "原稿保持繁體與 English。", store: store)
        let system = prompt.messages.filter { $0.role == "system" }.map(\.content).joined()
        #expect(system.contains("不是剧本工作区"))
        #expect(!system.contains("候选使用 Fountain 分段"))
        #expect(!system.contains("<全局定案，只读边界>"))
        #expect(system.contains("不擅自把繁体改成简体"))
        #expect(system.contains(MindfulWritingPolicy.instruction))
        #expect(prompt.messages.last?.content == "原稿保持繁體與 English。")
    }

    @Test func malformedAndEmptyModelRepliesLeaveNoAdoptableProposal() throws {
        let request = try prepare(.shorten, text: "她站在雨里。")
        for content in ["{}", "{\"reply\":\"说明\"}", json(reply: "", proposal: "候选。"), json(reply: "说明。", proposal: "")] {
            #expect(throws: (any Error).self) { try LibraryAIService.decode(content: content, request: request) }
        }
        let discussion = try LibraryAIService.decode(content: json(reply: "需要作者决定这里的动机。", proposal: nil), request: request)
        #expect(discussion.proposal == nil)
    }

    @Test func serviceUsesOneExplicitNovelRequestAndCancellationNeverStartsASecondCall() async throws {
        let request = try prepare(.continueWriting, text: "她停在门口。", range: NSRange(location: 6, length: 0))
        let client = NovelServiceStub(content: json(reply: "接住动作。", proposal: "她抬起手。"))
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let reply = try await LibraryAIService.respond(request: request, store: store, client: client, requestID: UUID())
        #expect(reply.proposal == "她抬起手。")
        #expect(client.tasks == [.libraryWriting])
        let cancelled = Task { @MainActor in
            try await LibraryAIService.respond(request: request, store: store, client: client, requestID: UUID())
        }
        cancelled.cancel()
        do { _ = try await cancelled.value; Issue.record("Cancelled request unexpectedly returned.") }
        catch is CancellationError { }
        #expect(client.tasks == [.libraryWriting])
    }

    private func prepare(_ action: LibraryAIAction, text: String, range: NSRange? = nil) throws -> LibraryAIRequest {
        try LibraryAIService.prepare(action: action, sheetID: UUID(), title: "测试小说", text: text,
            range: CreativeTextRange(range ?? NSRange(location: 0, length: text.utf16.count)))
    }

    private func json(reply: String, proposal: String?) -> String {
        let value: Any = proposal.map { $0 as Any } ?? NSNull()
        let data = try! JSONSerialization.data(withJSONObject: ["reply": reply, "proposal": value])
        return String(decoding: data, as: UTF8.self)
    }
}

@MainActor
private final class NovelServiceStub: StoryAICompleting {
    var tasks: [StoryAITask] = []
    let content: String
    init(content: String) { self.content = content }
    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        tasks.append(task)
        return StoryAICompletion(content: content, usage: .zero, task: task, usageReported: false)
    }
}
