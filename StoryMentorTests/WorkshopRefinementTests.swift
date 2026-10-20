import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkshopRefinementTests {
    @Test func incompleteImportedAnalysisIsRejectedWithoutWritingCards() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let sourceHash = "source-\(UUID().uuidString)"
        let result = fixture.cards(sourceHash: sourceHash).dropLast()

        #expect(throws: WorkbenchError.self) {
            try fixture.session.applyImportedAnalysis(Array(result), sourceHash: sourceHash,
                fileName: "import.fountain", episodeCount: 1)
        }
        #expect(fixture.session.document.cards.isEmpty)
        #expect(fixture.session.document.refinement == nil)
    }

    @Test func importedAnalysisPreservesManualCardsAndArchivesPreviousDraftBatch() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let manualID = try fixture.session.add(.characters)
        let firstHash = "first-\(UUID().uuidString)"
        let first = fixture.cards(sourceHash: firstHash, suffix: "一")
        try fixture.session.applyImportedAnalysis(first, sourceHash: firstHash,
            fileName: "first.fountain", episodeCount: 1)

        let secondHash = "second-\(UUID().uuidString)"
        try fixture.session.applyImportedAnalysis(fixture.cards(sourceHash: secondHash, suffix: "二"),
            sourceHash: secondHash, fileName: "second.fountain", episodeCount: 1)

        #expect(fixture.session.card(manualID)?.archived == false)
        let firstIDs = Set(first.map(\.id))
        #expect(fixture.session.document.cards.filter { firstIDs.contains($0.id) }.allSatisfy { $0.archived })
        #expect(fixture.session.document.refinement?.sourceHash == secondHash)
        #expect(fixture.session.refinementPendingCards.count == WorkshopArea.allCases.filter { $0 != .manuscript }.count)
    }

    @Test func lockedPreviousBatchRejectsReplacement() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let firstHash = "first-\(UUID().uuidString)"
        let first = fixture.cards(sourceHash: firstHash)
        try fixture.session.applyImportedAnalysis(first, sourceHash: firstHash,
            fileName: "first.fountain", episodeCount: 1)
        try fixture.session.lock(first[0].id)

        #expect(throws: WorkbenchError.self) {
            try fixture.session.applyImportedAnalysis(fixture.cards(sourceHash: "second"),
                sourceHash: "second", fileName: "second.fountain", episodeCount: 1)
        }
        #expect(fixture.session.document.cards.contains { $0.id == first[0].id && !$0.archived })
    }

    @Test func basisRequiresReviewAndThenAllLocksAndUniqueOutline() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let hash = "source-\(UUID().uuidString)"
        let cards = fixture.cards(sourceHash: hash)
        try fixture.session.applyImportedAnalysis(cards, sourceHash: hash,
            fileName: "import.fountain", episodeCount: 1)

        #expect(throws: WorkbenchError.self) {
            try WorkshopEpisodePolicy.basis(for: 1, document: fixture.session.document, store: fixture.store)
        }

        for card in cards {
            try fixture.session.lock(card.id)
        }
        let basis = try WorkshopEpisodePolicy.basis(for: 1, document: fixture.session.document, store: fixture.store)
        #expect(!basis.outline.isEmpty)

        let duplicateID = try fixture.session.add(.outline, ordinal: 1)
        try fixture.session.edit(duplicateID, text: "第二份大纲")
        try fixture.session.lock(duplicateID)
        #expect(throws: WorkbenchError.self) {
            try WorkshopEpisodePolicy.basis(for: 1, document: fixture.session.document, store: fixture.store)
        }
    }

    @Test func incrementalAnalysisIsIdempotentAndPreservesManualOrLockedCards() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let hash = "source-\(UUID().uuidString)"
        let analysisID = UUID()
        let cards = fixture.cards(sourceHash: hash)
        try fixture.session.applyImportedAnalysisIncrement(Array(cards.prefix(2)), sourceHash: hash,
            fileName: "import.fountain", episodeCount: 1, analysisID: analysisID, isComplete: false)
        let firstID = cards[0].id
        try fixture.session.edit(firstID, text: "作者手工修改")
        try fixture.session.lock(firstID)
        try fixture.session.applyImportedAnalysisIncrement(Array(cards.prefix(2)), sourceHash: hash,
            fileName: "import.fountain", episodeCount: 1, analysisID: analysisID, isComplete: false)
        #expect(fixture.session.document.cards.count == 2)
        #expect(fixture.session.card(firstID)?.draft == "作者手工修改")
        #expect(fixture.session.card(firstID)?.lock?.text == "作者手工修改")
        #expect(fixture.session.document.refinement?.isComplete == false)
    }

    @Test func incompleteRefinementCannotEnterEpisodeGenerationGate() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let hash = "source-\(UUID().uuidString)"
        let analysisID = UUID()
        let cards = fixture.cards(sourceHash: hash)
        try fixture.session.applyImportedAnalysisIncrement(cards, sourceHash: hash,
            fileName: "import.fountain", episodeCount: 1, analysisID: analysisID, isComplete: false)
        for card in cards { try fixture.session.lock(card.id) }
        #expect(throws: WorkbenchError.self) {
            try WorkshopEpisodePolicy.basis(for: 1, document: fixture.session.document, store: fixture.store)
        }
    }

    @Test func consecutiveSnapshotsUpdateGeneratedCardUntilAuthorEditsIt() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let hash = "source-\(UUID().uuidString)"
        let analysisID = UUID()
        var first = fixture.cards(sourceHash: hash)
        first[0].draft = "第一版"
        try fixture.session.applyImportedAnalysisIncrement([first[0]], sourceHash: hash,
            fileName: "import.fountain", episodeCount: 1, analysisID: analysisID, isComplete: false)
        var second = first[0]; second.draft = "第二版"
        try fixture.session.applyImportedAnalysisIncrement([second], sourceHash: hash,
            fileName: "import.fountain", episodeCount: 1, analysisID: analysisID, isComplete: false)
        var third = second; third.draft = "第三版"
        try fixture.session.applyImportedAnalysisIncrement([third], sourceHash: hash,
            fileName: "import.fountain", episodeCount: 1, analysisID: analysisID, isComplete: false)
        #expect(fixture.session.card(first[0].id)?.draft == "第三版")
        try fixture.session.edit(first[0].id, text: "作者版本")
        var fourth = third; fourth.draft = "第四版"
        try fixture.session.applyImportedAnalysisIncrement([fourth], sourceHash: hash,
            fileName: "import.fountain", episodeCount: 1, analysisID: analysisID, isComplete: false)
        #expect(fixture.session.card(first[0].id)?.draft == "作者版本")
    }

    @Test func newBatchWithArchivedStableIDCreatesNewCard() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let hash = "source-\(UUID().uuidString)"
        let firstID = UUID()
        var first = WorkshopCard(area: .premise, title: "同一标题")
        first.id = firstID; first.draft = "第一批"; first.sourceTextHash = hash
        try fixture.session.applyImportedAnalysisIncrement([first], sourceHash: hash,
            fileName: "first.fountain", episodeCount: 1, analysisID: UUID(), isComplete: false)
        var second = first; second.draft = "第二批"
        try fixture.session.applyImportedAnalysisIncrement([second], sourceHash: hash,
            fileName: "second.fountain", episodeCount: 1, analysisID: UUID(), isComplete: false)
        #expect(fixture.session.document.cards.filter { !$0.archived }.count == 1)
        #expect(fixture.session.document.cards.filter { $0.archived }.count == 1)
        #expect(fixture.session.document.cards.filter { !$0.archived }.first?.id != firstID)
    }

    @Test func restartedBatchCumulativeSnapshotsNeverReusePriorArchivedIDs() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let sourceHash = "same-source"
        let cards = fixture.cards(sourceHash: sourceHash)
        try fixture.session.applyImportedAnalysis(cards, sourceHash: sourceHash,
            fileName: "source", episodeCount: 1)
        let previousIDs = Set(cards.map(\.id))
        let newBatch = UUID()
        try fixture.session.applyImportedAnalysisIncrement([cards[0]], sourceHash: sourceHash,
            fileName: "source", episodeCount: 1, analysisID: newBatch, isComplete: false)
        for _ in 0..<2 {
            try fixture.session.applyImportedAnalysisIncrement(cards, sourceHash: sourceHash,
                fileName: "source", episodeCount: 1, analysisID: newBatch, isComplete: false)
        }
        let currentIDs = Set(fixture.session.document.refinement?.cardIDs ?? [])
        #expect(currentIDs.count == cards.count)
        #expect(currentIDs.isDisjoint(with: previousIDs))
        #expect(fixture.session.document.cards.filter { !$0.archived }.count == cards.count)
        let previousCardsRemainArchived = fixture.session.document.cards.filter { previousIDs.contains($0.id) }.allSatisfy { $0.archived }
        #expect(previousCardsRemainArchived)
        let archivedByAuthor = try #require(fixture.session.document.cards.first { currentIDs.contains($0.id) })
        try fixture.session.archive(archivedByAuthor.id, archived: true)
        try fixture.session.applyImportedAnalysisIncrement(cards, sourceHash: sourceHash,
            fileName: "source", episodeCount: 1, analysisID: newBatch, isComplete: false)
        #expect(fixture.session.card(archivedByAuthor.id)?.archived == true)
        #expect(fixture.session.document.refinement?.cardIDs.count == cards.count)
    }

    @Test func replayRepairsHistoricalArchivedIDsWithoutDeletingArchive() throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let cards = fixture.cards(sourceHash: "same-source")
        let batch = UUID()
        try fixture.session.applyImportedAnalysis(cards, sourceHash: "same-source", fileName: "source", episodeCount: 1)
        try fixture.session.applyImportedAnalysisIncrement([cards[0]], sourceHash: "same-source",
            fileName: "source", episodeCount: 1, analysisID: batch, isComplete: false)
        var damaged = fixture.session.document
        let revision = damaged.revision
        damaged.refinement?.cardIDs.append(contentsOf: cards.dropFirst().map(\.id))
        damaged.revision += 1
        try WorkshopStore.save(damaged, store: fixture.store, expectedRevision: revision)
        try fixture.session.reload()
        try fixture.session.applyImportedAnalysisIncrement(cards, sourceHash: "same-source",
            fileName: "source", episodeCount: 1, analysisID: batch, isComplete: false)
        #expect(fixture.session.document.refinement?.cardIDs.count == cards.count)
        #expect(fixture.session.document.cards.filter { !$0.archived }.count == cards.count)
        #expect(fixture.session.document.cards.filter { $0.archived }.count == cards.count)
    }

    private struct Fixture {
        let root: URL
        let store: LockedBundleStore
        let session: WorkshopSession

        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(
                "workshop-refinement-\(UUID().uuidString)", isDirectory: true)
            store = LockedBundleStore(root: root)
            session = try WorkshopSession(projectID: UUID(), store: store)
        }

        func cards(sourceHash: String, suffix: String = "") -> [WorkshopCard] {
            WorkshopArea.allCases.filter { $0 != .manuscript }.map { area in
                var card = WorkshopCard(area: area, title: "\(area.title) \(suffix)", episodeOrdinal: 1)
                card.draft = "分析草稿 \(area.rawValue) \(suffix)"
                card.sourceTextHash = sourceHash
                return card
            }
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }
    }
}
