import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct AIProviderRoutingTests {
    @Test func defaultsAndRemovedProvidersMigrateToGemini() throws {
        let name = "Routing.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(AIProvider.allCases == [.geminiWeb, .deepSeek, .deepSeekWeb, .geminiSafari])
        for previous in ["", "xai", "ccSwitch", "cursor"] {
            defaults.set(previous, forKey: "ai.provider")
            let store = AISettingsStore(defaults: defaults, loadCredentials: false)
            #expect(store.provider == .geminiWeb)
            #expect(store.selectedModel == "gemini-argon")
            #expect(defaults.string(forKey: "ai.provider") == "geminiWeb")
        }
    }

    @Test func geminiWebVersionIsNoLongerOfferedButAnExistingSettingKeepsIt() throws {
        // The old Gemini connection the author relies on stays offered.
        #expect(AIProvider.selectable(current: .deepSeek) == [.geminiWeb, .deepSeek, .deepSeekWeb])
        #expect(AIProvider.selectable(current: .geminiWeb) == [.geminiWeb, .deepSeek, .deepSeekWeb])
        // Someone already on Gemini 网页版 is not silently rerouted.
        #expect(AIProvider.selectable(current: .geminiSafari) == AIProvider.allCases)
        let name = "Routing.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("geminiSafari", forKey: "ai.provider")
        let store = AISettingsStore(defaults: defaults, loadCredentials: false)
        #expect(store.provider == .geminiSafari)
        #expect(defaults.string(forKey: "ai.provider") == "geminiSafari")
    }

    @Test func allRoutesFollowSelectedProviderAndPersist() async throws {
        let name = "Routing.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AISettingsStore(testDeepSeekKey: "ds-test", defaults: defaults)
        for provider in AIProvider.allCases {
            store.provider = provider
            for route in [ModelRoute.draft, .directive, .review] {
                let config = try await store.readyConfiguration(for: route)
                #expect(config.provider == provider)
                #expect(config.thinkingEnabled == (provider == .deepSeek))
                #expect(config.apiKey == (provider == .deepSeek ? "ds-test" : ""))
                if provider == .deepSeekWeb {
                    #expect(config.model == "safari-current")
                    #expect(config.baseURL == DeepSeekWebBridge.chatURL)
                }
                if provider == .geminiSafari {
                    #expect(config.model == "safari-current")
                    #expect(config.baseURL.absoluteString == "https://gemini.google.com")
                }
            }
            let restored = AISettingsStore(testDeepSeekKey: "ds-test", defaults: defaults)
            #expect(restored.provider == provider)
        }
        store.provider = .deepSeek
        let missing = AISettingsStore(defaults: defaults, loadCredentials: false)
        #expect(throws: AIConfigurationError.self) { try missing.configuration() }
    }

    @Test func requestsUseCorrectTransportAndOmitGeminiThinking() throws {
        for provider in [AIProvider.deepSeek, .geminiWeb] {
            let config = AIConfiguration(apiKey: "test-secret", baseURL: provider == .geminiWeb
                ? GeminiWebBridge.baseURL : URL(string: "https://api.deepseek.com/v1/chat/completions?token=hidden")!,
                model: provider == .geminiWeb ? "gemini-argon" : "deepseek-v4-pro", thinkingEnabled: true, provider: provider)
            let request = try DeepSeekClient(configuration: config).makeRequest(messages: [.init(role: "user", content: "test")], maxTokens: 42, jsonMode: true)
            #expect(request.url?.path == "/v1/chat/completions")
            #expect(request.url?.query == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret")
            let requestData = try #require(request.httpBody)
            let body = try #require(JSONSerialization.jsonObject(with: requestData) as? [String: Any])
            #expect((body["thinking"] != nil) == (provider == .deepSeek))
            #expect((body["response_format"] as? [String: String])?["type"] == "json_object")
            #expect(!config.requestSummary.contains("test-secret"))
            #expect(!config.requestSummary.contains("hidden"))
        }
    }

    @Test func onlyWholeImportedGeminiRequestsUseLongTimeoutAndTaskHeader() throws {
        let gemini = AIConfiguration(apiKey: "", baseURL: GeminiWebBridge.baseURL,
            model: "gemini-argon", thinkingEnabled: false, provider: .geminiWeb)
        let imported = try DeepSeekClient(configuration: gemini).makeRequest(
            messages: [.init(role: "user", content: "source")], maxTokens: 42,
            jsonMode: true, task: .analyzeImportedScript)
        #expect(imported.timeoutInterval == 1_950)
        #expect(imported.value(forHTTPHeaderField: "X-StoryMentor-Task") == StoryAITask.analyzeImportedScript.rawValue)

        let ordinary = try DeepSeekClient(configuration: gemini).makeRequest(
            messages: [.init(role: "user", content: "source")], maxTokens: 42,
            jsonMode: true, task: .selectionAssistant)
        #expect(ordinary.timeoutInterval == 600)
        #expect(ordinary.value(forHTTPHeaderField: "X-StoryMentor-Task") == nil)

        let deepSeek = AIConfiguration(apiKey: "test", baseURL: URL(string: "https://api.deepseek.com/v1")!,
            model: "deepseek-v4-pro", thinkingEnabled: true, provider: .deepSeek)
        let deepSeekImported = try DeepSeekClient(configuration: deepSeek).makeRequest(
            messages: [.init(role: "user", content: "source")], maxTokens: 42,
            jsonMode: true, task: .analyzeImportedScript)
        #expect(deepSeekImported.timeoutInterval == 600)
        #expect(deepSeekImported.value(forHTTPHeaderField: "X-StoryMentor-Task") == nil)

        let web = AIConfiguration(apiKey: "", baseURL: DeepSeekWebBridge.chatURL,
            model: "safari-current", thinkingEnabled: false, provider: .deepSeekWeb)
        #expect(web.requestSummary.contains("当前网页会话"))
        #expect(web.requestSummary.contains("不发送 POST /chat/completions"))
        #expect(!web.requestSummary.contains("Authorization"))
    }
}
