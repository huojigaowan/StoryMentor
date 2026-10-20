import Foundation
import Testing
@testable import StoryMentor

struct AIRequestTraceTests {
    @Test func savesExactBodyWithoutAuthorizationAndRetainsFailureStatus() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = LockedBundleStore(root: root)
        let config = AIConfiguration(apiKey: "secret-key", baseURL: URL(string: "https://example.com/v1")!,
            model: "test-model", thinkingEnabled: false)
        let system = "系统规则：锁定人物不可覆盖。首部系统标记。"
        let source = "原稿首部标记\n" + String(repeating: "完整导入原稿与来源证据。", count: 3_000) + "\n原稿末部标记"
        let body = try DeepSeekClient(configuration: config).makeRequest(
            messages: [.init(role: "system", content: system), .init(role: "user", content: source)],
            maxTokens: 100, jsonMode: true).httpBody!
        let endpoint = URL(string: "https://user:pass@example.com/v1/chat/completions?token=hidden")!
        let handle = try AIRequestTrace.start(store: store, task: .analyzeImportedScript,
            provider: "deepSeek", model: config.model, endpoint: endpoint, body: body)
        AIRequestTrace.finish(handle, status: "failure", error: "测试网络错误")
        let snapshot = try #require(try AIRequestTrace.latest(store: store))
        let text = String(decoding: snapshot.body, as: UTF8.self)
        #expect(snapshot.body == body)
        #expect(text.contains("原稿首部标记"))
        #expect(text.contains("原稿末部标记"))
        #expect(text.contains("完整导入原稿与来源证据"))
        #expect(text.contains("锁定人物不可覆盖"))
        #expect(!text.contains("secret-key"))
        #expect(snapshot.metadata.status == "failure")
        #expect(snapshot.metadata.error == "测试网络错误")
        #expect(snapshot.metadata.endpoint == "https://example.com/v1/chat/completions")
        let requestPath = try store.url("research/requests/\(snapshot.metadata.id.uuidString)/request.json").path
        let permissions = try FileManager.default.attributesOfItem(atPath: requestPath)[.posixPermissions] as? NSNumber
        #expect(permissions?.intValue == 0o600)
    }

    @Test func corruptLatestIsReportedAndTraceWriteDiagnosticIsReadable() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let folder = try store.url("research/requests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not-json".utf8).write(to: folder.appendingPathComponent("latest.json"))
        #expect(throws: (any Error).self) { try AIRequestTrace.latest(store: store) }

        AIRequestTrace.recordFailure(store: store, code: "cocoa-513")
        let diagnostic = try #require(AIRequestTrace.diagnostic(store: store))
        #expect(diagnostic.code == "cocoa-513")
    }

    @Test func successfulNewTraceClearsPreviousWriteDiagnostic() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        AIRequestTrace.recordFailure(store: store, code: "trace-write-failed")
        #expect(AIRequestTrace.diagnostic(store: store)?.code == "trace-write-failed")
        let handle = try AIRequestTrace.start(
            store: store,
            task: .analyzeImportedScript,
            provider: "test",
            model: "test-model",
            endpoint: URL(string: "https://example.com/v1")!,
            body: Data("body".utf8)
        )
        AIRequestTrace.finish(handle, status: "success")
        #expect(AIRequestTrace.diagnostic(store: store) == nil)
        #expect(try AIRequestTrace.latest(store: store)?.metadata.status == "success")
    }

    @Test func newerWriteDiagnosticTakesPrecedenceOverOlderLatestRecord() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        _ = try AIRequestTrace.start(
            store: store,
            task: .analyzeImportedScript,
            provider: "test",
            model: "test-model",
            endpoint: URL(string: "https://example.com/v1")!,
            body: Data("older-body".utf8)
        )
        AIRequestTrace.recordFailure(store: store, code: "cocoa-513")
        #expect(try AIRequestTrace.latest(store: store) != nil)
        #expect(AIRequestTrace.diagnostic(store: store)?.code == "cocoa-513")
    }
}
