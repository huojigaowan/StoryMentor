import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct ProjectRevisionBatchTests {
    private func store() throws -> LockedBundleStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return LockedBundleStore(root: root)
    }

    private func report(projectID: UUID, sheetID: UUID, text: String, quote: String,
                        note: String = "让动作更具体。", id: String = "review-1") -> ProjectReviewResult {
        ProjectReviewResult(stepID: id, title: "第一章",
            referenceURL: UnifiedDocumentReference(kind: .librarySheet, documentID: sheetID, projectID: projectID).stableURL,
            sourceHash: LockedBundleStore.hash(text), sourceText: text, reply: note,
            evidence: [.init(sourceID: "selection", quote: quote, note: note)], createdAt: .now)
    }

    private func readySession(coordinator: ProjectRevisionBatchCoordinator, itemID: UUID,
                              sheetID: UUID, text: String, replacement: String,
                              instructionOverride: String? = nil) throws -> (LibraryAISession, LibraryAIEditorSnapshot) {
        let snapshot = try coordinator.preparedSnapshot(itemID: itemID,
            snapshot: LibraryAIEditorSnapshot(sheetID: sheetID, text: text, selection: .init(location: 0, length: 0)))
        let item = try #require(coordinator.batch.items.first { $0.id == itemID })
        let request = try LibraryAIService.prepare(action: .rewrite, sheetID: sheetID, title: item.title,
            text: text, range: snapshot.selection, instruction: instructionOverride ?? item.instruction, form: item.form)
        var trial = LibraryAITrial(request: request)
        let result = LibraryAITrial.Result(id: UUID(), createdAt: .now, reply: "试稿", proposal: replacement,
                                           provider: "test", model: "test")
        trial.results = [result]; trial.activeResultID = result.id
        trial.candidateDraft = replacement; trial.phase = .ready
        _ = try LibraryAITrialStore.save(trial, expectedRevision: nil, store: coordinator.store)
        let session = LibraryAISession(sheetID: sheetID, title: item.title, store: coordinator.store)
        session.noteSourceText(text)
        coordinator.observe(session: session, snapshot: snapshot)
        return (session, snapshot)
    }

    @Test func reportsBecomeDurableBoundedItemsAndDuplicateAddsDoNotRepeat() throws {
        let store = try store(); defer { try? FileManager.default.removeItem(at: store.root) }
        let project = UUID(), sheet = UUID()
        let source = "# 第一章\n\n她很愤怒。\n她关上门。"
        let coordinator = ProjectRevisionBatchCoordinator(projectID: project, store: store)
        let input = report(projectID: project, sheetID: sheet, text: source, quote: "她很愤怒。")
        let ids = try coordinator.add(report: input, form: .novel)
        #expect(try coordinator.add(report: input, form: .novel) == ids)
        #expect(coordinator.batch.items.count == 1)
        let reopened = ProjectRevisionBatchCoordinator(projectID: project, store: store)
        #expect(reopened.batch.items == coordinator.batch.items)
        #expect(reopened.batch.items[0].sourceExcerpt == source)
        #expect(reopened.batch.items[0].receipt == nil)
        #expect(reopened.activeItemID == nil)
    }

    @Test(arguments: [UnifiedDocumentKind.librarySheet, .screenplayScene])
    func linkedProjectsKeepReviewScopeAndNavigationOwnerDistinct(kind: UnifiedDocumentKind) throws {
        let store = try store(); defer { try? FileManager.default.removeItem(at: store.root) }
        let scope = UUID(), owner = UUID(), document = UUID()
        let reference = UnifiedDocumentReference(kind: kind, documentID: document, projectID: owner,
            anchor: kind == .screenplayScene ? "scene-" + UUID().uuidString : nil)
        var input = ProjectReviewResult(stepID: "linked", title: "关联文稿", referenceURL: reference.stableURL,
            sourceHash: LockedBundleStore.hash("原句。"), sourceText: "原句。", reply: "核对这一句。", evidence: [], createdAt: .now)
        input.reviewProjectID = scope
        let coordinator = ProjectRevisionBatchCoordinator(projectID: scope, store: store)
        let id = try #require(try coordinator.add(report: input, form: .novel).first)
        let reopened = ProjectRevisionBatchCoordinator(projectID: scope, store: store)
        #expect(reopened.readable)
        let item = try #require(reopened.batch.items.first)
        #expect(item.reference.projectID == owner)
        #expect(item.reviewProjectID == scope)
        #expect(item.reference.stableURL == reference.stableURL)
        #expect(throws: (any Error).self) {
            try reopened.preparedSnapshot(itemID: id,
                snapshot: .init(sheetID: document, text: "原句。", selection: .init(location: 0, length: 3)))
        }
        try reopened.markResolved(id)
        #expect(reopened.batch.items.first?.phase == .resolved)
    }

    @Test func ambiguousOrChangedQuotesRequireAnExplicitMatchingSelection() throws {
        let store = try store(); defer { try? FileManager.default.removeItem(at: store.root) }
        let project = UUID(), sheet = UUID()
        let source = "她沉默。她沉默。"
        let coordinator = ProjectRevisionBatchCoordinator(projectID: project, store: store)
        let id = try #require(try coordinator.add(report: report(projectID: project, sheetID: sheet,
            text: source, quote: "她沉默。"), form: .novel).first)
        #expect(throws: (any Error).self) {
            try coordinator.preparedSnapshot(itemID: id,
                snapshot: .init(sheetID: sheet, text: source, selection: .init(location: 0, length: 0)))
        }
        let snapshot = try coordinator.preparedSnapshot(itemID: id,
            snapshot: .init(sheetID: sheet, text: source, selection: .init(location: 4, length: 4)))
        #expect(snapshot.selection.location == 4)
        #expect(throws: (any Error).self) {
            try coordinator.preparedSnapshot(itemID: id,
                snapshot: .init(sheetID: sheet, text: "她说话了。", selection: .init(location: 0, length: 0)))
        }
    }

    @Test func unrelatedManualTrialCannotAttachToTheBatch() throws {
        let store = try store(); defer { try? FileManager.default.removeItem(at: store.root) }
        let project = UUID(), sheet = UUID()
        let source = "她很愤怒。"
        let coordinator = ProjectRevisionBatchCoordinator(projectID: project, store: store)
        let id = try #require(try coordinator.add(report: report(projectID: project, sheetID: sheet,
            text: source, quote: source), form: .novel).first)
        _ = try readySession(coordinator: coordinator, itemID: id, sheetID: sheet, text: source,
                             replacement: "她推开椅子。", instructionOverride: "作者另一次手工要求。")
        #expect(coordinator.batch.items[0].trialID == nil)
        #expect(coordinator.batch.items[0].phase == .prepared)
    }

    @Test func adoptionReceiptAndExactReverseEditSurviveRelaunch() throws {
        let store = try store(); defer { try? FileManager.default.removeItem(at: store.root) }
        let project = UUID(), sheet = UUID()
        let source = "# 第一章\n\n她很愤怒。\n她关上门。"
        let coordinator = ProjectRevisionBatchCoordinator(projectID: project, store: store)
        let id = try #require(try coordinator.add(report: report(projectID: project, sheetID: sheet,
            text: source, quote: "她很愤怒。"), form: .novel).first)
        let (session, before) = try readySession(coordinator: coordinator, itemID: id,
            sheetID: sheet, text: source, replacement: "她把杯子推到桌边。")
        #expect(coordinator.batch.items[0].phase == .ready)
        try coordinator.prepareAdoption(session: session, snapshot: before)
        var document = source
        session.adopt(snapshot: before) { request, candidate in
            document = (document as NSString).replacingCharacters(in: request.range.nsRange, with: candidate)
            return document
        }
        let after = LibraryAIEditorSnapshot(sheetID: sheet, text: document, selection: .init(location: 0, length: 0))
        coordinator.observe(session: session, snapshot: after)
        #expect(coordinator.batch.items[0].phase == .applied)
        let reopened = ProjectRevisionBatchCoordinator(projectID: project, store: store)
        var writes = 0
        try reopened.revert(itemID: id, snapshot: after) { range, original in
            writes += 1
            document = (document as NSString).replacingCharacters(in: range.nsRange, with: original)
            return document
        }
        #expect(writes == 1)
        #expect(document == source)
        #expect(reopened.batch.items[0].phase == .reverted)
    }

    @Test func laterAuthorEditsPreventRevertWithoutCallingTheWriter() throws {
        let store = try store(); defer { try? FileManager.default.removeItem(at: store.root) }
        let project = UUID(), sheet = UUID(), trialID = UUID()
        let before = "她很愤怒。", after = "她摔了杯子。"
        let coordinator = ProjectRevisionBatchCoordinator(projectID: project, store: store)
        let id = try #require(try coordinator.add(report: report(projectID: project, sheetID: sheet,
            text: before, quote: before), form: .novel).first)
        var batch = coordinator.batch
        batch.items[0].phase = .applied
        batch.items[0].receipt = .init(trialID: trialID, beforeHash: LockedBundleStore.hash(before),
            afterHash: LockedBundleStore.hash(after), range: .init(location: 0, length: before.utf16.count),
            original: before, replacement: after, preparedAt: .now)
        _ = try ProjectRevisionBatchStore.save(batch, store: store)
        coordinator.reload()
        var called = false
        #expect(throws: (any Error).self) {
            try coordinator.revert(itemID: id,
                snapshot: .init(sheetID: sheet, text: after + "作者后来补了一句。", selection: .init(location: 0, length: 0))) { _, _ in
                    called = true; return before
                }
        }
        #expect(!called)
        #expect(coordinator.batch.items[0].phase == .conflict)
    }

    @Test func concurrentWritersAndDamagedManifestsAreNotOverwritten() throws {
        let store = try store(); defer { try? FileManager.default.removeItem(at: store.root) }
        let project = UUID(), sheet = UUID()
        let first = ProjectRevisionBatchCoordinator(projectID: project, store: store)
        let stale = ProjectRevisionBatchCoordinator(projectID: project, store: store)
        let input = report(projectID: project, sheetID: sheet, text: "原句。", quote: "原句。")
        _ = try first.add(report: input, form: .novel)
        #expect(throws: (any Error).self) { try stale.add(report: input, form: .novel) }
        try store.write("broken", to: ProjectRevisionBatchStore.path)
        let damaged = ProjectRevisionBatchCoordinator(projectID: project, store: store)
        #expect(!damaged.readable)
        #expect(throws: (any Error).self) { try damaged.add(report: input, form: .novel) }
        #expect(try store.read(ProjectRevisionBatchStore.path) == "broken")
    }

    @Test func aReportFromAnotherProjectIsRejected() throws {
        let store = try store(); defer { try? FileManager.default.removeItem(at: store.root) }
        let coordinator = ProjectRevisionBatchCoordinator(projectID: UUID(), store: store)
        let input = report(projectID: UUID(), sheetID: UUID(), text: "原句。", quote: "原句。")
        #expect(throws: (any Error).self) { try coordinator.add(report: input, form: .novel) }
        #expect(coordinator.batch.items.isEmpty)
    }
}
