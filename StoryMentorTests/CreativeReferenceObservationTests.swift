import Foundation
import Observation
import Synchronization
import Testing
@testable import StoryMentor

@MainActor
struct CreativeReferenceObservationTests {
    @Test func acknowledgingUnchangedReferencesPublishesReviewAndAdoptionState() throws {
        let projectID = UUID()
        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "第1集", text: "她站在门前。")
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer {
            _ = CreativeSessionRecoveryCache.take(projectID: projectID, documentID: source.documentID)
            try? FileManager.default.removeItem(at: store.root)
        }
        let range = CreativeTextRange(NSRange(location: 0, length: source.text.utf16.count))
        let intent = CreativeIntent(projectID: projectID, instruction: "让行动具体一点。",
            scope: [CreativeWriteScope(documentID: source.documentID, range: range)])
        let initial = CreativeRevisionBranch(projectID: projectID, documentID: source.documentID,
                                            sourceDocuments: [source], intent: intent)
        var branch = try CreativeRevisionStore.save(initial, store: store, expectedRevision: nil)
        branch = try CreativeRevisionStore.save(CreativeRevisionPolicy.beginGeneration(branch,
            requestText: intent.instruction), store: store, expectedRevision: branch.revision)
        let change = try CreativeRevisionPolicy.replacementChangeSet(intent: intent, sources: [source],
            documentID: source.documentID, range: range, replacement: "她把钥匙放在门边。")
        let generated = try CreativeRevisionPolicy.appendCandidate(branch, changeSet: change,
            reply: "把动作落到钥匙上。", source: .ai, requestID: try #require(branch.requestID))
        _ = try CreativeRevisionStore.save(generated, store: store, expectedRevision: branch.revision)

        // A legacy candidate has a stable review notice. Acknowledgement does
        // not change that notice, so the fingerprints themselves must publish.
        let session = CreativeRevisionSession(projectID: projectID, documentID: source.documentID, store: store)
        try session.restore(currentDocuments: [source])
        #expect(session.referenceReviewRequired)
        #expect(!session.canAdopt)
        let messageBefore = session.referenceChangeMessage
        let reviewChanged = Mutex(false)
        let adoptionChanged = Mutex(false)
        withObservationTracking {
            _ = session.referenceReviewRequired
        } onChange: {
            reviewChanged.withLock { $0 = true }
        }
        withObservationTracking {
            _ = session.canAdopt
        } onChange: {
            adoptionChanged.withLock { $0 = true }
        }

        session.acknowledgeReferenceChanges()

        #expect(session.referenceChangeMessage == messageBefore)
        #expect(!session.referenceReviewRequired)
        #expect(session.canAdopt)
        #expect(reviewChanged.withLock { $0 }, "The notice must redraw after the author acknowledges it.")
        #expect(adoptionChanged.withLock { $0 }, "The keep action must become enabled without an unrelated UI event.")
    }
}
