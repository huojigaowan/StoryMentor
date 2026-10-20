import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct DeepSeekWebBridgeTests {
    @Test
    func submitPollAndPersist() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let calls = Reference(0)
        let bridge = DeepSeekWebBridge(requestStoreRoot: root, adapter: mock(calls))
        let id = UUID()
        let answer = try await bridge.complete(prompt: "请写一句台词", requestID: id)
        #expect(answer == "收到。")
        #expect(bridge.pendingRequests.first?.status == .completed)
        #expect(calls.value >= 4)
    }

    @Test
    func changedPromptIsRejected() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bridge = DeepSeekWebBridge(requestStoreRoot: root, adapter: mock(Reference(0)))
        let id = UUID()
        _ = try await bridge.complete(prompt: "原始", requestID: id)
        do {
            _ = try await bridge.complete(prompt: "修改", requestID: id)
            Issue.record("expected changed prompt to be rejected")
        } catch DeepSeekWebBridgeError.duplicateRequest { }
    }

    @Test
    func ambiguousSendIsNeverRetriedOnResume() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let firstCalls = Reference(0)
        let sendCalls = Reference(0)
        do {
            _ = try await DeepSeekWebBridge(requestStoreRoot: root, adapter: failingSend(firstCalls, sendCalls: sendCalls)).complete(prompt: "一次", requestID: UUID())
        } catch { }
        #expect(sendCalls.value == 1) // one ambiguous send; never retry send
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        let record = try JSONDecoder().decode(DeepSeekWebRequestRecord.self, from: Data(contentsOf: files[0]))
        #expect(record.status == .interrupted)
        let resumeCalls = Reference(0)
        let resumed = DeepSeekWebBridge(requestStoreRoot: root, adapter: pollingOnly(resumeCalls))
        try await resumed.prepare()
        let answer = try await resumed.complete(prompt: record.prompt, requestID: record.id)
        #expect(answer == "恢复回答")
        #expect(resumeCalls.value > 0)
    }

    @Test
    func partialResponseWaitsForCompleted() async throws {
        let calls = Reference(0)
        let bridge = DeepSeekWebBridge(requestStoreRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), adapter: partialThenComplete(calls))
        let answer = try await bridge.complete(prompt: "等稳定", requestID: UUID())
        #expect(answer == "完整回答")
        #expect(calls.value >= 5)
    }

    @Test
    func cancellationKeepsSubmittedJournal() async throws {
        let submitted = Reference(false)
        let bridge = DeepSeekWebBridge(requestStoreRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), adapter: neverCompletes(submitted))
        let id = UUID()
        let task = Task { try await bridge.complete(prompt: "取消后保留", requestID: id) }
        for _ in 0..<30 where !submitted.value { try await Task.sleep(for: .milliseconds(50)) }
        #expect(submitted.value)
        task.cancel()
        do { _ = try await task.value } catch { }
        #expect(bridge.pendingRequests.first?.status == .submitted)
    }

    @Test
    func globalAndProjectJournalAreBothWritten() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let projectRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = LockedBundleStore(root: projectRoot)
        let bridge = DeepSeekWebBridge(requestStoreRoot: root, adapter: mock(Reference(0)))
        let id = UUID()
        _ = try await bridge.complete(prompt: "双写", requestID: id, store: store)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("\(id.uuidString).json").path))
        #expect(FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("web-requests/\(id.uuidString).json").path))
    }

    @Test
    func transientPageTimeoutRecoversWithoutSendingAgain() async throws {
        let pollCalls = Reference(0)
        let sendCalls = Reference(0)
        let adapter: (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult) = { operation, record in
            if operation == "send" { sendCalls.value += 1 }
            if operation == "poll" {
                pollCalls.value += 1
                if pollCalls.value <= 2 {
                    return result(operation: operation, record: record, ok: false, errorCode: "page_timeout", error: "暂时不可用")
                }
                return result(operation: operation, record: record, status: "completed", response: "恢复完成")
            }
            return result(operation: operation, record: record, status: operation == "send" ? "submitted" : "prepared")
        }
        let bridge = DeepSeekWebBridge(requestStoreRoot: temporaryRoot(), recoveryDelay: .milliseconds(1), adapter: adapter)
        let answer = try await bridge.complete(prompt: "恢复读取", requestID: UUID())
        #expect(answer == "恢复完成")
        #expect(sendCalls.value == 1)
        #expect(pollCalls.value == 3)
    }

    @Test
    func repeatedTransientFailuresStopAfterThreeReadsAndKeepPartial() async throws {
        let pollCalls = Reference(0)
        let sendCalls = Reference(0)
        let adapter: (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult) = { operation, record in
            if operation == "send" { sendCalls.value += 1 }
            if operation == "poll" {
                pollCalls.value += 1
                if pollCalls.value == 1 { return result(operation: operation, record: record, status: "running", response: "已保存片段") }
                return result(operation: operation, record: record, ok: false, errorCode: "page_timeout", error: "仍不可用")
            }
            return result(operation: operation, record: record, status: operation == "send" ? "submitted" : "prepared")
        }
        let root = temporaryRoot()
        let bridge = DeepSeekWebBridge(requestStoreRoot: root, recoveryDelay: .milliseconds(1), adapter: adapter)
        let id = UUID()
        do {
            _ = try await bridge.complete(prompt: "保留片段", requestID: id)
            Issue.record("expected transient recovery limit to be reached")
        } catch DeepSeekWebBridgeError.temporarilyUnavailable { }
        #expect(sendCalls.value == 1)
        #expect(pollCalls.value == 5) // initial read + three retries + final failed read
        #expect(bridge.pendingRequests.first?.response == "已保存片段")
        #expect(bridge.pendingRequests.first?.status == .interrupted)
        let saved = try JSONDecoder().decode(DeepSeekWebRequestRecord.self,
                                             from: Data(contentsOf: root.appendingPathComponent("\(id.uuidString).json")))
        #expect(saved.response == "已保存片段")
    }

    @Test(arguments: ["login_required", "wrong_session"])
    func nonRecoverablePageErrorsAreNotRetried(_ errorCode: String) async throws {
        let pollCalls = Reference(0)
        let adapter: (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult) = { operation, record in
            if operation == "poll" {
                pollCalls.value += 1
                return result(operation: operation, record: record, ok: false, errorCode: errorCode, error: errorCode)
            }
            return result(operation: operation, record: record, status: operation == "send" ? "submitted" : "prepared")
        }
        let bridge = DeepSeekWebBridge(requestStoreRoot: temporaryRoot(), recoveryDelay: .milliseconds(1), adapter: adapter)
        do {
            _ = try await bridge.complete(prompt: "不重试", requestID: UUID())
            Issue.record("expected \(errorCode) to fail")
        } catch DeepSeekWebBridgeError.loginRequired where errorCode == "login_required" { }
          catch DeepSeekWebBridgeError.interrupted where errorCode == "wrong_session" { }
        #expect(pollCalls.value == 1)
    }

    @Test
    func independentBrowserWorkflowsAreSerializedPerProvider() async throws {
        let log = Reference<[String]>([])
        let firstID = UUID()
        let secondID = UUID()
        let defaults = UserDefaults(suiteName: "StoryMentorTests.\(UUID().uuidString)")!
        let adapter: (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult) = { operation, record in
            let id = record?.id.uuidString ?? "probe"
            log.value.append("\(id):\(operation)")
            if operation == "poll" { try await Task.sleep(for: .milliseconds(20)) }
            let status = operation == "poll" ? "completed" : (operation == "send" ? "submitted" : "prepared")
            return DeepSeekSafariResult(ok: true, operation: operation, status: status,
                                        composerObserved: true, tabURL: "https://chat.deepseek.com/a/chat/s/test",
                                        sessionID: "session", response: operation == "poll" ? "完成 \(id)" : nil,
                                        errorCode: nil, error: nil)
        }
        let bridge = DeepSeekWebBridge(requestStoreRoot: temporaryRoot(), defaults: defaults, adapter: adapter)

        async let first = bridge.complete(prompt: "第一个", requestID: firstID)
        try await Task.sleep(for: .milliseconds(5))
        async let second = bridge.complete(prompt: "第二个", requestID: secondID)
        _ = try await first
        _ = try await second

        let firstPrefix = firstID.uuidString + ":"
        let secondPrefix = secondID.uuidString + ":"
        let firstRelease = try #require(log.value.lastIndex(of: firstPrefix + "release"))
        let secondPrepare = try #require(log.value.firstIndex(of: secondPrefix + "prepare"))
        #expect(firstRelease < secondPrepare)
    }

    @Test
    func cancellingIndependentWaiterLeavesOwnerAndGateUsable() async throws {
        let firstID = UUID()
        let secondID = UUID()
        let ownerStarted = Reference(false)
        let defaults = UserDefaults(suiteName: "StoryMentorTests.\(UUID().uuidString)")!
        let adapter: (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult) = { operation, record in
            if operation == "poll" {
                if record?.id == firstID {
                    ownerStarted.value = true
                    try await Task.sleep(for: .milliseconds(120))
                }
                return DeepSeekSafariResult(ok: true, operation: operation, status: "completed",
                                            composerObserved: true, tabURL: "https://chat.deepseek.com/a/chat/s/test",
                                            sessionID: "session", response: "完成", errorCode: nil, error: nil)
            }
            let status = operation == "send" ? "submitted" : "prepared"
            return DeepSeekSafariResult(ok: true, operation: operation, status: status,
                                        composerObserved: true, tabURL: "https://chat.deepseek.com/a/chat/s/test",
                                        sessionID: "session", response: nil, errorCode: nil, error: nil)
        }
        let bridge = DeepSeekWebBridge(requestStoreRoot: temporaryRoot(), defaults: defaults, adapter: adapter)
        let owner = Task { try await bridge.complete(prompt: "占用", requestID: firstID) }
        for _ in 0..<400 where !ownerStarted.value { try await Task.sleep(for: .milliseconds(5)) }
        try #require(ownerStarted.value)
        let waiter = Task { try await bridge.complete(prompt: "等待", requestID: secondID) }
        try await Task.sleep(for: .milliseconds(10))
        waiter.cancel()
        do { _ = try await waiter.value; Issue.record("expected waiter cancellation") }
        catch is CancellationError { }
        #expect(try await owner.value == "完成")
        #expect(try await bridge.complete(prompt: "第三个", requestID: UUID()) == "完成")
    }

    @Test
    func independentBrowserIsTheDefaultTransportForNewSettings() {
        let suite = "StoryMentorTests.transport-default.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let bridge = DeepSeekWebBridge(defaults: defaults)
        #expect(bridge.selectedTransport == .independentBrowser)
    }

    @Test
    func aSavedSafariSettingIsIgnoredAndNewRequestsUseTheIndependentBrowser() async throws {
        let suite = "StoryMentorTests.transport-new.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(WebSessionTransport.safariExtension.rawValue, forKey: "ai.webSessionTransport")
        let observed = Reference<WebSessionTransport?>(nil)
        let bridge = DeepSeekWebBridge(requestStoreRoot: temporaryRoot(), defaults: defaults,
                                       adapter: transportRecordingAdapter(observed))
        #expect(bridge.selectedTransport == .independentBrowser)
        _ = try await bridge.complete(prompt: "记录连接方式", requestID: UUID())
        #expect(observed.value == .independentBrowser)
        #expect(bridge.pendingRequests.first?.transport == .independentBrowser)
    }

    @Test
    func anOldSafariRecordStaysReadableAndIsNeverResentThroughAnotherRoute() async throws {
        let root = temporaryRoot()
        let defaults = UserDefaults(suiteName: "StoryMentorTests.safari-legacy.\(UUID().uuidString)")!
        let id = UUID()
        let now = Date()
        let legacy = DeepSeekWebRequestRecord(id: id, promptHash: LockedBundleStore.hash("旧任务"), prompt: "旧任务",
                                              response: nil, status: .submitted, createdAt: now, updatedAt: now,
                                              safariTabURL: "https://chat.deepseek.com/a/chat/s/old", safariSessionID: "old",
                                              provider: AIProvider.deepSeekWeb.rawValue, transport: .safariExtension)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(legacy).write(to: root.appendingPathComponent("\(id.uuidString).json"))
        let bridge = DeepSeekWebBridge(requestStoreRoot: root, defaults: defaults, adapter: nil)
        await #expect(throws: DeepSeekWebBridgeError.self) {
            _ = try await bridge.complete(prompt: "旧任务", requestID: id)
        }
        #expect(bridge.pendingRequests.first?.prompt == "旧任务")
        #expect(bridge.pendingRequests.first?.transport == .safariExtension)
    }

    private func mock(_ calls: Reference<Int>) -> (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult) {
        { operation, record in
            calls.value += 1
            let url = record?.safariTabURL ?? "https://chat.deepseek.com/a/chat/s/test"
            let session = record?.safariSessionID ?? "StoryMentor:\(record?.id.uuidString ?? "probe")"
            let status = operation == "poll" ? "completed" : (operation == "fill" ? "submitting" : operation == "send" ? "submitted" : "prepared")
            return DeepSeekSafariResult(ok: true, operation: operation, status: status, composerObserved: true, tabURL: url, sessionID: session, response: status == "completed" ? "收到。" : nil, errorCode: nil, error: nil)
        }
    }

    private func failingSend(_ calls: Reference<Int>, sendCalls: Reference<Int>) -> (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult) {
        { operation, record in
            calls.value += 1
            if operation == "send" { sendCalls.value += 1; throw DeepSeekWebBridgeError.interrupted("发送结果不明确") }
            let url = record?.safariTabURL ?? "https://chat.deepseek.com/"
            return DeepSeekSafariResult(ok: true, operation: operation, status: "prepared", composerObserved: true, tabURL: url, sessionID: "session", response: nil, errorCode: nil, error: nil)
        }
    }

    private func pollingOnly(_ calls: Reference<Int>) -> (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult) {
        { operation, record in
            calls.value += 1
            let url = record?.safariTabURL ?? "https://chat.deepseek.com/"
            return DeepSeekSafariResult(ok: true, operation: operation, status: operation == "poll" ? "completed" : "prepared", composerObserved: true, tabURL: url, sessionID: "session", response: operation == "poll" ? "恢复回答" : nil, errorCode: nil, error: nil)
        }
    }

    private func partialThenComplete(_ calls: Reference<Int>) -> (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult) {
        { operation, record in
            calls.value += 1
            let url = record?.safariTabURL ?? "https://chat.deepseek.com/"
            let done = operation == "poll" && calls.value > 4
            return DeepSeekSafariResult(ok: true, operation: operation, status: done ? "completed" : (operation == "poll" ? "running" : "prepared"), composerObserved: true, tabURL: url, sessionID: "session", response: operation == "poll" ? (done ? "完整回答" : "部分") : nil, errorCode: nil, error: nil)
        }
    }

    private func neverCompletes(_ submitted: Reference<Bool>) -> (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult) {
        { operation, record in
            let url = record?.safariTabURL ?? "https://chat.deepseek.com/"
            if operation == "poll" { submitted.value = true; try await Task.sleep(for: .seconds(5)) }
            return DeepSeekSafariResult(ok: true, operation: operation, status: operation == "poll" ? "running" : (operation == "fill" ? "submitting" : "submitted"), composerObserved: true, tabURL: url, sessionID: "session", response: nil, errorCode: nil, error: nil)
        }
    }

    private func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    private func result(operation: String, record: DeepSeekWebRequestRecord?, ok: Bool = true,
                        status: String = "prepared", response: String? = nil,
                        errorCode: String? = nil, error: String? = nil) -> DeepSeekSafariResult {
        DeepSeekSafariResult(ok: ok, operation: operation, status: status, composerObserved: true,
                             tabURL: record?.safariTabURL ?? "https://chat.deepseek.com/a/chat/s/test",
                             sessionID: record?.safariSessionID ?? "session", response: response,
                             errorCode: errorCode, error: error)
    }

    private func transportRecordingAdapter(_ observed: Reference<WebSessionTransport?>) -> (@MainActor (String, DeepSeekWebRequestRecord?) async throws -> DeepSeekSafariResult) {
        { [self] operation, record in
            if let transport = record?.transport { observed.value = transport }
            let status = operation == "poll" ? "completed" : operation == "send" ? "submitted" : "prepared"
            return result(operation: operation, record: record, status: status,
                          response: operation == "poll" ? "收到。" : nil)
        }
    }
}

private final class Reference<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
