import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkshopRevisionQueueTests {
    @Test func selectedCardsRunInBasisOrderAndReviewGatesDownstream() async throws {
        let fixture = try makeSession(cardCount: 3)
        defer { fixture.cleanup() }
        let ids = fixture.ids
        try fixture.session.setLinks(ids[1], links: [WorkshopLink(sourceID: ids[0], role: .basis)])
        try fixture.session.setLinks(ids[2], links: [WorkshopLink(sourceID: ids[1], role: .basis)])
        let client = RevisionQueueClient(ids: ids, blockFirstReview: true)

        fixture.session.startCardRevision(sourceIDs: [ids[0]], targetIDs: Set(ids), instruction: "保持因果", client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }

        #expect(client.generatedIDs == [ids[0]])
        #expect(client.reviewCount == 1)
        #expect(fixture.session.revisionBatch?.status == .blocked)
        #expect(fixture.session.revisionBatch?.items[1].proposal == nil)
    }

    @Test func reviewMustPassBeforeEveryDownstreamCard() async throws {
        let fixture = try makeSession(cardCount: 2)
        defer { fixture.cleanup() }
        let client = RevisionQueueClient(ids: fixture.ids, blockFirstReview: true)
        fixture.session.startCardRevision(sourceIDs: [fixture.ids[0]], targetIDs: Set(fixture.ids), instruction: "保留事实", client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }
        #expect(client.generatedIDs == [fixture.ids[0]])

        client.blockFirstReview = false
        fixture.session.resumeCardRevision(client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }
        #expect(client.generatedIDs == fixture.ids)
        #expect(client.reviewCount == 4) // failed local receipt retry + remaining local check + final review
        #expect(fixture.session.revisionBatch?.status == .awaitingReview)
        #expect(fixture.session.revisionBatch?.checkedCount == 2)
    }

    @Test func manualReviewAndUnlockAreRequiredForAtomicApply() async throws {
        let fixture = try makeSession(cardCount: 2)
        defer { fixture.cleanup() }
        let id = fixture.ids[0]
        let dependentID = fixture.ids[1]
        try fixture.session.edit(id, text: "锁定旧稿")
        try fixture.session.setLinks(dependentID, links: [WorkshopLink(sourceID: id, role: .basis)])
        try fixture.session.edit(dependentID, text: "依赖旧稿")
        try fixture.session.lock(id)
        try fixture.session.lock(dependentID)
        let client = RevisionQueueClient(ids: [id])
        fixture.session.startCardRevision(sourceIDs: [id], targetIDs: [id], instruction: "提出新稿", client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }
        #expect(throws: WorkbenchError.self) { try fixture.session.applyCardRevision() }
        #expect(fixture.session.card(id)?.draft == "锁定旧稿")
        #expect(fixture.session.card(id)?.activeLockID != nil)

        fixture.session.setRevisionReviewed(cardID: id, reviewed: true)
        #expect(throws: WorkbenchError.self) { try fixture.session.applyCardRevision() }
        #expect(fixture.session.card(id)?.draft == "锁定旧稿")

        try fixture.session.applyCardRevision(allowUnlock: true)
        #expect(fixture.session.revisionBatch?.status == .applied)
        #expect(fixture.session.card(id)?.activeLockID == nil)
        #expect(fixture.session.card(id)?.versions.count == 1)
        #expect(fixture.session.card(id)?.draft == "候选-\(id.uuidString.prefix(4))")
        #expect(fixture.session.card(dependentID)?.draft == "依赖旧稿")
        #expect(fixture.session.card(dependentID)?.activeLockID != nil)
        #expect(WorkshopPolicy.state(of: fixture.session.card(dependentID)!, in: fixture.session.document) == .needsReview)
    }

    @Test func contextChangeMakesInFlightResultStale() async throws {
        let fixture = try makeSession(cardCount: 1)
        defer { fixture.cleanup() }
        let id = fixture.ids[0]
        let client = RevisionQueueClient(ids: [id])
        client.onDraftCall = { try fixture.session.edit(id, text: "作者在请求期间修改") }
        fixture.session.startCardRevision(sourceIDs: [id], targetIDs: [id], instruction: "整理", client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }

        #expect(fixture.session.revisionBatch?.status == .stale)
        #expect(fixture.session.revisionBatch?.items[0].proposal == nil)
        #expect(fixture.session.card(id)?.draft == "作者在请求期间修改")
    }

    @Test func nonTargetSourceChangeAlsoInvalidatesTheBatchFingerprint() async throws {
        let fixture = try makeSession(cardCount: 3)
        defer { fixture.cleanup() }
        let sourceID = fixture.ids[0]
        let targetID = fixture.ids[1]
        let unrelatedID = fixture.ids[2]
        let client = RevisionQueueClient(ids: [targetID])
        client.onDraftCall = { try fixture.session.edit(unrelatedID, text: "请求期间修改的非目标卡") }
        fixture.session.startCardRevision(sourceIDs: [sourceID], targetIDs: [targetID], instruction: "整理目标", client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }

        #expect(fixture.session.revisionBatch?.status == .stale)
        #expect(fixture.session.revisionBatch?.items[0].proposal == nil)
        #expect(fixture.session.card(unrelatedID)?.draft == "请求期间修改的非目标卡")
    }

    @Test func pauseAndResumeDoesNotRegenerateSavedCandidate() async throws {
        let fixture = try makeSession(cardCount: 2)
        defer { fixture.cleanup() }
        let client = RevisionQueueClient(ids: fixture.ids, holdReview: true)
        fixture.session.startCardRevision(sourceIDs: [fixture.ids[0]], targetIDs: Set(fixture.ids), instruction: "连续", client: client, reviewClient: client)
        try await waitUntil { client.reviewCount == 1 }
        fixture.session.pauseCardRevision()
        try await waitUntil { !fixture.session.optimizingCards }
        #expect(fixture.session.revisionBatch?.status == .paused)
        #expect(client.generatedIDs == [fixture.ids[0]])

        client.holdReview = false
        fixture.session.resumeCardRevision(client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }
        #expect(client.generatedIDs == fixture.ids)
        #expect(fixture.session.revisionBatch?.status == .awaitingReview)
    }

    @Test func persistedRunningBatchRestoresInterruptedAndReceiptMarksApplied() async throws {
        let fixture = try makeSession(cardCount: 1)
        defer { fixture.cleanup() }
        let id = fixture.ids[0]
        let item = WorkshopRevisionItem(before: WorkshopCardSnapshot(fixture.session.card(id)!))
        var running = WorkshopRevisionBatch(id: UUID(), projectID: fixture.projectID, createdAt: .now,
            sourceIDs: [id], changes: [], instruction: "恢复", contextFingerprint: try fixture.session.cardRevisionFingerprint(), items: [item])
        running.status = .running
        _ = try WorkshopRevisionStore.write(running, store: fixture.store, expectedRevision: nil)
        let restored = try WorkshopSession(projectID: fixture.projectID, store: fixture.store)
        #expect(restored.revisionBatch?.status == .interrupted)

        var receiptDocument = restored.document
        receiptDocument.lastAppliedCardRevisionID = running.id
        try WorkshopStore.save(receiptDocument, store: fixture.store, expectedRevision: restored.document.revision)
        let receiptRestored = try WorkshopSession(projectID: fixture.projectID, store: fixture.store)
        #expect(receiptRestored.revisionBatch?.status == .applied)
        #expect(receiptRestored.revisionBatch?.items[0].status == .applied)
    }

    @Test func legacyAwaitingBatchDecodesAndRetainsCandidateWithoutBypassingLocalReceipts() async throws {
        let fixture = try makeSession(cardCount: 1)
        defer { fixture.cleanup() }
        let id = fixture.ids[0]
        let client = RevisionQueueClient(ids: [id])
        fixture.session.startCardRevision(sourceIDs: [id], targetIDs: [id], instruction: "旧批次兼容", client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }
        guard let saved = fixture.session.revisionBatch else { Issue.record("缺少持久批次"); return }
        let encoded = try JSONEncoder().encode(saved)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in ["perItemReviews", "perItemReviewHashes", "finalReviewHash", "providerHistory"] {
            object.removeValue(forKey: key)
        }
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        try fixture.store.write(String(decoding: legacyData, as: UTF8.self), to: WorkshopRevisionStore.path)

        let restored = try WorkshopSession(projectID: fixture.projectID, store: fixture.store)
        #expect(restored.revisionBatch?.items[0].proposal == saved.items[0].proposal)
        #expect(restored.revisionBatch?.status == .awaitingReview)
        #expect(restored.revisionBatch?.perItemReviews == nil)
        #expect(restored.revisionBatch?.finalReviewHash == WorkshopRevisionBatch.candidateHash(saved.items))
        #expect(throws: WorkbenchError.self) { try restored.applyCardRevision() }
    }

    @Test func persistedRunningBatchResumesAndCompletesWithoutSkippingWork() async throws {
        let fixture = try makeSession(cardCount: 1)
        defer { fixture.cleanup() }
        let id = fixture.ids[0]
        let item = WorkshopRevisionItem(before: WorkshopCardSnapshot(fixture.session.card(id)!))
        var running = WorkshopRevisionBatch(id: UUID(), projectID: fixture.projectID, createdAt: .now,
            sourceIDs: [id], changes: [], instruction: "恢复运行", contextFingerprint: try fixture.session.cardRevisionFingerprint(), items: [item])
        running.status = .running
        _ = try WorkshopRevisionStore.write(running, store: fixture.store, expectedRevision: nil)
        let restored = try WorkshopSession(projectID: fixture.projectID, store: fixture.store)
        #expect(restored.revisionBatch?.status == .interrupted)

        let client = RevisionQueueClient(ids: [id])
        restored.resumeCardRevision(client: client, reviewClient: client)
        try await waitUntil { !restored.optimizingCards }
        #expect(client.generatedIDs == [id])
        #expect(restored.revisionBatch?.status == .awaitingReview)
        #expect(restored.revisionBatch?.checkedCount == 1)
    }

    @Test func tamperedReviewedCandidateMustBeRecheckedWithoutRegeneration() async throws {
        let fixture = try makeSession(cardCount: 1)
        defer { fixture.cleanup() }
        let id = fixture.ids[0]
        let firstClient = RevisionQueueClient(ids: [id])
        fixture.session.startCardRevision(sourceIDs: [id], targetIDs: [id], instruction: "绑定候选", client: firstClient, reviewClient: firstClient)
        try await waitUntil { !fixture.session.optimizingCards }
        #expect(fixture.session.revisionBatch?.status == .awaitingReview)
        guard var saved = fixture.session.revisionBatch else { Issue.record("缺少持久批次"); return }
        saved.items[0].proposal = "被篡改的候选"
        _ = try WorkshopRevisionStore.write(saved, store: fixture.store, expectedRevision: saved.revision)

        let restored = try WorkshopSession(projectID: fixture.projectID, store: fixture.store)
        #expect(restored.revisionBatch?.status == .interrupted)
        #expect(restored.revisionBatch?.checkedCount == 0)
        #expect(restored.revisionBatch?.reviewedCandidateHash == nil)
        let secondClient = RevisionQueueClient(ids: [id])
        restored.resumeCardRevision(client: secondClient, reviewClient: secondClient)
        try await waitUntil { !restored.optimizingCards }
        #expect(secondClient.generatedIDs.isEmpty)
        #expect(secondClient.reviewCount == 2) // local receipt, then exact full-batch final review
        #expect(restored.revisionBatch?.status == .awaitingReview)
        #expect(throws: WorkbenchError.self) { try restored.applyCardRevision() }
    }

    @Test func staleLaterTargetPreventsEarlierTargetFromBeingApplied() async throws {
        let fixture = try makeSession(cardCount: 2)
        defer { fixture.cleanup() }
        let client = RevisionQueueClient(ids: fixture.ids)
        fixture.session.startCardRevision(sourceIDs: [fixture.ids[0]], targetIDs: Set(fixture.ids), instruction: "整批采用", client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }
        for id in fixture.ids { fixture.session.setRevisionReviewed(cardID: id, reviewed: true) }
        let firstDraft = fixture.session.card(fixture.ids[0])?.draft
        try fixture.session.edit(fixture.ids[1], text: "后来被作者改过")
        #expect(throws: WorkbenchError.self) { try fixture.session.applyCardRevision() }
        #expect(fixture.session.card(fixture.ids[0])?.draft == firstDraft)
        #expect(fixture.session.card(fixture.ids[1])?.draft == "后来被作者改过")
        #expect(fixture.session.revisionBatch?.status == .stale)
    }

    @Test func cancellationStopsBeforeGeneratingDownstreamCards() async throws {
        let fixture = try makeSession(cardCount: 2)
        defer { fixture.cleanup() }
        let client = RevisionQueueClient(ids: fixture.ids, holdReview: true)
        fixture.session.startCardRevision(sourceIDs: [fixture.ids[0]], targetIDs: Set(fixture.ids), instruction: "取消", client: client, reviewClient: client)
        try await waitUntil { client.reviewCount == 1 }
        fixture.session.cancelCardRevision()
        try await waitUntil { !fixture.session.optimizingCards }
        #expect(fixture.session.revisionBatch?.status == .cancelled)
        #expect(client.generatedIDs == [fixture.ids[0]])
    }

    @Test func applyingSelectedTargetLeavesUnselectedImpactPendingUntilResolved() async throws {
        let fixture = try makeSession(cardCount: 3)
        defer { fixture.cleanup() }
        let sourceID = fixture.ids[0]
        let selectedID = fixture.ids[1]
        let pendingID = fixture.ids[2]
        try fixture.session.setLinks(selectedID, links: [WorkshopLink(sourceID: sourceID, role: .basis)])
        try fixture.session.setLinks(pendingID, links: [WorkshopLink(sourceID: sourceID, role: .basis)])
        try fixture.session.edit(sourceID, text: "前提第一次修改")

        let initialIDs = Set(WorkshopRevisionPolicy.impacts(document: fixture.session.document, changedIDs: [sourceID]).map(\.id))
        #expect(initialIDs == Set([selectedID, pendingID]))

        let client = RevisionQueueClient(ids: [selectedID])
        fixture.session.startCardRevision(sourceIDs: [sourceID], targetIDs: [selectedID], instruction: "只处理已选目标", client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }
        fixture.session.setRevisionReviewed(cardID: selectedID, reviewed: true)
        try fixture.session.applyCardRevision()

        let afterApplyIDs = Set(WorkshopRevisionPolicy.impacts(document: fixture.session.document, changedIDs: [sourceID]).map(\.id))
        #expect(afterApplyIDs.contains(pendingID))
        #expect(!afterApplyIDs.contains(selectedID))

        try fixture.session.edit(sourceID, text: "前提第二次修改")
        let afterSecondChangeIDs = Set(WorkshopRevisionPolicy.impacts(document: fixture.session.document, changedIDs: [sourceID]).map(\.id))
        #expect(afterSecondChangeIDs == Set([selectedID, pendingID]))
    }

    @Test func directionChangeKeepsLocksDuringEvaluationAndAdoptsWithAtomicRelock() async throws {
        let fixture = try makeSession(cardCount: 3)
        defer { fixture.cleanup() }
        let sourceID = fixture.ids[0], targetID = fixture.ids[1], pendingID = fixture.ids[2]
        try fixture.session.setLinks(targetID, links: [WorkshopLink(sourceID: sourceID, role: .basis)])
        try fixture.session.setLinks(pendingID, links: [WorkshopLink(sourceID: sourceID, role: .basis)])
        try fixture.session.lock(sourceID)
        try fixture.session.edit(pendingID, text: "下游旧稿")
        try fixture.session.lock(pendingID)
        try fixture.session.unlock(sourceID)
        try fixture.session.edit(sourceID, text: "方向初稿")
        try fixture.session.lock(sourceID)
        #expect(WorkshopPolicy.state(of: fixture.session.card(sourceID)!, in: fixture.session.document) == .locked)
        #expect(WorkshopPolicy.state(of: fixture.session.card(pendingID)!, in: fixture.session.document) == .needsReview)
        var lockWasPresent = false
        let client = RevisionQueueClient(ids: fixture.ids)
        client.onDraftCall = { lockWasPresent = fixture.session.card(sourceID)?.activeLockID != nil }
        fixture.session.startCardRevision(sourceIDs: [sourceID], targetIDs: [targetID], instruction: "改变方向", mode: .directionChange, client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }
        #expect(lockWasPresent)
        #expect(fixture.session.revisionBatch?.isDirectionChange == true)
        for id in fixture.ids { fixture.session.setRevisionReviewed(cardID: id, reviewed: true) }
        #expect(throws: WorkbenchError.self) { try fixture.session.applyCardRevision(allowUnlock: true) }
        try fixture.session.applyCardRevision(allowUnlock: true, lockAfterApplying: true)
        #expect(fixture.session.revisionStatus.contains("重新锁定"))
        #expect(fixture.session.document.directionDecisions?.last?.outcome == .adopted)
        #expect(fixture.session.card(sourceID)?.versions.count == 3)
        #expect(fixture.session.card(targetID)?.versions.count == 1)
        #expect(fixture.session.card(sourceID)?.activeLockID != nil)
        #expect(fixture.session.card(targetID)?.activeLockID != nil)
        #expect(WorkshopPolicy.state(of: fixture.session.card(sourceID)!, in: fixture.session.document) == .locked)
        #expect(WorkshopPolicy.state(of: fixture.session.card(targetID)!, in: fixture.session.document) == .locked)
        #expect(WorkshopPolicy.state(of: fixture.session.card(pendingID)!, in: fixture.session.document) == .needsReview)
    }

    @Test func directionRelockFailureIsAtomicAndLeavesUnselectedDependentNeedsReview() async throws {
        let fixture = try makeSession(cardCount: 4)
        defer { fixture.cleanup() }
        let sourceID = fixture.ids[0], selectedID = fixture.ids[1], pendingID = fixture.ids[2], downstreamID = fixture.ids[3]
        try fixture.session.setLinks(selectedID, links: [WorkshopLink(sourceID: pendingID, role: .basis)])
        try fixture.session.setLinks(downstreamID, links: [WorkshopLink(sourceID: sourceID, role: .basis)])
        try fixture.session.edit(sourceID, text: "方向新稿")
        try fixture.session.lock(sourceID)
        try fixture.session.lock(downstreamID)
        let originals = Dictionary(uniqueKeysWithValues: fixture.ids.map { ($0, fixture.session.card($0)!.draft) })
        let client = RevisionQueueClient(ids: fixture.ids)
        fixture.session.startCardRevision(sourceIDs: [sourceID], targetIDs: [selectedID], instruction: "方向变更", mode: .directionChange, client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }
        fixture.session.setRevisionReviewed(cardID: sourceID, reviewed: true)
        fixture.session.setRevisionReviewed(cardID: selectedID, reviewed: true)
        #expect(throws: WorkbenchError.self) { try fixture.session.applyCardRevision(lockAfterApplying: true) }
        #expect(fixture.session.idsAndDrafts() == originals)
        #expect(fixture.session.document.directionDecisions == nil)
        #expect(WorkshopPolicy.state(of: fixture.session.card(downstreamID)!, in: fixture.session.document) == .locked)
    }

    @Test func staleDirectionChangeCannotBeRejectedAndKeptOriginalIsDurableAndIdempotent() async throws {
        let fixture = try makeSession(cardCount: 2)
        defer { fixture.cleanup() }
        let sourceID = fixture.ids[0], targetID = fixture.ids[1]
        let client = RevisionQueueClient(ids: fixture.ids)
        fixture.session.startCardRevision(sourceIDs: [sourceID], targetIDs: [targetID], instruction: "试探方向", mode: .directionChange, client: client, reviewClient: client)
        try await waitUntil { !fixture.session.optimizingCards }
        try fixture.session.edit(sourceID, text: "新证据")
        #expect(throws: WorkbenchError.self) { try fixture.session.keepOriginalDirectionChange() }
        #expect(fixture.session.document.directionDecisions == nil)
        #expect(fixture.session.revisionBatch != nil)
        // Rebuild a fresh proposal, then reject it and reload the persisted decision.
        let currentOriginals = Dictionary(uniqueKeysWithValues: fixture.ids.map { ($0, fixture.session.card($0)!.draft) })
        try fixture.session.discardCardRevision()
        let second = RevisionQueueClient(ids: fixture.ids)
        fixture.session.startCardRevision(sourceIDs: [sourceID], targetIDs: [targetID], instruction: "保留原方向", mode: .directionChange, client: second, reviewClient: second)
        try await waitUntil { !fixture.session.optimizingCards }
        try fixture.session.keepOriginalDirectionChange()
        try fixture.session.keepOriginalDirectionChange()
        #expect(fixture.session.document.cards.filter { currentOriginals[$0.id] == $0.draft }.count == 2)
        #expect(fixture.session.document.directionDecisions?.count == 1)
        let restored = try WorkshopSession(projectID: fixture.projectID, store: fixture.store)
        #expect(restored.document.directionDecisions?.count == 1)
        #expect(restored.document.directionDecisions?.first?.outcome == .keptOriginal)
    }

    @Test func oldBatchWithoutModeDecodesAsPropagation() throws {
        let fixture = try makeSession(cardCount: 1)
        defer { fixture.cleanup() }
        let item = WorkshopRevisionItem(before: WorkshopCardSnapshot(fixture.session.card(fixture.ids[0])!))
        let batch = WorkshopRevisionBatch(id: UUID(), projectID: fixture.projectID, createdAt: .now,
            sourceIDs: fixture.ids, changes: [], instruction: "旧格式", contextFingerprint: "x", items: [item])
        let encoded = try JSONEncoder().encode(batch)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "mode")
        let data = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(WorkshopRevisionBatch.self, from: data)
        #expect(decoded.mode == .propagation)
        #expect(!decoded.isDirectionChange)
    }

    @Test func crashRecoveryWithPersistedKeptOriginalDisablesApplyAndResume() throws {
        let fixture = try makeSession(cardCount: 1)
        defer { fixture.cleanup() }
        let id = fixture.ids[0]
        let item = WorkshopRevisionItem(before: WorkshopCardSnapshot(fixture.session.card(id)! ), proposal: "候选")
        var batch = WorkshopRevisionBatch(id: UUID(), projectID: fixture.projectID, mode: .directionChange,
            createdAt: .now, sourceIDs: [id], changes: [], instruction: "保留方向",
            contextFingerprint: try fixture.session.cardRevisionFingerprint(), items: [item])
        batch.status = .awaitingReview
        _ = try WorkshopRevisionStore.write(batch, store: fixture.store, expectedRevision: nil)
        var document = fixture.session.document
        document.directionDecisions = [WorkshopDirectionDecision(id: batch.id, instruction: batch.instruction,
            sourceIDs: batch.sourceIDs, outcome: .keptOriginal, createdAt: .now)]
        try WorkshopStore.save(document, store: fixture.store, expectedRevision: document.revision)

        let restored = try WorkshopSession(projectID: fixture.projectID, store: fixture.store)
        #expect(restored.revisionBatch?.status == .cancelled)
        #expect(throws: WorkbenchError.self) { try restored.applyCardRevision(allowUnlock: true, lockAfterApplying: true) }
        let client = RevisionQueueClient(ids: [id])
        restored.resumeCardRevision(client: client, reviewClient: client)
        #expect(!restored.revisionError.isEmpty)
    }

    @Test func directionDecisionContextIsBoundedAndExplainsReopenRule() throws {
        let fixture = try makeSession(cardCount: 1)
        defer { fixture.cleanup() }
        var document = fixture.session.document
        document.directionDecisions = (0..<10).map { index in
            WorkshopDirectionDecision(id: UUID(), instruction: "方向 \(index)", sourceIDs: fixture.ids,
                outcome: index.isMultiple(of: 2) ? .adopted : .keptOriginal, createdAt: .now)
        }
        let context = WorkshopDirectionChange.decisionContext(document: document)
        #expect(context.components(separatedBy: "\n").count == 8)
        #expect(context.contains("除非作者明确重开或出现新证据"))
        #expect(context.contains("未来仍可因新证据或作者明确重开而修改"))
        #expect(!context.contains("方向 0"))
    }

    private struct Fixture {
        let projectID: UUID
        let store: LockedBundleStore
        let session: WorkshopSession
        let ids: [UUID]
        func cleanup() { try? FileManager.default.removeItem(at: store.root) }
    }

    private func makeSession(cardCount: Int) throws -> Fixture {
        let projectID = UUID()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let session = try WorkshopSession(projectID: projectID, store: store)
        var ids: [UUID] = []
        for index in 0..<cardCount {
            let id = try session.add(index == 0 ? .characters : .events)
            try session.edit(id, text: "原稿 \(index)")
            ids.append(id)
        }
        return Fixture(projectID: projectID, store: store, session: session, ids: ids)
    }

    private func waitUntil(_ predicate: @escaping @MainActor () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while clock.now < deadline {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("异步工作流在有界等待内未完成")
    }
}

private extension WorkshopSession {
    func idsAndDrafts() -> [UUID: String] {
        Dictionary(uniqueKeysWithValues: document.cards.map { ($0.id, $0.draft) })
    }
}

@MainActor
private final class RevisionQueueClient: StoryAICompleting {
    let ids: [UUID]
    var blockFirstReview: Bool
    var holdReview = false
    var generatedIDs: [UUID] = []
    var reviewCount = 0
    var onDraftCall: (() throws -> Void)?

    init(ids: [UUID], blockFirstReview: Bool = false, holdReview: Bool = false) {
        self.ids = ids
        self.blockFirstReview = blockFirstReview
        self.holdReview = holdReview
    }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?) async throws -> StoryAICompletion {
        if task == .workshopBatchDraft {
            let targetLine = input.components(separatedBy: "目标卡片ID：").dropFirst().first?.split(separator: "\n").first.map(String.init) ?? ""
            guard let id = ids.first(where: { targetLine.contains($0.uuidString) }) else {
                throw WorkbenchError.message("测试客户端无法识别目标卡片")
            }
            try onDraftCall?()
            generatedIDs.append(id)
            let content = "{\"cardID\":\"\(id.uuidString)\",\"reply\":\"已整理\",\"proposal\":\"候选-\(id.uuidString.prefix(4))\"}"
            return StoryAICompletion(content: content, usage: .zero, task: task)
        }
        reviewCount += 1
        if holdReview {
            while holdReview { try await Task.sleep(for: .milliseconds(1)) }
        }
        let candidatePrefix = input.components(separatedBy: "当前候选前缀（必须逐项核对）：").dropFirst().first
            .map { $0.components(separatedBy: "现有卡片与锁定事实").first ?? $0 } ?? input
        let checked = ids.filter { candidatePrefix.contains($0.uuidString) }
        let blocked = blockFirstReview && reviewCount == 1
        let verdict = blocked ? "block" : "pass"
        let status = blocked ? "block" : "pass"
        let checks = WorkshopRevisionReview.dimensions.map { "{\"dimension\":\"\($0)\",\"status\":\"\(status)\",\"reason\":\"测试\"}" }.joined(separator: ",")
        let content = "{\"verdict\":\"\(verdict)\",\"checkedCardIDs\":[\(checked.map { "\"\($0.uuidString)\"" }.joined(separator: ","))],\"checks\":[\(checks)],\"findings\":[]}"
        return StoryAICompletion(content: content, usage: .zero, task: task)
    }
}
