import Foundation

/// Authenticated model discovery shared by both OpenAI-compatible providers.
nonisolated enum AIModelCatalog {
    static func makeRequest(configuration: AIConfiguration) throws -> URLRequest {
        guard configuration.provider != .deepSeekWeb && configuration.provider != .geminiSafari else {
            throw AIModelCatalogError(requestSummary: configuration.modelListRequestSummary,
                reason: "DeepSeek 网页版不支持 GET /models；当前网页模式由所选网页会话决定。")
        }
        guard configuration.hasAllowedRemoteURL else {
            throw AIConfigurationError.invalidBaseURL(configuration.provider)
        }
        guard !configuration.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIConfigurationError.missingAPIKey(configuration.provider)
        }
        var request = URLRequest(url: configuration.modelsEndpoint, timeoutInterval: configuration.provider == .geminiWeb ? 120 : 30)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(configuration.authorizationHeader, forHTTPHeaderField: "Authorization")
        return request
    }

    static func fetch(configuration: AIConfiguration) async throws -> [String] {
        guard configuration.provider != .deepSeekWeb && configuration.provider != .geminiSafari else {
            throw AIModelCatalogError(requestSummary: configuration.modelListRequestSummary,
                reason: "DeepSeek 网页版不支持 GET /models；当前网页模式由所选网页会话决定。")
        }
        let request = try makeRequest(configuration: configuration)
        do {
            let response = try await AIRequestPolicy.perform(request)
            return try models(from: response, configuration: configuration)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as AIModelCatalogError {
            throw error
        } catch {
            throw AIModelCatalogError(
                requestSummary: configuration.modelListRequestSummary,
                reason: error.localizedDescription
            )
        }
    }

    static func models(from response: AIHTTPResponse, configuration: AIConfiguration) throws -> [String] {
        guard configuration.provider != .deepSeekWeb && configuration.provider != .geminiSafari else {
            throw AIModelCatalogError(requestSummary: configuration.modelListRequestSummary,
                reason: "DeepSeek 网页版不支持 GET /models；当前网页模式由所选网页会话决定。")
        }
        guard (200..<300).contains(response.statusCode) else {
            var reason = AIRequestPolicy.sanitizedErrorMessage(data: response.data, statusCode: response.statusCode)
            if !configuration.apiKey.isEmpty {
                reason = reason.replacingOccurrences(of: configuration.apiKey, with: "[REDACTED]")
            }
            throw AIModelCatalogError(
                requestSummary: configuration.modelListRequestSummary,
                reason: "HTTP \(response.statusCode)：\(reason)"
            )
        }
        do {
            return try decode(response.data, provider: configuration.provider)
        } catch {
            throw AIModelCatalogError(
                requestSummary: configuration.modelListRequestSummary,
                reason: "接口未返回有效的模型列表。"
            )
        }
    }

    static func decode(_ data: Data, provider: AIProvider = .deepSeek) throws -> [String] {
        let models = try JSONDecoder().decode(ModelList.self, from: data).data
        let ids = models.map { $0.id.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Array(Set(ids)).sorted()
    }

    private nonisolated struct ModelList: Decodable {
        let data: [Model]
    }


    private nonisolated struct Model: Decodable {
        let id: String
    }
}

nonisolated struct AIModelCatalogError: LocalizedError {
    let requestSummary: String
    let reason: String

    var errorDescription: String? {
        "获取模型列表失败：\(reason)\n\n\(requestSummary)"
    }
}
