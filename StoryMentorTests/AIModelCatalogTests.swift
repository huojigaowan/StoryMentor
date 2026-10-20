import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct AIModelCatalogTests {
    @Test func bothProvidersFetchModelsWithoutRequiringASelectedModel() throws {
        for provider in [AIProvider.deepSeek, .geminiWeb] {
            let config = configuration(provider)
            let request = try AIModelCatalog.makeRequest(configuration: config)
            #expect(request.url?.path == "/v1/models")
            #expect(request.httpMethod == "GET")
            #expect(request.httpBody == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret-test")
            let response = AIHTTPResponse(data: Data(#"{"data":[{"id":" zeta "},{"id":"alpha"},{"id":"alpha"},{"id":""}]}"#.utf8), statusCode: 200, headers: [:])
            #expect(try AIModelCatalog.models(from: response, configuration: config) == ["alpha", "zeta"])
            #expect(try AIModelCatalog.decode(Data(#"{"data":[]}"#.utf8)) == [])
        }
    }
    @Test func malformedPayloadAndAuthenticationErrorsNeverBecomeModelLists() throws {
        for text in ["not-json", #"{"data":"wrong"}"#, #"{"unexpected":[]}"#] {
            #expect(throws: (any Error).self) { try AIModelCatalog.decode(Data(text.utf8)) }
        }
        for provider in [AIProvider.deepSeek, .geminiWeb] {
            let config = configuration(provider)
            let response = AIHTTPResponse(data: Data(#"{"error":{"message":"Incorrect key secret-test"}}"#.utf8), statusCode: 401, headers: [:])
            do { _ = try AIModelCatalog.models(from: response, configuration: config); Issue.record("Expected failure") }
            catch let error as AIModelCatalogError {
                #expect(error.reason.contains("401"))
                #expect(error.requestSummary.contains("GET"))
                #expect(!error.localizedDescription.contains("secret-test"))
            }
        }
    }

    @Test func deepSeekWebDoesNotExposeOrCallModelCatalog() throws {
        let config = AIConfiguration(apiKey: "", baseURL: DeepSeekWebBridge.chatURL,
            model: "safari-current", thinkingEnabled: false, provider: .deepSeekWeb)
        #expect(throws: AIModelCatalogError.self) { try AIModelCatalog.makeRequest(configuration: config) }
        #expect(throws: AIModelCatalogError.self) { try AIModelCatalog.models(from: AIHTTPResponse(data: Data(), statusCode: 200, headers: [:]), configuration: config) }
        #expect(config.modelListRequestSummary.contains("不支持 GET /models"))
        #expect(!config.modelListRequestSummary.contains("Authorization"))
    }
    @Test func modelListDoesNotNeedModelIDButDoesNeedDeepSeekKey() throws {
        let name = "ModelCatalog.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AISettingsStore(testDeepSeekKey: "test", defaults: defaults)
        store.provider = .deepSeek
        store.model = ""
        #expect(try store.modelListConfiguration().model.isEmpty)
        #expect(throws: AIConfigurationError.self) { try store.configuration() }
        store.provider = .geminiWeb
        store.geminiModel = ""
        #expect(try store.modelListConfiguration().model.isEmpty)
        #expect(throws: AIConfigurationError.self) { try store.configuration() }
    }
    private func configuration(_ provider: AIProvider) -> AIConfiguration {
            AIConfiguration(apiKey: "secret-test", baseURL: provider == .geminiWeb ? GeminiWebBridge.baseURL : URL(string: "https://api.deepseek.com/v1/chat/completions")!, model: "", thinkingEnabled: false, provider: provider)
    }
}
