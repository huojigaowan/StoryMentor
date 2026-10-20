import Foundation
import Observation

nonisolated enum AIProvider: String, CaseIterable, Identifiable, Sendable {
    case geminiWeb
    case deepSeek
    case deepSeekWeb
    case geminiSafari

    var id: Self { self }

    var displayName: String {
        switch self {
        case .deepSeek:
            "DeepSeek API"
        case .deepSeekWeb:
            "DeepSeek 网页版"
        case .geminiSafari:
            "Gemini 网页版"
        case .geminiWeb:
            "Gemini 网页（旧连接）"
        }
    }

    var supportsDeepSeekThinking: Bool {
        self == .deepSeek
    }

    /// Connections offered for new work. Gemini 网页版 (`.geminiSafari`) is
    /// no longer offered; a setting that already uses it keeps working and
    /// stays listed until the author switches away. Its case, bridge and
    /// stored requests remain readable for recovery.
    static func selectable(current: AIProvider) -> [AIProvider] {
        allCases.filter { $0 != .geminiSafari || $0 == current }
    }
}

/// Task-specific model choices always stay within the selected provider.
nonisolated enum ModelRoute: String, Sendable {
    /// The selected provider's model for drafts and extraction.
    case draft
    /// DeepSeek model used for dramatic directives. Defaults to deepseek-v4-pro.
    case directive
    /// The selected provider's model for review.
    case review
}

nonisolated enum AICredentialState: Equatable, Sendable {
    case loading
    case available
    case missing
    case error
}

@Observable
@MainActor
final class AISettingsStore {
    private enum DefaultsKey {
        static let provider = "ai.provider"
        static let model = "ai.deepseek.model"
        static let baseURL = "ai.deepseek.baseURL"
        static let thinking = "ai.deepseek.thinking"
        static let directiveModel = "ai.deepseek.directiveModel"
    }

    @ObservationIgnored private var defaults: UserDefaults = .standard
    private(set) var apiKey: String
    private(set) var apiKeyFromKeychain = false
    private(set) var credentialState: AICredentialState = .loading
    private var deepSeekCredentialRevision = 0
    #if DEBUG
    private var testConfiguration: AIConfiguration?
    private var skipGeminiRuntimeForTests = false

    /// Exercises the production pipeline without opening the author's keychain.
    init(testConfiguration: AIConfiguration) {
        self.testConfiguration = testConfiguration
        apiKey = testConfiguration.apiKey
        provider = testConfiguration.provider
        model = testConfiguration.model
        baseURLString = testConfiguration.baseURL.absoluteString
        thinkingEnabled = testConfiguration.thinkingEnabled
        directiveModel = testConfiguration.model
        credentialState = .available
    }

    /// Isolated credentials for routing regressions; never opens the author's keychain.
    convenience init(testDeepSeekKey: String, defaults: UserDefaults) {
        self.init(defaults: defaults, loadCredentials: false)
        apiKey = testDeepSeekKey
        credentialState = hasAPIKey ? .available : .missing
    }
    #endif

    var provider: AIProvider {
        didSet {
            defaults.set(provider.rawValue, forKey: DefaultsKey.provider)
        }
    }

    var model: String {
        didSet { defaults.set(model, forKey: DefaultsKey.model) }
    }

    var baseURLString: String {
        didSet { defaults.set(baseURLString, forKey: DefaultsKey.baseURL) }
    }

    var thinkingEnabled: Bool {
        didSet { defaults.set(thinkingEnabled, forKey: DefaultsKey.thinking) }
    }

    var directiveModel: String {
        didSet { defaults.set(directiveModel, forKey: DefaultsKey.directiveModel) }
    }

    var geminiModel: String = "gemini-argon" {
        didSet { defaults.set(geminiModel, forKey: "ai.geminiWeb.model") }
    }
    private var geminiLocalKey = ""

    var selectedCredentialState: AICredentialState {
        switch provider {
        case .deepSeek: credentialState
        case .deepSeekWeb: DeepSeekWebBridge.shared.composerObserved ? .available : .missing
        case .geminiSafari: DeepSeekWebBridge.shared.composerObserved ? .available : .missing
        case .geminiWeb: .available
        }
    }

    var hasSelectedAPIKey: Bool {
        switch provider {
        case .deepSeek: hasAPIKey
        case .deepSeekWeb: true
        case .geminiSafari: true
        case .geminiWeb: true
        }
    }

    var selectedKeyFromKeychain: Bool {
        switch provider {
        case .deepSeek: apiKeyFromKeychain
        case .deepSeekWeb: false
        case .geminiSafari: false
        case .geminiWeb: false
        }
    }

    var selectedModel: String {
        switch provider {
        case .deepSeek: model
        case .deepSeekWeb: "safari-current"
        case .geminiSafari: "safari-current"
        case .geminiWeb: geminiModel
        }
    }

    var selectedBaseURLString: String {
        switch provider {
        case .deepSeek: baseURLString
        case .deepSeekWeb: DeepSeekWebBridge.chatURL.absoluteString
        case .geminiSafari: "https://gemini.google.com"
        case .geminiWeb: GeminiWebBridge.baseURL.absoluteString
        }
    }

    var hasAPIKey: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasSelectedModel: Bool {
        !selectedModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(defaults: UserDefaults = .standard, loadCredentials: Bool = true) {
        self.defaults = defaults

        // Accessing an encrypted keychain item can wait on the security daemon.
        // Never put that round-trip on SwiftUI's launch path: the workbench can
        // render immediately, then DeepSeek becomes available as soon as the
        // existing credential is read.
        apiKey = ""
        let storedProvider = defaults.string(forKey: DefaultsKey.provider)
        provider = storedProvider.flatMap(AIProvider.init(rawValue:)) ?? .geminiWeb
        model = defaults.string(forKey: DefaultsKey.model) ?? "deepseek-v4-pro"
        baseURLString = defaults.string(forKey: DefaultsKey.baseURL) ?? "https://api.deepseek.com"

        thinkingEnabled = defaults.object(forKey: DefaultsKey.thinking) as? Bool ?? true
        directiveModel = defaults.string(forKey: DefaultsKey.directiveModel) ?? "deepseek-v4-pro"

        geminiModel = defaults.string(forKey: "ai.geminiWeb.model") ?? "gemini-argon"
        defaults.set(provider.rawValue, forKey: DefaultsKey.provider)

        #if DEBUG
        skipGeminiRuntimeForTests = !loadCredentials
        #endif
        guard loadCredentials else {
            credentialState = .missing
            return
        }

        #if DEBUG
        if AppRuntime.usesIsolatedData {
            // UI fixtures never need the author's credentials. Real provider
            // smoke tests have their own explicit network launch argument.
            credentialState = .missing
            return
        }
        #endif

        // Keep any credentials written by older releases untouched. They are
        // no longer selected by this provider list, but removing user data at
        // launch is neither necessary nor safe.
        Task { [weak self] in
            guard let self else { return }
            let deepSeekRevision = deepSeekCredentialRevision
            let storedKey = await Task.detached(priority: .userInitiated) {
                do {
                    return CredentialLoadResult.loaded(try KeychainService.loadAPIKey())
                } catch {
                    return CredentialLoadResult.failed
                }
            }.value
            switch storedKey {
            case .loaded(let load):
                if deepSeekCredentialRevision == deepSeekRevision {
                    apiKey = load.value ?? ""
                    apiKeyFromKeychain = load.fromKeychain
                }
                credentialState = hasAPIKey ? .available : .missing
            case .failed:
                credentialState = hasAPIKey ? .available : .error
            }
        }
    }

    func saveAPIKey(_ value: String) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AIConfigurationError.missingAPIKey(.deepSeek)
        }
        try KeychainService.saveAPIKey(trimmed)
        deepSeekCredentialRevision += 1
        apiKey = trimmed
        apiKeyFromKeychain = true
        credentialState = .available
    }

    func removeAPIKey() throws {
        try KeychainService.deleteAPIKey()
        deepSeekCredentialRevision += 1
        apiKey = ""
        apiKeyFromKeychain = false
        credentialState = .missing
    }

    /// Keychain loading is asynchronous; a launch-time click must not be
    /// misreported as a missing key or block the main thread.
    func readyConfiguration(timeout: Duration = .seconds(30)) async throws -> AIConfiguration {
        try await readyConfiguration(for: .draft, timeout: timeout)
    }

    func readyConfiguration(for route: ModelRoute, timeout: Duration = .seconds(30)) async throws -> AIConfiguration {
        try await prepareLocalConnection()
        try await waitForSelectedCredential(timeout: timeout)
        return try configuration(for: route)
    }

    func readyModelListConfiguration(timeout: Duration = .seconds(30)) async throws -> AIConfiguration {
        try await prepareLocalConnection()
        try await waitForSelectedCredential(timeout: timeout)
        return try modelListConfiguration()
    }

    private func prepareLocalConnection() async throws {
        guard provider == .geminiWeb || provider == .deepSeekWeb || provider == .geminiSafari else { return }
        #if DEBUG
        if skipGeminiRuntimeForTests { return }
        #endif
        if provider == .deepSeekWeb || provider == .geminiSafari {
            let bridge = DeepSeekWebBridge.shared
            try await bridge.prepare(provider: provider)
            guard bridge.composerObserved else { throw DeepSeekWebBridgeError.loginRequired }
        } else {
            geminiLocalKey = try await GeminiWebBridge.prepare()
        }
    }

    private func waitForSelectedCredential(timeout: Duration) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while selectedCredentialState == .loading, !hasSelectedAPIKey {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw AIConfigurationError.credentialsLoading }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func configuration() throws -> AIConfiguration {
        try configuration(for: .draft)
    }

    /// Listing models requires a credential and endpoint, but no model has to be selected yet.
    func modelListConfiguration() throws -> AIConfiguration {
        switch provider {
        case .deepSeek:
            return try deepSeekConfiguration(modelID: model, thinking: thinkingEnabled, requiresModel: false)
        case .deepSeekWeb:
            return webConfiguration()
        case .geminiSafari:
            return safariConfiguration(provider: .geminiSafari, baseURL: URL(string: "https://gemini.google.com")!)
        case .geminiWeb:
            return try geminiConfiguration(requiresModel: false)
        }
    }

    func configuration(for route: ModelRoute) throws -> AIConfiguration {
        #if DEBUG
        if let testConfiguration { return testConfiguration }
        #endif
        switch provider {
        case .deepSeek:
            if route == .directive {
                return try deepSeekConfiguration(modelID: directiveModel, thinking: true)
            }
            return try deepSeekConfiguration(modelID: model, thinking: thinkingEnabled)
        case .deepSeekWeb:
            return webConfiguration()
        case .geminiSafari:
            return safariConfiguration(provider: .geminiSafari, baseURL: URL(string: "https://gemini.google.com")!)
        case .geminiWeb:
            return try geminiConfiguration()
        }
    }

    private func deepSeekConfiguration(modelID: String, thinking: Bool, requiresModel: Bool = true) throws -> AIConfiguration {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if credentialState == .loading { throw AIConfigurationError.credentialsLoading }
            if credentialState == .error { throw AIConfigurationError.credentialsUnavailable }
            throw AIConfigurationError.missingAPIKey(.deepSeek)
        }
        let trimmedBaseURL = baseURLString.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard let baseURL = URL(string: trimmedBaseURL),
              Self.isAllowedRemoteURL(baseURL) else {
            throw AIConfigurationError.invalidBaseURL(.deepSeek)
        }
        guard baseURL.host?.lowercased() != "api.x.ai" else { throw AIConfigurationError.invalidBaseURL(.deepSeek) }
        let trimmedModel = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requiresModel || !trimmedModel.isEmpty else {
            throw AIConfigurationError.missingModelID(.deepSeek)
        }
        return AIConfiguration(
            apiKey: apiKey,
            baseURL: baseURL,
            model: trimmedModel,
            thinkingEnabled: thinking,
            provider: .deepSeek
        )
    }

    private func geminiConfiguration(requiresModel: Bool = true) throws -> AIConfiguration {
        let selected = geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requiresModel || !selected.isEmpty else { throw AIConfigurationError.missingModelID(.geminiWeb) }
        return AIConfiguration(apiKey: geminiLocalKey, baseURL: GeminiWebBridge.baseURL,
            model: selected, thinkingEnabled: false, provider: .geminiWeb)
    }

    private func webConfiguration() -> AIConfiguration {
        AIConfiguration(apiKey: "", baseURL: DeepSeekWebBridge.chatURL,
            model: "safari-current", thinkingEnabled: false, provider: .deepSeekWeb)
    }

    private func safariConfiguration(provider: AIProvider, baseURL: URL) -> AIConfiguration {
        AIConfiguration(apiKey: "", baseURL: baseURL, model: "safari-current", thinkingEnabled: false, provider: provider)
    }

    /// Remote provider traffic must use TLS. Plain HTTP is retained only for
    /// local development servers, where no credential should leave the host.
    nonisolated static func isAllowedRemoteURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let rawHost = url.host?.lowercased(),
              !rawHost.isEmpty,
              url.user == nil,
              url.password == nil else {
            return false
        }
        if scheme == "https" {
            return true
        }
        guard scheme == "http" else { return false }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }
}

private nonisolated enum CredentialLoadResult: Sendable {
    case loaded(APIKeyLoad)
    case failed
}

nonisolated struct AIConfiguration: Hashable, Sendable {
    let apiKey: String
    let baseURL: URL
    let model: String
    let thinkingEnabled: Bool
    let provider: AIProvider
    var generationLedgerID: UUID?
    var generationStage: String?
    #if DEBUG
    var debugTransportID: UUID?
    #endif

    init(
        apiKey: String,
        baseURL: URL,
        model: String,
        thinkingEnabled: Bool,
        provider: AIProvider = .deepSeek,
        generationLedgerID: UUID? = nil,
        generationStage: String? = nil
    ) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.model = model
        self.thinkingEnabled = thinkingEnabled
        self.provider = provider
        self.generationLedgerID = generationLedgerID
        self.generationStage = generationStage
    }

    var chatCompletionsEndpoint: URL {
        endpoint(appending: ["chat", "completions"])
    }

    /// Safe diagnostics only: never include a key, request content, or URL query credentials.
    var requestDestination: String {
        if provider == .deepSeekWeb || provider == .geminiSafari {
            return "\(provider.displayName) · 当前网页会话\n通过网页完成，不发送 POST /chat/completions"
        }
        var components = URLComponents(url: chatCompletionsEndpoint, resolvingAgainstBaseURL: false)
        components?.user = nil
        components?.password = nil
        components?.query = nil
        components?.fragment = nil
        return "\(provider.displayName) · \(model)\nPOST \(components?.url?.absoluteString ?? "无效地址")"
    }

    var requestSummary: String {
        if provider == .deepSeekWeb || provider == .geminiSafari {
            return "\(requestDestination)\n认证：当前网页会话；不读取 Cookie；不发送 API 鉴权头"
        }
        if provider == .geminiWeb {
            return "\(requestDestination)\n认证：本机保存的网页会话；连接由应用自动启动\n协议：OpenAI 兼容 JSON；网页端不报告 token 用量"
        }
        var fields = "model, messages[{role, content}], max_tokens, temperature, response_format, stream=false"
        if provider.supportsDeepSeekThinking {
            fields += ", thinking={type: \(thinkingEnabled ? "enabled" : "disabled")}"
        }
        return "\(requestDestination)\nAuthorization: Bearer <\(provider.displayName) Key>\nContent-Type: application/json\nJSON: \(fields)"
    }

    var modelsEndpoint: URL {
        return endpoint(appending: ["models"])
    }

    var authorizationHeader: String {
        if provider == .deepSeekWeb || provider == .geminiSafari { return "" }
        return "Bearer \(apiKey)"
    }

    var modelListRequestSummary: String {
        if provider == .deepSeekWeb || provider == .geminiSafari {
            return "\(provider.displayName)\n当前网页模式由所选网页会话决定；不支持 GET /models，也不伪造模型目录"
        }
        var components = URLComponents(url: modelsEndpoint, resolvingAgainstBaseURL: false)
        components?.user = nil
        components?.password = nil
        components?.query = nil
        components?.fragment = nil
        return "\(provider.displayName)\nGET \(components?.url?.absoluteString ?? "无效地址")\nAuthorization: Bearer <本机认证或 API Key>\nAccept: application/json"
    }

    var hasAllowedRemoteURL: Bool {
        if provider == .geminiWeb { return baseURL.absoluteString == "http://127.0.0.1:4984/v1" }
        if provider == .deepSeekWeb { return baseURL == URL(string: "https://chat.deepseek.com")! }
        if provider == .geminiSafari { return baseURL == URL(string: "https://gemini.google.com")! }
        return AISettingsStore.isAllowedRemoteURL(baseURL)
    }

    func withThinkingEnabled(_ enabled: Bool) -> AIConfiguration {
        var copy = AIConfiguration(
            apiKey: apiKey,
            baseURL: baseURL,
            model: model,
            thinkingEnabled: enabled,
            provider: provider,
            generationLedgerID: generationLedgerID,
            generationStage: generationStage
        )
        #if DEBUG
        copy.debugTransportID = debugTransportID
        #endif
        return copy
    }

    private func endpoint(
        appending endpointPath: [String],
        queryItems: [URLQueryItem] = []
    ) -> URL {
        guard var components = URLComponents(
            url: baseURL,
            resolvingAgainstBaseURL: false
        ) else {
            return endpointPath.reduce(baseURL) { url, component in
                url.appending(path: component)
            }
        }

        var pathComponents = components.path
            .split(separator: "/")
            .map(String.init)
        if pathComponents.count >= 2,
           pathComponents.suffix(2).map({ $0.lowercased() }) == ["chat", "completions"] {
            pathComponents.removeLast(2)
        }
        pathComponents.append(contentsOf: endpointPath)
        components.path = "/" + pathComponents.joined(separator: "/")
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        components.fragment = nil
        return components.url ?? baseURL
    }
}

enum AIConfigurationError: LocalizedError {
    case credentialsLoading
    case credentialsUnavailable
    case missingAPIKey(AIProvider)
    case invalidBaseURL(AIProvider)
    case missingModelID(AIProvider)
    case unsupportedModelCatalog(AIProvider)

    var errorDescription: String? {
        switch self {
        case .credentialsLoading:
            "钥匙串仍在读取，请稍后重试。"
        case .credentialsUnavailable:
            "无法读取钥匙串，请在设置中检查或重新保存 API Key。"
        case .missingAPIKey(let provider):
            "请先在设置中保存\(provider.displayName) API Key。"
        case .invalidBaseURL(let provider):
            "\(provider.displayName) API 地址无效。"
        case .missingModelID(let provider):
            "请先选择或填写\(provider.displayName)模型 ID。"
        case .unsupportedModelCatalog(let provider):
            "\(provider.displayName)不支持通过 API 获取模型目录；当前模式由网页会话决定。"
        }
    }
}
