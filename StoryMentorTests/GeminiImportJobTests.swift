import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct GeminiImportJobTests {
    @Test func switchingProviderCanRecoverLocalReplyWithoutNetwork() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        _ = try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
            transport: { response(status: "completed", text: "saved-reply", for: $0) }, pause: {}, onUpdate: { _, _ in })
        let web = AIConfiguration(apiKey: "", baseURL: DeepSeekWebBridge.chatURL, model: "safari-current", thinkingEnabled: false, provider: .deepSeekWeb)
        var calls = 0
        let restored = try await GeminiImportJobClient.savedResponse(configuration: web, store: store, transport: { request in
            calls += 1; return response(status: "completed", text: "unexpected", for: request)
        })
        #expect(restored == "saved-reply")
        #expect(calls == 0)
        try store.write("changed source", to: "research/source.md")
        await #expect(throws: WorkbenchError.self) {
            try await GeminiImportJobClient.savedResponse(configuration: web, store: store)
        }
    }

    @Test func runningThenCompletedPollsSameJobAndSavesResponse() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        var requests: [URLRequest] = []
        var updates: [(String, String)] = []
        var step = 0
        let result = try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
            transport: { request in
                requests.append(request)
                step += 1
                return step == 1 ? response(status: "running", text: "{\"cards\":[", for: request) : response(status: "completed", text: "{\"cards\":[]}", for: request)
            }, pause: {}, onUpdate: { text, phase in updates.append((text, phase)) })
        #expect(result == "{\"cards\":[]}")
        #expect(requests.map { $0.httpMethod } == ["POST", "GET"])
        #expect(updates.contains { $0.0.contains("cards") })
        #expect(try GeminiImportJobClient.load(store)?.status == "completed")
        #expect(try store.read("research/gemini-import-response.txt") == "{\"cards\":[]}")
    }

    @Test func ambiguousPostTransportRetryUsesSameJobAndExactBody() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        var postBodies: [Data] = []
        var calls = 0
        var pauses = 0
        let result = try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
            transport: { request in
                calls += 1
                if request.httpMethod == "POST" {
                    postBodies.append(request.httpBody ?? Data())
                    if postBodies.count == 1 { throw URLError(.networkConnectionLost) }
                    return response(status: "running", text: "partial", for: request)
                }
                return response(status: "completed", text: "{\"cards\":[]}", for: request)
            }, pause: { pauses += 1 }, onUpdate: { _, _ in })
        #expect(result == "{\"cards\":[]}")
        #expect(postBodies.count == 2)
        #expect(postBodies[0] == postBodies[1])
        #expect(pauses == 2)
        #expect(calls == 3)
    }

    @Test func callbackFailureThenResumeOnlyGetsOriginalJobAndPinsOriginalBody() async throws {
        let (store, config, originalRequest) = try fixture(body: Data("{\"prompt\":\"original\"}".utf8))
        defer { try? FileManager.default.removeItem(at: store.root) }
        var firstRequests: [URLRequest] = []
        var shouldFail = true
        await #expect(throws: (any Error).self) {
            try await GeminiImportJobClient.run(configuration: config, request: originalRequest, store: store,
                transport: { request in
                    firstRequests.append(request)
                    return response(status: "running", text: "partial-before-callback", for: request)
                }, pause: {}, onUpdate: { text, _ in
                    if !text.isEmpty && shouldFail { shouldFail = false; throw TestError.callbackFailed }
                })
        }
        let changedRequest = try makeRequest(body: Data("{\"prompt\":\"changed\"}".utf8))
        var resumedRequests: [URLRequest] = []
        let result = try await GeminiImportJobClient.run(configuration: config, request: changedRequest, store: store,
            transport: { request in
                resumedRequests.append(request)
                return response(status: "completed", text: "{\"cards\":[{\"title\":\"resumed\"}]}", for: request)
            }, pause: {}, onUpdate: { _, _ in })
        #expect(result == "{\"cards\":[{\"title\":\"resumed\"}]}")
        #expect(firstRequests.count == 1)
        #expect(resumedRequests.count == 1)
        #expect(resumedRequests[0].httpMethod == "GET")
        let originalPost = try #require(firstRequests[0].httpBody)
        #expect(String(decoding: originalPost, as: UTF8.self).contains("original"))
        #expect(!String(decoding: originalPost, as: UTF8.self).contains("changed"))
    }

    @Test func failedJobRecoveryRunningContinuesPollingSameJob() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        var paths: [String] = []
        var step = 0
        let result = try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
            transport: { request in
                paths.append(request.url?.path ?? "")
                step += 1
                if step == 1 { return response(status: "failed", text: "failed-partial", for: request) }
                if request.url?.path.hasSuffix("/recover") == true { return response(status: "running", text: "recovered-partial", for: request) }
                return response(status: "completed", text: "recovered-complete", for: request)
            }, pause: {}, onUpdate: { _, _ in })
        #expect(result == "recovered-complete")
        #expect(paths.count == 3)
        #expect(paths[0].contains("/jobs/") == true)
        #expect(paths[0].hasSuffix("/recover") == false)
        #expect(paths[1].hasSuffix("/recover") == true)
        #expect(paths[2].contains("/jobs/") == true)
        #expect(paths[2].hasSuffix("/recover") == false)
        #expect(try GeminiImportJobClient.load(store)?.status == "completed")
    }

    @Test func archiveRejectsActiveJobAndKeepsCurrentDescriptor() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        await #expect(throws: (any Error).self) {
            try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
                transport: { request in response(status: "running", text: "partial", for: request) }, pause: {},
                onUpdate: { text, _ in if !text.isEmpty { throw TestError.callbackFailed } })
        }
        let before = try #require(try GeminiImportJobClient.load(store))
        #expect(before.status == "running")
        #expect(throws: (any Error).self) { try GeminiImportJobClient.archiveForNewAnalysis(store: store) }
        #expect(try GeminiImportJobClient.load(store)?.id == before.id)
        #expect(try store.read("research/gemini-import-response.txt") == "partial")
    }

    @Test func archiveRetainsTerminalEvidenceAndNextRunGetsNewID() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        _ = try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
            transport: { request in response(status: "completed", text: "old-response", for: request) }, pause: {}, onUpdate: { _, _ in })
        let old = try #require(try GeminiImportJobClient.load(store))
        try GeminiImportJobClient.archiveForNewAnalysis(store: store)
        #expect(try GeminiImportJobClient.load(store) == nil)
        let history = store.root.appendingPathComponent("research/analysis-history/\(old.id.uuidString)")
        #expect(FileManager.default.fileExists(atPath: history.appendingPathComponent("job.json").path))
        #expect(String(data: try Data(contentsOf: history.appendingPathComponent("response.txt")), encoding: .utf8) == "old-response")
        var newPath = ""
        _ = try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
            transport: { request in
                newPath = request.url?.path ?? ""
                return response(status: "completed", text: "new-response", for: request)
            }, pause: {}, onUpdate: { _, _ in })
        #expect(newPath.contains(old.id.uuidString) == false)
        #expect(try GeminiImportJobClient.load(store)?.id != old.id)
    }

    @Test func cancelUsesCancelEndpointAndPersistsCancelledStatus() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        var first = true
        await #expect(throws: (any Error).self) {
            try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
                transport: { request in
                    if first { first = false; return response(status: "running", text: "partial", for: request) }
                    return response(status: "completed", text: "unexpected", for: request)
                }, pause: {}, onUpdate: { text, _ in if !text.isEmpty { throw TestError.callbackFailed } })
        }
        var cancelRequests: [URLRequest] = []
        try await GeminiImportJobClient.cancel(configuration: config, store: store,
            transport: { request in
                cancelRequests.append(request)
                return response(status: "cancelled", text: "", for: request)
            })
        #expect(cancelRequests.count == 1)
        #expect(cancelRequests[0].url?.path.hasSuffix("/cancel") == true)
        #expect(try GeminiImportJobClient.load(store)?.status == "cancelled")
    }

    @Test func savedResponseReadsOriginalJobAndSafeLegacyBodyHash() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        await #expect(throws: (any Error).self) {
            try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
                transport: { request in response(status: "running", text: "saved-partial", for: request) }, pause: {},
                onUpdate: { text, _ in if !text.isEmpty { throw TestError.callbackFailed } })
        }
        let original = try await GeminiImportJobClient.savedResponse(configuration: config, store: store,
            transport: { request in
                #expect(request.httpMethod == "GET")
                return response(status: "completed", text: "saved-complete", for: request)
            })
        #expect(original == "saved-complete")

        let legacyRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacyStore = LockedBundleStore(root: legacyRoot)
        defer { try? FileManager.default.removeItem(at: legacyRoot) }
        try legacyStore.write("legacy source", to: "research/source.md")
        let body = Data("{\"messages\":[{\"role\":\"user\",\"content\":\"legacy source\"}]}".utf8)
        _ = try AIRequestTrace.start(store: legacyStore, task: .analyzeImportedScript,
            provider: AIProvider.geminiWeb.rawValue, model: config.model,
            endpoint: GeminiWebBridge.baseURL.appending(path: "jobs"), body: body)
        let digest = LockedBundleStore.hash(String(decoding: body, as: UTF8.self))
        let legacy = try await GeminiImportJobClient.savedResponse(configuration: config, store: legacyStore,
            transport: { request in
                #expect(request.url?.query?.contains(digest) == true)
                return response(data: Data("{\"data\":[{\"body_sha256\":\"\(digest)\",\"text\":\"legacy-response\"}]}".utf8))
            })
        #expect(legacy == "legacy-response")
    }

    @Test func failedStatusKeepsPartialAndNeverReturnsItAsCompleted() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        var paths: [String] = []
        await #expect(throws: (any Error).self) {
            try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
                transport: { request in
                    paths.append(request.url?.path ?? "")
                    if request.url?.path.hasSuffix("/recover") == true { return response(status: "failed", text: "", for: request) }
                    return response(status: "failed", text: "partial-failed", for: request)
                }, pause: {}, onUpdate: { _, _ in })
        }
        #expect(paths.contains { $0.hasSuffix("/recover") })
        #expect(try store.read("research/gemini-import-response.txt") == "partial-failed")
        #expect(try GeminiImportJobClient.load(store)?.status == "failed")
    }

    @Test func savedResponseRejectsMismatchedJobIdentity() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        await #expect(throws: (any Error).self) {
            try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
                transport: { request in response(status: "running", text: "local-partial", for: request) }, pause: {},
                onUpdate: { text, _ in if !text.isEmpty { throw TestError.callbackFailed } })
        }
        await #expect(throws: (any Error).self) {
            try await GeminiImportJobClient.savedResponse(configuration: config, store: store,
                transport: { request in
                    let wrong = request.url!.path.replacingOccurrences(of: request.url!.lastPathComponent,
                        with: UUID().uuidString)
                    let escaped = "remote-partial".replacingOccurrences(of: "\"", with: "\\\"")
                    let body = Data("{\"job_id\":\"wrong\",\"status\":\"running\",\"phase\":\"test\",\"text\":\"\(escaped)\",\"answer_chars\":14,\"error\":null}".utf8)
                    return (body, HTTPURLResponse(url: URL(string: "http://localhost\(wrong)")!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                })
        }
        #expect(try store.read("research/gemini-import-response.txt") == "local-partial")
    }

    @Test func savedResponseNeverReplacesLongerPartialWithShorterRecoveryReply() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        await #expect(throws: (any Error).self) {
            try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
                transport: { request in
                    if request.url?.path.hasSuffix("/recover") == true {
                        return response(status: "failed", text: "partial", for: request)
                    }
                    return response(status: "failed", text: "a-longer-trusted-partial", for: request)
                }, pause: {}, onUpdate: { _, _ in })
        }
        let result = try await GeminiImportJobClient.savedResponse(configuration: config, store: store,
            transport: { request in
                if request.url?.path.hasSuffix("/recover") == true {
                    return response(status: "failed", text: "short", for: request)
                }
                return response(status: "failed", text: "tiny", for: request)
            })
        #expect(result == "a-longer-trusted-partial")
        #expect(try store.read("research/gemini-import-response.txt") == "a-longer-trusted-partial")
        #expect(try GeminiImportJobClient.load(store)?.status == "failed")
    }

    @Test func savedResponseReturnsLocalContentWhenStatusReadIsOffline() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        await #expect(throws: (any Error).self) {
            try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
                transport: { request in response(status: "running", text: "offline-safe-partial", for: request) },
                pause: {}, onUpdate: { text, _ in if !text.isEmpty { throw TestError.callbackFailed } })
        }
        let result = try await GeminiImportJobClient.savedResponse(configuration: config, store: store,
            transport: { _ in throw URLError(.notConnectedToInternet) })
        #expect(result == "offline-safe-partial")
    }

    @Test func savedResponsePrefersShorterCompletedJSONOverInvalidLongPartial() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        await #expect(throws: (any Error).self) {
            try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
                transport: { request in
                    if request.url?.path.hasSuffix("/recover") == true {
                        return response(status: "failed", text: "truncated", for: request)
                    }
                    return response(status: "failed", text: "{\"cards\":[", for: request)
                }, pause: {}, onUpdate: { _, _ in })
        }
        let completed = "{\"cards\":[]}"
        let result = try await GeminiImportJobClient.savedResponse(configuration: config, store: store,
            transport: { request in response(status: "completed", text: completed, for: request) })
        #expect(result == completed)
        #expect(try GeminiImportJobClient.load(store)?.status == "completed")
    }

    @Test func recoveryReplyOfEqualLengthReplacesOlderPartial() async throws {
        let (store, config, request) = try fixture()
        defer { try? FileManager.default.removeItem(at: store.root) }
        await #expect(throws: (any Error).self) {
            try await GeminiImportJobClient.run(configuration: config, request: request, store: store,
                transport: { request in
                    if request.url?.path.hasSuffix("/recover") == true {
                        return response(status: "failed", text: "BBBB", for: request)
                    }
                    return response(status: "failed", text: "AAAA", for: request)
                }, pause: {}, onUpdate: { _, _ in })
        }
        #expect(try store.read("research/gemini-import-response.txt") == "BBBB")
    }

    private enum TestError: Error { case callbackFailed }

    private func fixture(body: Data = Data("{\"prompt\":\"original\"}".utf8)) throws -> (LockedBundleStore, AIConfiguration, URLRequest) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = LockedBundleStore(root: root)
        try store.write("当前原稿", to: "research/source.md")
        let configuration = AIConfiguration(apiKey: "test-key", baseURL: GeminiWebBridge.baseURL,
            model: "gemini-test", thinkingEnabled: false, provider: .geminiWeb)
        return (store, configuration, try makeRequest(body: body))
    }

    private func makeRequest(body: Data) throws -> URLRequest {
        var request = URLRequest(url: GeminiWebBridge.baseURL.appending(path: "chat/completions"))
        request.httpMethod = "POST"
        request.httpBody = body
        return request
    }

    private func response(status: String, text: String, for request: URLRequest) -> (Data, URLResponse) {
        let components = request.url?.pathComponents ?? []
        let last = components.last ?? "JOB"
        let jobID = ["cancel", "recover"].contains(last) ? (components.dropLast().last ?? "JOB") : last
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return response(data: Data("{\"job_id\":\"\(jobID)\",\"status\":\"\(status)\",\"phase\":\"test\",\"text\":\"\(escaped)\",\"answer_chars\":\(text.count),\"error\":null}".utf8))
    }

    private func response(data: Data) -> (Data, URLResponse) {
        (data, HTTPURLResponse(url: GeminiWebBridge.baseURL, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
