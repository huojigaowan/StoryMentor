import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkshopGlobalPolicyTests {
    @Test(arguments: [WorkshopArea.premise, .theme, .conflict, .rule, .ending])
    func everyConfiguredGlobalAreaFinalizes(_ area: WorkshopArea) throws {
        let fixture = try makeSession(area: area)
        defer { fixture.cleanup() }
        try fixture.session.edit(fixture.id, text: "全局定案")
        try fixture.session.lock(fixture.id)
        #expect(WorkshopGlobalPolicy.isFinalized(fixture.session.card(fixture.id)!))
        #expect(throws: WorkbenchError.self) { try fixture.session.unlock(fixture.id) }
    }

    @Test func configuredGlobalAreasAreExplicit() {
        #expect(WorkshopGlobalPolicy.isGlobal(area: .premise))
        #expect(WorkshopGlobalPolicy.isGlobal(area: .theme))
        #expect(WorkshopGlobalPolicy.isGlobal(area: .conflict))
        #expect(WorkshopGlobalPolicy.isGlobal(area: .rule))
        #expect(WorkshopGlobalPolicy.isGlobal(area: .ending))
        #expect(!WorkshopGlobalPolicy.isGlobal(area: .synopsis))
        #expect(!WorkshopGlobalPolicy.isGlobal(area: .characters))
    }

    @Test func finalizedGlobalCannotBeEditedUnlockedOrArchived() throws {
        let fixture = try makeSession(area: .premise)
        defer { fixture.cleanup() }
        try fixture.session.edit(fixture.id, text: "原始前提")
        try fixture.session.lock(fixture.id)
        let versionCount = try #require(fixture.session.card(fixture.id)?.versions.count)

        #expect(throws: WorkbenchError.self) { try fixture.session.edit(fixture.id, text: "改写前提") }
        #expect(throws: WorkbenchError.self) { try fixture.session.unlock(fixture.id) }
        #expect(throws: WorkbenchError.self) { try fixture.session.archive(fixture.id, archived: true) }
        #expect(fixture.session.card(fixture.id)?.draft == "原始前提")
        #expect(fixture.session.card(fixture.id)?.versions.count == versionCount)
    }

    @Test func duplicateLockOnFinalizedGlobalIsIdempotent() throws {
        let fixture = try makeSession(area: .theme)
        defer { fixture.cleanup() }
        try fixture.session.edit(fixture.id, text: "主题问题")
        try fixture.session.lock(fixture.id)
        let first = try #require(fixture.session.card(fixture.id)?.activeLockID)
        let count = try #require(fixture.session.card(fixture.id)?.versions.count)
        try fixture.session.lock(fixture.id)
        #expect(fixture.session.card(fixture.id)?.activeLockID == first)
        #expect(fixture.session.card(fixture.id)?.versions.count == count)
    }

    @Test func unlockedGlobalCanBeEditedAndLockedOnce() throws {
        let fixture = try makeSession(area: .premise)
        defer { fixture.cleanup() }
        try fixture.session.edit(fixture.id, text: "尚未定案")
        #expect(fixture.session.card(fixture.id)?.activeLockID == nil)
        try fixture.session.edit(fixture.id, text: "现在定案")
        try fixture.session.lock(fixture.id)
        #expect(fixture.session.card(fixture.id)?.draft == "现在定案")
        #expect(fixture.session.card(fixture.id)?.activeLockID != nil)
    }

    @Test func ordinaryCardCanStillBeUnlocked() throws {
        let fixture = try makeSession(area: .characters)
        defer { fixture.cleanup() }
        try fixture.session.edit(fixture.id, text: "人物事实")
        try fixture.session.lock(fixture.id)
        try fixture.session.unlock(fixture.id)
        #expect(fixture.session.card(fixture.id)?.activeLockID == nil)
    }

    @Test func discussionMessagesRemainWritableAfterGlobalFinalization() throws {
        let fixture = try makeSession(area: .premise)
        defer { fixture.cleanup() }
        try fixture.session.edit(fixture.id, text: "已定案前提")
        try fixture.session.lock(fixture.id)
        try fixture.session.change { document in
            document.cards[0].messages.append(.init(role: "user", text: "讨论记录"))
        }
        #expect(fixture.session.card(fixture.id)?.messages.last?.text == "讨论记录")
        #expect(fixture.session.card(fixture.id)?.activeLockID != nil)
    }

    @Test func persistenceBoundaryRejectsFixedFieldTampering() throws {
        let fixture = try makeSession(area: .theme)
        defer { fixture.cleanup() }
        try fixture.session.edit(fixture.id, text: "锁定主题")
        try fixture.session.lock(fixture.id)
        var tampered = fixture.session.document
        tampered.cards[0].draft = "绕过 session 的改写"
        #expect(throws: WorkbenchError.self) {
            try WorkshopStore.save(tampered, store: fixture.store, expectedRevision: fixture.session.document.revision)
        }
        let reloaded = try #require(try WorkshopStore.existing(fixture.store))
        #expect(reloaded.cards[0].draft == "锁定主题")
    }

    @Test func persistenceBoundaryRejectsTamperingButLetsTheLockRetire() throws {
        let fixture = try makeSession(area: .theme)
        defer { fixture.cleanup() }
        try fixture.session.edit(fixture.id, text: "锁定主题")
        try fixture.session.lock(fixture.id)

        var removed = fixture.session.document
        removed.cards.removeAll { $0.id == fixture.id }
        #expect(throws: WorkbenchError.self) {
            try WorkshopStore.save(removed, store: fixture.store, expectedRevision: fixture.session.document.revision)
        }

        let encoded = try JSONEncoder().encode(fixture.session.document)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var cards = try #require(object["cards"] as? [[String: Any]])
        cards[0]["area"] = WorkshopArea.characters.rawValue
        object["cards"] = cards
        let changedTypeData = try JSONSerialization.data(withJSONObject: object)
        let changedType = try JSONDecoder().decode(StoryWorkshop.self, from: changedTypeData)
        #expect(throws: WorkbenchError.self) {
            try WorkshopStore.save(changedType, store: fixture.store, expectedRevision: fixture.session.document.revision)
        }

        // Clearing the lock cannot carry other changes with it.
        var rewritten = fixture.session.document
        rewritten.cards[0].activeLockID = nil
        rewritten.cards[0].draft = "偷偷改过的主题"
        #expect(throws: WorkbenchError.self) {
            try WorkshopStore.save(rewritten, store: fixture.store, expectedRevision: fixture.session.document.revision)
        }

        // 资料 has no locks any more: retiring this one, card unchanged, goes through.
        var retired = fixture.session.document
        retired.cards[0].activeLockID = nil
        try WorkshopStore.save(retired, store: fixture.store, expectedRevision: fixture.session.document.revision)
        #expect(try WorkshopStore.existing(fixture.store)?.cards[0].draft == "锁定主题")
    }

    @Test func oldAwaitingBatchCannotApplyGlobalWithAllowUnlock() throws {
        let fixture = try makeSession(area: .theme)
        defer { fixture.cleanup() }
        try fixture.session.edit(fixture.id, text: "锁定主题")
        try fixture.session.lock(fixture.id)
        var candidate = WorkshopRevisionItem(before: WorkshopCardSnapshot(fixture.session.card(fixture.id)!))
        candidate.proposal = "绕过全局锁的候选"
        candidate.reviewed = true
        let review = passingReview(ids: [fixture.id])
        var batch = WorkshopRevisionBatch(id: UUID(), projectID: fixture.projectID, createdAt: .now,
            sourceIDs: [fixture.id], changes: [], instruction: "旧批次", contextFingerprint: try fixture.session.cardRevisionFingerprint(), items: [candidate])
        batch.status = .awaitingReview
        batch.review = review
        batch.checkedCount = 1
        batch.reviewedCandidateHash = WorkshopRevisionBatch.candidateHash(batch.items)
        batch.finalReviewHash = batch.reviewedCandidateHash
        batch.perItemReviews = [fixture.id: review]
        batch.perItemReviewHashes = [fixture.id: WorkshopRevisionBatch.candidateHash([candidate])]
        _ = try WorkshopRevisionStore.write(batch, store: fixture.store, expectedRevision: nil)
        fixture.session.revisionBatch = batch

        #expect(throws: WorkbenchError.self) { try fixture.session.applyCardRevision(allowUnlock: true) }
        #expect(fixture.session.card(fixture.id)?.draft == "锁定主题")
        #expect(fixture.session.card(fixture.id)?.activeLockID != nil)
        #expect(fixture.session.revisionBatch?.status == .awaitingReview)
    }

    @Test func globalLockRejectsMutableNonGlobalBasis() throws {
        let fixture = try makeSession(area: .premise)
        defer { fixture.cleanup() }
        let localID = try fixture.session.add(.characters)
        try fixture.session.edit(localID, text: "局部人物")
        try fixture.session.lock(localID)
        try fixture.session.setLinks(fixture.id, links: [WorkshopLink(sourceID: localID, role: .basis)])
        #expect(throws: WorkbenchError.self) { try fixture.session.lock(fixture.id) }
        #expect(fixture.session.card(fixture.id)?.activeLockID == nil)
    }

    @Test func persistenceRejectsNewFinalizedGlobalWithLocalBasis() throws {
        let fixture = try makeSession(area: .characters)
        defer { fixture.cleanup() }
        try fixture.session.edit(fixture.id, text: "局部人物")
        try fixture.session.lock(fixture.id)

        var document = fixture.session.document
        var global = WorkshopCard(area: .theme, title: "追加主题")
        global.draft = "追加主题内容"
        global.links = [.init(sourceID: fixture.id, role: .basis)]
        document.cards.append(global)
        let globalIndex = document.cards.count - 1
        let dependencyHash = WorkshopPolicy.dependencyHash(for: document.cards[globalIndex], in: document)
        let version = WorkshopLockVersion(id: UUID(), number: 1, title: global.title, text: global.draft,
            episodeOrdinal: 1, dependencyHash: dependencyHash,
            contentHash: LockedBundleStore.hash(global.title + "|1|" + global.draft + dependencyHash), createdAt: .now)
        document.cards[globalIndex].versions = [version]
        document.cards[globalIndex].activeLockID = version.id
        #expect(throws: WorkbenchError.self) {
            try WorkshopStore.save(document, store: fixture.store, expectedRevision: fixture.session.document.revision)
        }
    }

    @Test func firstSchemaTwoSaveRejectsFinalizedGlobalWithLocalBasis() throws {
        let projectID = UUID()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let local = WorkshopCard(area: .characters, title: "局部人物")
        var document = StoryWorkshop(projectID: projectID, cards: [local], spec: SeriesPlanSpec(episodeCount: 1, ending: ""))
        document.cards[0].draft = "局部人物内容"
        let localHash = WorkshopPolicy.dependencyHash(for: document.cards[0], in: document)
        let localVersion = WorkshopLockVersion(id: UUID(), number: 1, title: local.title, text: local.draft,
            episodeOrdinal: 1, dependencyHash: localHash,
            contentHash: LockedBundleStore.hash(local.title + "|1|" + local.draft + localHash), createdAt: .now)
        document.cards[0].versions = [localVersion]
        document.cards[0].activeLockID = localVersion.id
        var global = WorkshopCard(area: .theme, title: "首个主题")
        global.draft = "首个主题内容"
        global.links = [.init(sourceID: local.id, role: .basis)]
        document.cards.append(global)
        let globalIndex = 1
        let globalHash = WorkshopPolicy.dependencyHash(for: document.cards[globalIndex], in: document)
        let globalVersion = WorkshopLockVersion(id: UUID(), number: 1, title: global.title, text: global.draft,
            episodeOrdinal: 1, dependencyHash: globalHash,
            contentHash: LockedBundleStore.hash(global.title + "|1|" + global.draft + globalHash), createdAt: .now)
        document.cards[globalIndex].versions = [globalVersion]
        document.cards[globalIndex].activeLockID = globalVersion.id
        #expect(throws: WorkbenchError.self) { try WorkshopStore.save(document, store: store, expectedRevision: nil) }
    }

    @Test func revisionStartRejectsFinalizedGlobalBeforeAI() throws {
        let fixture = try makeSession(area: .premise)
        defer { fixture.cleanup() }
        try fixture.session.edit(fixture.id, text: "根前提")
        try fixture.session.lock(fixture.id)
        let client = NoopGlobalRevisionClient()
        fixture.session.startCardRevision(sourceIDs: [fixture.id], targetIDs: [fixture.id], instruction: "替换", client: client, reviewClient: client)
        #expect(fixture.session.revisionBatch == nil)
        #expect(fixture.session.revisionError.contains("全局前提"))
        #expect(client.called == false)
    }

    private struct Fixture {
        let projectID: UUID
        let store: LockedBundleStore
        let session: WorkshopSession
        let id: UUID
        func cleanup() { try? FileManager.default.removeItem(at: store.root) }
    }

    private func makeSession(area: WorkshopArea) throws -> Fixture {
        let projectID = UUID()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let session = try WorkshopSession(projectID: projectID, store: store)
        let id = try session.add(area)
        return Fixture(projectID: projectID, store: store, session: session, id: id)
    }

    private func passingReview(ids: [UUID]) -> WorkshopRevisionReview {
        WorkshopRevisionReview(verdict: "pass", checkedCardIDs: ids,
            checks: WorkshopRevisionReview.dimensions.map { ConsistencyCheck(dimension: $0, status: "pass", reason: "测试通过") }, findings: [])
    }
}

@MainActor
private final class NoopGlobalRevisionClient: StoryAICompleting {
    var called = false

    func perform(task: StoryAITask, input: String, store: LockedBundleStore, revising: LockKind?) async throws -> StoryAICompletion {
        called = true
        throw WorkbenchError.message("不应调用 AI")
    }
}
