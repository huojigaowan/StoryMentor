import Foundation
import Testing
@testable import StoryMentor

@Suite("Gemini web connection")
struct GeminiWebTests {
    @Test @MainActor func defaultsAndAllRoutes() throws {
        let name = "GeminiWebTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AISettingsStore(defaults: defaults, loadCredentials: false)
        settings.provider = .geminiWeb
        #expect(settings.selectedModel == "gemini-argon")
        for route in [ModelRoute.draft, .directive, .review] {
            let config = try settings.configuration(for: route)
            #expect(config.provider == .geminiWeb)
            #expect(config.model == "gemini-argon")
            #expect(config.chatCompletionsEndpoint.absoluteString == "http://127.0.0.1:4984/v1/chat/completions")
            #expect(config.modelsEndpoint.absoluteString == "http://127.0.0.1:4984/v1/models")
        }
    }

    @Test func acceptsFencedJSONAndRejectsPartialOutput() throws {
        let normalized = try GeminiWebBridge.normalizedJSON("```json\n{\"ok\":true}\n```")
        #expect(normalized == "{\"ok\":true}")
        #expect(throws: (any Error).self) { try GeminiWebBridge.normalizedJSON("```json\n{\"ok\":true\n```") }
        #expect(throws: (any Error).self) { try GeminiWebBridge.normalizedJSON("前言 {\"ok\":true}") }
    }

    @Test func safariLanguageBadgeDoesNotBreakCompleteJSON() throws {
        #expect(try GeminiWebBridge.normalizedSafariJSON("JSON\n{\"ok\": true}\n") == "{\"ok\": true}")
        #expect(throws: (any Error).self) { try GeminiWebBridge.normalizedSafariJSON("说明\n{\"ok\":true}") }
        #expect(throws: (any Error).self) { try GeminiWebBridge.normalizedSafariJSON("JSON\n{\"ok\":true") }
        #expect(throws: (any Error).self) { try GeminiWebBridge.normalizedSafariJSON("JSON\n{\"ok\":true}\n额外内容") }
    }

    @Test func safariRepairsOnlySinglePrematureObjectClose() throws {
        let malformed = #"{"reply":"完整回答...？"},"proposal":null}"#
        #expect(try GeminiWebBridge.normalizedSafariJSON(malformed) == #"{"reply":"完整回答...？","proposal":null}"#)
        #expect(try GeminiWebBridge.normalizedSafariJSON("json\n" + malformed) == #"{"reply":"完整回答...？","proposal":null}"#)
        #expect(try GeminiWebBridge.normalizedSafariJSON(#"{"reply":"他说 \"你好\"，包含 {括号}"},"proposal":null}"#)
            == #"{"reply":"他说 \"你好\"，包含 {括号}","proposal":null}"#)
        #expect(try GeminiWebBridge.normalizedSafariJSON(#"{"reply":"正常","proposal":null}"#)
            == #"{"reply":"正常","proposal":null}"#)
    }

    @Test func safariDoesNotRepairOtherMalformedOrMixedOutput() throws {
        #expect(throws: (any Error).self) {
            try GeminiWebBridge.normalizedSafariJSON(#"{"reply":"x"},"proposal":"unterminated}"#)
        }
        #expect(throws: (any Error).self) {
            try GeminiWebBridge.normalizedSafariJSON(#"{"reply":"x"},"reply":null}"#)
        }
        #expect(throws: (any Error).self) {
            try GeminiWebBridge.normalizedSafariJSON(#"{"reply":"x"},"proposal"}"#)
        }
        #expect(throws: (any Error).self) {
            try GeminiWebBridge.normalizedSafariJSON(#"{"reply":"x"},"proposal":}"#)
        }
        #expect(throws: (any Error).self) {
            try GeminiWebBridge.normalizedSafariJSON(#"{"\u0072eply":"x"},"reply":null}"#)
        }
        #expect(throws: (any Error).self) {
            try GeminiWebBridge.normalizedSafariJSON(#"{"reply":"x"}, {"proposal":null}"#)
        }
        #expect(throws: (any Error).self) {
            try GeminiWebBridge.normalizedSafariJSON(#"{"reply":"x"},"proposal":null}尾文"#)
        }
    }

    @Test func importedAnalysisPreservesExactQuotesWhileNormalCopyIsSimplified() throws {
        let json = #"{"title":"傳統標題","draft":"傳統草案","sources":[{"quote":"來源：傳統字體與龍門。"}]}"#
        let imported = try DeepSeekClient.normalizedCompletionContent(
            json,
            provider: .deepSeek,
            jsonMode: true,
            preserveSourceText: true
        )
        #expect(imported == json)
        #expect(imported.contains("\"quote\":\"來源：傳統字體與龍門。\""))

        let ordinary = try DeepSeekClient.normalizedCompletionContent(
            json,
            provider: .deepSeek,
            jsonMode: true
        )
        #expect(ordinary.contains("\"title\":\"传统标题\""))
        #expect(ordinary.contains("\"draft\":\"传统草案\""))
        #expect(ordinary.contains("\"quote\":\"来源：传统字体与龙门。\""))
    }

    @Test @MainActor func refusesRemoteDestination() throws {
        let config = AIConfiguration(apiKey: "test", baseURL: URL(string: "https://example.com/v1")!,
            model: "gemini-argon", thinkingEnabled: false, provider: .geminiWeb)
        #expect(throws: (any Error).self) { try AIModelCatalog.makeRequest(configuration: config) }
        #expect(throws: (any Error).self) {
            try DeepSeekClient(configuration: config).makeRequest(messages: [], maxTokens: 10, jsonMode: true)
        }
    }
}
