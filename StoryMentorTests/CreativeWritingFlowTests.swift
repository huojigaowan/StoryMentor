import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct CreativeWritingFlowTests {
    @Test func beginningPreservesBlankTextAndCannotReplaceAnExistingScreenplay() throws {
        let blank = " \n\n"
        let range = try CreativeScopeCapture.range(in: blank,
            selection: NSRange(location: NSNotFound, length: 0), scope: .beginning)
        #expect(range == NSRange(location: blank.utf16.count, length: 0))
        #expect(throws: WorkbenchError.self) {
            try CreativeScopeCapture.range(in: "已经写下的戏。",
                selection: NSRange(location: 0, length: 0), scope: .beginning)
        }
        #expect(throws: WorkbenchError.self) {
            try CreativeScopeCapture.range(in: blank,
                selection: NSRange(location: 0, length: 0), scope: .continuation)
        }
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "既有正文。")
        let intent = CreativeIntent(projectID: UUID(), instruction: "试写开场",
            scope: [.init(documentID: source.documentID, range: .init(location: 0, length: source.text.utf16.count))],
            writingGoal: .init(kind: .beginning))
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.replacementChangeSet(intent: intent, sources: [source],
                documentID: source.documentID, range: intent.scope[0].range, replacement: "不能覆盖。")
        }
    }

    @Test func beginningNeedsASeedAndItsStoppingGoalSurvivesClosing() throws {
        let fixture = CreativeWritingFlowFixture(text: "")
        defer { fixture.cleanup() }
        let session = fixture.session()
        try fixture.capture(session, scope: .beginning)
        #expect(!session.canSendDraft)
        session.send(settings: fixture.settings())
        #expect(session.branch == nil)
        #expect(!session.isSending)
        session.instructionDraft = "她在葬礼上接到自己的电话。"
        session.stopAtDraft = "写到她接起电话，听见自己的声音"
        #expect(session.canSendDraft)
        // Stop in the same main-actor turn, before any provider call can begin.
        session.send(settings: fixture.settings())
        session.stop()
        let saved = try #require(session.branch)
        #expect(saved.intent.writingGoal == CreativeWritingGoal(kind: .beginning, stopAt: session.stopAtDraft))
        let reopened = fixture.session()
        try reopened.restore(currentDocuments: [fixture.source])
        #expect(reopened.writingGoal == saved.intent.writingGoal)
        #expect(reopened.stopAtDraft == session.stopAtDraft)
        #expect(reopened.instructionDraft == session.instructionDraft)
        #expect(reopened.scopeTitle == "从想法起戏")
        #expect(!reopened.isSending)
    }

    @Test func continuationUsesTheDocumentEndAndCanStartWithoutAnotherPrompt() throws {
        let fixture = CreativeWritingFlowFixture(text: "INT. ROOM - NIGHT\n\n她收好 cafe\u{0301} 字条 👩🏽‍⚕️。")
        defer { fixture.cleanup() }
        let session = fixture.session()
        try fixture.capture(session, scope: .continuation)
        #expect(session.originalText.isEmpty)
        #expect(session.capturedRange == CreativeTextRange(location: fixture.source.text.utf16.count, length: 0))
        #expect(session.canSendDraft)
        #expect(session.branch == nil)
        #expect(!session.isSending)
        session.send(settings: fixture.settings())
        session.stop()
        let saved = try #require(session.branch)
        #expect(saved.intent.instruction == "承接已采用的正文，先写一个动作及回应。")
        #expect(saved.intent.writingGoal?.kind == .continuation)
        #expect(saved.intent.writingGoal?.stopAt == nil)
        #expect(saved.sourceDocuments[0].text.utf16.elementsEqual(fixture.source.text.utf16))
    }

    @Test func adoptingAndUndoingAContinuationPreserveAllEarlierUTF16Text() throws {
        let fixture = CreativeWritingFlowFixture(text: "INT. ROOM - NIGHT\n\n她留下 cafe\u{0301} 字条 👩🏽‍⚕️。")
        defer { fixture.cleanup() }
        let saved = try fixture.readyBranch(kind: .continuation, replacement: "@林乔\n我知道了。😀")
        let operation = try #require(saved.activeRevision?.changeSet.operations.first)
        #expect(operation.kind == .insert)
        #expect(operation.range == CreativeTextRange(location: fixture.source.text.utf16.count, length: 0))
        #expect(operation.replacement == "\n\n林乔\n我知道了。😀")
        let session = fixture.session()
        try session.restore(currentDocuments: [fixture.source])
        #expect(session.contextRecord?.requestIntent != nil)
        #expect(!session.referenceReviewRequired)
        var current = [fixture.source]
        var writes = 0
        let apply: (CreativePreparedChange) throws -> Void = { prepared in
            writes += 1
            current[0] = CreativeDocumentSnapshot(documentID: fixture.source.documentID,
                text: try #require(prepared.resultTexts[fixture.source.documentID]))
        }
        session.adopt(currentDocuments: { current }, apply: apply)
        #expect(session.isApplied)
        #expect(writes == 1)
        #expect(current[0].text.utf16.prefix(fixture.source.text.utf16.count).elementsEqual(fixture.source.text.utf16))
        #expect(current[0].text == fixture.source.text + operation.replacement)
        session.undo(currentDocuments: { current }, apply: apply)
        #expect(session.isReverted)
        #expect(writes == 2)
        #expect(current[0].text.utf16.elementsEqual(fixture.source.text.utf16))
    }

    @Test func aNewContinuationReadsTheJustAdoptedBeginningAndKeepsItsHistory() throws {
        let fixture = CreativeWritingFlowFixture(text: "")
        defer { fixture.cleanup() }
        let old = try fixture.readyBranch(kind: .beginning, replacement: "INT. ROOM - NIGHT\n\n她按下接听。")
        let session = fixture.session()
        try session.restore(currentDocuments: [fixture.source])
        #expect(session.contextRecord?.requestIntent != nil)
        #expect(!session.referenceReviewRequired)
        var current = [fixture.source]
        session.adopt(currentDocuments: { current }, apply: { prepared in
            current[0] = CreativeDocumentSnapshot(documentID: fixture.source.documentID,
                text: try #require(prepared.resultTexts[fixture.source.documentID]))
        })
        #expect(session.isApplied)
        let nextRange = try CreativeScopeCapture.range(in: current[0].text,
            selection: NSRange(location: 0, length: 0), scope: .continuation)
        try session.capture(sources: current, range: nextRange, scope: .continuation, title: "下一笔")
        #expect(session.branch == nil)
        #expect(session.sourceDocuments == current)
        #expect(session.capturedRange?.location == current[0].text.utf16.count)
        #expect(session.writingGoal?.kind == .continuation)
        #expect(session.history.first(where: { $0.id == old.id })?.status == .applied)
        #expect(session.canSendDraft)
    }

    @Test func aStoppedBeginningRejectsALateInsertionAndAnOversizedGoalNeverStarts() throws {
        let fixture = CreativeWritingFlowFixture(text: "")
        defer { fixture.cleanup() }
        let session = fixture.session()
        try fixture.capture(session, scope: .beginning)
        session.instructionDraft = "雨夜，一个人等最后一班车。"
        session.stopAtDraft = String(repeating: "😀", count: 1_001)
        session.send(settings: fixture.settings())
        #expect(session.branch == nil)
        #expect(!session.isSending)
        session.stopAtDraft = ""
        session.send(settings: fixture.settings())
        let generating = try #require(session.branch)
        let token = try #require(generating.requestID)
        session.stop()
        let stopped = try #require(session.branch)
        let scope = try #require(stopped.intent.scope.first)
        let changes = try CreativeRevisionPolicy.replacementChangeSet(intent: stopped.intent,
            sources: stopped.sourceDocuments, documentID: scope.documentID, range: scope.range, replacement: "迟到的正文。")
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.appendCandidate(stopped, changeSet: changes, reply: "晚到回复",
                source: .ai, requestID: token)
        }
        #expect(session.branch?.revisions.isEmpty == true)
        #expect(session.sourceDocuments[0].text.isEmpty)
    }

    @Test func beginningWithBaguaRitualRecordCarriesContextAndDefaultsInstruction() throws {
        let fixture = CreativeWritingFlowFixture(text: "")
        defer { fixture.cleanup() }

        // 构造一个完整的八卦推演全流程记录
        let asked = "顾家少爷寻找失落的祖传秘宝"
        let cast = BaguaDivination.cast(seed: asked)
        let oracle = BaguaOracleReading(
            image: "火地晋，日出于地",
            yongShenTrigramRaw: "震",
            yongShen: "用神（世爻·父母巳火）：代表图谱与信物",
            jiShen: "忌神（子孙子水）：贪玩与退缩的诱惑",
            yuanShen: "原神（兄弟卯木）：同生共死的同伴之力",
            mainBrain: "一人一事：顾承安为昭雪父冤，在顾府密室追寻天工图谱",
            yangCore: "顾承安明面上顺从家族安排，步步为营",
            yinCore: "暗中破译密信，潜藏杀机",
            coreTension: "主脑之生克：明顺暗逆，祖宅重重禁制与父仇真相的交锋",
            shiWei: "始进之位，宜动不宜静",
            verdict: "大吉，利见大人"
        )
        let persona = BaguaPersona(
            trigramRaw: "震",
            relation: "男主角，顾府长子",
            name: "顾承安",
            role: "生",
            desire: "找出当年灭门与诬陷的真相",
            cost: "背负不孝之名，放弃锦绣前程",
            tieToMain: "一人一事主脑的核心承担者"
        )
        let fold = BaguaArcFold(
            index: 1,
            trigramRaw: "震",
            title: "震宫脱套奇发",
            guanMu: "父亲灵位前暗藏机关",
            action: "顾承安于更深露重之时踏入祠堂，触动机关",
            reversal: "秘匣竟是空的，留下一张带血的戏票"
        )
        let staging = BaguaStagingScene(
            foldIndex: 1,
            episodeRange: "第1集",
            title: "祠堂惊变",
            hook: "顾府祠堂夜半鬼火，香炉暗转",
            cliffhanger: "巡夜家丁脚步逼近，秘门即将合拢"
        )

        var record = BaguaRitualRecord(invocation: asked, seed: asked)
        record.cast = cast
        record.oracle = oracle
        record.personas = [persona]
        record.folds = [fold]
        record.stagings = [staging]

        BaguaRitualStore.write(record, store: fixture.store)

        let session = fixture.session()
        try fixture.capture(session, scope: .beginning)

        // 空白正文，虽然未输入字，但因已有八卦成果，canSendDraft 仍为 true
        #expect(session.canSendDraft)

        session.send(settings: fixture.settings())
        session.stop()

        let saved = try #require(session.branch)
        #expect(saved.intent.baguaRitual != nil)
        #expect(saved.intent.instruction.contains("顾承安"))
        #expect(saved.intent.instruction.contains("祠堂惊变") || saved.intent.instruction.contains("一人一事"))

        // 测试上下文构建器把八卦注入 packet input
        let packet = try CreativeWritingContextBuilder.make(
            intent: saved.intent,
            sources: session.sourceDocuments,
            conversation: [],
            currentProposal: nil
        )
        #expect(packet.input.contains("顾承安"))
        #expect(packet.input.contains("祠堂惊变"))
        #expect(packet.input.contains("baguaRitual"))
    }


    @Test func episodeProgressionWithBaguaEpisodesCarriesSeparateOutlinesAndAvoidsDuplication() throws {
        let fixture = CreativeWritingFlowFixture(text: "")
        defer { fixture.cleanup() }

        let ep1 = BaguaZhouTianEpisode(
            episode: 1, foldIndex: 1, trigramRaw: "震",
            title: "惊雷入局",
            situation: "天平系统发布会主舞台敲响铜钟，红光大作",
            conflict: "主角与守卫争夺密匙，强行拉断电闸",
            cliffhanger: "密匙折断，主舞台被彻底封锁，暗号闪烁"
        )
        let ep2 = BaguaZhouTianEpisode(
            episode: 2, foldIndex: 2, trigramRaw: "巽",
            title: "密档暗流",
            situation: "主角带着断裂密匙逃入旧城哑巷",
            conflict: "沈律率队追捕，主角在哑婆当铺寻找拼合印章",
            cliffhanger: "当铺起火，哑婆吞下印章，门外巡警破门"
        )

        var record = BaguaRitualRecord(invocation: "天平系统之困", seed: "天平系统之困")
        record.oracle = BaguaOracleReading(
            image: "泽雷随", yongShenTrigramRaw: "震", yongShen: "震雷",
            jiShen: "乾天", yuanShen: "坎水", mainBrain: "陆淮以假账换真命",
            yangCore: "阳显", yinCore: "阴隐", coreTension: "生死博弈",
            shiWei: "初爻", verdict: "大吉"
        )
        record.episodeOutlines = [ep1, ep2]
        BaguaRitualStore.write(record, store: fixture.store)

        let session = fixture.session()
        session.episodeOrdinal = 2
        try fixture.capture(session, scope: .beginning)

        #expect(session.canSendDraft)
        session.send(settings: fixture.settings())
        session.stop()

        let saved = try #require(session.branch)
        #expect(saved.intent.episodeOrdinal == 2)
        #expect(saved.intent.instruction.contains("第2集《密档暗流》"))
        #expect(saved.intent.instruction.contains("严禁重复前集内容"))
        #expect(saved.intent.instruction.contains("旧城哑巷"))

        let packet = try CreativeWritingContextBuilder.make(
            intent: saved.intent,
            sources: session.sourceDocuments,
            conversation: [],
            currentProposal: nil
        )
        #expect(packet.input.contains("密档暗流"))
        #expect(packet.input.contains("currentEpisodeOutline"))
    }

    @Test func legacyIntentEncodingKeepsTheOriginalCanonicalHash() throws {
        // A v1 intent written before writingGoal/storyNotes existed. Optional
        // additions must be omitted on re-encode, not changed into null or [].
        let legacy = #"{"decisions":[],"id":"00000000-0000-0000-0000-000000000001","instruction":"修改原句","mode":"refine","preservations":[],"projectID":"00000000-0000-0000-0000-000000000002","protectedSpans":[],"scope":[{"documentID":"00000000-0000-0000-0000-000000000003","range":{"length":2,"location":0}}]}"#
        let intent = try JSONDecoder().decode(CreativeIntent.self, from: Data(legacy.utf8))
        #expect(intent.writingGoal == nil)
        #expect(intent.storyNotes == nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let restored = String(decoding: try encoder.encode(intent), as: UTF8.self)
        #expect(LockedBundleStore.hash(restored) == LockedBundleStore.hash(legacy))
    }
}

@MainActor
private struct CreativeWritingFlowFixture {
    let projectID = UUID()
    let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let source: CreativeDocumentSnapshot

    init(text: String) {
        source = CreativeDocumentSnapshot(documentID: UUID(), title: "新戏", text: text)
    }

    func session() -> CreativeRevisionSession {
        CreativeRevisionSession(projectID: projectID, documentID: source.documentID, store: store)
    }

    func settings() -> AISettingsStore {
        AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: URL(string: "https://example.invalid")!, model: "test", thinkingEnabled: false))
    }

    func capture(_ session: CreativeRevisionSession, scope: CreativeCaptureScope) throws {
        let range = try CreativeScopeCapture.range(in: source.text,
            selection: NSRange(location: 0, length: 0), scope: scope)
        try session.capture(sources: [source], range: range, scope: scope, title: source.title)
    }

    func readyBranch(kind: CreativeWritingGoal.Kind, replacement: String) throws -> CreativeRevisionBranch {
        let range = CreativeTextRange(try CreativeWritingScopePolicy.range(for: kind, in: source.text))
        let protected = source.text.isEmpty ? [] : [try CreativeRevisionPolicy.protectedSpan(
            document: source, range: .init(location: 0, length: source.text.utf16.count))]
        let intent = CreativeIntent(projectID: projectID, instruction: "接起那通电话",
            scope: [.init(documentID: source.documentID, range: range)], protectedSpans: protected,
            writingGoal: .init(kind: kind))
        var branch = CreativeRevisionBranch(projectID: projectID, documentID: source.documentID,
            sourceDocuments: [source], intent: intent)
        branch = try CreativeRevisionStore.save(branch, store: store, expectedRevision: nil)
        let generating = try CreativeRevisionPolicy.beginGeneration(branch, requestText: intent.instruction)
        branch = try CreativeRevisionStore.save(generating, store: store, expectedRevision: branch.revision)
        let normalized = try CreativeCandidateNormalizer.replacement(replacement, range: range,
            source: source, writingGoal: intent.writingGoal)
        let changes = try CreativeRevisionPolicy.replacementChangeSet(intent: intent, sources: [source],
            documentID: source.documentID, range: range, replacement: normalized)
        let requestID = try #require(branch.requestID)
        let ready = try CreativeRevisionPolicy.appendCandidate(branch, changeSet: changes, reply: "这一场的候选。",
            source: .ai, requestID: requestID)
        let saved = try CreativeRevisionStore.save(ready, store: store, expectedRevision: branch.revision)
        // A current generated candidate carries the reference receipt written
        // by the real request flow. A branch without it is intentionally treated
        // as a legacy candidate and requires an author's explicit review.
        let message = try #require(saved.messages.last { $0.role == .assistant })
        let record = CreativeSessionContextRecord(projectID: projectID, documentID: source.documentID,
            branchID: saved.id, candidateRevisionID: saved.activeRevisionID, requestID: requestID,
            createdAt: .now, contextFingerprint: "writing-flow-fixture", evidence: [],
            coverage: .init(totalDocuments: 1, readDocuments: 1, completeDocuments: 1, omittedDocuments: 0),
            requestIntent: intent, inheritedReadDocumentIDs: [source.documentID], kind: .candidate,
            assistantMessageID: message.id, reply: message.text)
        try CreativeSessionContextStore.save(record, store: store)
        return saved
    }

    func cleanup() {
        _ = CreativeSessionRecoveryCache.take(projectID: projectID, documentID: source.documentID)
        try? FileManager.default.removeItem(at: store.root)
    }
}
