import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct ScriptIntakeTests {
    @Test func cueLineSplitsIntoCharacterParentheticalAndDialogue() {
        let formatted = FountainParser.elementFormattedText("安若初(挑衅):嫂嫂,城南账房近三月进项,我已核对完毕。\n沈清晏眼皮未抬。")
        let types = FountainParser.paragraphs(in: formatted).filter { !$0.trimmedText.isEmpty }.map(\.inferredType)
        #expect(formatted.contains("安若初\n（挑衅）\n嫂嫂"))
        #expect(types.contains(.character))
        #expect(types.contains(.parenthetical))
        #expect(types.contains(.dialogue))
        #expect(FountainParser.paragraphs(in: formatted).contains { $0.trimmedText == "沈清晏眼皮未抬。" && $0.inferredType == .action })
    }

    @Test func shortSpokenCommandsRemainDialogue() {
        let paragraphs = FountainParser.paragraphs(in: "安若初\n你先看一下。\n我想拿回去。")
        for spoken in ["你先看一下。", "我想拿回去。"] {
            #expect(paragraphs.contains { $0.trimmedText == spoken && $0.inferredType == .dialogue })
        }
    }

    @Test func importDropsTrianglesAndKeepsBrackets() {
        let cleaned = ScriptIntake.cleaningImportedSymbols("""
        △顾府账房内，安若初（挑衅）：嫂嫂。
        ▲她听见“咔嚓”一声。
        ※注 ★
        （低声）
        《并蒂莲》
        """)
        #expect(!cleaned.contains("△"))
        #expect(!cleaned.contains("▲"))
        #expect(!cleaned.contains("★"))
        #expect(cleaned.contains("安若初（挑衅）：嫂嫂。"))
        #expect(cleaned.contains("（低声）"))
        #expect(cleaned.contains("《并蒂莲》"))
        #expect(cleaned.contains("“咔嚓”"))
    }

    @Test func plainTextSplitsEpisodesScenesAndOfflineElements() throws {
        let text = """
        第10集

        内. 灵堂 - 夜

        沈清晏坐起来。

        顾珩
        你还活着。

        第3集

        外. 门口 - 日

        安若初下了马车。
        """
        let document = ScriptIntake.analyze(fileName: "慕晚.txt", text: text)
        #expect(document.parts.map(\.ordinal) == [1, 2])
        #expect(document.scenes.count >= 2)
        #expect(document.scenes.contains { $0.episode == 1 && $0.heading.contains("灵堂") })
        #expect(document.scenes.contains { $0.names.contains("顾珩") })
        let elements = ScriptIntake.offlineElements(document)
        #expect(elements.logline.contains("沈清晏") || elements.logline.contains("坐"))
        #expect(elements.charactersMarkdown.contains("## 顾珩"))
        #expect(elements.outlineMarkdown.contains("## 第1集"))
        #expect(elements.outlineMarkdown.contains("## 第2集"))
        #expect(elements.source == "结构")
        #expect(!elements.charactersMarkdown.contains("**"))
    }

    @Test func ingestFillsAnEmptyProjectAndDoesNotLock() async throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("intake-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        let text = """
        第10集

        内. 灵堂 - 夜

        顾珩
        先封存。

        第3集

        外. 门口 - 日

        安若初
        我来晚了。
        """
        try text.write(to: url, atomically: true, encoding: .utf8)
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(id: storeProjectID(store), title: "空项目")
        container.mainContext.insert(project)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: container.mainContext)
        let lockPaths = try LockKind.authorFacing.map { try store.url($0.path).path }
        let before = lockPaths.map { FileManager.default.fileExists(atPath: $0) }
        let notificationProbe = ScriptIntakeNotificationProbe(projectID: project.id)
        let observer = NotificationCenter.default.addObserver(
            forName: ScreenplayEditorSync.episodeSplitApplied,
            object: nil,
            queue: .main
        ) { [weak notificationProbe] notification in
            let object = notification.object as? UUID
            let text = notification.userInfo?["text"] as? String ?? ""
            let resetAssignments = notification.userInfo?["resetAssignments"] as? Bool ?? false
            notificationProbe?.receive(object: object, text: text, resetAssignments: resetAssignments)
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let result = try await ScriptIntake.ingest(url: url, project: project, context: container.mainContext, store: store)

        #expect(result.wroteBodies)
        #expect(result.wroteCharacterDraft)
        #expect(result.wroteOutlineDraft)
        #expect(result.episodeCount == 2)
        #expect(project.episodes.count == 2)
        #expect(project.episodes.contains { $0.bodyText.contains("先封存") })
        #expect(notificationProbe.text.contains("先封存"))
        #expect(notificationProbe.resetAssignments)
        #expect(try store.read("research/source-original.md") == text)
        let normalized = try store.read("research/source.md")
        #expect(normalized.contains("第1集"))
        #expect(normalized.contains("第2集"))
        #expect(!normalized.contains("第10集"))
        #expect(!normalized.contains("第3集"))
        let after = lockPaths.map { FileManager.default.fileExists(atPath: $0) }
        #expect(after == before)
        let draft = try store.read(LockKind.characters.draftPath)
        #expect(draft.contains("顾珩"))
    }

    @Test func existingBodiesAndDraftsStayUntouched() async throws {
        let store = try makeStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.write("已有夜间人设草稿，不要盖住。", to: LockKind.characters.draftPath)
        try store.write("已有夜间大纲草稿，不要盖住。", to: LockKind.outline.draftPath)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("intake-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: url) }
        try "第1集\n\n内. 房 - 日\n\n顾珩\n新导入。\n".write(to: url, atomically: true, encoding: .utf8)
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(id: storeProjectID(store), title: "已有正文")
        container.mainContext.insert(project)
        let episode = StoryEpisode(ordinal: 1, title: "第 1 集", bodyText: "第1集\n原来的正文。")
        episode.project = project
        project.episodes.append(episode)
        container.mainContext.insert(episode)
        project.screenplayText = episode.bodyText
        let notificationProbe = ScriptIntakeNotificationProbe(projectID: project.id)
        let observer = NotificationCenter.default.addObserver(
            forName: ScreenplayEditorSync.episodeSplitApplied,
            object: nil,
            queue: .main
        ) { [weak notificationProbe] notification in
            let object = notification.object as? UUID
            let text = notification.userInfo?["text"] as? String ?? ""
            let resetAssignments = notification.userInfo?["resetAssignments"] as? Bool ?? false
            notificationProbe?.receive(object: object, text: text, resetAssignments: resetAssignments)
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let result = try await ScriptIntake.ingest(url: url, project: project, context: container.mainContext, store: store)

        #expect(!result.wroteBodies)
        #expect(!result.wroteCharacterDraft)
        #expect(!result.wroteOutlineDraft)
        #expect(episode.bodyText == "第1集\n原来的正文。")
        #expect(notificationProbe.received == false)
        #expect(try store.read(LockKind.characters.draftPath) == "已有夜间人设草稿，不要盖住。")
        #expect(try store.read(LockKind.outline.draftPath) == "已有夜间大纲草稿，不要盖住。")
    }

    private func makeStore() throws -> LockedBundleStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = LockedBundleStore(root: root.appendingPathComponent("Projects/\(UUID().uuidString)", isDirectory: true))
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        return store
    }

    private func storeProjectID(_ store: LockedBundleStore) -> UUID {
        UUID(uuidString: store.root.lastPathComponent) ?? UUID()
    }
}

private final class ScriptIntakeNotificationProbe: @unchecked Sendable {
    let projectID: UUID
    var received = false
    var text = ""
    var resetAssignments = false

    init(projectID: UUID) {
        self.projectID = projectID
    }

    func receive(object: UUID?, text: String, resetAssignments: Bool) {
        guard object == projectID else { return }
        received = true
        self.text = text
        self.resetAssignments = resetAssignments
    }
}
