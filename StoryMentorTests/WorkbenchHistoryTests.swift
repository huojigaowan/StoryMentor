import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkbenchHistoryTests {
    @Test func titledChineseEpisodesSplitWithoutRewriting() {
        let source = "第一集:《雪地诈尸,请君入瓮》\n△原文1\n(第一集完)\n第二集：《假账钓鱼》\n△原文2"
        let parts = EpisodeMarkerSplitter.split(source)
        #expect(parts?.count == 2)
        #expect(parts?.map(\.body).joined() == source)
        #expect(EpisodeMarkerSplitter.split("第1集决赛\n第一集：《有书名号》\n正文") == nil)
    }
    @Test func auditRejectsChangesToRulesSourceOrReport() throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let source = "第1集\n原稿", rules = "灵堂开局", report = "L2：检查原因"
        try store.write(rules, to: LockKind.opening.draftPath)
        try store.write(report, to: "research/logic_audit_ep01-02.md")
        let meta = AuditProvenance(rulesHash: LockedBundleStore.hash(rules), sourceHash: LockedBundleStore.hash(source),
            lockHash: LockedBundleStore.hash(try store.injection().text), reportHash: LockedBundleStore.hash(report), createdAt: .now)
        try store.write(String(decoding: JSONEncoder().encode(meta), as: UTF8.self), to: "research/audit-provenance.json")
        #expect(try LogicAuditService.verifiedAudit(source: source, store: store) == report)
        #expect(throws: (any Error).self) { try LogicAuditService.verifiedAudit(source: source + "改动", store: store) }
        try store.write("新的开局", to: LockKind.opening.draftPath)
        #expect(throws: (any Error).self) { try LogicAuditService.verifiedAudit(source: source, store: store) }
    }
}
