import Foundation
import Testing
@testable import StoryMentor

/// Real saved candidates and reference stores, without a model or an editor.
/// The apply spy is the boundary at which formal text would otherwise change.
@MainActor
struct CreativeReferenceFreshnessTests {
    @Test func adoptionRechecksMaterialsAndAcknowledgementOnlyCoversTheReviewedState() throws {
        let fixture = try ReferenceFreshnessFixture()
        defer { fixture.cleanup() }
        let session = try fixture.readySession()
        session.refreshReferenceState()
        #expect(session.canAdopt)

        try fixture.changeMaterial(to: "林乔已知道电话来自未来。")
        // No UI refresh: the commit itself must catch the change.
        fixture.adopt(using: session)
        #expect(fixture.writes == 0)
        #expect(fixture.current.first?.text == fixture.source.text)
        #expect(session.referenceReviewRequired)
        #expect(!session.referenceChanges.isEmpty)
        #expect(!session.sourceHasChanged)
        #expect(!session.canAdopt)

        session.acknowledgeReferenceChanges()
        #expect(!session.referenceReviewRequired)
        #expect(session.canAdopt)

        try fixture.changeMaterial(to: "林乔知道来电者身份，但不能告诉对方。")
        // A confirmation for the previously displayed state cannot also
        // approve a change that happened just before the click.
        session.acknowledgeReferenceChanges()
        #expect(session.referenceReviewRequired)
        fixture.adopt(using: session)
        #expect(fixture.writes == 0)
        #expect(session.referenceReviewRequired)
        #expect(!session.canAdopt)

        session.acknowledgeReferenceChanges()
        fixture.adopt(using: session)
        #expect(fixture.writes == 1)
        #expect(session.isApplied)
        #expect(fixture.current.first?.text == fixture.replacement)
    }

    @Test func onlyApplicableAuthorDecisionsInvalidateTheCandidate() throws {
        let fixture = try ReferenceFreshnessFixture()
        defer { fixture.cleanup() }
        let session = try fixture.readySession()

        let elsewhere = CreativeAuthorDecision(projectID: fixture.projectID,
            scope: .document(UUID()), text: "另一集的雨已经停了。")
        try CreativeAuthorDecisionStore.save(elsewhere, projectID: fixture.projectID, store: fixture.store)
        session.refreshReferenceState()
        #expect(!session.referenceReviewRequired)
        #expect(session.canAdopt)

        let decision = CreativeAuthorDecision(projectID: fixture.projectID,
            scope: .document(fixture.source.documentID), text: "这场不要让她透露来电者身份。")
        try CreativeAuthorDecisionStore.save(decision, projectID: fixture.projectID, store: fixture.store)
        session.refreshReferenceState()
        #expect(session.referenceReviewRequired)
        #expect(!session.referenceChanges.isEmpty)
        #expect(!session.canAdopt)

        session.acknowledgeReferenceChanges()
        #expect(session.canAdopt)
        try CreativeAuthorDecisionStore.remove(id: decision.id, projectID: fixture.projectID, store: fixture.store)
        session.refreshReferenceState()
        // Removing the added decision restores the exact generation basis.
        #expect(!session.referenceReviewRequired)
        #expect(session.canAdopt)

        let differentDecision = CreativeAuthorDecision(projectID: fixture.projectID,
            scope: .document(fixture.source.documentID), text: "她可以透露身份，但不解释电话号码。")
        try CreativeAuthorDecisionStore.save(differentDecision, projectID: fixture.projectID, store: fixture.store)
        // Without a refresh from the view, adoption still checks the new state.
        fixture.adopt(using: session)
        #expect(fixture.writes == 0)
        #expect(session.referenceReviewRequired)
    }

    @Test func referenceRetryKeepsTheOriginalBranchScopeAndWritingConstraints() throws {
        let fixture = try ReferenceFreshnessFixture()
        defer { fixture.cleanup() }
        let goal = CreativeWritingGoal(kind: .continuation, stopAt: "写到她主动挂断电话")
        let session = try fixture.readySession(mode: .restructure,
            preservations: ["保持她仍在门前。", "不要解释电话的来源。"], writingGoal: goal)
        defer { session.stop() }
        let original = try #require(session.branch)
        try fixture.changeMaterial(to: "她听出了自己的声音，但还不知道原因。")
        session.refreshReferenceState()
        #expect(session.referenceReviewRequired)

        let settings = AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: try #require(URL(string: "https://example.invalid")), model: "test", thinkingEnabled: false))
        // This test never yields the main actor: the request task cannot start
        // before stop cancels it, so no provider or network call is made.
        session.retryWithCurrentReferences(settings: settings)
        let retry = try #require(session.branch)
        #expect(session.isSending)
        #expect(retry.status == .generating)
        #expect(retry.id == original.id)
        #expect(retry.intent.id == original.intent.id)
        #expect(retry.intent.scope == original.intent.scope)
        #expect(retry.intent.preservations == original.intent.preservations)
        #expect(retry.intent.writingGoal == goal)
        #expect(retry.intent.mode == .restructure)
        #expect(session.writingGoal == goal)
        #expect(session.mode == .restructure)
        #expect(session.preservationDraft == original.intent.preservations.joined(separator: "\n"))
        #expect(session.stopAtDraft == goal.stopAt)
        #expect(session.capturedRange == original.intent.scope.first?.range)
        #expect(session.candidateDraft == fixture.replacement)
        #expect(fixture.writes == 0)

        session.stop()
        #expect(!session.isSending)
        #expect(session.branch?.id == original.id)
        #expect(session.branch?.requestID == nil)
    }

    @Test func anOutlineEditInvalidatesWithoutAChangeToTypedMaterials() throws {
        let fixture = try ReferenceFreshnessFixture()
        defer { fixture.cleanup() }
        let session = try fixture.readySession()
        let originalMaterials = try StoryMaterialCatalog.current(store: fixture.store, episode: 1)

        fixture.plan.beats[1].body = "她先把电话递给他，再离开。"
        try SeriesStoryPlanStore.write(fixture.plan, store: fixture.store)
        #expect(try StoryMaterialCatalog.current(store: fixture.store, episode: 1) == originalMaterials)
        session.refreshReferenceState()

        #expect(session.referenceReviewRequired)
        #expect(!session.referenceChanges.isEmpty)
        fixture.adopt(using: session)
        #expect(fixture.writes == 0)
    }

    @Test func aNewStoryMemoryNoteRequiresAnotherReview() throws {
        let fixture = try ReferenceFreshnessFixture()
        defer { fixture.cleanup() }
        let session = try fixture.readySession()
        let note = CreativeStoryNote(projectID: fixture.projectID,
            scope: .project(fixture.projectID), kind: .planned, text: "留到下一集才揭示电话号码的来源。")
        try CreativeStoryMemoryStore.save(
            CreativeStoryMemorySnapshot(projectID: fixture.projectID, notes: [note]),
            store: fixture.store, expectedRevision: 0)

        session.refreshReferenceState()
        #expect(session.referenceReviewRequired)
        #expect(!session.canAdopt)
        #expect(!session.referenceChanges.isEmpty)
        #expect(session.candidateDraft == fixture.replacement)
    }

    @Test func aLegacyCandidateRemainsReadableButNeedsExplicitReferenceReview() throws {
        let fixture = try ReferenceFreshnessFixture()
        defer { fixture.cleanup() }
        let session = try fixture.readySession(includeContextRecord: false)
        session.refreshReferenceState()

        #expect(session.contextRecord == nil)
        #expect(session.candidateDraft == fixture.replacement)
        #expect(session.hasCandidate)
        #expect(session.canContinue)
        #expect(session.referenceReviewRequired)
        #expect(!session.canAdopt)
        fixture.adopt(using: session)
        #expect(fixture.writes == 0)

        session.acknowledgeReferenceChanges()
        #expect(session.canAdopt)
        fixture.adopt(using: session)
        #expect(fixture.writes == 1)
        #expect(session.isApplied)
    }

    @Test func unreadableReferenceFileCannotBeAcknowledgedOrCommitted() throws {
        let fixture = try ReferenceFreshnessFixture()
        defer { fixture.cleanup() }
        let session = try fixture.readySession()
        try fixture.changeMaterial(to: "她已经认出电话中的声音。")
        session.refreshReferenceState()
        session.acknowledgeReferenceChanges()
        #expect(session.canAdopt)

        try fixture.store.write("not valid json", to: SeriesStoryPlanStore.path)
        session.refreshReferenceState()
        #expect(!session.referenceCheckError.isEmpty)
        #expect(!session.canAdopt)
        session.acknowledgeReferenceChanges()
        #expect(!session.referenceCheckError.isEmpty)
        #expect(!session.canAdopt)
        fixture.adopt(using: session)
        #expect(fixture.writes == 0)
        #expect(fixture.current.first?.text == fixture.source.text)
    }

    @Test func undoStillRestoresFormalTextAfterReferencesChange() throws {
        let fixture = try ReferenceFreshnessFixture()
        defer { fixture.cleanup() }
        let session = try fixture.readySession()
        fixture.adopt(using: session)
        #expect(session.isApplied)
        #expect(fixture.writes == 1)

        try fixture.changeMaterial(to: "她不再持有钥匙。")
        session.refreshReferenceState()
        #expect(session.canUndo)
        session.undo(currentDocuments: { fixture.current }, apply: { try fixture.apply($0) })

        #expect(fixture.writes == 2)
        #expect(session.isReverted)
        #expect(fixture.current.first?.text == fixture.source.text)
        #expect(session.candidateDraft == fixture.replacement)
    }
}

@MainActor
private final class ReferenceFreshnessFixture {
    let projectID = UUID()
    let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let source = CreativeDocumentSnapshot(documentID: UUID(), title: "第1集", text: "她站在门前。")
    let replacement = "她把钥匙放在门边。"
    var plan = ScreenplayStoryPlan()
    var current: [CreativeDocumentSnapshot] = []
    private(set) var writes = 0

    init() throws {
        let person = ScreenplayBeat(title: "林乔", body: "她尚不知道来电者身份。",
                                   templateAreaRaw: WorkshopArea.characters.rawValue)
        let outline = ScreenplayBeat(title: "门口试探", body: "她放下钥匙，等对方回答。")
        plan.beats = [person, outline]
        plan.timeline = [ScreenplayTimelineSlot(beatID: outline.id, episode: 1)]
        try SeriesStoryPlanStore.write(plan, store: store)
        current = [source]
    }

    func readySession(includeContextRecord: Bool = true, mode: CreativeRevisionMode = .refine,
                      preservations: [String] = [], writingGoal: CreativeWritingGoal? = nil) throws -> CreativeRevisionSession {
        let range = CreativeTextRange(writingGoal == nil
            ? NSRange(location: 0, length: source.text.utf16.count)
            : NSRange(location: source.text.utf16.count, length: 0))
        let intent = CreativeIntent(projectID: projectID, instruction: "让动作更具体。", mode: mode,
            scope: [CreativeWriteScope(documentID: source.documentID, range: range)],
            preservations: preservations, writingGoal: writingGoal,
            storyMaterials: try StoryMaterialCatalog.current(store: store, episode: 1),
            episodePlan: try StoryMaterialCatalog.episodePlan(store: store, episode: 1))
        let initial = CreativeRevisionBranch(projectID: projectID, documentID: source.documentID,
                                            sourceDocuments: [source], intent: intent)
        var branch = try CreativeRevisionStore.save(initial, store: store, expectedRevision: nil)
        branch = try save(CreativeRevisionPolicy.beginGeneration(branch, requestText: intent.instruction))
        let requestID = try #require(branch.requestID)
        let change = try CreativeRevisionPolicy.replacementChangeSet(intent: intent, sources: [source],
            documentID: source.documentID, range: range, replacement: replacement)
        branch = try save(CreativeRevisionPolicy.appendCandidate(branch, changeSet: change,
            reply: "把选择落在动作上。", source: .ai, requestID: requestID))
        if includeContextRecord {
            let message = try #require(branch.messages.last { $0.role == .assistant })
            let record = CreativeSessionContextRecord(projectID: projectID, documentID: source.documentID,
                branchID: branch.id, candidateRevisionID: branch.activeRevisionID, requestID: requestID,
                createdAt: .now, contextFingerprint: "reference-freshness-fixture", evidence: [],
                coverage: .init(totalDocuments: 1, readDocuments: 1, completeDocuments: 1),
                requestIntent: intent, inheritedReadDocumentIDs: [source.documentID], kind: .candidate,
                assistantMessageID: message.id, reply: message.text)
            try CreativeSessionContextStore.save(record, store: store)
        }
        let session = CreativeRevisionSession(projectID: projectID, documentID: source.documentID, store: store)
        session.episodeOrdinal = 1
        try session.restore(currentDocuments: current)
        return session
    }

    func changeMaterial(to text: String) throws {
        plan.beats[0].body = text
        try SeriesStoryPlanStore.write(plan, store: store)
    }

    func adopt(using session: CreativeRevisionSession) {
        session.adopt(currentDocuments: { self.current }, apply: { try self.apply($0) })
    }

    func apply(_ change: CreativePreparedChange) throws {
        let after = try #require(change.resultTexts[source.documentID])
        current = [CreativeDocumentSnapshot(documentID: source.documentID, title: source.title, text: after)]
        writes += 1
    }

    private func save(_ branch: CreativeRevisionBranch) throws -> CreativeRevisionBranch {
        try CreativeRevisionStore.save(branch, store: store, expectedRevision: branch.revision)
    }

    func cleanup() {
        _ = CreativeSessionRecoveryCache.take(projectID: projectID, documentID: source.documentID)
        try? FileManager.default.removeItem(at: store.root)
    }
}
