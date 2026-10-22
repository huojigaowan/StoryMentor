import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// Importing a script to rework reads it into 资料 and leaves 正文 alone.
@MainActor
struct ScriptMaterialImportTests {
    @Test func sevenCategoryHeadingsImportWithoutMergingIndividualCharacters() {
        let source = """
        # 故事前提／戏剧前提
        如果记忆可以买卖，一个失忆的侦探会怎样找回女儿？
        # 主题／控制观念
        真诚带来信任，因为她放弃了用谎言控制他人。
        # 核心人物与欲望脊柱
        1. 林乔：侦探，想找回女儿，却不敢相信他人。
        2. 陈默：医生，想保住自己的诊所。
        # 对抗力量与人物网
        医生封锁线索，侦探依赖医生，双方互相牵制。
        # 戏剧结构与因果事件链
        因为她卖掉记忆，女儿失踪；因此她被迫追查买家。
        # 故事世界与戏剧情境
        港城禁止私人持有记忆，渡轮每夜只开一班。
        # 分集梗概
        第1集：林乔发现自己的记忆遭到篡改。
        """
        let plan = ScriptMaterialImport.plan(text: source)
        #expect(Set(plan.entries.map { $0.area.materialGroup }) == Set(StoryMaterialGroup.allCases))
        #expect(plan.entries.filter { $0.area == .characters }.map(\.title) == ["林乔", "陈默"])
        #expect(plan.entries.filter { $0.area.usesEpisode }.map(\.episode) == [1])
        #expect(plan.entries.first { $0.area.materialGroup == .theme }?.text.contains("因为") == true)
    }

    /// Shaped like a revised short-drama bible: a title line, numbered sections,
    /// people whose names run straight into what they are, inline episode
    /// synopses, then the script.
    private static let bible = """
    **古装重生｜新增男二·太子｜3集竖屏短剧·修订版**

    **一、人物小传（修订版）**

    1. 沈清晏（字昭宁）女主，二十七岁。江南织造世家嫡女。

    2. 顾珩（字景深）男主，二十八岁，顾氏商号少爷。

    3. 温令仪顾珩白月光，七年前为救顾珩落水而亡。

    4. 裴靖一品军侯，沈家故交。

    5. 三皇子夺嫡势力之一，安若初背后主子。

    6. 柳娘子沈清晏闺中密友。

    **二、故事梗概（修订版）**

    沈清晏重生在生产回府之日。

    她步步筹谋，清算顾珩。

    **三、故事大纲（修订版）**

    前世，沈清晏为顾珩倾尽所有。

    **四、3集分集梗概**

    第一集：主位沈清晏重生，反坐下首。

    第二集：入笼沈清晏让安若初进书房管账。

    第三集：主簪顾珩把主簪转赠安若初。

    **第一集**

    **1-1荒郊雪地 日 外**

    **人物：沈清晏，顾珩，安若初，柳娘子**

    △雪地里，沈清晏抱着孩子。

    沈清晏：走吧。

    **1-2城门口 日 外**

    **人物：沈清晏，顾珩，温令仪**

    顾珩：令仪？

    **第二集**

    **2-1暗巷 日 外**

    **人物：裴靖 三皇子**

    裴靖：查。

    **第三集**

    **3-1 正厅 日 内**

    **人物：沈清晏 顾珩**

    沈清晏：主簪呢？
    """

    private func titles(_ plan: ScriptMaterialImport.Plan, _ area: WorkshopArea) -> [String] {
        plan.entries.filter { $0.area == area }.map(\.title)
    }

    @Test func aRevisedBibleBecomesMaterialsWithoutTheScript() {
        let plan = ScriptMaterialImport.plan(text: Self.bible)
        #expect(plan.entries.first?.area == .genre)
        #expect(plan.entries.first?.text == "古装重生｜新增男二·太子｜3集竖屏短剧·修订版")
        #expect(titles(plan, .characters) == ["沈清晏", "顾珩", "温令仪", "裴靖", "三皇子", "柳娘子"])
        let first = plan.entries.first { $0.area == .characters }
        // The list number goes; the rest is the source, word for word.
        #expect(first?.text == "沈清晏（字昭宁）女主，二十七岁。江南织造世家嫡女。")
        #expect(titles(plan, .synopsis) == ["故事梗概"])
        #expect(plan.entries.first { $0.area == .synopsis }?.text == "沈清晏重生在生产回府之日。\n\n她步步筹谋，清算顾珩。")
        #expect(titles(plan, .storyline) == ["故事大纲"])
        let episodes = plan.entries.filter { $0.area == .outline }
        #expect(episodes.map(\.episode) == [1, 2, 3])
        #expect(episodes.map(\.title) == ["第1集梗概", "第2集梗概", "第3集梗概"])
        #expect(episodes.first?.text == "主位沈清晏重生，反坐下首。")
        #expect(plan.episodeCount == 3)
        // The script itself is not material: no scene, no line of it.
        #expect(!plan.entries.contains { $0.area == .events || $0.area == .manuscript })
        #expect(!plan.entries.contains { $0.text.contains("荒郊雪地") || $0.text.contains("主簪呢") })
    }

    @Test func aPersonTheScenesNeverListIsNamedByHowOftenTheNameRecurs() {
        let text = """
        **人物小传**

        1. 裴靖一品军侯，沈家故交。

        2. 柳娘子沈清晏闺中密友。

        **故事梗概**

        裴靖暗中护着沈清晏。满月宴上裴靖到场，柳娘子作证，裴靖不表白。
        """
        let plan = ScriptMaterialImport.plan(text: text)
        // 裴靖 recurs on its own; 柳娘子 recurs only once, so its line goes by number.
        #expect(titles(plan, .characters) == ["裴靖", "人物2"])
    }

    @Test func peopleUnderTheirOwnHeadingsKeepEverythingBelowThem() {
        let text = """
        # 都市悬疑网剧

        ## 人物

        ### 林夏（女主）
        刑警，三十岁。
        不信巧合。

        ### 周默
        法医，林夏的旧同学。

        ## 结局

        林夏放走了周默。
        """
        let plan = ScriptMaterialImport.plan(text: text)
        #expect(plan.entries.first { $0.area == .genre }?.text == "都市悬疑网剧")
        #expect(titles(plan, .characters) == ["林夏", "周默"])
        #expect(plan.entries.first { $0.title == "林夏" }?.text == "刑警，三十岁。\n不信巧合。")
        #expect(plan.entries.first { $0.area == .ending }?.text == "林夏放走了周默。")
    }

    @Test func aPlainScriptGivesItsSpeakersAndEachEpisodesScenes() {
        let text = """
        第1集

        内. 茶馆 - 日

        掌柜
        来了来了。

        小二
        客官里边请。

        外. 街口 - 日

        掌柜
        上茶。

        第2集

        外. 码头 - 夜

        小二
        船来了。
        """
        let plan = ScriptMaterialImport.plan(text: text)
        #expect(!plan.entries.contains { $0.area == .genre })
        #expect(titles(plan, .characters) == ["掌柜", "小二"])
        #expect(plan.entries.first { $0.title == "小二" }?.text == "原稿中第1–2集出场。")
        let episodes = plan.entries.filter { $0.area == .outline }
        #expect(episodes.map(\.episode) == [1, 2])
        #expect(episodes.first?.text == "原稿场次：\n内. 茶馆 - 日\n外. 街口 - 日")
    }

    @Test func repeatedAndOutOfRangeEpisodesAreReported() {
        let text = """
        **分集梗概**

        第1集：开场。
        第2集：相遇。
        第2集：相遇（另一版）。
        第121集：多出来的一集。
        """
        let plan = ScriptMaterialImport.plan(text: text)
        let episodes = plan.entries.filter { $0.area == .outline }
        #expect(episodes.map(\.episode) == [1, 2])
        #expect(episodes.last?.text == "相遇。\n\n相遇（另一版）。")
        #expect(plan.repeatedEpisodes == [2])
        #expect(plan.droppedEpisodes == [121])
    }

    @Test func applyingAddsWhatIsMissingAndKeepsTheImportAsTheFirstVersion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let session = try WorkshopSession(projectID: UUID(), store: store)
        let kept = try session.add(.characters)
        try session.edit(kept, title: "沈清晏", text: "作者已经写好的沈清晏。")

        var plan = ScriptMaterialImport.Plan()
        plan.entries = [
            .init(area: .genre, title: "故事类型", text: "45集竖屏短剧"),
            .init(area: .characters, title: "沈清晏", text: "原稿里的沈清晏。"),
            .init(area: .characters, title: "顾珩", text: "原稿里的顾珩。"),
            .init(area: .outline, title: "第45集梗概", text: "渡口告别。", episode: 45),
        ]
        let report = try ScriptMaterialImport.apply(plan, fileName: "顾先生.md", to: session, store: store)

        #expect(report.skipped == 1)
        #expect(report.addedByGroup == [.characters: 1, .legacy: 2])
        #expect(report.raisedEpisodeCountTo == 45)
        #expect(session.document.spec.episodeCount == 45)
        #expect(session.card(kept)?.draft == "作者已经写好的沈清晏。")
        let finale = try #require(session.document.cards.first { $0.title == "第45集梗概" })
        #expect(finale.episodeOrdinal == 45)
        let history = try MaterialHistoryStore.load(entryID: finale.id, title: finale.title, text: finale.draft, store: store)
        #expect(history.versions.map(\.source) == [.imported])
        #expect(history.versions.first?.note == "从「顾先生.md」导入")

        // The same file twice adds nothing.
        let again = try ScriptMaterialImport.apply(plan, fileName: "顾先生.md", to: session, store: store)
        #expect(again.added == 0 && again.skipped == 4 && again.raisedEpisodeCountTo == nil)
        let summary = ScriptMaterialImport.summary(report, fileName: "顾先生.md", text: .untouched)
        #expect(summary.hasPrefix("已读入 顾先生.md。资料新增：人物 1 条、待整理 2 条。"))
        #expect(summary.hasSuffix("正文没有改动。"))
    }

    private func makeProject(_ bodies: [String]) throws -> (ModelContainer, StoryProject) {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "改稿")
        container.mainContext.insert(project)
        for (offset, body) in bodies.enumerated() {
            let episode = StoryEpisode(ordinal: offset + 1, title: "")
            episode.bodyText = body
            episode.project = project
            project.episodes.append(episode)
            container.mainContext.insert(episode)
        }
        project.activeEpisodeID = project.episodes.first?.id
        project.screenplayText = bodies.first ?? ""
        try container.mainContext.save()
        return (container, project)
    }

    @Test func importingToReworkFillsMaterialsAndLeavesTheTextEmpty() throws {
        let (container, project) = try makeProject([""])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let session = try WorkshopSession(projectID: project.id, store: store)

        let outcome = try ScriptMaterialImport.importScript(Self.bible, fileName: "顾先生.md", fillingEmptyText: false,
            project: project, context: container.mainContext, session: session, store: store)

        #expect(outcome.text == .untouched)
        #expect(project.episodes.count == 1)
        #expect(project.screenplayText.isEmpty && project.episodes.allSatisfy { $0.bodyText.isEmpty })
        #expect(session.document.cards.count == 1 + 6 + 1 + 1 + 3)
        #expect(try store.read("research/source-original.md") == Self.bible)
        #expect(try store.read("research/source-name.txt") == "顾先生.md")
        #expect(try store.read(ScriptIntake.statusPath) == outcome.summary)
        #expect(outcome.summary.hasSuffix("正文没有改动。"))

        // Writing episode 2: its synopsis binds, the others are context for theirs.
        let materials = StoryMaterialCatalog.materials(plan: ScreenplayStoryPlan(), workshop: session.document, episode: 2)
        let synopses = materials.filter { $0.kind == WorkshopArea.outline.title }
        #expect(synopses.filter { $0.status == .current }.map(\.title) == ["第2集梗概"])
        #expect(synopses.filter { $0.status == .reference }.count == 2)
        #expect(materials.filter { $0.group == .characters }.allSatisfy { $0.status == .current })
        #expect([WorkshopArea.premise.title, WorkshopArea.genre.title].contains(materials.first?.kind ?? ""))
    }

    @Test func theEpisodesGoIntoTheTextOnlyWhenAskedAndOnlyWhenItIsEmpty() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)

        let (container, empty) = try makeProject([""])
        let filled = try ScriptMaterialImport.importScript(Self.bible, fileName: "顾先生.md", fillingEmptyText: true,
            project: empty, context: container.mainContext,
            session: try WorkshopSession(projectID: empty.id, store: store), store: store)
        #expect(filled.text == .filled)
        #expect(empty.episodes.count == 3)
        #expect(filled.summary.hasSuffix("各集原文已放进正文。"))

        let otherRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        let otherStore = LockedBundleStore(root: otherRoot)
        let (otherContainer, written) = try makeProject(["内. 茶馆 - 日\n\n作者自己的第一集。"])
        let kept = try ScriptMaterialImport.importScript(Self.bible, fileName: "顾先生.md", fillingEmptyText: true,
            project: written, context: otherContainer.mainContext,
            session: try WorkshopSession(projectID: written.id, store: otherStore), store: otherStore)
        #expect(kept.text == .keptExisting)
        #expect(written.episodes.count == 1)
        #expect(written.screenplayText == "内. 茶馆 - 日\n\n作者自己的第一集。")
    }

    @Test func digestNewsAboutAnImportedEpisodeOrPersonLandsOnThatEntry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let session = try WorkshopSession(projectID: UUID(), store: store)
        try ScriptMaterialImport.apply(ScriptMaterialImport.plan(text: Self.bible), fileName: "顾先生.md",
                                       to: session, store: store)
        let synopsis = try #require(session.document.cards.first { $0.title == "第2集梗概" })
        let person = try #require(session.document.cards.first { $0.area == .characters && $0.title == "顾珩" })

        // 正文整理 of a rewritten episode 2, with and without the model naming the entry.
        let episodeID = UUID()
        let text = "内. 书房 - 日\n\n顾珩把账册推了回去。"
        let digest = StoryDigest(id: episodeID, episodeTitle: "第2集", episodeOrdinal: 2,
            sourceHash: LockedBundleStore.hash(text), provider: nil, model: nil, items: [
                StoryDigestItem(group: .episodes, title: "第2集梗概", text: "顾珩退回账册。", quote: nil),
                StoryDigestItem(group: .characters, title: "顾珩", text: "第一次拒绝安若初。", quote: nil),
                StoryDigestItem(group: .characters, title: "沈清晏", text: "没有出面。", quote: nil,
                                targetID: session.document.cards.first { $0.title == "沈清晏" }?.id),
            ], conflicts: [])
        let beats = ScreenplayStoryPlan().mergingWorkshop(session.document).beats
        let resolution = StoryDigestPresentation.resolve([digest], beats: beats, texts: [episodeID: text])
        #expect(resolution.notesByEntry[synopsis.id]?.count == 1)
        #expect(resolution.notesByEntry[person.id]?.count == 1)
        #expect(resolution.notesByEntry.values.joined().count == 3)
        #expect(resolution.newByGroup.isEmpty)
    }

    /// The author's own revised script, when a copy has been put where the
    /// sandboxed test host can read it. Skipped otherwise.
    @Test func theAuthorsRevisedScriptReadsAsExpected() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("script-material-sample.md")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let plan = ScriptMaterialImport.plan(text: try String(contentsOf: url, encoding: .utf8))
        for entry in plan.entries {
            print("[\(entry.area.title)] \(entry.title) #\(entry.episode): \(entry.text.prefix(40).replacingOccurrences(of: "\n", with: "⏎"))")
        }
        print("repeated \(plan.repeatedEpisodes) dropped \(plan.droppedEpisodes)")
        #expect(plan.entries.filter { $0.area == .genre }.count == 1)
        #expect(plan.entries.first?.text.contains("45集竖屏短剧") == true)
        #expect(titles(plan, .characters) == ["沈清晏", "顾珩", "安若初", "温令仪", "张怀月", "李安", "顾远山",
                                              "谢婉", "裴靖", "柳娘子", "苏云袖", "李之", "三皇子"])
        #expect(titles(plan, .synopsis) == ["故事梗概"])
        #expect(titles(plan, .storyline) == ["故事大纲"])
        #expect(plan.entries.filter { $0.area == .outline }.map(\.episode) == Array(1...45))
        #expect(!plan.entries.contains { $0.area == .events })
        #expect(plan.repeatedEpisodes.isEmpty && plan.droppedEpisodes.isEmpty)

        // Writing episode 3 from it: the type and that episode's synopsis bind,
        // and everything binding fits the 试一笔 budget with room to spare.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let session = try WorkshopSession(projectID: UUID(), store: store)
        try ScriptMaterialImport.apply(plan, fileName: url.lastPathComponent, to: session, store: store)
        let materials = StoryMaterialCatalog.materials(plan: ScreenplayStoryPlan(), workshop: session.document, episode: 3)
        let binding = materials.filter(\.isBinding)
        #expect(binding.contains { $0.group == .premise })
        #expect(binding.filter { $0.group == .episodes }.map(\.title) == ["第3集梗概"])
        let size = binding.reduce(0) { $0 + $1.title.utf16.count + $1.text.utf16.count }
        #expect(size < CreativeWritingContextBuilder.bindingMaterialsUTF16 / 2)
    }
}
