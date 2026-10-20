import Foundation
import Observation

nonisolated enum DeepSeekWebRequestStatus: String, Codable, CaseIterable, Sendable {
    case queued
    case submitting
    case awaitingUser
    case submitted
    case completed
    case interrupted
}

nonisolated enum WebSessionTransport: String, Codable, Sendable, CaseIterable, Identifiable {
    case independentBrowser
    case safariExtension

    var id: Self { self }

    var displayName: String {
        switch self {
        case .independentBrowser: "独立浏览器"
        case .safariExtension: "Safari 扩展"
        }
    }
}

nonisolated struct DeepSeekWebRequestRecord: Codable, Identifiable, Sendable, Equatable {
    let id: UUID
    let promptHash: String
    let prompt: String
    var response: String?
    var status: DeepSeekWebRequestStatus
    let createdAt: Date
    var updatedAt: Date
    var safariTabURL: String?
    var safariSessionID: String?
    var provider: String? = nil
    var transport: WebSessionTransport? = nil

    var webProvider: AIProvider { provider == AIProvider.geminiSafari.rawValue ? .geminiSafari : .deepSeekWeb }
}

nonisolated struct DeepSeekSafariResult: Decodable, Sendable {
    let ok: Bool
    let operation: String
    let status: String?
    let composerObserved: Bool?
    let tabURL: String?
    let sessionID: String?
    let response: String?
    let errorCode: String?
    let error: String?
    var requestID: String? = nil
    var promptHash: String? = nil
    var modelLabel: String? = nil
}

nonisolated enum DeepSeekWebBridgeError: LocalizedError, Equatable {
    case responsePending(UUID)
    case requestNotFound(UUID)
    case duplicateRequest(UUID)
    case loginRequired
    case invalidResponse
    case adapterUnavailable
    case safariPermissionRequired(String)
    case interrupted(String)
    case temporarilyUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .responsePending: "请求已保存；请保留原网页，稍后继续读取回复。"
        case .requestNotFound: "找不到网页请求记录。"
        case .duplicateRequest: "相同请求已存在，已避免重复提交。"
        case .loginRequired: "请先在对应网页会话中完成登录或验证。"
        case .invalidResponse: "粘贴的回答为空。"
        case .adapterUnavailable: "Safari 网页桥尚未安装，请重新安装当前应用。"
        case .safariPermissionRequired(let detail): "Safari 自动化权限不足：\(detail)"
        case .interrupted(let detail): "网页请求已中断：\(detail)"
        case .temporarilyUnavailable(let detail): "网页暂时未响应：\(detail)"
        }
    }
}

/// A visible, user-authenticated DeepSeek web session. It deliberately does not
/// read browser cookies or call undocumented endpoints.
@MainActor
@Observable
final class DeepSeekWebBridge {
    private actor SerialGate {
        private var available = true
        private var waiters: [(id: UUID, continuation: CheckedContinuation<Void, Error>)] = []

        func acquire() async throws {
            let waiterID = UUID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                    if available {
                        available = false
                        continuation.resume()
                    } else {
                        waiters.append((waiterID, continuation))
                    }
                }
            } onCancel: {
                Task { await self.cancel(waiterID) }
            }
        }

        func release() {
            if !waiters.isEmpty {
                waiters.removeFirst().continuation.resume()
            } else {
                available = true
            }
        }

        private func cancel(_ waiterID: UUID) {
            guard let index = waiters.firstIndex(where: { $0.id == waiterID }) else { return }
            waiters.remove(at: index).continuation.resume(throwing: CancellationError())
        }
    }

    static let shared = DeepSeekWebBridge()
    static let chatURL = URL(string: "https://chat.deepseek.com")!

    private(set) var connectionStatus = "尚未检查 DeepSeek 网页连接"
    private(set) var needsLogin = true
    private(set) var composerObserved = false
    private(set) var pendingRequests: [DeepSeekWebRequestRecord] = []
    private(set) var observedModels: [AIProvider: String] = [:]
    private let requestStoreRoot: URL
    private var prepared = false
    private var activeRequests: Set<UUID> = []
    private var projectStores: [UUID: LockedBundleStore] = [:]
    private var selectedProvider: AIProvider = .deepSeekWeb
    private var independentGates: [String: SerialGate] = [:]
    private let adapterOverride: (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult)?
    private let recoveryDelay: Duration
    private let defaults: UserDefaults

    /// The Safari extension is gone from the app; every new request uses the
    /// independent browser. `.safariExtension` stays only so older request
    /// records still decode and can be read or pasted back by hand.
    let selectedTransport: WebSessionTransport = .independentBrowser

    init(requestStoreRoot: URL? = nil, recoveryDelay: Duration = .seconds(2), defaults: UserDefaults = .standard, adapter: (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult)? = nil) {
        let root = requestStoreRoot ?? Self.defaultRequestRoot()
        self.requestStoreRoot = root
        self.adapterOverride = adapter
        self.recoveryDelay = recoveryDelay
        self.defaults = defaults
    }

    func prepare(provider: AIProvider = .deepSeekWeb, transportOverride: WebSessionTransport? = nil) async throws {
        selectedProvider = provider
        if !prepared { prepared = true }
        pendingRequests = try loadRecords()
        do {
            let selected = transportOverride ?? selectedTransport
            let result = try await runAdapter(operation: "probe", transportOverride: selected)
            composerObserved = result.composerObserved == true
            needsLogin = !composerObserved
            let service = provider == .geminiSafari ? "Gemini" : "DeepSeek"
            connectionStatus = composerObserved ? "已连接\(selected.displayName)" : "请在\(selected.displayName)中登录 \(service)"
            guard result.ok, composerObserved else { throw adapterError(result) }
        } catch DeepSeekWebBridgeError.adapterUnavailable {
            connectionStatus = "网页连接组件尚未安装，请重新安装当前应用"
            throw DeepSeekWebBridgeError.adapterUnavailable
        } catch {
            composerObserved = false
            needsLogin = true
            connectionStatus = error.localizedDescription
            throw error
        }
    }

    func complete(prompt: String, requestID: UUID, store: LockedBundleStore? = nil, provider: AIProvider = .deepSeekWeb) async throws -> String {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DeepSeekWebBridgeError.invalidResponse }
        if let store { projectStores[requestID] = store }
        if !prepared { pendingRequests = try loadRecords(); prepared = true }
        guard activeRequests.insert(requestID).inserted else { throw DeepSeekWebBridgeError.responsePending(requestID) }
        defer { activeRequests.remove(requestID) }
        // SDK NSProcessInfo: mark only the lifetime of this user-requested job.
        // Avoid App Nap without preventing the user's Mac from sleeping.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                            reason: "等待 AI 网页任务并保存回复")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        if let existing = pendingRequests.first(where: { $0.id == requestID }) {
            if existing.promptHash != LockedBundleStore.hash(trimmed) || existing.webProvider != provider { throw DeepSeekWebBridgeError.duplicateRequest(requestID) }
            if let response = existing.response, existing.status == .completed {
                try persist(existing, store: store)
                return response
            }
            if existing.status == .submitted || existing.status == .submitting || existing.status == .interrupted {
                return try await withTransportLock(existing, provider: provider) {
                    try await self.poll(record: existing, store: store)
                }
            }
            return try await withTransportLock(existing, provider: provider) {
                try await self.prepare(provider: provider, transportOverride: existing.transport ?? .safariExtension)
                return try await self.dispatch(record: existing, store: store)
            }
        }
        let now = Date()
        let record = DeepSeekWebRequestRecord(id: requestID, promptHash: LockedBundleStore.hash(trimmed), prompt: trimmed,
                                              response: nil, status: .queued, createdAt: now, updatedAt: now,
                                              safariTabURL: nil, safariSessionID: nil, provider: provider.rawValue,
                                              transport: selectedTransport)
        pendingRequests.append(record)
        try persist(record, store: store)
        return try await withTransportLock(record, provider: provider) {
            try await self.prepare(provider: provider, transportOverride: record.transport)
            return try await self.dispatch(record: record, store: store)
        }
    }

    private func withTransportLock<T>(_ record: DeepSeekWebRequestRecord, provider: AIProvider,
                                     operation: () async throws -> T) async throws -> T {
        guard (record.transport ?? .safariExtension) == .independentBrowser else {
            return try await operation()
        }
        let gate = independentGates[provider.rawValue, default: SerialGate()]
        independentGates[provider.rawValue] = gate
        connectionStatus = "等待当前网页任务完成…"
        try await gate.acquire()
        defer { Task { await gate.release() } }
        try Task.checkCancellation()
        return try await operation()
    }

    private func dispatch(record initial: DeepSeekWebRequestRecord, store: LockedBundleStore?) async throws -> String {
        let requestID = initial.id
        var record = initial
        do {
            let prepared = try await runAdapter(operation: "prepare", record: record)
            guard prepared.ok, prepared.composerObserved != false else { throw adapterError(prepared) }
            if let index = pendingRequests.firstIndex(where: { $0.id == requestID }) {
                pendingRequests[index].safariTabURL = prepared.tabURL
                pendingRequests[index].safariSessionID = prepared.sessionID
                pendingRequests[index].status = .queued
                pendingRequests[index].updatedAt = Date()
                try persist(pendingRequests[index], store: store)
                record = pendingRequests[index]
            }
            try Task.checkCancellation()
            let fill = try await runAdapter(operation: "fill", record: record)
            guard fill.ok else { throw adapterError(fill) }
            try await Task.sleep(for: .milliseconds(200))
            let submitted: DeepSeekSafariResult
            if fill.status == "submitted" || fill.status == "submitting" {
                submitted = fill
            } else {
                try Task.checkCancellation()
                if let index = pendingRequests.firstIndex(where: { $0.id == requestID }) {
                    pendingRequests[index].status = .submitting
                    pendingRequests[index].updatedAt = .now
                    try persist(pendingRequests[index], store: store)
                }
                submitted = try await runAdapter(operation: "send", record: record)
                guard submitted.ok else { throw adapterError(submitted) }
            }
            if let index = pendingRequests.firstIndex(where: { $0.id == requestID }) {
                pendingRequests[index].status = .submitted
                pendingRequests[index].safariTabURL = submitted.tabURL
                pendingRequests[index].safariSessionID = submitted.sessionID
                pendingRequests[index].updatedAt = Date()
                try persist(pendingRequests[index], store: store)
            }
            return try await poll(record: pendingRequests.first { $0.id == requestID }, store: store)
        } catch is CancellationError { throw CancellationError() }
        catch {
            if let index = pendingRequests.firstIndex(where: { $0.id == requestID }) {
                if pendingRequests[index].status == .submitting || pendingRequests[index].status == .submitted {
                    pendingRequests[index].status = .interrupted
                }
                pendingRequests[index].updatedAt = Date()
                try? persist(pendingRequests[index], store: store)
            }
            throw error
        }
    }

    private func poll(record: DeepSeekWebRequestRecord?, store: LockedBundleStore?) async throws -> String {
        guard let record else { throw DeepSeekWebBridgeError.requestNotFound(UUID()) }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(600))
        var current = record
        var consecutiveFailures = 0
        while clock.now < deadline {
            try Task.checkCancellation()
            if let saved = pendingRequests.first(where: { $0.id == record.id }), saved.status == .completed,
               let response = saved.response {
                _ = try? await runAdapter(operation: "release", record: saved)
                return response
            }
            let polled: DeepSeekSafariResult
            do {
                polled = try await runAdapter(operation: "poll", record: current)
                if !polled.ok { throw adapterError(polled) }
                consecutiveFailures = 0
            } catch is CancellationError { throw CancellationError() }
            catch {
                // Never repeat fill/send after an ambiguous submission. Only
                // reconnect and query the durable request's original session.
                if let saved = pendingRequests.first(where: { $0.id == record.id }) {
                    current = saved
                    if saved.status == .completed { continue }
                }
                guard Self.canRecoverByReading(error), consecutiveFailures < 3 else { throw error }
                consecutiveFailures += 1
                connectionStatus = "网页连接暂时中断，正在恢复读取原请求（\(consecutiveFailures)/3）…"
                try await Task.sleep(for: recoveryDelay)
                continue
            }
            if let index = pendingRequests.firstIndex(where: { $0.id == current.id }) {
                // A completion event can arrive while poll is suspended. Do not
                // replace its durable answer with an older partial poll result.
                if pendingRequests[index].status == .completed { continue }
                pendingRequests[index].safariTabURL = polled.tabURL ?? pendingRequests[index].safariTabURL
                pendingRequests[index].safariSessionID = polled.sessionID ?? pendingRequests[index].safariSessionID
                if let response = polled.response, !response.isEmpty { pendingRequests[index].response = response }
                pendingRequests[index].updatedAt = Date()
                try persist(pendingRequests[index], store: store)
                current = pendingRequests[index]
            }
            connectionStatus = "已连接网页会话，正在读取原请求"
            if polled.status == "completed", let response = polled.response, !response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let saved = try completeManualResponse(response, requestID: current.id, store: store)
                _ = try? await runAdapter(operation: "release", record: current)
                return saved
            }
            try await Task.sleep(for: .seconds(2))
        }
        throw DeepSeekWebBridgeError.responsePending(current.id)
    }

    func acknowledgeSent(requestID: UUID, store: LockedBundleStore? = nil) throws {
        guard let index = pendingRequests.firstIndex(where: { $0.id == requestID }) else { throw DeepSeekWebBridgeError.requestNotFound(requestID) }
        pendingRequests[index].status = .submitted
        pendingRequests[index].updatedAt = Date()
        try persist(pendingRequests[index], store: store)
    }

    @discardableResult
    func completeManualResponse(_ response: String, requestID: UUID, store: LockedBundleStore? = nil) throws -> String {
        let value = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw DeepSeekWebBridgeError.invalidResponse }
        guard let index = pendingRequests.firstIndex(where: { $0.id == requestID }) else { throw DeepSeekWebBridgeError.requestNotFound(requestID) }
        pendingRequests[index].response = value
        pendingRequests[index].status = .completed
        pendingRequests[index].updatedAt = Date()
        try persist(pendingRequests[index], store: store)
        return value
    }

    private func persist(_ record: DeepSeekWebRequestRecord, store: LockedBundleStore?) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(record)
        try FileManager.default.createDirectory(at: requestStoreRoot, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: requestStoreRoot.path)
        let url = requestStoreRoot.appendingPathComponent("\(record.id.uuidString).json")
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        if let store {
            try store.write(String(decoding: data, as: UTF8.self), to: "web-requests/\(record.id.uuidString).json")
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: try store.url("web-requests/\(record.id.uuidString).json").path)
        }
    }

    private func runAdapter(operation: String, record: DeepSeekWebRequestRecord? = nil,
                            transportOverride: WebSessionTransport? = nil) async throws -> DeepSeekSafariResult {
        if let adapterOverride { return try await adapterOverride(operation, record) }
        let provider = record?.webProvider ?? selectedProvider
        // Records created before transport selection have nil and intentionally
        // stay on Safari; only new records use the selected default.
        let selected = transportOverride ?? record.map { $0.transport ?? .safariExtension } ?? selectedTransport
        if selected == .independentBrowser {
            let result = try await IndependentWebBrowserBridge.shared.run(operation: operation, record: record, provider: provider)
            if let label = result.modelLabel, !label.isEmpty { observedModels[provider] = label }
            return result
        }
        // A request made through the removed Safari extension keeps its saved
        // text. It is never resent through another route on its own.
        throw DeepSeekWebBridgeError.interrupted("Safari 扩展已从应用移除，这条旧请求不会自动改用其他方式重发。可在待处理请求里手动粘贴网页中的完整回答。")
    }

    private func adapterError(_ result: DeepSeekSafariResult) -> Error {
        if result.errorCode == "page_timeout" {
            return DeepSeekWebBridgeError.temporarilyUnavailable(result.error ?? "正在重新确认原任务页面。")
        }
        if result.errorCode == "automation_permission" { return DeepSeekWebBridgeError.safariPermissionRequired(result.error ?? "请在系统设置中允许 StoryMentor 控制 Safari。") }
        if result.errorCode == "disconnected" { return DeepSeekWebBridgeError.temporarilyUnavailable(result.error ?? "网页连接已断开，原请求已保留。") }
        if result.errorCode == "login_required" { return DeepSeekWebBridgeError.loginRequired }
        if result.composerObserved == false { return DeepSeekWebBridgeError.loginRequired }
        return DeepSeekWebBridgeError.interrupted(result.error ?? "未知错误")
    }

    private static func canRecoverByReading(_ error: Error) -> Bool {
        if case DeepSeekWebBridgeError.temporarilyUnavailable = error { return true }
        return false
    }

    private func loadRecords() throws -> [DeepSeekWebRequestRecord] {
        try FileManager.default.createDirectory(at: requestStoreRoot, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: requestStoreRoot.path)
        let decoder = JSONDecoder()
        var records: [DeepSeekWebRequestRecord] = []
        for url in try FileManager.default.contentsOfDirectory(at: requestStoreRoot, includingPropertiesForKeys: nil).filter({ $0.pathExtension == "json" }) {
            records.append(try decoder.decode(DeepSeekWebRequestRecord.self, from: Data(contentsOf: url)))
        }
        return records.sorted { $0.createdAt < $1.createdAt }
    }

    private static func defaultRequestRoot() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return support.appendingPathComponent("剧本工作室/web-requests", isDirectory: true)
    }
}
