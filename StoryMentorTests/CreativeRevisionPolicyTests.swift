import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct CreativeRevisionPolicyTests {
    @Test func unicodeReplacementPreservesEverythingOutsideTheSelectedRange() throws {
        let fixture = makeFixture("开场👩🏽‍⚕️。\n她说：不要走。\n保留结尾。", selected: "不要走")
        let changes = try replacement(fixture, "等等\n好吗")
        let result = try CreativeRevisionPolicy.applying(changeSet: changes, intent: fixture.intent,
            currentDocuments: [fixture.source])
        #expect(result[fixture.source.documentID] == "开场👩🏽‍⚕️。\n她说：等等\n好吗。\n保留结尾。")
        #expect(changes.operations.first?.kind == .replace)
        #expect(changes.readSetHash == CreativeChangeSet.hashReadSet(changes.readSet))
    }

    @Test func invalidUTF16AndGraphemeBoundariesFailBeforeReplacement() throws {
        let text = "😀e\u{0301}尾"
        for range in [CreativeTextRange(location: -1, length: 1), .init(location: NSNotFound, length: 0),
                      .init(location: 0, length: Int.max), .init(location: 1, length: 1),
                      .init(location: 2, length: 1), .init(location: 3, length: 0)] {
            #expect(throws: WorkbenchError.self) { try CreativeRevisionPolicy.validatedRange(range, in: text) }
        }
        _ = try CreativeRevisionPolicy.validatedRange(.init(location: 2, length: 2), in: text)
        _ = try CreativeRevisionPolicy.validatedRange(.init(location: text.utf16.count, length: 0), in: text)
    }

    @Test func insertingCombiningTextCannotMakeAnUnsafeUndoBoundary() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "e尾")
        let intent = CreativeIntent(projectID: UUID(), instruction: "插入文字",
            scope: [.init(documentID: source.documentID, range: .init(location: 1, length: 0))])
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.replacementChangeSet(intent: intent, sources: [source],
                documentID: source.documentID, range: .init(location: 1, length: 0), replacement: "\u{0301}")
        }
    }

    @Test func canonicallyEquivalentTextStillInvalidatesItsOldOffsetsAndHash() throws {
        let fixture = makeFixture("café。台词。", selected: "台词")
        let changed = CreativeDocumentSnapshot(documentID: fixture.source.documentID, text: "cafe\u{0301}。台词。")
        #expect(fixture.source.text == changed.text)
        #expect(fixture.source.contentHash != changed.contentHash)
        let changes = try replacement(fixture, "对白")
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.applying(changeSet: changes, intent: fixture.intent, currentDocuments: [changed])
        }
    }

    @Test func writingIntoAnEmptyDocumentUsesAnExplicitInsertion() throws {
        let fixture = makeFixture("", selected: "")
        let changes = try replacement(fixture, "内. 房间 - 日\n\n她把钥匙收回口袋。")
        #expect(changes.operations.first?.kind == .insert)
        #expect(try CreativeRevisionPolicy.applying(changeSet: changes, intent: fixture.intent,
            currentDocuments: [fixture.source])[fixture.source.documentID]?.contains("钥匙") == true)
        let original = try replacement(fixture, "")
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.applying(changeSet: original, intent: fixture.intent,
                currentDocuments: [fixture.source])
        }
    }

    @Test func explicitDeletionIsDifferentFromMissingOrEmptyReplacementOutput() throws {
        let fixture = makeFixture("保留。删除。结尾。", selected: "删除。")
        let deletion = try replacement(fixture, "")
        #expect(deletion.operations.first?.kind == .delete)
        #expect(try CreativeRevisionPolicy.applying(changeSet: deletion, intent: fixture.intent,
            currentDocuments: [fixture.source])[fixture.source.documentID] == "保留。结尾。")
        let wrong = CreativePatchOperation(documentID: fixture.source.documentID, kind: .replace,
            range: fixture.range, expectedTextHash: LockedBundleStore.hash("删除。"), replacement: "")
        let changes = CreativeChangeSet(intentID: fixture.intent.id, scope: fixture.intent.scope,
            readSet: deletion.readSet, operations: [wrong])
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.applying(changeSet: changes, intent: fixture.intent,
                currentDocuments: [fixture.source])
        }
        let missing = """
        {"id":"\(UUID().uuidString)","documentID":"\(fixture.source.documentID.uuidString)",
         "kind":"delete","range":{"location":0,"length":1},"expectedTextHash":"hash","requires":[]}
        """
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(CreativePatchOperation.self, from: Data(missing.utf8))
        }
    }

    @Test func originalScopeAndProtectedWordsCannotBeExpandedByCandidate() throws {
        let fixture = makeFixture("她拿起钥匙。保留结尾。", selected: "她拿起钥匙。")
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.replacementChangeSet(intent: fixture.intent, sources: [fixture.source],
                documentID: fixture.source.documentID,
                range: .init(location: 0, length: fixture.source.text.utf16.count), replacement: "整集被覆盖")
        }
        let protectedRange = CreativeTextRange((fixture.source.text as NSString).range(of: "钥匙"))
        let protection = try CreativeRevisionPolicy.protectedSpan(document: fixture.source, range: protectedRange)
        let protectedIntent = CreativeIntent(projectID: fixture.intent.projectID, instruction: "换一种动作",
            scope: fixture.intent.scope, protectedSpans: [protection])
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.replacementChangeSet(intent: protectedIntent, sources: [fixture.source],
                documentID: fixture.source.documentID, range: fixture.range, replacement: "她放下手枪。")
        }
        let valid = try CreativeRevisionPolicy.replacementChangeSet(intent: protectedIntent, sources: [fixture.source],
            documentID: fixture.source.documentID, range: .init(location: 0, length: 1), replacement: "妹妹")
        #expect(try CreativeRevisionPolicy.applying(changeSet: valid, intent: protectedIntent,
            currentDocuments: [fixture.source])[fixture.source.documentID] == "妹妹拿起钥匙。保留结尾。")
    }

    @Test func readSetOnlyBlocksChangedSourcesActuallyUsedAndSurvivesHandEditing() throws {
        let fixture = makeFixture("当前场景。", selected: "当前场景")
        let read = CreativeDocumentSnapshot(documentID: UUID(), text: "她上一集拿到钥匙。")
        let unread = CreativeDocumentSnapshot(documentID: UUID(), text: "另一条支线。")
        let sources = [fixture.source, read, unread]
        let all = try CreativeRevisionPolicy.replacementChangeSet(intent: fixture.intent, sources: sources,
            documentID: fixture.source.documentID, range: fixture.range, replacement: "她先锁上门")
        let narrowed = try CreativeRevisionPolicy.restrictingReadSet(all, to: [read.documentID],
            intent: fixture.intent, sources: sources)
        #expect(Set(narrowed.readSet.map(\.documentID)) == [fixture.source.documentID, read.documentID])
        let changedUnread = CreativeDocumentSnapshot(documentID: unread.documentID, text: "作者修改另一条支线。")
        _ = try CreativeRevisionPolicy.applying(changeSet: narrowed, intent: fixture.intent,
            currentDocuments: [fixture.source, read, changedUnread])
        let changedRead = CreativeDocumentSnapshot(documentID: read.documentID, text: "她上一集没有拿到钥匙。")
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.applying(changeSet: narrowed, intent: fixture.intent,
                currentDocuments: [fixture.source, changedRead, unread])
        }
        let initial = CreativeRevisionBranch(projectID: fixture.intent.projectID, documentID: fixture.source.documentID,
            sourceDocuments: sources, intent: fixture.intent)
        let running = try CreativeRevisionPolicy.beginGeneration(initial, requestText: "试一次")
        let ready = try CreativeRevisionPolicy.appendCandidate(running, changeSet: narrowed, reply: "先写动作。",
            source: .ai, requestID: try #require(running.requestID))
        let edited = try CreativeRevisionPolicy.editCandidate(ready, replacement: "她颤着手锁上门")
        #expect(edited.activeRevision?.changeSet.readSet == narrowed.readSet)
        #expect(try CreativeRevisionPolicy.recover(edited,
            currentDocuments: [fixture.source, read, changedUnread]).status == .ready)
    }

    @Test func overlapAndMissingDependenciesFailWhileCyclicGroupsCloseTogether() throws {
        let fixture = makeFixture("甲乙丙丁", selected: "甲乙丙丁")
        let firstID = UUID(), secondID = UUID()
        let first = CreativePatchOperation(id: firstID, documentID: fixture.source.documentID, kind: .replace,
            range: .init(location: 0, length: 1), expectedTextHash: LockedBundleStore.hash("甲"),
            replacement: "A", requires: [secondID])
        let second = CreativePatchOperation(id: secondID, documentID: fixture.source.documentID, kind: .replace,
            range: .init(location: 1, length: 1), expectedTextHash: LockedBundleStore.hash("乙"),
            replacement: "B", requires: [firstID])
        let cycle = changes(fixture, operations: [first, second])
        #expect(try CreativeRevisionPolicy.dependencyClosure(selectedIDs: [firstID], in: cycle) == [firstID, secondID])
        #expect(try CreativeRevisionPolicy.applying(changeSet: cycle, intent: fixture.intent,
            currentDocuments: [fixture.source])[fixture.source.documentID] == "AB丙丁")
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.dependencyClosure(selectedIDs: [firstID], in: changes(fixture, operations: [first]))
        }
        let overlapping = CreativePatchOperation(documentID: fixture.source.documentID, kind: .replace,
            range: .init(location: 0, length: 2), expectedTextHash: LockedBundleStore.hash("甲乙"), replacement: "X")
        let ordinary = CreativePatchOperation(documentID: fixture.source.documentID, kind: .replace,
            range: .init(location: 1, length: 1), expectedTextHash: LockedBundleStore.hash("乙"), replacement: "Y")
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.applying(changeSet: changes(fixture, operations: [overlapping, ordinary]),
                intent: fixture.intent, currentDocuments: [fixture.source])
        }
    }

    @Test func interruptedAndSupersededRequestsCannotOverwriteManualCandidates() throws {
        let fixture = makeFixture("她等待。", selected: "她等待")
        let running = try CreativeRevisionPolicy.beginGeneration(fixture.branch, requestText: "让她行动")
        let requestID = try #require(running.requestID)
        let stopped = CreativeRevisionPolicy.interrupt(running, requestID: requestID)
        let changes = try replacement(fixture, "她敲门")
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.appendCandidate(stopped, changeSet: changes, reply: "迟到回复",
                source: .ai, requestID: requestID)
        }
        let secondRun = try CreativeRevisionPolicy.beginGeneration(stopped, requestText: "再试一次")
        #expect(CreativeRevisionPolicy.interrupt(secondRun, requestID: requestID).requestID == secondRun.requestID)
        let ready = try CreativeRevisionPolicy.appendCandidate(secondRun, changeSet: changes, reply: "让她先敲门。",
            source: .ai, provider: "deepSeekAPI", model: "configured-model", requestID: try #require(secondRun.requestID))
        let thirdRun = try CreativeRevisionPolicy.beginGeneration(ready, requestText: "再冷静一点")
        let edited = try CreativeRevisionPolicy.editCandidate(thirdRun, replacement: "她敲门，又退后半步")
        #expect(edited.activeRevision?.source == .author)
        #expect(edited.activeRevision?.provider == nil)
        #expect(edited.revisions.count == 2)
        #expect(edited.requestID == nil)
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.appendCandidate(edited, changeSet: try replacement(fixture, "她直接闯入"),
                reply: "另一份迟到回复", source: .ai, requestID: thirdRun.requestID)
        }
        let previous = try CreativeRevisionPolicy.selectCandidate(edited, revisionID: ready.activeRevisionID!)
        #expect(previous.activeRevision?.candidateText == "她敲门")
        #expect(previous.revisions.count == 2)
    }

    @Test func pureDiscussionAndCancellationDoNotCreateOrAdoptFakeCandidateText() throws {
        let fixture = makeFixture("她等待。", selected: "她等待")
        let running = try CreativeRevisionPolicy.beginGeneration(fixture.branch, requestText: "先讨论她为什么害怕")
        let discussed = try CreativeRevisionPolicy.finishDiscussion(running, reply: "她担心门后是妹妹。",
            requestID: try #require(running.requestID))
        #expect(discussed.revisions.isEmpty)
        #expect(discussed.messages.map(\.role) == [.author, .assistant])
        let ready = try readyBranch(fixture, candidate: "她先敲门")
        let cancelled = try CreativeRevisionPolicy.cancel(ready)
        #expect(cancelled.activeRevision?.candidateText == "她先敲门")
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.prepareAdoption(cancelled, currentDocuments: [fixture.source])
        }
    }

    @Test func authorCanSaveTheOriginalAsACandidateWithoutCreatingAFakeAdoption() throws {
        let fixture = makeFixture("她等待。", selected: "她等待")
        let ready = try readyBranch(fixture, candidate: "她先敲门")
        let original = try CreativeRevisionPolicy.editCandidate(ready, replacement: "她等待")
        #expect(original.revisions.count == 2)
        #expect(original.activeRevision?.source == .author)
        #expect(original.activeRevision?.candidateText == "她等待")
        try CreativeRevisionPolicy.validate(original)
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.prepareAdoption(original, currentDocuments: [fixture.source])
        }
        #expect(try CreativeRevisionPolicy.beginGeneration(original, requestText: "保留这个动作，再试下一句").status == .generating)
    }

    @Test func adoptionIsSingleUseAndRecoveryNeverReplaysWrites() throws {
        let fixture = makeFixture("前文。她等待。后文。", selected: "她等待")
        let ready = try readyBranch(fixture, candidate: "她先敲门")
        let prepared = try CreativeRevisionPolicy.prepareAdoption(ready, currentDocuments: [fixture.source])
        #expect(prepared.branch.status == .applying)
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.prepareAdoption(prepared.branch, currentDocuments: [fixture.source])
        }
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.finishAdoption(prepared.branch, currentDocuments: [fixture.source])
        }
        let after = CreativeDocumentSnapshot(documentID: fixture.source.documentID,
            text: try #require(prepared.resultTexts[fixture.source.documentID]))
        let applied = try CreativeRevisionPolicy.finishAdoption(prepared.branch, currentDocuments: [after])
        #expect(applied.status == .applied)
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.prepareAdoption(applied, currentDocuments: [after])
        }
        #expect(try CreativeRevisionPolicy.recover(prepared.branch, currentDocuments: [after]).status == .applied)
        let notWritten = try CreativeRevisionPolicy.recover(prepared.branch, currentDocuments: [fixture.source])
        #expect(notWritten.status == .ready)
        #expect(notWritten.adoptionReceipt == nil)
        let divergent = CreativeDocumentSnapshot(documentID: fixture.source.documentID, text: "作者写下了另一版。")
        let conflicted = try CreativeRevisionPolicy.recover(prepared.branch, currentDocuments: [divergent])
        #expect(conflicted.status == .conflicted)
        #expect(conflicted.sourceDocuments == fixture.branch.sourceDocuments)
    }

    @Test func undoUsesAfterHashAndRefusesToOverwriteLaterAuthorEdits() throws {
        let fixture = makeFixture("开场👩🏽‍⚕️。她等待。保留结尾。", selected: "她等待")
        let ready = try readyBranch(fixture, candidate: "她拿起杯子，又放下")
        let prepared = try CreativeRevisionPolicy.prepareAdoption(ready, currentDocuments: [fixture.source])
        let after = CreativeDocumentSnapshot(documentID: fixture.source.documentID,
            text: try #require(prepared.resultTexts[fixture.source.documentID]))
        let applied = try CreativeRevisionPolicy.finishAdoption(prepared.branch, currentDocuments: [after])
        let later = CreativeDocumentSnapshot(documentID: after.documentID, text: after.text + "作者的新一句。")
        #expect(throws: WorkbenchError.self) { try CreativeRevisionPolicy.prepareUndo(applied, currentDocuments: [later]) }
        let undo = try CreativeRevisionPolicy.prepareUndo(applied, currentDocuments: [after])
        #expect(undo.resultTexts[after.documentID] == fixture.source.text)
        #expect(undo.changeSet.operations.first?.range.location == fixture.range.location)
        #expect(undo.changeSet.operations.first?.range.length == "她拿起杯子，又放下".utf16.count)
        #expect(undo.changeSet.readSet.first?.contentHash == after.contentHash)
        #expect(try CreativeRevisionPolicy.recover(undo.branch, currentDocuments: [after]).status == .applied)
        #expect(try CreativeRevisionPolicy.recover(undo.branch, currentDocuments: [fixture.source]).status == .reverted)
        let reverted = try CreativeRevisionPolicy.finishUndo(undo.branch, currentDocuments: [fixture.source])
        #expect(reverted.status == .reverted)
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.prepareAdoption(reverted, currentDocuments: [fixture.source])
        }
    }

    @Test func adjacentDeletionsHaveOneUnambiguousInverseEnvelope() throws {
        let fixture = makeFixture("甲乙丙", selected: "甲乙丙")
        let operations = [
            CreativePatchOperation(documentID: fixture.source.documentID, kind: .delete,
                range: .init(location: 0, length: 1), expectedTextHash: LockedBundleStore.hash("甲"), replacement: ""),
            CreativePatchOperation(documentID: fixture.source.documentID, kind: .delete,
                range: .init(location: 1, length: 1), expectedTextHash: LockedBundleStore.hash("乙"), replacement: "")
        ]
        let running = try CreativeRevisionPolicy.beginGeneration(fixture.branch, requestText: "删除前两句")
        let ready = try CreativeRevisionPolicy.appendCandidate(running, changeSet: changes(fixture, operations: operations),
            reply: "删除。", source: .ai, requestID: try #require(running.requestID))
        let prepared = try CreativeRevisionPolicy.prepareAdoption(ready, currentDocuments: [fixture.source])
        let after = CreativeDocumentSnapshot(documentID: fixture.source.documentID, text: "丙")
        let applied = try CreativeRevisionPolicy.finishAdoption(prepared.branch, currentDocuments: [after])
        let undo = try CreativeRevisionPolicy.prepareUndo(applied, currentDocuments: [after])
        #expect(undo.changeSet.operations.count == 1)
        #expect(undo.changeSet.operations.first?.kind == .insert)
        #expect(undo.resultTexts[after.documentID] == "甲乙丙")
    }

    @Test func authorDecisionsKeepTheirDeclaredScopeAndRejectForeignProjectIdentity() throws {
        let fixture = makeFixture("她等待。", selected: "她等待")
        let local = CreativeAuthorDecision(projectID: fixture.intent.projectID, scope: .document(fixture.source.documentID),
            text: "本场她怕被妹妹看见。")
        let intent = CreativeIntent(projectID: fixture.intent.projectID, instruction: "试写",
            scope: fixture.intent.scope, preservations: ["她害怕但仍然行动"], decisions: [local])
        let branch = CreativeRevisionBranch(projectID: intent.projectID, documentID: fixture.source.documentID,
            sourceDocuments: [fixture.source], intent: intent)
        try CreativeRevisionPolicy.validate(branch)
        #expect(branch.intent.decisions.first?.scope == .document(fixture.source.documentID))
        let foreign = CreativeAuthorDecision(projectID: UUID(), scope: .project(intent.projectID), text: "不可自动升级为本项目规则")
        let invalid = CreativeIntent(projectID: intent.projectID, instruction: "试写", scope: intent.scope, decisions: [foreign])
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.validate(.init(projectID: invalid.projectID, documentID: fixture.source.documentID,
                sourceDocuments: [fixture.source], intent: invalid))
        }
    }

    private struct Fixture {
        let source: CreativeDocumentSnapshot
        let range: CreativeTextRange
        let intent: CreativeIntent
        let branch: CreativeRevisionBranch
    }

    private func makeFixture(_ text: String, selected: String) -> Fixture {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: text)
        let range = selected.isEmpty ? CreativeTextRange(location: 0, length: 0)
            : CreativeTextRange((text as NSString).range(of: selected))
        let intent = CreativeIntent(projectID: UUID(), instruction: "让这场戏更有动作", scope: [
            .init(documentID: source.documentID, range: range)
        ])
        let branch = CreativeRevisionBranch(projectID: intent.projectID, documentID: source.documentID,
            sourceDocuments: [source], intent: intent)
        return Fixture(source: source, range: range, intent: intent, branch: branch)
    }

    private func replacement(_ fixture: Fixture, _ text: String) throws -> CreativeChangeSet {
        try CreativeRevisionPolicy.replacementChangeSet(intent: fixture.intent, sources: [fixture.source],
            documentID: fixture.source.documentID, range: fixture.range, replacement: text)
    }

    private func changes(_ fixture: Fixture, operations: [CreativePatchOperation]) -> CreativeChangeSet {
        CreativeChangeSet(intentID: fixture.intent.id, scope: fixture.intent.scope,
            readSet: [.init(documentID: fixture.source.documentID, contentHash: fixture.source.contentHash)],
            operations: operations)
    }

    private func readyBranch(_ fixture: Fixture, candidate: String) throws -> CreativeRevisionBranch {
        let running = try CreativeRevisionPolicy.beginGeneration(fixture.branch, requestText: fixture.intent.instruction)
        return try CreativeRevisionPolicy.appendCandidate(running, changeSet: replacement(fixture, candidate),
            reply: "先试这一场。", source: .ai, requestID: try #require(running.requestID))
    }
}
