import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct CreativeRevisionSessionTests {
    @Test func continuingProposalKeepsEpisode49ButDoesNotAddUnreadEpisodes() throws {
        let fixture = CreativeSessionFixture()
        defer { fixture.cleanup() }
        let branch = try fixture.readyBranch()
        let ids = CreativeRevisionSession.readDocumentIDs([fixture.source.documentID], continuing: branch)
        #expect(ids.contains(fixture.episode49.documentID))
        #expect(!ids.contains(fixture.unread.documentID))
    }

    @Test func decisionReadFailureKeepsTheUnsentWritingDraftAndItsCapture() throws {
        let fixture = CreativeSessionFixture()
        defer { fixture.cleanup() }
        let decision = CreativeAuthorDecision(projectID: fixture.projectID,
            scope: .document(fixture.source.documentID), text: "她此时不知道来电者身份。")
        _ = try CreativeAuthorDecisionStore.save(decision, projectID: fixture.projectID, store: fixture.store)
        let session = fixture.session()
        let insertion = NSRange(location: fixture.source.text.utf16.count, length: 0)
        try session.capture(sources: fixture.sources, range: insertion, scope: .continuation, title: "待写下一场")
        session.instructionDraft = "她接到一通来自未来的电话。"
        session.preservationDraft = "保持雨夜。"
        session.stopAtDraft = "写到她主动挂断电话"
        session.mode = .restructure
        // A damaged decision file must not turn a failed scope switch into a
        // successful clearing of the author's unsent idea and stopping goal.
        try fixture.store.write("{}", to: CreativeAuthorDecisionStore.path)
        #expect(throws: (any Error).self) {
            try session.capture(sources: fixture.sources,
                range: NSRange(location: 0, length: fixture.source.text.utf16.count), scope: .document, title: "另一入口")
        }
        #expect(session.branch == nil)
        #expect(session.capturedRange == CreativeTextRange(insertion))
        #expect(session.scopeTitle == "接着写")
        #expect(session.documentTitle == "待写下一场")
        #expect(session.sourceDocuments == fixture.sources)
        #expect(session.writingGoal?.kind == .continuation)
        #expect(session.instructionDraft == "她接到一通来自未来的电话。")
        #expect(session.preservationDraft == "保持雨夜。")
        #expect(session.stopAtDraft == "写到她主动挂断电话")
        #expect(session.mode == .restructure)
        #expect(session.decisions == [decision])
    }

    @Test func switchingEpisodesRetainsUnsentWritingAndFollowupWithoutSending() throws {
        let fixture = CreativeSessionFixture()
        defer { fixture.cleanup() }
        let writing = fixture.session()
        try writing.capture(sources: fixture.sources,
            range: NSRange(location: fixture.source.text.utf16.count, length: 0), scope: .continuation, title: "下一场")
        writing.instructionDraft = "她听见电话里传来自己的声音。"
        writing.preservationDraft = "不要解释声音的来源。"
        writing.stopAtDraft = "写到她决定追查号码"
        writing.decisionDraft = "她还没有决定是否报警。"
        #expect(writing.hasUnsentInput)
        #expect(writing.suspend())
        let restoredWriting = try #require(CreativeSessionRecoveryCache.take(
            projectID: fixture.projectID, documentID: fixture.source.documentID))
        #expect(restoredWriting === writing)
        try restoredWriting.resume(currentDocuments: fixture.sources)
        #expect(restoredWriting.instructionDraft == "她听见电话里传来自己的声音。")
        #expect(restoredWriting.preservationDraft == "不要解释声音的来源。")
        #expect(restoredWriting.stopAtDraft == "写到她决定追查号码")
        #expect(restoredWriting.decisionDraft == "她还没有决定是否报警。")
        #expect(restoredWriting.branch == nil)
        #expect(restoredWriting.history.isEmpty)
        #expect(!restoredWriting.isSending)

        let ready = try fixture.readyBranch()
        let continuing = fixture.session()
        try continuing.restore(currentDocuments: fixture.sources)
        #expect(!continuing.hasUnsentInput) // A saved intent is not unsent input.
        continuing.followupDraft = "保留动作，把最后一句收得更轻。"
        continuing.decisionDraft = "先记下这个人物选择，尚未保存。"
        #expect(continuing.suspend())
        let restoredFollowup = try #require(CreativeSessionRecoveryCache.take(
            projectID: fixture.projectID, documentID: fixture.source.documentID))
        #expect(restoredFollowup === continuing)
        try restoredFollowup.resume(currentDocuments: fixture.sources)
        #expect(restoredFollowup.followupDraft == "保留动作，把最后一句收得更轻。")
        #expect(restoredFollowup.decisionDraft == "先记下这个人物选择，尚未保存。")
        #expect(restoredFollowup.branch?.activeRevisionID == ready.activeRevisionID)
        #expect(restoredFollowup.branch?.messages.count == ready.messages.count)
        #expect(restoredFollowup.branch?.requestID == nil)
        #expect(!restoredFollowup.isSending)
        restoredFollowup.followupDraft = ""
        #expect(restoredFollowup.hasUnsentInput)
        restoredFollowup.decisionDraft = ""
        #expect(!restoredFollowup.hasUnsentInput)
    }

    @Test func selectingOlderCandidateDoesNotResurrectAnAlreadyCommittedManualDraft() throws {
        let fixture = CreativeSessionFixture()
        defer { fixture.cleanup() }
        let first = try fixture.readyBranch()
        let firstID = try #require(first.activeRevisionID)
        let session = fixture.session()
        try session.restore(currentDocuments: fixture.sources)
        session.updateCandidate("作者手改。")
        try session.flushCandidateEdits()
        #expect(session.branch?.revisions.count == 2)
        session.selectCandidate(firstID)
        session.suspend()
        let reopened = fixture.session()
        try reopened.restore(currentDocuments: fixture.sources)
        #expect(reopened.candidateDraft == "第一份试写。")
        #expect(reopened.branch?.activeRevisionID == firstID)
        #expect(!reopened.hasManualEdits)
    }

    @Test func trialElementChoicesSurviveARelaunchAndStayWithTheirOwnText() throws {
        let fixture = CreativeSessionFixture()
        defer { fixture.cleanup() }
        _ = try fixture.readyBranch(replacement: "林乔\n我不走。")
        let session = fixture.session()
        try session.restore(currentDocuments: fixture.sources)
        let choices = [ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character),
                       ProposalElementChoice(offset: 3, elementStyleID: ScreenplayElementStyleID.dialogue)]
        // Choosing elements alone is saved, without inventing a text revision.
        session.updateCandidate(session.candidateDraft, elements: choices)
        try session.flushCandidateEdits()
        #expect(session.branch?.revisions.count == 1)
        #expect(!session.hasManualEdits)
        let relaunched = fixture.session()
        try relaunched.restore(currentDocuments: fixture.sources)
        #expect(relaunched.elementChoices(for: "林乔\n我不走。") == choices)
        #expect(relaunched.elementChoices(for: "林乔\n我走。") == nil)
        #expect(relaunched.errorMessage.isEmpty)
    }

    @Test func eachCandidateVersionKeepsItsOwnElementChoices() throws {
        let fixture = CreativeSessionFixture()
        defer { fixture.cleanup() }
        let first = try fixture.readyBranch(replacement: "林乔\n我不走。")
        let firstID = try #require(first.activeRevisionID)
        let session = fixture.session()
        try session.restore(currentDocuments: fixture.sources)
        let cue = [ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character),
                   ProposalElementChoice(offset: 3, elementStyleID: ScreenplayElementStyleID.dialogue)]
        session.updateCandidate("林乔\n我不走。", elements: cue)
        try session.flushCandidateEdits()
        // A second version, with a different element on its first line.
        let action = [ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.action)]
        session.updateCandidate("她把钥匙放下。", elements: action)
        // A half-typed state in between is never kept.
        session.updateCandidate("她把钥", elements: action)
        session.updateCandidate("她把钥匙放下。")
        try session.flushCandidateEdits()
        #expect(session.branch?.revisions.count == 2)
        #expect(session.elementChoices(for: "她把钥") == nil)
        session.selectCandidate(firstID)
        #expect(session.candidateDraft == "林乔\n我不走。")
        #expect(session.elementChoices(for: session.candidateDraft) == cue)
        let relaunched = fixture.session()
        try relaunched.restore(currentDocuments: fixture.sources)
        #expect(relaunched.elementChoices(for: "林乔\n我不走。") == cue)
        #expect(relaunched.elementChoices(for: "她把钥匙放下。") == action)
    }

    @Test func handEditedElementChoicesFollowTheNormalizedCandidate() throws {
        let fixture = CreativeSessionFixture()
        defer { fixture.cleanup() }
        _ = try fixture.readyBranch(replacement: "她等待。")
        let session = fixture.session()
        try session.restore(currentDocuments: fixture.sources)
        // The editor drops the forced cue marker when the candidate is saved.
        session.updateCandidate("@林乔\n我不走。", elements: [
            ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character),
            ProposalElementChoice(offset: 4, elementStyleID: ScreenplayElementStyleID.dialogue)])
        try session.flushCandidateEdits()
        #expect(session.candidateDraft == "林乔\n我不走。")
        #expect(session.branch?.activeRevision?.source == .author)
        let expected = [ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character),
                        ProposalElementChoice(offset: 3, elementStyleID: ScreenplayElementStyleID.dialogue)]
        #expect(session.elementChoices(for: session.candidateDraft) == expected)
        let relaunched = fixture.session()
        try relaunched.restore(currentDocuments: fixture.sources)
        #expect(relaunched.elementChoices(for: "林乔\n我不走。") == expected)
    }

    @Test func aFailedElementSaveIsReportedAndKeepsTheChoicesForThisLaunch() throws {
        let fixture = CreativeSessionFixture()
        defer { fixture.cleanup() }
        let branch = try fixture.readyBranch(replacement: "林乔\n我不走。")
        let session = fixture.session()
        try session.restore(currentDocuments: fixture.sources)
        let choices = [ProposalElementChoice(offset: 0, elementStyleID: ScreenplayElementStyleID.character)]
        // A directory where the element file belongs makes the write fail.
        let blocked = try fixture.store.url(CreativeCandidateElementStore.path(for: branch))
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        session.updateCandidate(session.candidateDraft, elements: choices)
        #expect(throws: (any Error).self) { try session.flushCandidateEdits() }
        #expect(!session.suspend())
        #expect(!session.errorMessage.isEmpty)
        #expect(CreativeSessionRecoveryCache.take(projectID: fixture.projectID,
            documentID: fixture.source.documentID) === session)
        #expect(session.elementChoices(for: "林乔\n我不走。") == choices)
        try FileManager.default.removeItem(at: blocked)
        try session.flushCandidateEdits()
        let relaunched = fixture.session()
        try relaunched.restore(currentDocuments: fixture.sources)
        #expect(relaunched.elementChoices(for: "林乔\n我不走。") == choices)
    }

    @Test func formattingFailureKeepsLiteralDraftAcrossCloseAndDocumentSwitch() throws {
        let fixture = CreativeSessionFixture(text: "前缀@林乔\n尾声。", selected: "前缀")
        defer { fixture.cleanup() }
        _ = try fixture.readyBranch(replacement: "她说")
        let session = fixture.session()
        try session.restore(currentDocuments: fixture.sources)
        // Removing the line prefix would expose @ outside the selected range;
        // formatting validation must reject adoption without losing the edit.
        session.updateCandidate("")
        #expect(!session.suspend())
        #expect(CreativeSessionRecoveryCache.take(projectID: fixture.projectID,
            documentID: fixture.source.documentID) === session)
        let reopened = fixture.session()
        try reopened.restore(currentDocuments: fixture.sources)
        #expect(reopened.candidateDraft.isEmpty)
        #expect(reopened.hasManualEdits)
        #expect(throws: WorkbenchError.self) { try reopened.flushCandidateEdits() }
        reopened.updateCandidate("后来")
        try reopened.flushCandidateEdits()
        #expect(reopened.branch?.activeRevision?.source == .author)
        #expect(reopened.candidateDraft == "后来")
    }

    @Test func discussionIsBoundToItsCandidateAndOrphanRecordsAreIgnored() throws {
        let fixture = CreativeSessionFixture()
        defer { fixture.cleanup() }
        let first = try fixture.readyBranch()
        let firstID = try #require(first.activeRevisionID)
        var second = try fixture.addCandidate(first, replacement: "第二份试写。", reply: "第二份说明。", time: 2)
        let secondID = try #require(second.activeRevisionID)
        second = try fixture.save(CreativeRevisionPolicy.selectCandidate(second, revisionID: firstID))
        second = try fixture.save(CreativeRevisionPolicy.beginGeneration(second, requestText: "先讨论第一版"))
        let token = try #require(second.requestID)
        second = try fixture.save(CreativeRevisionPolicy.finishDiscussion(second, reply: "关于第一版的讨论。", requestID: token))
        try fixture.context(for: second, kind: .discussion, time: 3,
            readIDs: [fixture.source.documentID, fixture.episode49.documentID])
        let orphan = CreativeSessionContextRecord(projectID: fixture.projectID,
            documentID: fixture.source.documentID, branchID: second.id,
            candidateRevisionID: firstID, requestID: UUID(), createdAt: Date(timeIntervalSince1970: 99),
            contextFingerprint: "uncommitted", evidence: [], coverage: .init(), requestIntent: second.intent,
            inheritedReadDocumentIDs: [fixture.unread.documentID], kind: .discussion,
            assistantMessageID: UUID(), reply: "不应显示的未提交回复")
        try CreativeSessionContextStore.save(orphan, store: fixture.store)
        second = try fixture.save(CreativeRevisionPolicy.selectCandidate(second, revisionID: secondID))
        let session = fixture.session()
        try session.restore(currentDocuments: fixture.sources)
        #expect(session.latestReply == "第二份说明。")
        #expect(session.contextRecord?.candidateRevisionID == secondID)
        #expect(session.discussionRecord == nil)
        let readIDs = try CreativeSessionContextStore.discussionReadDocumentIDs(for: second, store: fixture.store)
        #expect(readIDs.contains(fixture.episode49.documentID))
        #expect(!readIDs.contains(fixture.unread.documentID))
        session.selectCandidate(firstID)
        #expect(session.latestReply == "关于第一版的讨论。")
        session.updateCandidate("第一版手改。")
        try session.flushCandidateEdits()
        #expect(session.discussionRecord == nil)
        #expect(session.contextRecord?.candidateRevisionID == firstID)
    }

    @Test func stoppingCanRetryItsSaveWithoutRevivingTheRequest() throws {
        let fixture = CreativeSessionFixture()
        defer { fixture.cleanup() }
        let session = fixture.session()
        try session.capture(sources: fixture.sources, range: fixture.range.nsRange, scope: .selection, title: "测试")
        session.instructionDraft = "试写这一笔"
        let settings = AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: try #require(URL(string: "https://example.invalid")), model: "test", thinkingEnabled: false))
        // No suspension between send and stop: the main-actor task cannot begin,
        // and the cancellation check precedes any provider preparation.
        session.send(settings: settings)
        let generating = try #require(session.branch)
        #expect(session.isSending)
        let blocked = try fixture.blockFile(for: generating)
        session.stop()
        #expect(!session.isSending)
        #expect(session.needsRequestRecovery)
        #expect(throws: (any Error).self) {
            try session.capture(sources: fixture.sources,
                range: NSRange(location: fixture.source.text.utf16.count, length: 0), scope: .continuation, title: "不能跳过失败保存")
        }
        #expect(session.branch?.id == generating.id)
        #expect(session.needsRequestRecovery)
        try fixture.unblockFile(blocked)
        session.stop()
        #expect(!session.needsRequestRecovery)
        #expect(session.branch?.requestID == nil)
        #expect(session.branch?.status == .interrupted)
        #expect(session.followupDraft == "试写这一笔")
    }

    @Test func failedReceiptSaveCanResumeWithoutReplayingTheFormalWrite() throws {
        let fixture = CreativeSessionFixture()
        defer { fixture.cleanup() }
        _ = try fixture.readyBranch()
        let session = fixture.session()
        try session.restore(currentDocuments: fixture.sources)
        var current = fixture.sources
        var writes = 0
        var blocked: (URL, URL)?
        session.adopt(currentDocuments: { current }, apply: { prepared in
            writes += 1
            let after = try #require(prepared.resultTexts[fixture.source.documentID])
            current[0] = CreativeDocumentSnapshot(documentID: fixture.source.documentID, text: after)
            blocked = try fixture.blockFile(for: prepared.branch)
        })
        #expect(writes == 1)
        #expect(session.needsReceiptRecovery)
        let pendingID = session.branch?.id
        #expect(throws: (any Error).self) {
            try session.capture(sources: current,
                range: NSRange(location: current[0].text.utf16.count, length: 0), scope: .continuation, title: "不能跳过采用回执")
        }
        #expect(session.branch?.id == pendingID)
        #expect(session.needsReceiptRecovery)
        #expect(writes == 1)
        try fixture.unblockFile(try #require(blocked))
        try session.resume(currentDocuments: current)
        #expect(session.branch?.status == .applied)
        #expect(session.branch?.adoptionReceipt?.appliedAt != nil)
        #expect(writes == 1)
    }
}

@MainActor
private struct CreativeSessionFixture {
    let projectID = UUID()
    let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let source: CreativeDocumentSnapshot
    let episode49 = CreativeDocumentSnapshot(documentID: UUID(), title: "第49集", text: "姐妹最终和解。")
    let unread = CreativeDocumentSnapshot(documentID: UUID(), title: "第22集", text: "未读取的集。")
    let range: CreativeTextRange
    var sources: [CreativeDocumentSnapshot] { [source, episode49, unread] }

    init(text: String = "原句。", selected: String? = nil) {
        source = CreativeDocumentSnapshot(documentID: UUID(), title: "第17集", text: text)
        range = CreativeTextRange((text as NSString).range(of: selected ?? text))
    }

    func session() -> CreativeRevisionSession {
        CreativeRevisionSession(projectID: projectID, documentID: source.documentID, store: store)
    }

    func readyBranch(replacement: String = "第一份试写。") throws -> CreativeRevisionBranch {
        let intent = CreativeIntent(projectID: projectID, instruction: "让她主动设局",
            scope: [CreativeWriteScope(documentID: source.documentID, range: range)])
        let initial = CreativeRevisionBranch(projectID: projectID, documentID: source.documentID,
            sourceDocuments: sources, intent: intent)
        let saved = try CreativeRevisionStore.save(initial, store: store, expectedRevision: nil)
        return try addCandidate(saved, replacement: replacement, reply: "第一份说明。", time: 1)
    }

    func addCandidate(_ previous: CreativeRevisionBranch, replacement: String,
                      reply: String, time: TimeInterval) throws -> CreativeRevisionBranch {
        var branch = try save(CreativeRevisionPolicy.beginGeneration(previous, requestText: "再试一版"))
        let generated = try CreativeRevisionPolicy.replacementChangeSet(intent: branch.intent, sources: sources,
            documentID: source.documentID, range: range, replacement: replacement)
        let changes = try CreativeRevisionPolicy.restrictingReadSet(generated,
            to: [source.documentID, episode49.documentID], intent: branch.intent, sources: sources)
        branch = try save(CreativeRevisionPolicy.appendCandidate(branch, changeSet: changes, reply: reply,
            source: .ai, requestID: try #require(branch.requestID)))
        try context(for: branch, kind: .candidate, time: time, readIDs: changes.readSet.map(\.documentID))
        return branch
    }

    func context(for branch: CreativeRevisionBranch, kind: CreativeSessionContextKind,
                 time: TimeInterval, readIDs: [UUID]) throws {
        let message = try #require(branch.messages.last(where: { $0.role == .assistant }))
        let record = CreativeSessionContextRecord(projectID: projectID, documentID: source.documentID,
            branchID: branch.id, candidateRevisionID: branch.activeRevisionID, requestID: UUID(),
            createdAt: Date(timeIntervalSince1970: time), contextFingerprint: "fixture", evidence: [],
            coverage: .init(totalDocuments: 3, readDocuments: 2, completeDocuments: 2, omittedDocuments: 1),
            requestIntent: branch.intent, inheritedReadDocumentIDs: readIDs,
            kind: kind, assistantMessageID: message.id, reply: message.text)
        try CreativeSessionContextStore.save(record, store: store)
    }

    func save(_ branch: CreativeRevisionBranch) throws -> CreativeRevisionBranch {
        try CreativeRevisionStore.save(branch, store: store, expectedRevision: branch.revision)
    }

    func blockFile(for branch: CreativeRevisionBranch) throws -> (URL, URL) {
        let file = try store.url(CreativeRevisionStore.path(id: branch.id, documentID: source.documentID))
        let held = file.appendingPathExtension("held")
        try FileManager.default.moveItem(at: file, to: held)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        return (file, held)
    }

    func unblockFile(_ locations: (URL, URL)) throws {
        try FileManager.default.removeItem(at: locations.0)
        try FileManager.default.moveItem(at: locations.1, to: locations.0)
    }

    func cleanup() {
        _ = CreativeSessionRecoveryCache.take(projectID: projectID, documentID: source.documentID)
        try? FileManager.default.removeItem(at: store.root)
    }
}
