import Foundation
import PDFKit
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct ProjectRecoveryTests {
    @Test func testHostNeverLoadsAuthorDatabaseOrKeychain() {
        #expect(AppRuntime.usesIsolatedData)
    }
    @Test func manuscriptExportWritesReadablePDFs() throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        _ = try store.lock(.characters, text: "# 人设\n\n## 沈清晏\n\n| 项目 | 内容 |\n|---|---|\n| **身份** | 法医，主动求证 |\n| **原文证据** | 她要证据 |\n")
        _ = try store.lock(.opening, text: "- 现代法医林慕晚穿入其尸体。")
        _ = try store.lock(.outline, text: "法医穿入后拆局。\n\n## 第1集\n灵堂封存伪契。\n")
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "慕晚/测试")
        container.mainContext.insert(project)
        let episode = StoryEpisode(ordinal: 1, title: "第 1 集")
        episode.bodyText = "内. 灵堂 - 日\n\n△ 她按住印泥。\n\n沈清晏\n先封存。\n"
        episode.project = project
        project.episodes = [episode]
        let people = try CanonRegistryStore.build(store).characters
        let names = Set(people.flatMap { [$0.name] + $0.aliases })
        let characters = ManuscriptExport.charactersFile(projectTitle: project.title, characters: people)
        let outline = ManuscriptExport.outlineFile(projectTitle: project.title, markdown: try store.read(LockKind.outline.path))
        let episodeFile = ManuscriptExport.episodeFile(project: project, episode: episode, names: names)
        let empty = StoryEpisode(ordinal: 3, title: "第 3 集")
        empty.project = project
        let emptyFile = ManuscriptExport.episodeFile(project: project, episode: empty, names: names)
        let files = [characters, outline, episodeFile, emptyFile]
        #expect(files.map(\.name) == ["慕晚 测试-人设.pdf", "慕晚 测试-大纲.pdf", "慕晚 测试-第1集.pdf", "慕晚 测试-第3集.pdf"])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try ManuscriptExport.write(files, to: folder)
        #expect(urls.count == 4)
        for file in files {
            #expect(file.data.starts(with: Data("%PDF".utf8)))
            let document = try #require(PDFDocument(data: file.data))
            let text = document.string ?? ""
            #expect(!text.contains("**"))
            #expect(document.pageCount >= 1)
            if file.name.hasSuffix("人设.pdf") {
                #expect(text.contains("沈清晏"))
                #expect(text.contains("法医，主动求证"))
                #expect(!text.contains("先封存"))
            }
            if file.name.hasSuffix("大纲.pdf") {
                #expect(text.contains("灵堂封存伪契"))
                #expect(!text.contains("先封存"))
            }
            if file.name.hasSuffix("第1集.pdf") {
                #expect(text.contains("先封存"))
                #expect(!text.contains("这一集还没有正文"))
                #expect(!text.contains("灵堂封存伪契"))
            }
            if file.name.hasSuffix("第3集.pdf") {
                #expect(text.contains("这一集还没有正文"))
                #expect(!text.contains("先封存"))
            }
        }
    }

    @Test func manuscriptBundlePaginatesCharactersOutlineAndEpisodes() throws {
        let people = [
            CanonCharacter(id: UUID(), name: "沈清晏", aliases: ["林慕晚"], profile: "法医。只按可见痕迹提疑。")
        ]
        let outline = (1...40).map { "## 第\($0)集\n沈清晏继续核对文书，不提前定案。这一集只做一个新的可见动作。" }.joined(separator: "\n")
        let filler = String(repeating: "沈清晏把文书封好，不试印，也不放行副样。", count: 40)
        let episodes = [
            ManuscriptExport.EpisodeSlice(ordinal: 1, title: "第1集", status: "已采用", text: "第1集\n沈清晏\n先封存。\n" + filler),
            ManuscriptExport.EpisodeSlice(ordinal: 3, title: "第3集", status: "候选未采用", text: "第3集\n沈清晏只封存文书。\n" + filler),
            ManuscriptExport.EpisodeSlice(ordinal: 5, title: "第5集", status: "还没有正文", text: "")
        ]
        let file = ManuscriptExport.bundleFile(projectTitle: "慕晚", characters: people, outline: outline, episodes: episodes, names: ["沈清晏", "林慕晚"])
        #expect(file.name == "慕晚-前5集合订.pdf")
        #expect(file.data.starts(with: Data("%PDF".utf8)))
        let document = try #require(PDFDocument(data: file.data))
        #expect(document.pageCount >= 2)
        let text = document.string ?? ""
        #expect(text.contains("慕晚"))
        #expect(text.contains("沈清晏"))
        #expect(text.contains("候选未采用"))
        #expect(text.contains("已采用"))
        #expect(text.contains("这一集还没有正文"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent(file.name)
        try ManuscriptExport.write(file, to: url)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    /// Writes the real 《慕晚》 preview when the vault is readable. Sandbox failures stay in a printed temp path.
    @Test func muwanNightPreviewExportsWhenVaultExists() throws {
        let projectID = try #require(UUID(uuidString: "2348A047-03DC-40E7-B84F-A3243D30CC5B"))
        let vault = URL(fileURLWithPath: "/Users/liuyicheng/Library/Containers/com.liuyicheng.StoryMentor/Data/Library/Application Support/剧核/Projects/\(projectID.uuidString)", isDirectory: true)
        guard FileManager.default.isReadableFile(atPath: vault.appendingPathComponent("project/episodes.json").path) else {
            print("MUWAN_PREVIEW_SKIPPED=unreadable")
            return
        }
        let store = LockedBundleStore(root: vault)
        let snapshot = try JSONDecoder().decode(ProjectSnapshot.self, from: Data(contentsOf: store.url("project/episodes.json")))
        let opening = (try? store.read(LockKind.opening.path)) ?? ""
        let matrix = SeriesPlanPolicy.authoringText(.characters, store: store)
        let people = try CanonRegistryStore.characters(matrix: matrix, opening: opening, namespace: projectID.uuidString)
        let names = Set(people.flatMap { [$0.name] + $0.aliases })
        let outline = SeriesPlanPolicy.authoringText(.outline, store: store)
        let episodes = (1...5).map { ordinal -> ManuscriptExport.EpisodeSlice in
            let episode = snapshot.episodes.first { $0.ordinal == ordinal }
            if let episode,
               let candidate = EpisodeGenerationService.latestCandidate(episodeID: episode.id, store: store),
               candidate.text.contains("夜间修订候选"),
               !candidate.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return ManuscriptExport.EpisodeSlice(
                    ordinal: ordinal,
                    title: episode.title,
                    status: "夜间修订候选，未采用",
                    text: candidate.text)
            }
            let adopted = episode?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !adopted.isEmpty {
                return ManuscriptExport.EpisodeSlice(ordinal: ordinal, title: episode?.title ?? "第\(ordinal)集", status: "已采用", text: episode?.text ?? "")
            }
            if let episode, let candidate = EpisodeGenerationService.latestCandidate(episodeID: episode.id, store: store),
               !candidate.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return ManuscriptExport.EpisodeSlice(ordinal: ordinal, title: episode.title, status: "候选未采用", text: candidate.text)
            }
            return ManuscriptExport.EpisodeSlice(ordinal: ordinal, title: episode?.title ?? "第\(ordinal)集", status: "还没有正文", text: "")
        }
        let file = ManuscriptExport.bundleFile(projectTitle: snapshot.title, characters: people, outline: outline, episodes: episodes, names: names)
        let document = try #require(PDFDocument(data: file.data))
        let text = document.string ?? ""
        #expect(document.pageCount >= 2)
        #expect(text.contains("沈清晏"))
        #expect(text.contains("慕晚"))
        #expect(text.contains("夜间修订候选，未采用"))
        #expect(episodes.count == 5)
        #expect(episodes.allSatisfy { $0.status == "夜间修订候选，未采用" })
        #expect(episodes.allSatisfy { !$0.text.contains("冻死雪地") })
        let destination = URL(fileURLWithPath: "/tmp/慕晚_夜间预览.pdf")
        let written: URL
        do {
            try ManuscriptExport.write(file, to: destination)
            written = destination
        } catch {
            let fallback = FileManager.default.temporaryDirectory.appendingPathComponent("慕晚_夜间预览.pdf")
            try ManuscriptExport.write(file, to: fallback)
            written = fallback
        }
        print("MUWAN_PREVIEW_PAGES=\(document.pageCount)")
        print("MUWAN_PREVIEW_PATH=\(written.path)")
    }
    @Test func candidateDiffIsChineseAndBounded() {
        #expect(EpisodeGenerationService.diff(before: "甲\n乙", after: "甲\n乙") == "这一稿和当前正文相同。")
        let changed = EpisodeGenerationService.diff(before: "旧一行", after: "新一行")
        #expect(changed.contains("新增"))
        #expect(changed.contains("删去"))
        #expect(!changed.contains("+ L"))
        let many = (1...90).map { "行\($0)" }.joined(separator: "\n")
        let capped = EpisodeGenerationService.diff(before: "", after: many)
        #expect(capped.contains("下面只列出前 80 处。"))
        #expect(!capped.contains("+ L"))
        let listed = capped.split(separator: "\n").dropFirst().filter { $0.hasPrefix("新增") || $0.hasPrefix("删去") }
        #expect(listed.count == 80)
    }
    @Test func staleCandidatesAndMultiEpisodeOutputsAreRejected() async throws {
        #expect(throws: (any Error).self) { try EpisodeGenerationService.validateOutput("第2集\n错集", ordinal: 1) }
        #expect(throws: (any Error).self) { try EpisodeGenerationService.validateOutput("第1集\n正文\n第2集\n正文", ordinal: 1) }
        try EpisodeGenerationService.validateOutput("第1集\n内. 房间 - 日\n\n正文。", ordinal: 1)
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "候选测试"); container.mainContext.insert(project)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: container.mainContext)
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let candidate = EpisodeCandidate(id: UUID(), episodeID: project.id, ordinal: 1, baselineHash: "stale", lockHash: "stale", text: "第1集\n候选", createdAt: .now)
        do {
            try await EpisodeGenerationService.adopt(candidate, project: project, context: container.mainContext, store: store)
            Issue.record("Stale candidate was accepted")
        } catch { #expect(project.screenplayText.isEmpty) }
    }
}
