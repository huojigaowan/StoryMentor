import Foundation

/// Talks only to the user-installed browser worker on loopback. The worker owns
/// dedicated browser profiles; no cookies or browser credentials enter the app.
@MainActor
final class IndependentWebBrowserBridge {
    static let shared = IndependentWebBrowserBridge()
    private static let baseURL = URL(string: "http://127.0.0.1:4985/v1")!
    private var key: String?
    private var starting: Task<String, Error>?
    private let session = URLSession(configuration: .ephemeral)

    func showSession(provider: AIProvider) async throws {
        let result = try await run(operation: "open", record: nil, provider: provider)
        guard result.ok else {
            throw DeepSeekWebBridgeError.interrupted(result.error ?? "无法打开独立浏览器会话。")
        }
    }

    func run(operation: String, record: DeepSeekWebRequestRecord?, provider: AIProvider) async throws -> DeepSeekSafariResult {
        do {
            return try await perform(operation: operation, record: record, provider: provider)
        } catch DeepSeekWebBridgeError.temporarilyUnavailable where ["probe", "poll", "open"].contains(operation) {
            // Reconnect read-only operations once after the worker restarts.
            // fill/send/prepare are never replayed by the transport.
            try Task.checkCancellation()
            key = nil
            return try await perform(operation: operation, record: record, provider: provider)
        }
    }

    private func perform(operation: String, record: DeepSeekWebRequestRecord?, provider: AIProvider) async throws -> DeepSeekSafariResult {
        try Task.checkCancellation()
        guard provider == .deepSeekWeb || provider == .geminiSafari else {
            throw DeepSeekWebBridgeError.interrupted("独立浏览器不支持此服务商。")
        }
        let token = try await prepare()
        var request = URLRequest(url: Self.baseURL.appendingPathComponent("command"), timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "operation": operation, "provider": provider.rawValue,
            "requestID": record?.id.uuidString ?? "", "prompt": record?.prompt ?? "",
            "promptHash": record?.promptHash ?? "", "sessionID": record?.safariSessionID ?? "",
            "tabURL": record?.safariTabURL ?? ""
        ])
        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                key = nil
                throw DeepSeekWebBridgeError.temporarilyUnavailable("独立浏览器连接需要重新建立，原请求已保留。")
            }
            guard data.count <= 4 * 1024 * 1024 else {
                throw DeepSeekWebBridgeError.interrupted("独立浏览器回复超过 4 MiB 限制。")
            }
            return try JSONDecoder().decode(DeepSeekSafariResult.self, from: data)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            key = nil
            // The caller may recover by polling. Replaying a POST here could
            // send the author's prompt twice after an ambiguous network failure.
            throw DeepSeekWebBridgeError.temporarilyUnavailable("独立浏览器连接中断，恢复时只读取原请求。")
        }
    }

    private func prepare() async throws -> String {
        if let key { return key }
        if let starting { return try await starting.value }
        let task = Task { try await self.launch() }
        starting = task
        defer { starting = nil }
        let token = try await task.value
        key = token
        return token
    }

    private func launch() async throws -> String {
        // NSUserUnixTask is the supported Application Scripts bridge used by
        // the existing sandboxed app. Do not weaken the app's entitlements.
        let scripts = try FileManager.default.url(for: .applicationScriptsDirectory,
            in: .userDomainMask, appropriateFor: nil, create: false)
        let executable = scripts.appending(path: "StoryMentor-BrowserWeb.sh")
        guard FileManager.default.fileExists(atPath: executable.path) else {
            throw DeepSeekWebBridgeError.interrupted("独立浏览器组件尚未安装，请重新安装当前应用。")
        }
        let output = FileManager.default.temporaryDirectory.appending(path: "browser-web-\(UUID().uuidString).json")
        guard FileManager.default.createFile(atPath: output.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw DeepSeekWebBridgeError.interrupted("无法建立独立浏览器连接文件。")
        }
        defer { try? FileManager.default.removeItem(at: output) }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        let task = try NSUserUnixTask(url: executable)
        task.standardOutput = handle
        let message: String? = await withCheckedContinuation { continuation in
            task.execute(withArguments: [String(ProcessInfo.processInfo.processIdentifier)]) { error in
                continuation.resume(returning: error?.localizedDescription)
            }
        }
        try Task.checkCancellation()
        struct Reply: Decodable { let apiKey: String?; let baseURL: String?; let error: String? }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(contentsOf: output)) else {
            throw DeepSeekWebBridgeError.interrupted("独立浏览器启动失败，请重新安装本机组件。")
        }
        guard message == nil, let token = reply.apiKey, token.count >= 32,
              reply.baseURL == Self.baseURL.absoluteString else {
            throw DeepSeekWebBridgeError.interrupted(reply.error ?? "独立浏览器启动失败。")
        }
        return token
    }
}
