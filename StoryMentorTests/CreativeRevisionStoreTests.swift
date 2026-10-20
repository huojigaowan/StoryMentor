import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct CreativeRevisionStoreTests {
    @Test func candidatesAndManualVersionsSurviveReloadAndStaleWritersAreRejected() throws {
        let fixture = makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.store.root) }
        #expect(try CreativeRevisionStore.list(projectID: fixture.branch.projectID,
            documentID: fixture.branch.documentID, store: fixture.store).isEmpty)
        var branch = try CreativeRevisionStore.save(fixture.branch, store: fixture.store, expectedRevision: nil)
        branch = try save(CreativeRevisionPolicy.beginGeneration(branch, requestText: "让她主动敲门"), fixture.store)
        let lateCopy = branch
        let changes = try CreativeRevisionPolicy.replacementChangeSet(intent: branch.intent, sources: branch.sourceDocuments,
            documentID: branch.documentID, range: branch.intent.scope[0].range, replacement: "她敲门。")
        branch = try save(CreativeRevisionPolicy.appendCandidate(branch, changeSet: changes, reply: "让她先行动。",
            source: .ai, requestID: try #require(branch.requestID)), fixture.store)
        branch = try save(CreativeRevisionPolicy.editCandidate(branch, replacement: "她敲门，又退后半步。"), fixture.store)
        let restored = try #require(try CreativeRevisionStore.load(id: branch.id, projectID: branch.projectID,
            documentID: branch.documentID, store: fixture.store))
        #expect(restored == branch)
        #expect(restored.revisions.count == 2)
        #expect(restored.activeRevision?.candidateText == "她敲门，又退后半步。")
        #expect(restored.revisions.first?.candidateText == "她敲门。")
        #expect(restored.sourceDocuments.first?.text == "她等待。")
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionStore.save(CreativeRevisionPolicy.interrupt(lateCopy), store: fixture.store,
                expectedRevision: lateCopy.revision)
        }
        #expect(try CreativeRevisionStore.list(projectID: branch.projectID,
            documentID: branch.documentID, store: fixture.store).map(\.id) == [branch.id])
    }

    @Test func corruptFilesAndUnsupportedSchemasAreKeptAndNeverOverwritten() throws {
        let fixture = makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.store.root) }
        let branch = try CreativeRevisionStore.save(fixture.branch, store: fixture.store, expectedRevision: nil)
        let path = CreativeRevisionStore.path(id: branch.id, documentID: branch.documentID)
        let original = try fixture.store.read(path)
        var json = try #require(JSONSerialization.jsonObject(with: Data(original.utf8)) as? [String: Any])
        var payload = try #require(json["branch"] as? [String: Any])
        var intent = try #require(payload["intent"] as? [String: Any])
        intent["instruction"] = "文件中的原意被意外改动"
        payload["intent"] = intent
        json["branch"] = payload
        let corrupt = String(decoding: try JSONSerialization.data(withJSONObject: json), as: UTF8.self)
        try fixture.store.write(corrupt, to: path)
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionStore.load(id: branch.id, projectID: branch.projectID,
                documentID: branch.documentID, store: fixture.store)
        }
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionStore.save(branch, store: fixture.store, expectedRevision: branch.revision)
        }
        #expect(try fixture.store.read(path) == corrupt)
        json = try #require(JSONSerialization.jsonObject(with: Data(original.utf8)) as? [String: Any])
        json["schemaVersion"] = 99
        try fixture.store.write(String(decoding: JSONSerialization.data(withJSONObject: json), as: UTF8.self), to: path)
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionStore.load(id: branch.id, projectID: branch.projectID,
                documentID: branch.documentID, store: fixture.store)
        }
    }

    @Test func immutableCandidateHistoryUsesExactBytesDespiteSwiftUnicodeEquality() throws {
        let fixture = makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.store.root) }
        var branch = try CreativeRevisionStore.save(fixture.branch, store: fixture.store, expectedRevision: nil)
        branch = try save(CreativeRevisionPolicy.beginGeneration(branch, requestText: "试写"), fixture.store)
        let changes = try CreativeRevisionPolicy.replacementChangeSet(intent: branch.intent, sources: branch.sourceDocuments,
            documentID: branch.documentID, range: branch.intent.scope[0].range, replacement: "café")
        branch = try save(CreativeRevisionPolicy.appendCandidate(branch, changeSet: changes, reply: "候选。",
            source: .ai, requestID: try #require(branch.requestID)), fixture.store)
        var value = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(branch)) as? [String: Any])
        var revisions = try #require(value["revisions"] as? [[String: Any]])
        var changeSet = try #require(revisions[0]["changeSet"] as? [String: Any])
        var operations = try #require(changeSet["operations"] as? [[String: Any]])
        operations[0]["replacement"] = "cafe\u{0301}"
        changeSet["operations"] = operations
        revisions[0]["changeSet"] = changeSet
        value["revisions"] = revisions
        let altered = try JSONDecoder().decode(CreativeRevisionBranch.self,
            from: JSONSerialization.data(withJSONObject: value))
        #expect(altered == branch)
        #expect(throws: WorkbenchError.self) { try save(altered, fixture.store) }
        #expect(try CreativeRevisionStore.load(id: branch.id, projectID: branch.projectID,
            documentID: branch.documentID, store: fixture.store)?.activeRevision?.candidateText?.utf16.count == 4)
    }

    @Test func reopeningInterruptedGenerationInvalidatesItsRequestToken() throws {
        let fixture = makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.store.root) }
        var branch = try CreativeRevisionStore.save(fixture.branch, store: fixture.store, expectedRevision: nil)
        branch = try save(CreativeRevisionPolicy.beginGeneration(branch, requestText: "试写这一场"), fixture.store)
        let token = try #require(branch.requestID)
        let loaded = try #require(try CreativeRevisionStore.load(id: branch.id, projectID: branch.projectID,
            documentID: branch.documentID, store: fixture.store))
        let recovered = try save(CreativeRevisionPolicy.recover(loaded, currentDocuments: branch.sourceDocuments), fixture.store)
        #expect(recovered.status == .interrupted)
        #expect(recovered.requestID == nil)
        #expect(recovered.messages.first?.text == "试写这一场")
        let changes = try CreativeRevisionPolicy.replacementChangeSet(intent: branch.intent, sources: branch.sourceDocuments,
            documentID: branch.documentID, range: branch.intent.scope[0].range, replacement: "她先敲门。")
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.appendCandidate(recovered, changeSet: changes,
                reply: "旧请求迟到", source: .ai, requestID: token)
        }
    }

    @Test func savedAdoptionReceiptReconcilesAfterCrashWithoutASecondApply() throws {
        let fixture = makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.store.root) }
        var branch = try CreativeRevisionStore.save(fixture.branch, store: fixture.store, expectedRevision: nil)
        branch = try save(CreativeRevisionPolicy.beginGeneration(branch, requestText: "让她行动"), fixture.store)
        let changes = try CreativeRevisionPolicy.replacementChangeSet(intent: branch.intent, sources: branch.sourceDocuments,
            documentID: branch.documentID, range: branch.intent.scope[0].range, replacement: "她敲门。")
        branch = try save(CreativeRevisionPolicy.appendCandidate(branch, changeSet: changes, reply: "改成动作。",
            source: .ai, requestID: try #require(branch.requestID)), fixture.store)
        let prepared = try CreativeRevisionPolicy.prepareAdoption(branch, currentDocuments: branch.sourceDocuments)
        branch = try save(prepared.branch, fixture.store)
        let after = CreativeDocumentSnapshot(documentID: branch.documentID,
            text: try #require(prepared.resultTexts[branch.documentID]))
        let loaded = try #require(try CreativeRevisionStore.load(id: branch.id, projectID: branch.projectID,
            documentID: branch.documentID, store: fixture.store))
        let restored = try save(CreativeRevisionPolicy.recover(loaded, currentDocuments: [after]), fixture.store)
        #expect(restored.status == .applied)
        #expect(restored.adoptionReceipt?.id == branch.adoptionReceipt?.id)
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.prepareAdoption(restored, currentDocuments: [after])
        }
        let undo = try CreativeRevisionPolicy.prepareUndo(restored, currentDocuments: [after])
        let undoPrepared = try save(undo.branch, fixture.store)
        let reverted = try save(CreativeRevisionPolicy.recover(undoPrepared,
            currentDocuments: fixture.branch.sourceDocuments), fixture.store)
        #expect(reverted.status == .reverted)
        #expect(reverted.adoptionReceipt?.id == restored.adoptionReceipt?.id)
        let undoTime = reverted.adoptionReceipt?.revertedAt
        let loadedReverted = try #require(try CreativeRevisionStore.load(id: reverted.id, projectID: reverted.projectID,
            documentID: reverted.documentID, store: fixture.store))
        // Native Cmd-Shift-Z restored the exact adopted text while the inspector was closed.
        let redone = try save(CreativeRevisionPolicy.recover(loadedReverted, currentDocuments: [after]), fixture.store)
        #expect(redone.status == .applied)
        #expect(redone.adoptionReceipt?.id == restored.adoptionReceipt?.id)
        #expect(redone.adoptionReceipt?.revertedAt == undoTime)
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionPolicy.prepareAdoption(redone, currentDocuments: [after])
        }
        let secondUndo = try save(CreativeRevisionPolicy.prepareUndo(redone, currentDocuments: [after]).branch, fixture.store)
        let secondReverted = try save(CreativeRevisionPolicy.recover(secondUndo,
            currentDocuments: fixture.branch.sourceDocuments), fixture.store)
        #expect(secondReverted.status == .reverted)
        #expect(secondReverted.adoptionReceipt?.revertedAt == undoTime)
    }

    @Test func historyCannotBeDeletedAndCancelledBranchCannotBeReopenedInPlace() throws {
        let fixture = makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.store.root) }
        var branch = try CreativeRevisionStore.save(fixture.branch, store: fixture.store, expectedRevision: nil)
        branch = try save(CreativeRevisionPolicy.beginGeneration(branch, requestText: "让她行动"), fixture.store)
        let changes = try CreativeRevisionPolicy.replacementChangeSet(intent: branch.intent, sources: branch.sourceDocuments,
            documentID: branch.documentID, range: branch.intent.scope[0].range, replacement: "她敲门。")
        branch = try save(CreativeRevisionPolicy.appendCandidate(branch, changeSet: changes, reply: "改成动作。",
            source: .ai, requestID: try #require(branch.requestID)), fixture.store)
        var erased = branch
        erased.revisions = []
        erased.activeRevisionID = nil
        erased.status = .draft
        #expect(throws: WorkbenchError.self) { try save(erased, fixture.store) }
        branch = try save(CreativeRevisionPolicy.cancel(branch), fixture.store)
        var reopened = branch
        reopened.status = .ready
        #expect(throws: WorkbenchError.self) { try save(reopened, fixture.store) }
        let loaded = try #require(try CreativeRevisionStore.load(id: branch.id, projectID: branch.projectID,
            documentID: branch.documentID, store: fixture.store))
        #expect(loaded.status == .cancelled)
        #expect(loaded.revisions.count == 1)
        #expect(throws: WorkbenchError.self) {
            try CreativeRevisionStore.load(id: branch.id, projectID: UUID(),
                documentID: branch.documentID, store: fixture.store)
        }
    }

    private func save(_ branch: CreativeRevisionBranch, _ store: LockedBundleStore) throws -> CreativeRevisionBranch {
        try CreativeRevisionStore.save(branch, store: store, expectedRevision: branch.revision)
    }

    private func makeFixture() -> (branch: CreativeRevisionBranch, store: LockedBundleStore) {
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "她等待。")
        let intent = CreativeIntent(projectID: UUID(), instruction: "让她主动一点", scope: [
            .init(documentID: source.documentID, range: .init(location: 0, length: source.text.utf16.count))
        ])
        let branch = CreativeRevisionBranch(projectID: intent.projectID, documentID: source.documentID,
            sourceDocuments: [source], intent: intent)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("creative-revision-tests-\(UUID().uuidString)")
        return (branch, LockedBundleStore(root: root))
    }
}
