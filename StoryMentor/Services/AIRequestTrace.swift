import Foundation

nonisolated struct AIRequestTraceMetadata: Codable, Sendable {
    let id: UUID
    let createdAt: Date
    let task: String
    let provider: String
    let model: String
    let endpoint: String
    var status: String
    var error: String?
    /// 服务端返回的模型名。请求模型和响应模型可能不同（例如别名解析到具体版本），两者都记。
    var responseModel: String?
    /// 响应或失败的时间；请求开始时间是 `createdAt`。
    var finishedAt: Date?
}

nonisolated struct AIRequestTraceSnapshot: Sendable {
    let metadata: AIRequestTraceMetadata
    let body: Data
}

nonisolated struct AIRequestTraceDiagnostic: Codable, Sendable {
    let createdAt: Date
    let code: String
}

nonisolated enum AIRequestTrace {
    struct Handle: Sendable {
        fileprivate let directory: URL
        fileprivate let metadataURL: URL
        fileprivate let id: UUID
    }

    static func start(store: LockedBundleStore, task: StoryAITask, provider: String,
                      model: String, endpoint: URL, body: Data) throws -> Handle {
        let id = UUID()
        let directory = try store.url("research/requests/\(id.uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: NSNumber(value: 0o700)])
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o700)],
                                              ofItemAtPath: directory.path)
        try body.write(to: directory.appendingPathComponent("request.json"), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)],
                                              ofItemAtPath: directory.appendingPathComponent("request.json").path)
        let metadata = AIRequestTraceMetadata(id: id, createdAt: .now, task: task.rawValue,
            provider: provider, model: model, endpoint: sanitizedEndpoint(endpoint), status: "pending", error: nil)
        let metadataURL = directory.appendingPathComponent("metadata.json")
        try write(metadata, to: metadataURL)
        try writeLatest(id: id, store: store)
        try? FileManager.default.removeItem(at: try store.url("research/requests/last-error.json"))
        return Handle(directory: directory, metadataURL: metadataURL, id: id)
    }

    static func finish(_ handle: Handle, status: String, error: String? = nil) {
        finish(metadataURL: handle.metadataURL, status: status, error: error)
    }

    /// Creates one trace for one actual transport attempt.  Callers should
    /// invoke this from the request policy's attempt hook, so HTTP retries get
    /// separate records instead of one misleading summary record.
    static func startAttempt(store: LockedBundleStore, task: StoryAITask, provider: String,
                             model: String, endpoint: URL, body: Data) throws -> UUID {
        try start(store: store, task: task, provider: provider, model: model,
                  endpoint: endpoint, body: body).id
    }

    static func finish(store: LockedBundleStore, id: UUID, status: String, error: String? = nil, responseModel: String? = nil) {
        guard let metadataURL = try? store.url("research/requests/\(id.uuidString)/metadata.json") else { return }
        finish(metadataURL: metadataURL, status: status, error: error, responseModel: responseModel)
    }

    static func latest(store: LockedBundleStore) throws -> AIRequestTraceSnapshot? {
        let latestURL = try store.url("research/requests/latest.json")
        guard FileManager.default.fileExists(atPath: latestURL.path) else { return nil }
        let data = try Data(contentsOf: latestURL)
        let pointer = try JSONDecoder().decode(Latest.self, from: data)
        let directory = try store.url("research/requests/\(pointer.id.uuidString)")
        let metadata = try JSONDecoder().decode(AIRequestTraceMetadata.self, from: Data(contentsOf: directory.appendingPathComponent("metadata.json")))
        let body = try Data(contentsOf: directory.appendingPathComponent("request.json"))
        return AIRequestTraceSnapshot(metadata: metadata, body: body)
    }

    static func diagnostic(store: LockedBundleStore) -> AIRequestTraceDiagnostic? {
        guard let url = try? store.url("research/requests/last-error.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AIRequestTraceDiagnostic.self, from: data)
    }

    /// Records only a fixed safe code when local trace persistence fails. The
    /// model request itself must continue and retain its original error.
    static func recordFailure(store: LockedBundleStore, code: String = "trace-write-failed") {
        guard let folder = try? store.url("research/requests") else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: NSNumber(value: 0o700)])
            let diagnostic = AIRequestTraceDiagnostic(createdAt: .now, code: code)
            try write(diagnostic, to: folder.appendingPathComponent("last-error.json"))
        } catch {
            // The trace is diagnostic-only and must never affect the request.
        }
    }

    static func recordFailure(store: LockedBundleStore, error: any Error) {
        let nsError = error as NSError
        let domain = nsError.domain == NSCocoaErrorDomain ? "cocoa" : "trace"
        recordFailure(store: store, code: "\(domain)-\(nsError.code)")
    }

    private struct Latest: Codable { let id: UUID }
    private static func finish(metadataURL: URL, status: String, error: String?, responseModel: String? = nil) {
        guard var metadata = try? JSONDecoder().decode(AIRequestTraceMetadata.self, from: Data(contentsOf: metadataURL)) else { return }
        metadata.status = status
        metadata.error = error
        metadata.responseModel = responseModel ?? metadata.responseModel
        metadata.finishedAt = .now
        try? write(metadata, to: metadataURL)
    }
    private static func write(_ value: some Encodable, to url: URL) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o600)],
                                              ofItemAtPath: url.path)
    }
    private static func writeLatest(id: UUID, store: LockedBundleStore) throws {
        let folder = try store.url("research/requests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: NSNumber(value: 0o700)])
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: 0o700)],
                                              ofItemAtPath: folder.path)
        try write(Latest(id: id), to: folder.appendingPathComponent("latest.json"))
    }
    private static func sanitizedEndpoint(_ endpoint: URL) -> String {
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return endpoint.absoluteString }
        components.query = nil; components.fragment = nil; components.user = nil; components.password = nil
        return components.string ?? endpoint.absoluteString
    }
}
