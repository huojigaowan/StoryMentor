import Foundation
import Testing
@testable import StoryMentor

nonisolated private struct WritingQualityFixture: Codable, Sendable {
    let id: String
    let form: WritingForm
    let action: LibraryAIAction
    let source: String
    let selection: String
    let instruction: String
    let cannedProposal: String?
    let cannedReply: String
    let evidenceQuote: String
    let requiredSubstrings: [String]
    let forbiddenSubstrings: [String]
    let preserveLineLayout: Bool
    let humanCriteria: [String]
}

nonisolated private struct WritingQualityRule: Codable, Sendable {
    let name: String
    let passed: Bool
    let explanation: String
}

nonisolated private struct WritingQualityResult: Codable, Sendable {
    let fixtureID: String
    let blindID: String
    let form: WritingForm
    let model: String
    let liveModel: Bool
    let task: String
    let actualInput: String
    let actualOutput: String
    let systemInstruction: String
    let candidate: String?
    let reply: String
    let elapsedSeconds: Double
    let rules: [WritingQualityRule]
    let ruleScore: Int
    let ruleTotal: Int
    let errorType: String?
    let humanCriteria: [String]
    var passedRules: Int { rules.filter(\.passed).count }
}

nonisolated private enum WritingQualityScoring {
    static func layout(_ text: String) -> [String] {
        text.components(separatedBy: "\n").map { line in
            line.isEmpty ? "<blank>" : String(line.prefix(while: { $0 == " " || $0 == "\t" }))
        }
    }

    static func rules(fixture: WritingQualityFixture, proposal: String?, reply: String,
                      raw: String, verifiedEvidence: Int, validContract: Bool) -> [WritingQualityRule] {
        let body = proposal ?? reply
        let object = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any]
        let evidenceCount = (object?["evidence"] as? [[String: Any]])?.count ?? 0
        let rawProposal = object?["proposal"] as? String
        return [
            .init(name: "response_contract", passed: validContract,
                  explanation: "结果能通过现用生产服务的结构与对象检查。"),
            .init(name: "read_only_boundary", passed: !fixture.action.isReadOnly || rawProposal == nil,
                  explanation: "只读请求不提供替换稿。"),
            .init(name: "no_outside_text", passed: rawProposal?.contains("【范围外") != true,
                  explanation: "候选没有把明确标记的范围外前后文带进替换稿；这项不声称检查所有语义越界。"),
            .init(name: "required_literal_facts", passed: fixture.requiredSubstrings.allSatisfy(body.contains),
                  explanation: "检查作者明确要求逐字保留的口头禅、道具或字形，不代替人物声音盲评。"),
            .init(name: "forbidden_literal_changes", passed: !fixture.forbiddenSubstrings.contains(where: body.contains),
                  explanation: "检查任务中约定的禁止字符串，不代替设定一致性人工判断。"),
            .init(name: "line_layout", passed: !fixture.preserveLineLayout || proposal.map { layout($0) == layout(fixture.selection) } == true,
                  explanation: "需要保留诗行时，逐行核对数量、空行位置和行首空白。"),
            .init(name: "verifiable_citations", passed: evidenceCount > 0 && evidenceCount == verifiedEvidence,
                  explanation: "每条返回引文须被现用服务在实际提供的原文中核验；无引文不算通过本项。")
        ]
    }
}

@MainActor
private final class WritingQualityClient: StoryAICompleting {
    let fixture: WritingQualityFixture
    let downstream: (any StoryAICompleting)?
    var overrideOutput: String?
    var input = ""
    var output = ""
    var system = ""
    var taskName = ""

    init(fixture: WritingQualityFixture, downstream: (any StoryAICompleting)? = nil) {
        self.fixture = fixture; self.downstream = downstream
    }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        try await perform(task: task, input: input, store: store, revising: revising, context: nil, requestID: nil)
    }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?, context: WorkshopContextPacket?, requestID: UUID?) async throws -> StoryAICompletion {
        self.input = input; taskName = task.title
        let prompt = try PromptAssembler.prepare(task: task, input: input, store: store, revising: revising, context: context)
        system = prompt.messages.filter { $0.role == "system" }.map(\.content).joined(separator: "\n")
        if let downstream {
            let completion = try await downstream.perform(task: task, input: input, store: store,
                revising: revising, context: context, requestID: requestID)
            output = completion.content
            return completion
        }
        if let overrideOutput { output = overrideOutput }
        else {
            var sourceID = "selection"
            if task == .creativeWriting,
               let object = try JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any],
               let excerpts = object["excerpts"] as? [[String: Any]], let id = excerpts.first?["id"] as? String {
                sourceID = id
            }
            let data = try JSONSerialization.data(withJSONObject: [
                "reply": fixture.cannedReply,
                "proposal": fixture.cannedProposal.map { $0 as Any } ?? NSNull(),
                "evidence": [["sourceID": sourceID, "quote": fixture.evidenceQuote, "note": "任务给定的原文依据"]]
            ])
            output = String(decoding: data, as: UTF8.self)
        }
        return StoryAICompletion(content: output, usage: .zero, task: task, usageReported: false)
    }
}

@MainActor
@Suite(.serialized)
struct WritingQualityEvaluationTests {
    nonisolated static let liveEnabled = ProcessInfo.processInfo.environment["STORYMENTOR_LIVE_WRITING_EVAL"] == "1"
    private static let reportsRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("StoryMentorWritingQuality", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)

    @Test func offlineSixFormHarnessProducesRulesAndBlindedArtifacts() async throws {
        let fixtures = try fixtures()
        #expect(Set(fixtures.map(\.form)) == Set(WritingForm.allCases))
        var results: [WritingQualityResult] = []
        for fixture in fixtures {
            results.append(await evaluate(fixture, client: WritingQualityClient(fixture: fixture), model: "offline-fixture", live: false))
        }
        try writeReports(results, fixtures: fixtures, name: "offline")
        for result in results {
            #expect(result.errorType == nil, "\(result.fixtureID): \(result.errorType ?? "")")
            let allRulesPassed = result.rules.allSatisfy { $0.passed }
            #expect(allRulesPassed, "\(result.fixtureID): \(result.rules.filter { !$0.passed }.map(\.name))")
            #expect(result.systemInstruction.contains(MindfulWritingPolicy.instruction))
        }
    }

    @Test func fabricatedEvidenceAndOutsideScopeTextFailRules() async throws {
        let fixture = try #require(try fixtures().first { $0.form == .novel })
        let client = WritingQualityClient(fixture: fixture)
        let data = try JSONSerialization.data(withJSONObject: [
            "reply": "依据原句修改。", "proposal": "【范围外前文：今晚停电。】林舟拿起红钥匙。",
            "evidence": [["sourceID": "selection", "quote": "原文根本没有这句话", "note": "伪造依据"]]
        ])
        client.overrideOutput = String(decoding: data, as: UTF8.self)
        let result = await evaluate(fixture, client: client, model: "adversarial-fixture", live: false)
        #expect(result.rules.first { $0.name == "verifiable_citations" }?.passed == false)
        #expect(result.rules.first { $0.name == "no_outside_text" }?.passed == false)
        #expect(result.rules.first { $0.name == "required_literal_facts" }?.passed == false)
        #expect(result.rules.first { $0.name == "forbidden_literal_changes" }?.passed == false)
    }

    #if DEBUG
    @Test(.enabled(if: liveEnabled)) func explicitlyEnabledLiveModelEvaluation() async throws {
        let environment = ProcessInfo.processInfo.environment
        let key = try #require(KeychainService.debugFallbackAPIKey(), "Live evaluation needs DEEPSEEK_API_KEY or the existing Debug key file; no key is printed.")
        let base = environment["STORYMENTOR_EVAL_BASE_URL"] ?? UserDefaults.standard.string(forKey: "ai.deepseek.baseURL") ?? "https://api.deepseek.com"
        let model = environment["STORYMENTOR_EVAL_MODEL"] ?? UserDefaults.standard.string(forKey: "ai.deepseek.model") ?? "deepseek-v4-pro"
        let url = try #require(URL(string: base))
        let configuration = AIConfiguration(apiKey: key, baseURL: url, model: model, thinkingEnabled: false, provider: .deepSeek)
        #expect(configuration.hasAllowedRemoteURL)
        guard configuration.hasAllowedRemoteURL else { return }
        let fixtures = try fixtures()
        var results: [WritingQualityResult] = []
        for fixture in fixtures {
            let client = WritingQualityClient(fixture: fixture, downstream: DeepSeekClient(configuration: configuration))
            results.append(await evaluate(fixture, client: client, model: model, live: true))
            // Publish completed cases incrementally, so an interrupted run can
            // still be inspected without inventing results for unfinished ones.
            try writeReports(results, fixtures: fixtures, name: "live")
        }
        for result in results {
            #expect(result.errorType == nil, "Live case \(result.fixtureID) failed; inspect the evaluation report.")
            let allRulesPassed = result.rules.allSatisfy { $0.passed }
            #expect(allRulesPassed, "Live case \(result.fixtureID) failed one or more explicit rules; literary quality still requires blind review.")
        }
    }
    #endif

    private func fixtures() throws -> [WritingQualityFixture] {
        struct File: Decodable { let schemaVersion: Int; let cases: [WritingQualityFixture] }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let path = ProcessInfo.processInfo.environment["STORYMENTOR_WRITING_EVAL_FIXTURES"]
            .map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("StoryMentorTests/Fixtures/writing_quality_cases_v1.json")
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: path))
        guard file.schemaVersion == 1 else { throw WorkbenchError.message("Unsupported evaluation fixture version.") }
        return file.cases
    }

    private func evaluate(_ fixture: WritingQualityFixture, client: WritingQualityClient,
                          model: String, live: Bool) async -> WritingQualityResult {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("writing-eval-" + UUID().uuidString)
        let store = LockedBundleStore(root: root)
        defer { if !live { try? FileManager.default.removeItem(at: root) } }
        let started = Date()
        var proposal: String?
        var reply = ""
        var evidenceCount = 0
        var errorType: String?
        do {
            let selection = (fixture.source as NSString).range(of: fixture.selection, options: .literal)
            guard selection.location != NSNotFound else { throw WorkbenchError.message("Fixture selection is missing.") }
            if fixture.form == .screenplay {
                let source = CreativeDocumentSnapshot(documentID: UUID(), title: fixture.id, text: fixture.source)
                let intent = CreativeIntent(projectID: UUID(), instruction: fixture.instruction,
                    scope: [.init(documentID: source.documentID, range: CreativeTextRange(selection))])
                let result = try await CreativeWritingService.respond(intent: intent, sources: [source],
                    conversation: [.init(role: "user", content: fixture.instruction)], currentProposal: nil,
                    store: store, client: client, requestID: UUID())
                proposal = result.replacement; reply = result.reply; evidenceCount = result.evidence.count
            } else {
                let request = try LibraryAIService.prepare(action: fixture.action, sheetID: UUID(), title: fixture.id,
                    text: fixture.source, range: CreativeTextRange(selection), instruction: fixture.instruction, form: fixture.form)
                let result = try await LibraryAIService.respond(request: request, store: store, client: client, requestID: UUID())
                proposal = result.proposal; reply = result.reply; evidenceCount = result.evidence?.count ?? 0
            }
        } catch {
            // Diagnostics never serialize configurations, credentials or
            // arbitrary provider error bodies into evaluation artifacts.
            errorType = String(describing: type(of: error))
        }
        let rules = WritingQualityScoring.rules(fixture: fixture, proposal: proposal, reply: reply,
            raw: client.output, verifiedEvidence: evidenceCount, validContract: errorType == nil)
        return WritingQualityResult(fixtureID: fixture.id, blindID: UUID().uuidString,
            form: fixture.form, model: model, liveModel: live, task: client.taskName,
            actualInput: client.input, actualOutput: client.output, systemInstruction: client.system,
            candidate: proposal, reply: reply, elapsedSeconds: Date().timeIntervalSince(started),
            rules: rules, ruleScore: rules.filter(\.passed).count, ruleTotal: rules.count, errorType: errorType, humanCriteria: fixture.humanCriteria)
    }

    private func writeReports(_ results: [WritingQualityResult], fixtures: [WritingQualityFixture], name: String) throws {
        struct Report: Encodable {
            var schemaVersion = 1
            let generatedAt: Date
            let mode: String
            let interpretation: String
            let cases: [WritingQualityResult]
        }
        struct BlindItem: Encodable {
            let id: String
            let form: WritingForm
            let source: String
            let instruction: String
            let candidate: String?
            let reply: String
            let criteria: [String]
            let ratings: [String: Int?]
            let reviewerNotes: String
        }
        // Test hosts remain sandboxed even when xcodebuild itself is not. The
        // outer script copies these artifacts into the caller's output folder.
        let root = Self.reportsRoot
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        let report = Report(generatedAt: .now, mode: name,
            interpretation: name == "offline" ? "离线固定答案只验证评测管线；没有评价真实模型文学效果。" : "规则分数只评价明确约束；文学效果须完成独立盲评。",
            cases: results)
        try encoder.encode(report).write(to: root.appendingPathComponent(name + "-results.json"), options: .atomic)
        let blind = results.shuffled().compactMap { result -> BlindItem? in
            guard let fixture = fixtures.first(where: { $0.id == result.fixtureID }) else { return nil }
            return BlindItem(id: result.blindID, form: result.form, source: fixture.source,
                instruction: fixture.instruction, candidate: result.candidate, reply: result.reply,
                criteria: fixture.humanCriteria, ratings: Dictionary(uniqueKeysWithValues: fixture.humanCriteria.map { ($0, Optional<Int>.none) }), reviewerNotes: "")
        }
        try encoder.encode(blind).write(to: root.appendingPathComponent(name + "-blind-review.json"), options: .atomic)
        print("WRITING_EVAL_REPORT \(root.appendingPathComponent(name + "-results.json").path)")
    }
}
