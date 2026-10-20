import Foundation
import Testing
@testable import StoryMentor

struct WebCompletionFormatTests {
    @Test func independentDeepSeekAnswerCanBeDecodedWithoutChangingItsReply() throws {
        let text = #"{"reply":"“不允许则更独立”是兼容补充。\n先铺垫商号证人。"},"proposal":null}"#
        let normalized = try DeepSeekClient.normalizedWebCompletionContent(text, provider: .deepSeekWeb, jsonMode: true)
        let reply = try JSONDecoder().decode(WorkshopAIReply.self, from: Data(normalized.utf8))
        #expect(reply.reply == "“不允许则更独立”是兼容补充。\n先铺垫商号证人。")
        #expect(reply.proposal == nil)
        #expect(throws: (any Error).self) { try GeminiWebBridge.normalizedJSON(text) }
    }

    @Test func malformedWebAnswerHasProviderSpecificFormatError() {
        do {
            _ = try DeepSeekClient.normalizedWebCompletionContent(#"{"reply":"未完成"#,
                provider: .deepSeekWeb, jsonMode: true)
            Issue.record("不完整回复必须拒绝")
        } catch DeepSeekError.invalidWebJSON(let provider) {
            #expect(provider == "DeepSeek 网页版")
        } catch { Issue.record("网页格式问题不应被报告为接口或网络错误：\(error)") }
    }

    @Test func ordinaryTextDoesNotGoThroughJSONRepair() throws {
        let text = #"{"reply":"这是剧本中的原样文字"},"proposal":null}"#
        #expect(try DeepSeekClient.normalizedWebCompletionContent(text, provider: .deepSeekWeb, jsonMode: false) == text)
    }
}
