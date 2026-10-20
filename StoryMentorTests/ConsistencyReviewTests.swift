import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct ConsistencyReviewTests {
    private func store() throws -> LockedBundleStore {
        let s = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        _ = try s.lock(.characters, text: "# 人设\n\n## 沈清晏\n法医，主动求证，不凭空判断。")
        _ = try s.lock(.opening, text: "- 毒杀真死，林慕晚穿入沈清晏身体。")
        _ = try s.lock(.outline, text: "法医穿入被害商女后拆局，结局拒后位。\n" + (1...40).map { "## 第\($0)集\n沈清晏主动求证。" }.joined(separator: "\n"))
        return s
    }
    @Test func identitySurvivesProfileChangesAndIncompleteOutlineBlocks() throws {
        let s = try store(); defer { try? FileManager.default.removeItem(at: s.root) }
        let first = try CanonRegistryStore.build(s)
        _ = try s.lock(.characters, text: "# 人设\n\n## 沈清晏\n新增行为边界，身份不变。")
        let second = try CanonRegistryStore.build(s)
        #expect(first.characters.first?.id == second.characters.first?.id)
        #expect(second.characters.first?.aliases == ["林慕晚"])
        _ = try ConsistencyReviewService.localCheck(candidate: "第1集\n\n@沈清晏\n我要证据。", store: s)
        #expect(throws: (any Error).self) { try ConsistencyReviewService.localCheck(candidate: "第1集\n\n@陌生人\n停下。", store: s) }
        _ = try s.lock(.outline, text: "## 第1集\n只有第一集。")
        #expect(throws: (any Error).self) { try ConsistencyReviewService.localCheck(candidate: "第1集\n动作。", store: s) }
        #expect(throws: (any Error).self) { try SeriesPlanPolicy.validateOutline("## 第1集\n## 第1集", count: 1) }
    }
    @Test func blankRequestWritesFromTheLockedEpisodeOutline() throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let outline = (1...40).map { n in
            "## 第\(n)集\n" + (n == 2 ? "针尖落地，垫帕拾取。" : "占位")
        }.joined(separator: "\n")
        _ = try store.lock(.outline, text: outline)
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "按大纲写集")
        container.mainContext.insert(project)
        let episode = StoryEpisode(ordinal: 2, title: "第 2 集")
        episode.project = project
        project.episodes.append(episode)
        container.mainContext.insert(episode)
        project.activeEpisodeID = episode.id
        project.screenplayText = "第2集\n原稿"
        let text = try EpisodeGenerationService.input(project: project, request: " \n ", task: .writeEpisode, store: store)
        #expect(text.contains("针尖落地，垫帕拾取。"))
        #expect(text.contains("无补充。严格按本集大纲写这一集正文。"))
        #expect(!text.contains("## 第1集"))
        #expect(!text.contains("## 第3集"))
        #expect(throws: (any Error).self) { try SeriesPlanPolicy.episodeSection(outline, ordinal: 41) }
    }
    @Test func selectionReplacementPreservesOutsideUnicodeRangeAndRejectsStaleText() throws {
        let baseline = "第1集\n沈清晏👩‍⚕️推门。\n顾珩退开。"
        let range = (baseline as NSString).range(of: "👩‍⚕️推门")
        let selected = EpisodeTextSelection(episodeID: UUID(), baselineHash: LockedBundleStore.hash(baseline), location: range.location, length: range.length, text: "👩‍⚕️推门")
        #expect(try selected.replacing(in: baseline, with: "抬手封门") == "第1集\n沈清晏抬手封门。\n顾珩退开。")
        #expect(throws: (any Error).self) { try selected.replacing(in: baseline + "新动作", with: "抬手封门") }
    }
    @Test func arbitraryEpisodeCanOpenWithoutReplacingOtherEpisodes() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "任意分集测试"); container.mainContext.insert(project)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: container.mainContext)
        project.screenplayText = "第1集\n原稿不能被换掉。"
        let s = try store(); defer { try? FileManager.default.removeItem(at: s.root) }
        let fortieth = try StoryEpisodeStore.openPlannedEpisode(40, project: project, store: s, in: container.mainContext)
        #expect(project.episodes.count == 2)
        #expect(fortieth.ordinal == 40)
        #expect(project.episodes.first(where: { $0.ordinal == 1 })?.bodyText == "第1集\n原稿不能被换掉。")
        let again = try StoryEpisodeStore.openPlannedEpisode(40, project: project, store: s, in: container.mainContext)
        #expect(again.id == fortieth.id)
        #expect(throws: (any Error).self) { try StoryEpisodeStore.openPlannedEpisode(41, project: project, store: s, in: container.mainContext) }
    }
    @Test func reviewRequiresRealEvidenceAndExactContext() throws {
        let s = try store(); defer { try? FileManager.default.removeItem(at: s.root) }
        let registry = try CanonRegistryStore.build(s), canon = try s.injection().text
        let candidate = "第1集\n\n@沈清晏\n先封存，再检验。"
        let checks = ConsistencyReviewService.dimensions.sorted().map { ConsistencyCheck(dimension: $0, status: "pass", reason: "逐项已核对") }
        let review = ConsistencyReview(verdict: "pass", reviewedCharacterIDs: registry.characters.map { $0.id.uuidString }, checks: checks, findings: [])
        try ConsistencyReviewService.validate(review, candidate: candidate, registry: registry, canon: canon)
        let fake = ConsistencyReview(verdict: "block", reviewedCharacterIDs: review.reviewedCharacterIDs, checks: checks,
            findings: [.init(severity: "blocker", characterID: review.reviewedCharacterIDs[0], ruleID: registry.rules[0].id.uuidString,
                candidateQuote: "模型编造的原句", canonQuote: "不存在的锁定原文", reason: "伪证据")])
        #expect(throws: (any Error).self) { try ConsistencyReviewService.validate(fake, candidate: candidate, registry: registry, canon: canon) }
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "审核版本测试"); container.mainContext.insert(project)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: container.mainContext)
        project.screenplayText = "第1集\n原稿。"
        let id = UUID()
        let approval = ConsistencyApproval(candidateID: id, candidateHash: LockedBundleStore.hash(candidate),
            contextHash: LockedBundleStore.hash(ConsistencyReviewService.context(project)), lockHash: LockedBundleStore.hash(canon),
            registryHash: LockedBundleStore.hash(registry.prompt), review: review, createdAt: .now)
        try s.write(String(decoding: JSONEncoder().encode(approval), as: UTF8.self), to: "research/reviews/\(id.uuidString).json")
        try ConsistencyReviewService.requireApproval(id: id, candidate: candidate, project: project, store: s)
        project.screenplayText += "\n别处发生了变化。"
        #expect(throws: (any Error).self) { try ConsistencyReviewService.requireApproval(id: id, candidate: candidate, project: project, store: s) }
    }
    @Test func failedReviewTunesTheExistingCandidate() throws {
        let s = try store(); defer { try? FileManager.default.removeItem(at: s.root) }
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "微调候选"); container.mainContext.insert(project)
        let episode = StoryEpisode(ordinal: 1, title: "第 1 集")
        episode.project = project
        project.episodes.append(episode)
        container.mainContext.insert(episode)
        project.activeEpisodeID = episode.id
        project.screenplayText = "第1集\n旧稿只有空棺。"
        let original = EpisodeCandidate(id: UUID(), episodeID: episode.id, ordinal: 1, baselineHash: "base", lockHash: "lock",
            text: "第1集\n沈清晏把簪子收入匣中。", createdAt: Date(timeIntervalSince1970: 10))
        let edited = original.withText("第1集\n沈清晏把簪子收入匣中。\n她没有掀棺。")
        #expect(edited.id == original.id)
        #expect(edited.baselineHash == original.baselineHash)
        let checks = ConsistencyReviewService.dimensions.sorted().map {
            ConsistencyCheck(dimension: $0, status: $0 == "props" ? "block" : "pass", reason: "已核对")
        }
        let review = ConsistencyReview(verdict: "block", reviewedCharacterIDs: [], checks: checks, findings: [
            ConsistencyFinding(severity: "blocker", characterID: "", ruleID: "", candidateQuote: "簪子掉在棺外", canonQuote: "垫帕", reason: "物证位置不对")
        ])
        let input = try EpisodeGenerationService.tuneInput(project: project, request: "", candidate: original, review: review, store: s)
        #expect(input.contains("必须执行的修改"))
        #expect(input.contains("沈清晏把簪子收入匣中。"))
        #expect(input.contains("簪子掉在棺外"))
        #expect(input.contains("不在本集候选"))
        #expect(input.contains("不能覆盖候选"))
        #expect(input.contains("旧稿只有空棺。"))
        #expect(!input.contains("不要整集重写"))
        let present = ConsistencyReview(verdict: "block", reviewedCharacterIDs: [], checks: checks, findings: [
            ConsistencyFinding(severity: "blocker", characterID: "", ruleID: "", candidateQuote: "沈清晏把簪子收入匣中。", canonQuote: "垫帕", reason: "物证不该收入匣中")
        ])
        let presentInput = try EpisodeGenerationService.tuneInput(project: project, request: "", candidate: original, review: present, store: s)
        #expect(presentInput.contains("不得再出现这句原样"))
        #expect(presentInput.contains("不能当众定案或说破"))
        #expect(throws: (any Error).self) {
            try EpisodeGenerationService.tuneInput(project: project, request: " \n ", candidate: original, review: nil, store: s)
        }
        try EpisodeGenerationService.save(original, store: s)
        let newer = EpisodeCandidate(id: UUID(), episodeID: episode.id, ordinal: 1, baselineHash: "base", lockHash: "lock",
            text: "第1集\n后一稿仍保留簪子。", createdAt: Date(timeIntervalSince1970: 20))
        try EpisodeGenerationService.save(newer, store: s)
        #expect(EpisodeGenerationService.latestCandidate(episodeID: episode.id, store: s)?.id == newer.id)
        #expect(EpisodeGenerationService.latestCandidate(episodeID: episode.id, store: s)?.text.contains("后一稿仍保留簪子") == true)
    }
}
