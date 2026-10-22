import Foundation

/// One model call. `usage` is the provider's token count for that call. Connection tests do not produce this value.
nonisolated struct StoryAICompletion: Sendable {
    var content: String
    var usage: TokenUsage
    var task: StoryAITask
    var usageReported = true
}

/// Test doubles can implement this. The real client is `DeepSeekClient`.
protocol StoryAICompleting {
    func perform(
        task: StoryAITask,
        input: String,
        store: LockedBundleStore,
        revising: LockKind?
    ) async throws -> StoryAICompletion
    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?, context: WorkshopContextPacket?,
                 requestID: UUID?) async throws -> StoryAICompletion
}

extension StoryAICompleting {
    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?, context: WorkshopContextPacket?,
                 requestID: UUID?) async throws -> StoryAICompletion {
        try await perform(task: task, input: input, store: store, revising: revising)
    }
}

/// Whole-script jobs publish cumulative public output without resubmitting the source.
protocol StoryAIProgressCompleting: StoryAICompleting {
    func performIncrementally(
        task: StoryAITask, input: String, store: LockedBundleStore,
        revising: LockKind?,
        onUpdate: @escaping @MainActor @Sendable (String, String) async throws -> Void
    ) async throws -> StoryAICompletion
}

struct DeepSeekClient: StoryAIProgressCompleting {
    let configuration: AIConfiguration

    func performIncrementally(task: StoryAITask, input: String, store: LockedBundleStore,
                              revising: LockKind?,
                              onUpdate: @escaping @MainActor @Sendable (String, String) async throws -> Void) async throws -> StoryAICompletion {
        guard configuration.provider == .geminiWeb, task == .analyzeImportedScript else {
            let result = try await perform(task: task, input: input, store: store, revising: revising)
            try await onUpdate(result.content, "分析完成，正在保存卡片")
            return result
        }
        let prompt = try PromptAssembler.prepare(task: task, input: input, store: store, revising: revising)
        let request = try makeRequest(messages: prompt.messages, maxTokens: 12000, jsonMode: true, task: task)
        let text = try await GeminiImportJobClient.run(configuration: configuration, request: request, store: store, onUpdate: onUpdate)
        return StoryAICompletion(content: text, usage: .zero, task: task, usageReported: false)
    }

    func cancelImportedAnalysis(store: LockedBundleStore) async throws {
        try await GeminiImportJobClient.cancel(configuration: configuration, store: store)
    }

    func savedImportedAnalysis(store: LockedBundleStore) async throws -> String {
        try await GeminiImportJobClient.savedResponse(configuration: configuration, store: store)
    }

    /// The web record ID a request uses. Gemini 网页版 keeps its records apart
    /// from DeepSeek's by deriving its own ID from the caller's.
    nonisolated static func webRequestID(for requestID: UUID, provider: AIProvider) -> UUID {
        guard provider == .geminiSafari else { return requestID }
        let hash = String(LockedBundleStore.hash("geminiSafari|" + requestID.uuidString).prefix(32))
        return UUID(uuidString: "\(hash.prefix(8))-\(hash.dropFirst(8).prefix(4))-\(hash.dropFirst(12).prefix(4))-\(hash.dropFirst(16).prefix(4))-\(hash.suffix(12))")!
    }

    fileprivate static let simplifiedChinesePolicy = """
    所有面向作者的中文自然语言内容必须使用现代标准简体中文。禁止使用繁体中文；
    如果输入资料中含有繁体中文，理解其含义后也必须用简体中文输出。JSON 字段名和
    结构规则保持不变。任务明确指定的英文台词、原文人物名和逐字引用按语言契约保留，不得把它们翻译成中文。
    """

    private static let creativeLanguagePolicy = """
    与作者交流默认使用简体中文。写作试稿保持原稿的语言、字形与必要空格换行，
    除非作者明确要求翻译；从正文复制的逐字引用不得转换语言、字形或标点。
    """

    func testConnection() async throws -> String {
        let input = configuration.provider == .geminiWeb
            ? "检查短剧构思：法医发现关键证物被调包。请用 JSON 给出一个 title 字符串和表示构思可用的 ok 布尔值。"
            : "请输出 {\"ok\":true} 用于连接测试。"
        let response = try await complete(
            prompt: try PromptAssembler.prepare(task: .connection,
                input: input),
            maxTokens: 1024,
            jsonMode: true,
            thinkingEnabled: false
        )
        struct Probe: Decodable { let ok: Bool }
        guard let data = response.content.data(using: .utf8),
              let probe = try? JSONDecoder().decode(Probe.self, from: data), probe.ok else {
            throw DeepSeekError.invalidResponse
        }
        return response.model
    }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind? = nil) async throws -> StoryAICompletion {
        try await perform(task: task, input: input, store: store, revising: revising, context: nil, requestID: nil)
    }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?, context: WorkshopContextPacket?,
                 requestID: UUID?) async throws -> StoryAICompletion {
        guard task != .connection else { throw WorkbenchError.message("请使用固定的连接测试入口。") }
        let prompt = try PromptAssembler.prepare(task: task, input: input, store: store, revising: revising, context: context)
        let json = task == .libraryBrainstorm || task.readsBoard || task.onScriptDesk || task == .libraryWriting || task == .creativeWriting || task == .storyDigest || task == .translateScreenplay || task == .designCharacterNames || task == .materialWriting || task == .selectionAssistant || task.isWorkshop || task.draftsSeries || task == .structuredEpisode || task == .consistencyReview || task == .auditCanon || task == .reviseCanon || task == .extractScript || task == .analyzeImportedScript || task == .dramaticDirective
        let raw = try await complete(
            prompt: prompt,
            maxTokens: 12000,
            jsonMode: json,
            temperature: task.temperature,
            preserveSourceText: task == .libraryBrainstorm || task.readsBoard || task.onScriptDesk || task == .libraryWriting || task == .analyzeImportedScript || task == .creativeWriting || task == .storyDigest
                || task == .translateScreenplay || task == .designCharacterNames
                || task == .materialWriting,
            retryHTTPStatuses: task != .libraryBrainstorm && task != .libraryWriting && task != .analyzeImportedScript && task != .creativeWriting && task != .materialWriting,
            traceStore: store,
            traceTask: task,
            webRequestID: requestID
        )
        let completion = StoryAICompletion(content: raw.content, usage: raw.usage, task: task, usageReported: raw.usageReported)
        let projectID = UUID(uuidString: store.root.lastPathComponent)
        StoryAIUsageLedger.shared.record(
            completion,
            model: configuration.model,
            provider: configuration.provider.rawValue,
            projectID: projectID
        )
        return completion
    }

    private func complete(
        prompt: PreparedPrompt,
        maxTokens: Int,
        jsonMode: Bool,
        temperature: Double = 0.35,
        thinkingEnabled: Bool? = nil,
        preserveSourceText: Bool = false,
        retryHTTPStatuses: Bool = true,
        traceStore: LockedBundleStore? = nil,
        traceTask: StoryAITask? = nil,
        webRequestID: UUID? = nil
    ) async throws -> RawCompletion {
        if configuration.provider == .deepSeekWeb || configuration.provider == .geminiSafari {
            let languagePolicy = traceTask == .libraryBrainstorm || traceTask?.readsBoard == true || traceTask?.onScriptDesk == true || traceTask == .libraryWriting || traceTask == .creativeWriting || traceTask == .storyDigest || traceTask == .materialWriting || traceTask == .translateScreenplay || traceTask == .designCharacterNames
                ? Self.creativeLanguagePolicy : Self.simplifiedChinesePolicy
            let text = prompt.messages.map { "\($0.role.uppercased()):\n\($0.content)" }.joined(separator: "\n\n")
                + "\n\n" + languagePolicy + (jsonMode ? "\n只输出完整合法 JSON。" : "")
            let requestID = Self.webRequestID(for: webRequestID ?? UUID(), provider: configuration.provider)
            let raw = try await DeepSeekWebBridge.shared.complete(prompt: text, requestID: requestID, store: traceStore, provider: configuration.provider)
            let content = try Self.normalizedWebCompletionContent(raw, provider: configuration.provider, jsonMode: jsonMode)
            return RawCompletion(content: content, model: configuration.model, usage: .zero, usageReported: false)
        }
        let request = try makeRequest(
            messages: prompt.messages,
            maxTokens: maxTokens,
            jsonMode: jsonMode,
            temperature: temperature,
            thinkingEnabled: thinkingEnabled,
            task: traceTask
        )
        let result: AIHTTPResponse
        do {
            result = try await AIRequestPolicy.perform(
                request,
                retryHTTPStatuses: retryHTTPStatuses,
                onAttempt: {
                    guard let traceStore, let traceTask, let body = request.httpBody else { return nil }
                    do {
                        return try AIRequestTrace.startAttempt(
                            store: traceStore,
                            task: traceTask,
                            provider: configuration.provider.rawValue,
                            model: configuration.model,
                            endpoint: request.url ?? configuration.chatCompletionsEndpoint,
                            body: body
                        )
                    } catch {
                        AIRequestTrace.recordFailure(store: traceStore, error: error)
                        return nil
                    }
                },
                onAttemptResult: { attempt in
                    guard let traceStore, let recordID = attempt.recordID else { return }
                    let reason: String
                    if let statusCode = attempt.statusCode {
                        reason = "http-\(statusCode)"
                    } else if attempt.errorReason == "cancelled" {
                        reason = "cancelled"
                    } else {
                        reason = "transport-failure"
                    }
                    AIRequestTrace.finish(store: traceStore, id: recordID, status: "failure", error: reason)
                }
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DeepSeekError.network("\(configuration.requestDestination)\n\(error.localizedDescription)")
        }

        guard result.statusCode >= 0 else {
            if let traceStore, let recordID = result.recordID {
                AIRequestTrace.finish(store: traceStore, id: recordID, status: "failure", error: "non-http-response")
            }
            throw DeepSeekError.invalidResponse
        }
        guard (200..<300).contains(result.statusCode) else {
            var message = AIRequestPolicy.sanitizedErrorMessage(
                data: result.data,
                statusCode: result.statusCode
            )
            if !configuration.apiKey.isEmpty {
                message = message.replacingOccurrences(of: configuration.apiKey, with: "[REDACTED]")
            }
            if let traceStore, let recordID = result.recordID {
                AIRequestTrace.finish(store: traceStore, id: recordID, status: "failure", error: "http-\(result.statusCode)")
            }
            throw DeepSeekError.api(
                status: result.statusCode,
                message: "\(configuration.requestDestination)\n\(message)"
            )
        }

        let decoded: ChatResponse
        do {
            decoded = try JSONDecoder().decode(ChatResponse.self, from: result.data)
        } catch {
            if let traceStore, let recordID = result.recordID {
                AIRequestTrace.finish(store: traceStore, id: recordID, status: "failure", error: "invalid-response")
            }
            throw DeepSeekError.decoding(error.localizedDescription)
        }
        guard let choice = decoded.choices.first else {
            if let traceStore, let recordID = result.recordID {
                AIRequestTrace.finish(store: traceStore, id: recordID, status: "failure", error: "invalid-response")
            }
            throw DeepSeekError.invalidResponse
        }
        do {
            try Self.validateFinishReason(choice.finishReason)
        } catch {
            if let traceStore, let recordID = result.recordID {
                AIRequestTrace.finish(store: traceStore, id: recordID, status: "failure", error: "invalid-response")
            }
            throw error
        }
        guard let content = choice.message.content, !content.isEmpty else {
            if let traceStore, let recordID = result.recordID {
                AIRequestTrace.finish(store: traceStore, id: recordID, status: "failure", error: "empty-content")
            }
            throw DeepSeekError.emptyContent
        }
        let normalized: String
        do {
            normalized = try Self.normalizedCompletionContent(
                content,
                provider: configuration.provider,
                jsonMode: jsonMode,
                preserveSourceText: preserveSourceText
            )
        } catch {
            if let traceStore, let recordID = result.recordID {
                AIRequestTrace.finish(store: traceStore, id: recordID, status: "failure", error: "invalid-response")
            }
            throw error
        }
        if let traceStore, let recordID = result.recordID {
            AIRequestTrace.finish(store: traceStore, id: recordID, status: "success", responseModel: decoded.model)
        }
        return RawCompletion(
            content: normalized,
            model: decoded.model,
            usage: decoded.usage ?? .zero,
            usageReported: configuration.provider != .geminiWeb && decoded.usage != nil
        )
    }

    /// Web answers have already been saved by the bridge before format
    /// validation. A malformed answer is not an API transport failure.
    nonisolated static func normalizedWebCompletionContent(_ raw: String, provider: AIProvider, jsonMode: Bool) throws -> String {
        guard jsonMode else { return raw }
        do { return try GeminiWebBridge.normalizedSafariJSON(raw) }
        catch { throw DeepSeekError.invalidWebJSON(provider.displayName) }
    }

    /// Applies provider cleanup while keeping imported-script citations byte-for-byte
    /// intact. Titles and drafts are simplified later, when cards are materialized,
    /// because `sources.quote` is an exact lookup key into the original screenplay.
    nonisolated static func normalizedCompletionContent(
        _ content: String,
        provider: AIProvider,
        jsonMode: Bool,
        preserveSourceText: Bool = false
    ) throws -> String {
        let normalized = provider == .geminiWeb && jsonMode
            ? try GeminiWebBridge.normalizedJSON(content)
            : content
        return preserveSourceText ? normalized : normalized.simplifiedChinese
    }

    /// The same request builder is used by production transport and offline contract checks.
    func makeRequest(
        messages: [ChatMessage],
        maxTokens: Int,
        jsonMode: Bool,
        temperature: Double = 0.35,
        thinkingEnabled: Bool? = nil,
        task: StoryAITask? = nil
    ) throws -> URLRequest {
        guard configuration.hasAllowedRemoteURL else {
            throw DeepSeekError.invalidBaseURL
        }
        let endpoint = configuration.chatCompletionsEndpoint
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        let isWholeImportedGeminiRequest = configuration.provider == .geminiWeb
            && task == .analyzeImportedScript
        request.timeoutInterval = isWholeImportedGeminiRequest ? 1_950 : 600
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        if isWholeImportedGeminiRequest {
            request.setValue(StoryAITask.analyzeImportedScript.rawValue, forHTTPHeaderField: "X-StoryMentor-Task")
        }

        let payload = ChatRequest(
            model: configuration.model,
            messages: task == .libraryBrainstorm || task?.readsBoard == true || task?.onScriptDesk == true || task == .libraryWriting || task == .creativeWriting || task == .storyDigest || task == .materialWriting
                || task == .translateScreenplay || task == .designCharacterNames
                ? messages + [.init(role: "system", content: Self.creativeLanguagePolicy)]
                : messages.appendingSimplifiedChinesePolicy,
            thinking: configuration.provider.supportsDeepSeekThinking
                ? .init(
                    type: (thinkingEnabled ?? configuration.thinkingEnabled)
                        ? "enabled"
                        : "disabled"
                )
                : nil,
            maxTokens: maxTokens,
            temperature: temperature,
            responseFormat: jsonMode ? .init(type: "json_object") : nil,
            stream: false
        )
        request.httpBody = try JSONEncoder().encode(payload)
        return request
    }

    /// Validates the terminal state before accepting provider output. DeepSeek
    /// may return a partial JSON document with `finish_reason == "length"`.
    /// Keeping this check separate makes the transport contract testable without
    /// making a network request.
    nonisolated static func validateFinishReason(_ reason: String?) throws {
        switch reason {
        case "stop":
            return
        case "length":
            throw DeepSeekError.outputTruncated
        case .some(let value):
            throw DeepSeekError.unsupportedFinishReason(value)
        case nil:
            throw DeepSeekError.invalidResponse
        }
    }
}


private extension Array where Element == ChatMessage {
    var appendingSimplifiedChinesePolicy: [ChatMessage] {
        var adjusted = self
        if let systemIndex = adjusted.firstIndex(where: { $0.role == "system" }) {
            let existing = adjusted[systemIndex]
            adjusted[systemIndex] = ChatMessage(
                role: existing.role,
                content: "\(existing.content)\n\n\(DeepSeekClient.simplifiedChinesePolicy)"
            )
        } else {
            adjusted.insert(
                ChatMessage(role: "system", content: DeepSeekClient.simplifiedChinesePolicy),
                at: 0
            )
        }
        return adjusted
    }
}


nonisolated struct TokenUsage: Decodable, Sendable, Equatable {
    let promptTokens: Int
    let completionTokens: Int
    let totalTokens: Int

    static let zero = TokenUsage(promptTokens: 0, completionTokens: 0, totalTokens: 0)

    static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            promptTokens: lhs.promptTokens + rhs.promptTokens,
            completionTokens: lhs.completionTokens + rhs.completionTokens,
            totalTokens: lhs.totalTokens + rhs.totalTokens
        )
    }

    private enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
    }
}

private struct ChatRequest: Encodable {
    let model: String
    let messages: [ChatMessage]
    let thinking: Thinking?
    let maxTokens: Int
    let temperature: Double
    let responseFormat: ResponseFormat?
    let stream: Bool

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case thinking
        case maxTokens = "max_tokens"
        case temperature
        case responseFormat = "response_format"
        case stream
    }
}

private struct Thinking: Codable {
    let type: String
}

private struct ResponseFormat: Codable {
    let type: String
}

private struct ChatResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String?
        }
        let message: Message
        let finishReason: String?

        enum CodingKeys: String, CodingKey {
            case message
            case finishReason = "finish_reason"
        }
    }

    let choices: [Choice]
    let model: String
    let usage: TokenUsage?
}

private struct RawCompletion {
    let content: String
    let model: String
    let usage: TokenUsage
    var usageReported = true
}

enum DeepSeekError: LocalizedError {
    case network(String)
    case api(status: Int, message: String)
    case invalidBaseURL
    case invalidResponse
    case emptyContent
    case invalidJSON
    case invalidWebJSON(String)
    case decoding(String)
    case outputTruncated
    case unsupportedFinishReason(String)

    var errorDescription: String? {
        switch self {
        case .network(let message):
            "网络请求失败：\(message)"
        case .api(let status, let message):
            "模型接口返回错误（\(status)）：\(message)"
        case .invalidBaseURL:
            "模型接口地址不安全：必须使用 HTTPS；本地开发仅允许 localhost、127.0.0.1 或 ::1。"
        case .invalidResponse:
            "模型接口返回了无法识别的响应。"
        case .emptyContent:
            "模型接口没有返回内容，请重试。"
        case .invalidJSON:
            "诊断结果不是有效 JSON。"
        case .invalidWebJSON(let provider):
            "\(provider)的回答已收到，但返回格式无法安全解析。原始回答已保存在本地，本次未采用；可到原网页核对完整回答。"
        case .decoding(let message):
            "无法解析诊断结果：\(message)"
        case .outputTruncated:
            "模型输出达到长度上限，本次结果未采用。请关闭深度思考或缩短单集篇幅后重试；整剧任务已完成的部分仍可续写。"
        case .unsupportedFinishReason(let reason):
            "模型接口以“\(reason)”结束，未返回可安全接受的完整结果。"
        }
    }
}

private extension String {
    var extractedJSONObject: String {
        var start: Index?
        var depth = 0
        var insideString = false
        var escaped = false

        for index in indices {
            let character = self[index]

            if insideString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    insideString = false
                }
                continue
            }

            if character == "\"" {
                insideString = true
            } else if character == "{" {
                if start == nil {
                    start = index
                }
                depth += 1
            } else if character == "}", start != nil {
                depth -= 1
                if depth == 0, let start {
                    return String(self[start...index])
                }
            }
        }

        return self
    }
}
