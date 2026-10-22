import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct ImportedAnalysisRecoveryTests {
    private let source = "第1集\n内. 房间 - 日\n第一集证据。\n第2集\n内. 庭院 - 夜\n第二集证据。"

    private func response(omit: WorkshopArea? = nil, forged: Bool = false) throws -> String {
        var cards: [[String: Any]] = []
        for area in WorkshopArea.allCases where area != .manuscript && area != .sequence && area != omit {
            for episode in area.usesEpisode ? [1, 2] : [1] {
                cards.append([
                    "area": area.rawValue, "title": "\(area.title)\(episode)", "episodeOrdinal": episode,
                    "draft": "待审核草案", "sources": [["episode": episode, "scene": 1,
                        "quote": forged ? "伪造来源" : (episode == 1 ? "第一集证据。" : "第二集证据。")]]
                ])
            }
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: ["cards": cards], options: [.sortedKeys]), as: UTF8.self)
    }

    @Test func restoredCompleteResponsePassesCoverageAndPreservesAuthorEdits() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try WorkshopSession(projectID: UUID(), store: LockedBundleStore(root: root))
        let batch = UUID()
        let raw = try response()
        try session.restoreImportedAnalysis(raw: raw, source: source, fileName: "原稿", analysisID: batch)
        #expect(session.document.refinement?.isComplete == true)
        #expect(!session.analysisSummary.isEmpty)
        let card = try #require(session.document.cards.first)
        try session.edit(card.id, text: "作者修改")
        try session.lock(card.id)
        try session.restoreImportedAnalysis(raw: raw, source: source, fileName: "原稿", analysisID: batch)
        #expect(session.card(card.id)?.draft == "作者修改")
        #expect(session.card(card.id)?.lock != nil)
        // One card per whole-story type, and outline and scenes for each of the two episodes.
        #expect(session.document.cards.count == WorkshopArea.allCases.filter { $0 != .manuscript && !$0.usesEpisode }.count + 4)
    }

    @Test func anAnalysisSavedBeforeGenreExistedStillRestoresComplete() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try WorkshopSession(projectID: UUID(), store: LockedBundleStore(root: root))
        try session.restoreImportedAnalysis(raw: try response(omit: .genre), source: source, fileName: "原稿", analysisID: UUID())
        #expect(session.document.refinement?.isComplete == true)
        #expect(!session.document.cards.contains { $0.area == .genre })
    }

    @Test func partialRestoreListsMissingCoverageAndCannotDowngradeCompletedBatch() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try WorkshopSession(projectID: UUID(), store: LockedBundleStore(root: root))
        let batch = UUID()
        try session.restoreImportedAnalysis(raw: response(omit: .scenes), source: source, fileName: "原稿", analysisID: batch)
        #expect(session.analysisIncomplete)
        #expect(session.analysisProgress.contains("缺少第1–2集"))
        try session.restoreImportedAnalysis(raw: response(), source: source, fileName: "原稿", analysisID: batch)
        let revision = session.document.revision
        #expect(throws: WorkbenchError.self) {
            try session.restoreImportedAnalysis(raw: response(omit: .scenes), source: source, fileName: "原稿", analysisID: batch)
        }
        #expect(session.document.refinement?.isComplete == true)
        #expect(session.document.revision == revision)
    }

    @Test func replayRejectsForgedSourcesAndTruncatedJSON() throws {
        let document = ScriptIntake.analyze(fileName: "原稿", text: source)
        #expect(throws: WorkbenchError.self) {
            try WorkshopScriptAnalysis.validatedCards(raw: response(forged: true), document: document)
        }
        let truncated = String(try response().dropLast(2))
        #expect(throws: (any Error).self) {
            try WorkshopScriptAnalysis.validatedCards(raw: truncated, document: document)
        }
        #expect(!(try WorkshopScriptAnalysis.partialCards(raw: truncated, document: document)).cards.isEmpty)
    }

    @Test func coverageCompressesLatestFortyNineEpisodeGap() {
        let cards = (1...13).flatMap { episode in
            [WorkshopCard(area: .outline, title: "大纲", episodeOrdinal: episode),
             WorkshopCard(area: .scenes, title: "场景", episodeOrdinal: episode)]
        }
        let summary = WorkshopScriptAnalysis.coverageSummary(cards: cards, episodeOrdinals: Array(1...49))
        #expect(summary.contains("分集梗概 13/49 集；缺少第14–49集"))
        #expect(summary.contains("分场 13/49 集；缺少第14–49集"))
    }

    @Test func completeMergeRejectsMissingEpisodeEvenWhenEveryAreaExists() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = try WorkshopSession(projectID: UUID(), store: LockedBundleStore(root: root))
        let document = ScriptIntake.analyze(fileName: "原稿", text: source)
        let cards = try WorkshopScriptAnalysis.validatedCards(raw: response(), document: document)
        #expect(throws: WorkbenchError.self) {
            try session.applyImportedAnalysis(cards.filter { !($0.area == .scenes && $0.episodeOrdinal == 2) },
                sourceHash: LockedBundleStore.hash(document.text), fileName: "原稿", episodeCount: 2)
        }
        #expect(session.document.cards.isEmpty)
    }
}
