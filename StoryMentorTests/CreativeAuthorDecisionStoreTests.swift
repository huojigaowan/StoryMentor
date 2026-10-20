import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct CreativeAuthorDecisionStoreTests {
    @Test func onlyMatchingProjectDocumentAndIntentDecisionsReachTheNextRequest() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("creative-decisions-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let project = UUID(), document = UUID(), otherDocument = UUID(), intent = UUID(), otherIntent = UUID()
        let projectRule = CreativeAuthorDecision(projectID: project, scope: .project(project), text: "保留开放结尾。")
        let documentRule = CreativeAuthorDecision(projectID: project, scope: .document(document), text: "这集女主仍会犹豫。")
        let intentRule = CreativeAuthorDecision(projectID: project, scope: .intent(intent), text: "这次试写不要加新角色。")
        let others = [
            CreativeAuthorDecision(projectID: project, scope: .document(otherDocument), text: "另一集的选择。"),
            CreativeAuthorDecision(projectID: project, scope: .intent(otherIntent), text: "另一轮的选择。")
        ]
        for decision in [projectRule, documentRule, intentRule] + others {
            try CreativeAuthorDecisionStore.save(decision, projectID: project, store: store)
        }
        let applicable = try CreativeAuthorDecisionStore.applicable(projectID: project, documentID: document,
            intentID: intent, store: store)
        #expect(Set(applicable.map(\.id)) == [projectRule.id, documentRule.id, intentRule.id])
        #expect(Set(try CreativeAuthorDecisionStore.applicable(projectID: project, documentID: document,
            store: store).map(\.id)) == [projectRule.id, documentRule.id])
        #expect(try CreativeAuthorDecisionStore.load(projectID: project, scope: .intent(intent), store: store) == [intentRule])
        #expect(throws: WorkbenchError.self) {
            try CreativeAuthorDecisionStore.load(projectID: UUID(), store: store)
        }
        let foreign = CreativeAuthorDecision(projectID: project, scope: .project(UUID()), text: "错误范围。")
        #expect(throws: WorkbenchError.self) { try CreativeAuthorDecisionStore.save(foreign, projectID: project, store: store) }
    }

    @Test func revocationAndRestorationPreserveHistoryAndDoNotRewriteOldIntent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("creative-decisions-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let project = UUID(), document = UUID()
        let decision = CreativeAuthorDecision(projectID: project, scope: .document(document), text: "不要用误会拖延关系。")
        try CreativeAuthorDecisionStore.save(decision, projectID: project, store: store)
        let source = CreativeDocumentSnapshot(documentID: document, text: "她等待。")
        let intent = CreativeIntent(projectID: project, instruction: "试写这一场",
            scope: [.init(documentID: document, range: .init(location: 0, length: source.text.utf16.count))],
            decisions: [decision])
        let original = try CreativeRevisionStore.save(.init(projectID: project, documentID: document,
            sourceDocuments: [source], intent: intent), store: store, expectedRevision: nil)
        #expect(throws: WorkbenchError.self) {
            try CreativeAuthorDecisionStore.remove(id: decision.id, projectID: project, scope: .project(project), store: store)
        }
        try CreativeAuthorDecisionStore.remove(id: decision.id, projectID: project,
            scope: .document(document), store: store)
        #expect(try CreativeAuthorDecisionStore.applicable(projectID: project, documentID: document, store: store).isEmpty)
        #expect(try CreativeAuthorDecisionStore.history(projectID: project, store: store).map(\.kind) == [.saved, .removed])
        let restoredBranch = try #require(try CreativeRevisionStore.load(id: original.id, projectID: project,
            documentID: document, store: store))
        #expect(restoredBranch.intent.decisions == [decision])
        let restored = try CreativeAuthorDecisionStore.restore(id: decision.id, projectID: project, store: store)
        #expect(restored == decision)
        #expect(try CreativeAuthorDecisionStore.applicable(projectID: project, documentID: document,
            store: store) == [decision])
        #expect(try CreativeAuthorDecisionStore.history(projectID: project, store: store).map(\.kind) == [.saved, .removed, .saved])
    }

    @Test func updatingOneDecisionRetainsPreviousTextAndRepeatedRemovalIsIdempotent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("creative-decisions-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let project = UUID()
        let before = CreativeAuthorDecision(projectID: project, scope: .project(project), text: "姐妹最终和解。")
        try CreativeAuthorDecisionStore.save(before, projectID: project, store: store)
        let after = CreativeAuthorDecision(id: before.id, projectID: project, scope: .project(project),
            text: "姐妹互相理解，但分开生活。")
        try CreativeAuthorDecisionStore.save(after, projectID: project, store: store)
        #expect(try CreativeAuthorDecisionStore.load(projectID: project, store: store) == [after])
        let events = try CreativeAuthorDecisionStore.history(projectID: project, store: store)
        #expect(events.compactMap(\.decision).map(\.text) == [before.text, after.text])
        try CreativeAuthorDecisionStore.remove(id: before.id, projectID: project, store: store)
        try CreativeAuthorDecisionStore.remove(id: before.id, projectID: project, store: store)
        #expect(try CreativeAuthorDecisionStore.history(projectID: project, store: store).count == 3)
        #expect(try CreativeAuthorDecisionStore.restore(id: before.id, projectID: project, store: store) == after)
    }
}
