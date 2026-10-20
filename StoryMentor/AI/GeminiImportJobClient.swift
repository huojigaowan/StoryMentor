import Foundation
import CryptoKit

/// A short-request client for a durable local worker. Closing a window or losing
/// a polling connection never submits the screenplay a second time.
@MainActor
enum GeminiImportJobClient {
    typealias Transport = @MainActor @Sendable (URLRequest) async throws -> (Data, URLResponse)
    typealias Pause = @MainActor @Sendable () async throws -> Void

    struct Descriptor: Codable {
        let id: UUID
        let sourceHash: String
        let model: String
        let requestBody: Data
        let traceID: UUID
        let createdAt: Date
        var status: String
    }

    struct Snapshot: Decodable {
        let job_id: String
        let status: String
        let phase: String
        let text: String
        let answer_chars: Int
        let error: String?
    }

    private static let descriptorPath = "research/gemini-import-job.json"
    private static let responsePath = "research/gemini-import-response.txt"

    static func run(configuration: AIConfiguration, request: URLRequest, store: LockedBundleStore,
                    transport: @escaping Transport = { try await URLSession.shared.data(for: $0) },
                    pause: @escaping Pause = { try await Task.sleep(for: .seconds(3)) },
                    onUpdate: @escaping @MainActor @Sendable (String, String) async throws -> Void) async throws -> String {
        try requireLocal(configuration)
        let sourceHash = try currentSourceHash(store)
        var descriptor: Descriptor
        if let saved = try load(store), saved.sourceHash == sourceHash {
            // The original prompt is pinned, even when cards have since arrived or
            // been reviewed. Never rebuild a pending job with changed board context.
            descriptor = saved
        } else {
            guard let body = request.httpBody else { throw DeepSeekError.invalidResponse }
            let trace = try AIRequestTrace.startAttempt(store: store, task: .analyzeImportedScript,
                provider: configuration.provider.rawValue, model: configuration.model,
                endpoint: configuration.baseURL.appending(path: "jobs"), body: body)
            descriptor = Descriptor(id: UUID(), sourceHash: sourceHash, model: configuration.model,
                requestBody: body, traceID: trace, createdAt: .now, status: "unsubmitted")
            try save(descriptor, store)
            try write(Data(), path: responsePath, store: store)
        }
        var previousText = (try? store.read(responsePath)) ?? ""
        if !previousText.isEmpty { try await onUpdate(previousText, "恢复本地已保存内容，正在查询原分析任务（\(descriptor.model)）") }
        var didRecover = false
        var failures = 0
        var previousPhase = ""
        while true {
            try Task.checkCancellation()
            guard try currentSourceHash(store) == sourceHash else {
                throw WorkbenchError.message("原稿已经变化，旧任务不会写入当前节拍板。")
            }
            let snapshot: Snapshot
            do {
                if descriptor.status == "unsubmitted" {
                    // Repeating this POST after an ambiguous transport failure is
                    // idempotent: the worker keys the exact saved body by UUID.
                    let requestObject = try JSONSerialization.jsonObject(with: descriptor.requestBody)
                    let body = try JSONSerialization.data(withJSONObject: ["job_id": descriptor.id.uuidString, "request": requestObject], options: [.sortedKeys])
                    snapshot = try await fetch(configuration, path: "jobs/\(descriptor.id.uuidString)", method: "POST", body: body, transport: transport)
                } else {
                    snapshot = try await fetch(configuration, path: "jobs/\(descriptor.id.uuidString)", transport: transport)
                }
                failures = 0
            } catch is CancellationError { throw CancellationError() }
            catch let error as URLError {
                failures += 1
                try await onUpdate(previousText, "连接暂时中断；已保存内容保留，正在查询原任务（\(failures)）")
                if failures >= 20 {
                    throw WorkbenchError.message("暂时无法连接本地分析任务（\(error.code.rawValue)）。已保存卡片保留；重新打开分析窗口可继续查询，不会重发原稿。")
                }
                try await pause()
                continue
            }
            guard snapshot.job_id.lowercased() == descriptor.id.uuidString.lowercased() else {
                throw WorkbenchError.message("分析任务标识不匹配，未采用回复。")
            }
            guard try currentSourceHash(store) == sourceHash else {
                throw WorkbenchError.message("等待期间原稿已变化，旧任务内容未写入当前节拍板。")
            }
            descriptor.status = snapshot.status
            try save(descriptor, store)
            let trustedText = acceptedText(existing: previousText, candidate: snapshot.text, status: snapshot.status)
            let changed = trustedText != previousText
            if changed {
                // Save raw public output before parsing or updating UI. A bad last
                // card cannot erase the previous verified board cards.
                try write(Data(trustedText.utf8), path: responsePath, store: store)
                previousText = trustedText
            }
            let phase = phaseText(snapshot)
            if changed || phase != previousPhase {
                try await onUpdate(previousText, phase)
                previousPhase = phase
            }
            switch snapshot.status {
            case "completed":
                AIRequestTrace.finish(store: store, id: descriptor.traceID, status: "success")
                return previousText
            case "cancelled":
                AIRequestTrace.finish(store: store, id: descriptor.traceID, status: "cancelled")
                throw CancellationError()
            case "failed", "interrupted":
                if !didRecover {
                    didRecover = true
                    // This endpoint only reads the SAME conversation and turn;
                    // unsupported recovery is an error, never a fresh generation.
                    try await onUpdate(previousText, "正在读取原会话的可恢复内容（不会重新发送原稿）")
                    do {
                        let recovered: Snapshot = try await fetch(configuration,
                            path: "jobs/\(descriptor.id.uuidString)/recover", method: "POST", body: Data("{}".utf8), transport: transport)
                        guard recovered.job_id.lowercased() == descriptor.id.uuidString.lowercased(),
                              try currentSourceHash(store) == sourceHash else {
                            throw WorkbenchError.message("恢复内容不属于当前任务或原稿，未采用。")
                        }
                        descriptor.status = recovered.status
                        try save(descriptor, store)
                        let trustedText = acceptedText(existing: previousText, candidate: recovered.text, status: recovered.status)
                        if trustedText != previousText {
                            try write(Data(trustedText.utf8), path: responsePath, store: store)
                            previousText = trustedText
                        }
                        try await onUpdate(previousText, phaseText(recovered))
                        switch recovered.status {
                        case "completed":
                            AIRequestTrace.finish(store: store, id: descriptor.traceID, status: "success")
                            return previousText
                        case "running", "queued":
                            try await pause()
                            continue
                        case "failed", "interrupted":
                            let reason = recovered.error ?? "原会话没有可恢复的完整结果。"
                            AIRequestTrace.finish(store: store, id: descriptor.traceID, status: recovered.status, error: "job-recovery-failed")
                            throw WorkbenchError.message("原会话恢复失败（\(recovered.status)）：\(reason)。已生成且校验通过的卡片已保存。")
                        case "cancelled":
                            AIRequestTrace.finish(store: store, id: descriptor.traceID, status: "cancelled")
                            throw CancellationError()
                        default:
                            throw WorkbenchError.message("原会话恢复返回未知状态 \(recovered.status)，已保存内容保留。")
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch let error as WorkbenchError {
                        throw error
                    } catch {
                        AIRequestTrace.finish(store: store, id: descriptor.traceID, status: snapshot.status,
                                              error: "job-recovery-request-failed")
                        throw WorkbenchError.message("读取原会话失败（状态 \(snapshot.status)）：\(error.localizedDescription)。已生成且校验通过的卡片已保存。")
                    }
                }
                AIRequestTrace.finish(store: store, id: descriptor.traceID, status: snapshot.status, error: "job-interrupted")
                throw WorkbenchError.message("整稿分析尚未完成。已生成且校验通过的卡片已保存，可先审核。\(snapshot.error ?? "原会话暂时没有可恢复的完整结果。")")
            case "queued", "running": break
            default: throw WorkbenchError.message("分析任务状态无法识别，已保存内容保留。")
            }
            try await pause()
        }
    }

    static func cancel(configuration: AIConfiguration, store: LockedBundleStore,
                       transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }) async throws {
        try requireLocal(configuration)
        guard var descriptor = try load(store) else { return }
        guard descriptor.sourceHash == (try currentSourceHash(store)) else {
            throw WorkbenchError.message("当前原稿与待停止的任务不一致。")
        }
        if descriptor.status == "unsubmitted" {
            // It may have been submitted but its response lost: still ask the worker.
            do {
                let _: Snapshot = try await fetch(configuration, path: "jobs/\(descriptor.id.uuidString)/cancel", method: "POST", body: Data("{}".utf8), transport: transport)
            } catch DeepSeekError.api(let status, _) where status == 404 { }
        } else {
            let _: Snapshot = try await fetch(configuration, path: "jobs/\(descriptor.id.uuidString)/cancel", method: "POST", body: Data("{}".utf8), transport: transport)
        }
        descriptor.status = "cancelled"
        try save(descriptor, store)
    }

    static func savedResponse(configuration: AIConfiguration, store: LockedBundleStore,
                              transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }) async throws -> String {
        if configuration.provider != .geminiWeb {
            guard let descriptor = try load(store), descriptor.sourceHash == (try currentSourceHash(store)),
                  let local = try? store.read(responsePath), !local.isEmpty else {
                throw WorkbenchError.message("当前原稿没有可恢复的本地分析回复。请切回 Gemini 读取原任务。")
            }
            return local
        }
        try requireLocal(configuration)
        if var descriptor = try load(store), descriptor.sourceHash == (try currentSourceHash(store)) {
            let local = (try? store.read(responsePath)) ?? ""
            let hadTerminalFailure = descriptor.status == "failed" || descriptor.status == "interrupted"
            let snapshot: Snapshot
            do {
                snapshot = try await fetch(configuration, path: "jobs/\(descriptor.id.uuidString)", transport: transport)
            } catch {
                guard try currentSourceHash(store) == descriptor.sourceHash else {
                    throw WorkbenchError.message("等待期间原稿已变化，旧任务内容未写入当前节拍板。")
                }
                guard !local.isEmpty else {
                    throw WorkbenchError.message("读取原分析任务失败（已保存状态 \(descriptor.status)）：\(error.localizedDescription)。暂无已保存内容可恢复。")
                }
                return local
            }
            guard snapshot.job_id.lowercased() == descriptor.id.uuidString.lowercased() else {
                throw WorkbenchError.message("分析任务标识不匹配，未采用回复；已保存内容保留。")
            }
            guard try currentSourceHash(store) == descriptor.sourceHash else {
                throw WorkbenchError.message("等待期间原稿已变化，旧任务内容未写入当前节拍板。")
            }
            descriptor.status = snapshot.status
            try save(descriptor, store)
            var trustedText = acceptedText(existing: local, candidate: snapshot.text, status: snapshot.status)
            if trustedText != local {
                try write(Data(trustedText.utf8), path: responsePath, store: store)
            }

            let shouldRecover = snapshot.status == "failed" || snapshot.status == "interrupted" ||
                (hadTerminalFailure && snapshot.status != "completed" && snapshot.status != "cancelled")
            if shouldRecover {
                let recovered: Snapshot
                do {
                    recovered = try await fetch(configuration,
                        path: "jobs/\(descriptor.id.uuidString)/recover", method: "POST", body: Data("{}".utf8), transport: transport)
                } catch {
                    guard try currentSourceHash(store) == descriptor.sourceHash else {
                        throw WorkbenchError.message("恢复期间原稿已变化，旧任务内容未写入当前节拍板。")
                    }
                    guard !trustedText.isEmpty else {
                        throw WorkbenchError.message("读取原会话失败（状态 \(snapshot.status)）：\(error.localizedDescription)。暂无已保存内容可恢复。")
                    }
                    return trustedText
                }
                guard recovered.job_id.lowercased() == descriptor.id.uuidString.lowercased() else {
                    throw WorkbenchError.message("恢复内容不属于当前任务，未采用；已保存内容保留。")
                }
                guard try currentSourceHash(store) == descriptor.sourceHash else {
                    throw WorkbenchError.message("恢复期间原稿已变化，旧任务内容未写入当前节拍板。")
                }
                descriptor.status = recovered.status
                try save(descriptor, store)
                let recoveredText = acceptedText(existing: trustedText, candidate: recovered.text, status: recovered.status)
                if recoveredText != trustedText {
                    try write(Data(recoveredText.utf8), path: responsePath, store: store)
                    trustedText = recoveredText
                }
                switch recovered.status {
                case "failed", "interrupted":
                    return trustedText
                case "completed":
                    return trustedText
                case "cancelled":
                    return trustedText
                default:
                    break
                }
            }
            guard !trustedText.isEmpty else { throw WorkbenchError.message("此任务还没有已生成内容。") }
            return trustedText
        }
        guard let trace = try AIRequestTrace.latest(store: store), trace.metadata.task == StoryAITask.analyzeImportedScript.rawValue,
              trace.metadata.provider == AIProvider.geminiWeb.rawValue else {
            throw WorkbenchError.message("当前项目没有可恢复的 Gemini 整稿分析记录。")
        }
        let source = try store.read("research/source.md")
        let original = try JSONSerialization.jsonObject(with: trace.body) as? [String: Any]
        let messages = original?["messages"] as? [[String: Any]]
        guard !source.isEmpty, messages?.contains(where: { ($0["content"] as? String)?.contains(source) == true }) == true else {
            throw WorkbenchError.message("已保存请求与当前完整原稿不一致，未恢复旧分析。")
        }
        let digest = SHA256.hash(data: trace.body).map { String(format: "%02x", $0) }.joined()
        struct Legacy: Decodable {
            struct Item: Decodable { let body_sha256: String; let text: String }
            let data: [Item]
        }
        let reply: Legacy = try await fetch(configuration, path: "requests", query: [URLQueryItem(name: "body_sha256", value: digest)], transport: transport)
        guard let text = reply.data.first(where: { $0.body_sha256 == digest && !$0.text.isEmpty })?.text else {
            throw WorkbenchError.message("匹配的分析记录还没有已生成内容。")
        }
        return text
    }

    static func load(_ store: LockedBundleStore) throws -> Descriptor? {
        let url = try store.url(descriptorPath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(Descriptor.self, from: Data(contentsOf: url))
    }

    /// Only an explicit new-analysis action calls this. Retain the old request
    /// and response so starting over never destroys the previous evidence.
    static func archiveForNewAnalysis(store: LockedBundleStore) throws {
        guard let descriptor = try load(store) else { return }
        guard ["completed", "failed", "interrupted", "cancelled"].contains(descriptor.status) else {
            throw WorkbenchError.message("原任务仍可能在运行，请先停止原任务或继续查询，再新建分析。")
        }
        let prefix = "research/analysis-history/\(descriptor.id.uuidString)"
        try write(JSONEncoder().encode(descriptor), path: prefix + "/job.json", store: store)
        if let response = try? Data(contentsOf: store.url(responsePath)) {
            try write(response, path: prefix + "/response.txt", store: store)
        }
        try FileManager.default.removeItem(at: store.url(descriptorPath))
    }

    private static func currentSourceHash(_ store: LockedBundleStore) throws -> String {
        LockedBundleStore.hash(try store.read("research/source.md"))
    }

    private static func save(_ descriptor: Descriptor, _ store: LockedBundleStore) throws {
        try write(JSONEncoder().encode(descriptor), path: descriptorPath, store: store)
    }

    private static func write(_ data: Data, path: String, store: LockedBundleStore) throws {
        let url = try store.url(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func requireLocal(_ configuration: AIConfiguration) throws {
        guard configuration.provider == .geminiWeb, configuration.baseURL == GeminiWebBridge.baseURL else {
            throw WorkbenchError.message("持久整稿任务仅用于本机 Gemini 网页连接。")
        }
    }

    private static func fetch<Value: Decodable>(_ configuration: AIConfiguration, path: String,
                                                query: [URLQueryItem] = [], method: String = "GET", body: Data? = nil,
                                                transport: Transport) async throws -> Value {
        var components = URLComponents(url: configuration.baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method; request.httpBody = body; request.timeoutInterval = 30
        request.setValue(configuration.authorizationHeader, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await transport(request)
        guard let response = response as? HTTPURLResponse else { throw DeepSeekError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else {
            throw DeepSeekError.api(status: response.statusCode,
                message: "本地分析任务接口返回 \(response.statusCode)，已有内容保留；没有重新发送原稿。")
        }
        return try JSONDecoder().decode(Value.self, from: data)
    }

    private static func phaseText(_ snapshot: Snapshot) -> String {
        if snapshot.phase == "recovery_poll" { return "正在读取原会话的可恢复内容；不会重新发送原稿" }
        if snapshot.status == "completed" { return "模型已返回，正在核对全剧覆盖情况" }
        if snapshot.status == "queued" { return "任务已在本地保存，等待整稿分析" }
        if snapshot.answer_chars > 0 { return "已收到 \(snapshot.answer_chars) 字；完整卡片持续保存，等待后续内容" }
        return "整本原稿已交给后台任务，等待 Gemini 分析；可以关闭此窗口"
    }

    private static func longestTrustedText(_ existing: String, _ candidate: String) -> String {
        candidate.count >= existing.count ? candidate : existing
    }

    private static func acceptedText(existing: String, candidate: String, status: String) -> String {
        guard !candidate.isEmpty else { return existing }
        guard status == "completed" else { return longestTrustedText(existing, candidate) }
        // A completed, parseable JSON response is authoritative even when the
        // worker previously exposed a longer truncated response.
        if isCompleteJSON(candidate) || (!looksLikeJSON(candidate) && looksLikeJSON(existing)) {
            return candidate
        }
        return longestTrustedText(existing, candidate)
    }

    private static func isCompleteJSON(_ text: String) -> Bool {
        return (try? GeminiWebBridge.normalizedJSON(text)) != nil
    }

    private static func looksLikeJSON(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("{") || trimmed.hasPrefix("[")
    }
}
