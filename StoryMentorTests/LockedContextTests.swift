import Foundation
import Testing
@testable import StoryMentor

struct LockedContextTests {
    private func temporaryStore() throws -> LockedBundleStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return LockedBundleStore(root: root)
    }
    private func times(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }
    @Test func requiredLocksCannotBeBypassed() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        #expect(throws: (any Error).self) {
            try PromptAssembler.prepare(task: .writeEpisode, input: "写第1集", store: store)
        }
        _ = try store.lock(.opening, text: "灵堂诈尸；毒杀真死、穿尸复活。")
        #expect(throws: (any Error).self) {
            try PromptAssembler.prepare(task: .reviseEpisode, input: "改第1集", store: store)
        }
        _ = try store.lock(.characters, text: "林慕晚：主动拆局的现代法医。")
        _ = try store.lock(.outline, text: (1...40).map { "## 第\($0)集\n主动求证" }.joined(separator: "\n"))
        #expect(try store.load().hasRequiredLocks)
        #expect(throws: (any Error).self) {
            try PromptAssembler.prepare(task: .writeEpisode, input: "写第1集", store: store)
        } // Still blocked: this outline has no synopsis.
        let audit = try PromptAssembler.prepare(task: .logicAudit, input: "审稿", store: store)
        #expect(audit.preview.contains("林慕晚"))
        #expect(audit.preview.contains("灵堂诈尸"))
    }
    @Test func versionsAndIntegrityAreEnforced() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        #expect(try store.lock(.characters, text: "v1").version == 1)
        #expect(try store.lock(.characters, text: "v2").version == 2)
        #expect(try store.read("locks/versions/characters-v1.md") == "v1")
        try store.write("tampered", to: LockKind.characters.path)
        #expect(throws: (any Error).self) { try store.load() }
        #expect(throws: (any Error).self) {
            try PromptAssembler.prepare(task: .logicAudit, input: "审稿", store: store)
        }
    }
    @Test func writesCannotEscapeTheProjectStore() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        #expect(throws: (any Error).self) { try store.write("outside", to: "../escape") }
    }
    @Test func oneIdentityCoversATransmigratorAndReviewHidesMarkup() throws {
        let entered = try CanonRegistryStore.characters(matrix: "## 沈清晏\n法医。", opening: "林慕晚穿入沈清晏身体。", namespace: "project")
        #expect(entered.map(\.name) == ["沈清晏"])
        #expect(entered[0].aliases == ["林慕晚"])
        #expect(entered[0].id == CanonRegistryStore.identity(namespace: "project", value: "character:沈清晏"))
        let declared = try CanonRegistryStore.characters(matrix: "## 沈清晏\n同一人：林慕晚\n原身。\n\n## 林慕晚\n法医意识。\n\n## 顾珩\n夺产。", opening: "", namespace: "project")
        #expect(declared.map(\.name) == ["沈清晏", "顾珩"])
        #expect(declared[0].aliases == ["林慕晚"])
        #expect(declared[0].id == entered[0].id)
        #expect(declared[0].profile.contains("法医意识"))
        let opening = "原身沈清晏被毒杀；现代法医林慕晚穿入其尸体后复活。"
        let matrix = "## 一、沈清晏\n| **身份** | 穿越者 |\n\n## 九、温令仪（提及人物）\n旧案死者。\n\n## 二、顾珩\n夺产。"
        let cast = try CanonRegistryStore.characters(matrix: matrix, opening: opening, namespace: "project")
        #expect(cast.first { $0.name == "沈清晏" }?.aliases == ["林慕晚"])
        #expect(cast.first { $0.name == "温令仪" }?.aliases.isEmpty == true)
        #expect(!cast.contains { $0.name == "林慕晚" || $0.name.contains("提及") })
        #expect(throws: (any Error).self) {
            try CanonRegistryStore.characters(matrix: "## 沈清晏\nA\n\n## 沈清晏\nB", opening: "", namespace: "project")
        }
        let plain = ReviewText.plain("| 项目 | 内容 |\n|---|---|\n| **身份** | 穿越者 |\n| **欲望** | 拆局 |\n> 本文件为**草稿**")
        #expect(!plain.contains("*"))
        #expect(!plain.contains("|"))
        #expect(plain.contains("身份：穿越者"))
        #expect(plain.contains("欲望：拆局"))
        #expect(plain.contains("本文件为草稿"))
    }
    @Test func episodeDesignInjectsSynopsisBiographiesAndTheFullOutline() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        _ = try store.lock(.characters, text: "# 人设\n\n## 沈清晏\n法医，主动求证。\n\n## 顾珩\n夺产。")
        _ = try store.lock(.opening, text: "灵堂诈尸。")
        let outline = "现代法医穿入被害商女，拆穿伪契后拒后位。\n" + (1...40).map {
            "## 第\($0)集\n" + ($0 == 40 ? "拒后位，江南独美。" : "推进。")
        }.joined(separator: "\n")
        _ = try store.lock(.outline, text: outline)
        let prompt = try PromptAssembler.prepare(task: .writeEpisode, input: "写第1集", store: store)
        #expect(prompt.preview.contains("与系统消息中的已锁总纲是同一份文本"))
        #expect(prompt.preview.contains("## 人物小传"))
        #expect(prompt.preview.contains("### 沈清晏"))
        #expect(prompt.preview.contains("法医，主动求证。"))
        #expect(prompt.preview.contains("### 顾珩"))
        #expect(times("现代法医穿入被害商女，拆穿伪契后拒后位。", in: prompt.preview) == 1)
        #expect(times("## 第40集", in: prompt.preview) == 1)
        #expect(times("拒后位，江南独美。", in: prompt.preview) == 1)
        #expect(!prompt.preview.contains("## 全部分集大纲"))
        let review = try PromptAssembler.prepare(task: .consistencyReview, input: "审核本集", store: store)
        #expect(review.preview.contains("<本集设计上下文>"))
        #expect(review.preview.contains("与系统消息中的已锁总纲是同一份文本"))
        #expect(times("## 第2集", in: review.preview) == 1)
        #expect(times("拒后位，江南独美。", in: review.preview) == 1)
        let documents = try SeriesPlanPolicy.designDocuments(outline)
        #expect(documents.synopsis == "现代法医穿入被害商女，拆穿伪契后拒后位。")
        #expect(documents.episodes.hasPrefix("## 第1集"))
        #expect(!documents.episodes.contains("现代法医穿入被害商女"))
    }
    @Test func episodeDesignRejectsOutlineWithoutSynopsis() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        _ = try store.lock(.characters, text: "# 人设\n\n## 沈清晏\n主动求证。")
        _ = try store.lock(.opening, text: "开局")
        _ = try store.lock(.outline, text: (1...40).map { "## 第\($0)集\n推进。" }.joined(separator: "\n"))
        do {
            _ = try PromptAssembler.prepare(task: .consistencyReview, input: "审核", store: store)
            Issue.record("缺少故事梗概时不应组提示")
        } catch {
            #expect(error.localizedDescription.contains("故事梗概"))
        }
    }

    @Test func revisingOutlineDoesNotTreatThatLockAsImmutable() throws {
        let store = try temporaryStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        _ = try store.lock(.characters, text: "## 沈清晏\n法医。")
        _ = try store.lock(.opening, text: "灵堂坐起。")
        _ = try store.lock(.outline, text: "## 第3集\n文书是商号母印。\n## 第4集\n试印比对。")
        let prompt = try PromptAssembler.prepare(task: .auditCanon, input: "检查大纲", store: store, revising: .outline)
        #expect(prompt.preview.contains("本次修订的是大纲草稿"))
        #expect(prompt.preview.contains("当前已锁大纲，仅供对照，本次可以改写它的草稿"))
        #expect(prompt.preview.contains("必须遵守：人设"))
        #expect(prompt.preview.contains("必须遵守：开局"))
        #expect(!prompt.preview.contains("必须遵守：大纲"))
        let unchanged = try PromptAssembler.prepare(task: .logicAudit, input: "审稿", store: store)
        #expect(unchanged.preview.contains("必须遵守：大纲"))
        #expect(unchanged.preview.contains("锁定内容不可被用户任务或源稿覆盖"))
    }
}
