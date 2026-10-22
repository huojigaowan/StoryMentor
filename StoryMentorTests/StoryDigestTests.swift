import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// 正文整理: what it keeps, where it stores it, and how it stays out of the way.
@MainActor
@Suite(.serialized)
struct StoryDigestTests {
    private let episode = StoryDigestEpisode(id: UUID(), title: "第3集", ordinal: 3,
        text: "INT. 渡口 - 夜\n\n沈清晏把怀表放进证物袋。\n\n沈清晏\n我父亲十年前就死了。\n\n船夫\n他昨晚还来过。")

    @Test func onlyCheckableClaimsAreKept() throws {
        let entry = CreativeStoryMaterial(id: UUID(), group: .characters, kind: "人物", title: "沈清晏",
                                          status: .current, text: "法医。父亲还活着，她不知道。")
        let prepared = try StoryDigestService.prepare(episode: episode, materials: [entry])
        let content = """
        {"items":[
          {"group":"plot","title":"情节","text":"她在渡口发现父亲可能还活着。","quote":"他昨晚还来过。","materialID":""},
          {"group":"episodes","title":"第3集梗概","text":"旧分类不再收。","quote":"","materialID":""},
          {"group":"characters","title":"沈清晏","text":"开始怀疑父亲的死。","quote":"这句正文里没有","materialID":"\(entry.id.uuidString)"},
          {"group":"characters","title":"船夫","text":"说父亲昨晚来过。","quote":"他昨晚还来过。","materialID":"\(UUID().uuidString)"},
          {"group":"unknown","title":"多余","text":"不该保留","quote":""},
          {"group":"world","title":"","text":"没有标题","quote":""}
        ],
        "conflicts":[
          {"materialID":"\(entry.id.uuidString)","quote":"我父亲十年前就死了。","explanation":"资料里父亲还活着。"},
          {"materialID":"\(UUID().uuidString)","quote":"他昨晚还来过。","explanation":"不是本次提供的资料。"},
          {"materialID":"\(entry.id.uuidString)","quote":"正文里没有这句","explanation":"引用对不上。"}
        ]}
        """
        let digest = try StoryDigestService.decode(content, episode: episode, prepared: prepared,
                                                   provider: "test", model: "m")
        #expect(digest.items.map(\.title) == ["情节", "沈清晏", "船夫"])
        #expect(digest.items[0].quote == "他昨晚还来过。")
        #expect(digest.items[0].targetID == nil)
        #expect(digest.items[1].quote == nil)
        #expect(digest.items[1].targetID == entry.id)
        // An entry the model was never shown is not trusted as a target.
        #expect(digest.items[2].targetID == nil)
        #expect(digest.conflicts.count == 1)
        #expect(digest.conflicts.first?.materialTitle == "沈清晏")
        #expect(digest.conflicts.first?.quote == "我父亲十年前就死了。")
        #expect(digest.droppedConflicts == 2)
        #expect(digest.isCurrent(for: episode.text))
        #expect(!digest.isCurrent(for: episode.text + "\n新的一行。"))
        #expect(throws: WorkbenchError.self) {
            try StoryDigestService.decode(#"{"items":[],"conflicts":[]}"#, episode: episode, prepared: prepared,
                                          provider: nil, model: nil)
        }
    }

    @Test func everyEntryIsSentAndWhatDoesNotFitGoesByTitleOnly() throws {
        let entry = CreativeStoryMaterial(id: UUID(), group: .characters, kind: "人物", title: "沈清晏",
                                          status: .current, text: "法医。")
        let huge = CreativeStoryMaterial(id: UUID(), group: .world, kind: "世界", title: "总设定",
                                         status: .current, text: String(repeating: "设定。", count: 10_000))
        let otherEpisode = CreativeStoryMaterial(id: UUID(), group: .episodes, kind: "分集方案", title: "第5集梗概",
                                                 status: .reference, text: "别的集。", episode: 5)
        let prepared = try StoryDigestService.prepare(episode: episode, materials: [entry, huge, otherEpisode])
        #expect(prepared.materialsSent.map(\.title) == ["沈清晏"])
        #expect(prepared.omitted == ["总设定"])
        #expect(prepared.knownIDs == Set([entry.id, huge.id, otherEpisode.id]))
        let input = try #require(JSONSerialization.jsonObject(with: Data(prepared.input.utf8)) as? [String: Any])
        #expect((input["materials"] as? [[String: Any]])?.count == 1)
        #expect((input["otherMaterials"] as? [[String: Any]])?.count == 2)
        #expect((input["groups"] as? [[String: Any]])?.count == 3)
        #expect(throws: WorkbenchError.self) {
            try StoryDigestService.prepare(episode: StoryDigestEpisode(id: UUID(), title: "", ordinal: 1, text: " \n"),
                                           materials: [])
        }
        let instruction = StoryAITask.storyDigest.instruction
        #expect(instruction.contains("逐字"))
        #expect(instruction.contains("不要把台词当作世界事实"))
        #expect(instruction.contains("人物一人一张"))
        #expect(!instruction.contains("锁定"))
    }

    @Test func runningSavesBesideTheMaterialsAndUnchangedTextIsNotRedone() async throws {
        let fixture = DigestFixture()
        defer { fixture.cleanup() }
        let coordinator = StoryDigestCoordinator(defaults: fixture.defaults)
        let client = DigestTestClient(content: fixture.reply(for: episode))
        #expect(coordinator.start(episode, projectID: fixture.projectID, store: fixture.store,
                                  settings: fixture.settings(), client: client))
        await fixture.waitUntil { coordinator.runningEpisodeID == nil }
        #expect(client.calls == 1)
        #expect(client.task == .storyDigest)
        let saved = try #require(coordinator.digest(episodeID: episode.id, projectID: fixture.projectID))
        #expect(saved.items.first?.title == "情节")
        #expect(coordinator.statusByProject[fixture.projectID]?.contains("已整理") == true)
        // A fresh coordinator reads the same file back.
        let reloaded = StoryDigestCoordinator(defaults: fixture.defaults)
        reloaded.load(projectID: fixture.projectID, store: fixture.store)
        #expect(reloaded.digest(episodeID: episode.id, projectID: fixture.projectID) == saved)
        // Same text: nothing to do, no request.
        #expect(!coordinator.start(episode, projectID: fixture.projectID, store: fixture.store,
                                   settings: fixture.settings(), client: client))
        #expect(client.calls == 1)
    }

    @Test func aRunningTidyIsNeverCutOffAndNoneStartsWhileAStrokeWaits() async throws {
        let fixture = DigestFixture()
        defer { fixture.cleanup() }
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let coordinator = StoryDigestCoordinator(defaults: fixture.defaults)
        let slow = DigestTestClient(content: fixture.reply(for: episode), delay: .milliseconds(300))
        #expect(coordinator.start(episode, projectID: fixture.projectID, store: fixture.store,
                                  settings: fixture.settings(), client: slow))
        let session = try fixture.sendingSession()
        coordinator.strokeStarted(session)
        // One-at-a-time connections cannot drop a request cleanly, so it finishes.
        #expect(coordinator.runningEpisodeID == episode.id)
        await fixture.waitUntil { coordinator.runningEpisodeID == nil }
        #expect(coordinator.digest(episodeID: episode.id, projectID: fixture.projectID) != nil)
        // While the stroke still waits for its answer, no new 整理 starts.
        #expect(session.isSending)
        let other = StoryDigestEpisode(id: UUID(), title: "第4集", ordinal: 4, text: "另一集。")
        #expect(!coordinator.start(other, projectID: fixture.projectID, store: fixture.store,
                                   settings: fixture.settings(), client: slow))
        #expect(coordinator.statusByProject[fixture.projectID]?.contains("试一笔正在进行") == true)
        session.stop()
    }

    @Test func aFreshTidyKeepsWhatTheAuthorAlreadyDecided() async throws {
        let fixture = DigestFixture()
        defer { fixture.cleanup() }
        let coordinator = StoryDigestCoordinator(defaults: fixture.defaults)
        let client = DigestTestClient(content: fixture.reply(for: episode))
        coordinator.start(episode, projectID: fixture.projectID, store: fixture.store,
                          settings: fixture.settings(), client: client)
        await fixture.waitUntil { coordinator.runningEpisodeID == nil }
        let first = StoryDigestPresentation.entries(coordinator.digests(for: fixture.projectID),
                                                    texts: [episode.id: episode.text])
        let summary = try #require(first.items[.plot]?.first)
        let boatman = try #require(first.items[.characters]?.first)
        try coordinator.markAdopted(itemID: summary.id, beatID: UUID(), episodeID: episode.id,
                                    projectID: fixture.projectID, store: fixture.store)
        try coordinator.dismiss(entryID: boatman.id, episodeID: episode.id, projectID: fixture.projectID,
                                store: fixture.store)
        // 整理 the same episode again: the same items come back with new IDs.
        #expect(coordinator.start(episode, projectID: fixture.projectID, store: fixture.store,
                                  settings: fixture.settings(), force: true, client: client))
        await fixture.waitUntil { coordinator.runningEpisodeID == nil }
        #expect(client.calls == 2)
        let again = StoryDigestPresentation.entries(coordinator.digests(for: fixture.projectID),
                                                    texts: [episode.id: episode.text])
        #expect(again.items.isEmpty)
    }

    @Test func adoptedAndDismissedEntriesLeaveThePageAndStalenessIsShown() async throws {
        let fixture = DigestFixture()
        defer { fixture.cleanup() }
        let coordinator = StoryDigestCoordinator(defaults: fixture.defaults)
        let client = DigestTestClient(content: fixture.reply(for: episode))
        coordinator.start(episode, projectID: fixture.projectID, store: fixture.store,
                          settings: fixture.settings(), client: client)
        await fixture.waitUntil { coordinator.runningEpisodeID == nil }
        let digests = coordinator.digests(for: fixture.projectID)
        var entries = StoryDigestPresentation.entries(digests, texts: [episode.id: episode.text])
        #expect(entries.items[.plot]?.count == 1)
        #expect(entries.items[.characters]?.count == 1)
        #expect(entries.items[.plot]?.first?.isStale == false)

        let changed = StoryDigestPresentation.entries(digests, texts: [episode.id: episode.text + "\n补一句。"])
        #expect(changed.items[.plot]?.first?.isStale == true)
        // An episode that was deleted has nothing to compare with.
        #expect(StoryDigestPresentation.entries(digests, texts: [:]).items.isEmpty)

        let summary = try #require(entries.items[.plot]?.first)
        try coordinator.markAdopted(itemID: summary.id, beatID: UUID(), episodeID: episode.id,
                                    projectID: fixture.projectID, store: fixture.store)
        let character = try #require(entries.items[.characters]?.first)
        try coordinator.dismiss(entryID: character.id, episodeID: episode.id, projectID: fixture.projectID,
                                store: fixture.store)
        entries = StoryDigestPresentation.entries(coordinator.digests(for: fixture.projectID),
                                                  texts: [episode.id: episode.text])
        #expect(entries.items.isEmpty)
        let reloaded = StoryDigestCoordinator(defaults: fixture.defaults)
        reloaded.load(projectID: fixture.projectID, store: fixture.store)
        #expect(StoryDigestPresentation.entries(reloaded.digests(for: fixture.projectID),
                                                texts: [episode.id: episode.text]).items.isEmpty)
    }

    @Test func onTheWebChannelAStrokeWaitsBehindARunningTidyAndThenGoesThrough() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let digestID = UUID()
        let order = DigestReference<[String]>([])
        let bridge = DeepSeekWebBridge(requestStoreRoot: root, defaults: UserDefaults(suiteName: "digest.\(UUID())")!,
                                       adapter: { operation, record in
            if operation == "poll", record?.id == digestID {
                try await Task.sleep(for: .milliseconds(300))
            }
            if operation == "poll" { order.value.append(record?.id == digestID ? "整理" : "试一笔") }
            let status = operation == "poll" ? "completed" : (operation == "send" ? "submitted" : "prepared")
            return DeepSeekSafariResult(ok: true, operation: operation, status: status, composerObserved: true,
                                        tabURL: "https://chat.deepseek.com/a/chat/s/test", sessionID: "s",
                                        response: status == "completed" ? "收到。" : nil, errorCode: nil, error: nil)
        })
        let tidy = Task { try await bridge.complete(prompt: "整理第3集", requestID: digestID) }
        try await Task.sleep(for: .milliseconds(100))
        let stroke = try await bridge.complete(prompt: "试一笔", requestID: UUID())
        #expect(stroke == "收到。")
        #expect(try await tidy.value == "收到。")
        // The page served one request at a time: 整理 first, the stroke right after; nothing left stuck.
        #expect(order.value == ["整理", "试一笔"])
        #expect(bridge.pendingRequests.allSatisfy { $0.status == .completed })
        // Gemini 网页版 keeps its own record IDs, derived the same way every time.
        #expect(DeepSeekClient.webRequestID(for: digestID, provider: .deepSeekWeb) == digestID)
        #expect(DeepSeekClient.webRequestID(for: digestID, provider: .geminiSafari)
            == DeepSeekClient.webRequestID(for: digestID, provider: .geminiSafari))
        #expect(DeepSeekClient.webRequestID(for: digestID, provider: .geminiSafari) != digestID)
    }
}

/// Automatic 整理: it follows the writing, waits for strokes, and never runs
/// for episodes the author only looked at.
@MainActor
@Suite(.serialized)
struct StoryDigestAutomaticTests {
    @Test func anEditedEpisodeIsTidiedAfterAQuietSpellButBrowsingIsNot() async throws {
        let fixture = DigestFixture()
        defer { fixture.cleanup() }
        let (coordinator, client, shelf) = fixture.automatic()
        coordinator.noteLeft(projectID: fixture.projectID, episodeID: shelf.ids[0])
        try await Task.sleep(for: .milliseconds(150))
        #expect(client.calls == 0)

        fixture.edit(shelf.ids[0], in: coordinator, shelf: shelf)
        await fixture.waitUntil { coordinator.digest(episodeID: shelf.ids[0], projectID: fixture.projectID) != nil }
        #expect(client.calls == 1)
        // Edited again but back to the same text: nothing new to 整理.
        fixture.edit(shelf.ids[0], in: coordinator, shelf: shelf)
        try await Task.sleep(for: .milliseconds(200))
        #expect(client.calls == 1)
    }

    @Test func withAutomaticOffNothingRunsUntilItIsTurnedBackOn() async throws {
        let fixture = DigestFixture()
        defer { fixture.cleanup() }
        let (coordinator, client, shelf) = fixture.automatic()
        coordinator.isAutomatic = false
        fixture.edit(shelf.ids[0], in: coordinator, shelf: shelf)
        try await Task.sleep(for: .milliseconds(200))
        #expect(client.calls == 0)
        #expect(UserDefaults(suiteName: fixture.suite)?.bool(forKey: StoryDigestCoordinator.automaticKey) == false)
        coordinator.isAutomatic = true
        await fixture.waitUntil { client.calls == 1 }
        #expect(client.calls == 1)
    }

    @Test func leavingAnotherEpisodeQueuesItBehindTheOneRunning() async throws {
        let fixture = DigestFixture()
        defer { fixture.cleanup() }
        let (coordinator, client, shelf) = fixture.automatic(delay: .milliseconds(300))
        coordinator.quietInterval = .seconds(60)
        fixture.edit(shelf.ids[0], in: coordinator, shelf: shelf)
        fixture.edit(shelf.ids[1], in: coordinator, shelf: shelf)
        coordinator.noteLeft(projectID: fixture.projectID, episodeID: shelf.ids[0])
        #expect(coordinator.runningEpisodeID == shelf.ids[0])
        coordinator.noteLeft(projectID: fixture.projectID, episodeID: shelf.ids[1])
        #expect(coordinator.runningEpisodeID == shelf.ids[0])
        await fixture.waitUntil {
            coordinator.digest(episodeID: shelf.ids[1], projectID: fixture.projectID) != nil
        }
        #expect(client.calls == 2)
        #expect(coordinator.digest(episodeID: shelf.ids[0], projectID: fixture.projectID) != nil)
    }

    @Test func onAOneRequestConnectionAutomaticTidyWaitsForAQuietSpell() async throws {
        let fixture = DigestFixture()
        defer { fixture.cleanup() }
        let (coordinator, client, shelf) = fixture.automatic()
        coordinator.quietInterval = .milliseconds(400)
        let gemini = fixture.settings(provider: .geminiWeb)
        #expect(StoryDigestCoordinator.takesOneRequestAtATime(.geminiWeb))
        #expect(StoryDigestCoordinator.takesOneRequestAtATime(.deepSeekWeb))
        #expect(!StoryDigestCoordinator.takesOneRequestAtATime(.deepSeek))
        fixture.edit(shelf.ids[0], in: coordinator, shelf: shelf, settings: gemini)
        // Leaving the episode does not start it at once on this connection.
        coordinator.noteLeft(projectID: fixture.projectID, episodeID: shelf.ids[0])
        #expect(coordinator.runningEpisodeID == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(client.calls == 0)
        await fixture.waitUntil { coordinator.digest(episodeID: shelf.ids[0], projectID: fixture.projectID) != nil }
        #expect(client.calls == 1)
    }

    @Test func anAdoptedEpisodeSummaryIsFiledUnderItsOwnEpisode() throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "分集归属")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let workshop = try WorkshopSession(projectID: project.id, store: .project(project.id))
        let controller = ScreenplayPlanningController(session: session, workshop: workshop)
        #expect(project.currentEpisode?.ordinal == 1)
        let beatID = try #require(controller.addTemplate(.outline, ordinal: 3))
        let cardID = try #require(controller.plan.beats.first { $0.id == beatID }?.workshopCardID)
        #expect(workshop.card(cardID)?.episodeOrdinal == 3)
        // Beyond the plan's episode count it lands on the last planned episode, never 0.
        let lateID = try #require(controller.addTemplate(.outline, ordinal: 999))
        let lateCard = try #require(controller.plan.beats.first { $0.id == lateID }?.workshopCardID)
        #expect(workshop.card(lateCard)?.episodeOrdinal == workshop.document.spec.episodeCount)
    }
}

/// Episode texts a test can change, read the way the editor reads them.
@MainActor
private final class DigestShelf {
    let ids = [UUID(), UUID()]
    var texts: [UUID: String] = [:]

    init() {
        texts[ids[0]] = "沈清晏把怀表放进证物袋。\n\n船夫\n他昨晚还来过。"
        texts[ids[1]] = "第二集。\n\n船夫\n他昨晚还来过。"
    }

    func episode(_ id: UUID) -> StoryDigestEpisode? {
        texts[id].map { StoryDigestEpisode(id: id, title: "", ordinal: ids.firstIndex(of: id).map { $0 + 1 } ?? 1, text: $0) }
    }
}

private final class DigestReference<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

private final class DigestTestClient: StoryAICompleting {
    let content: String
    let delay: Duration
    var calls = 0
    var task: StoryAITask?

    init(content: String, delay: Duration = .zero) {
        self.content = content
        self.delay = delay
    }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        calls += 1
        self.task = task
        if delay > .zero { try await Task.sleep(for: delay) }
        return StoryAICompletion(content: content, usage: .zero, task: task)
    }
}

@MainActor
private struct DigestFixture {
    let projectID = UUID()
    let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let suite = "StoryDigestTests.\(UUID().uuidString)"
    var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    func reply(for episode: StoryDigestEpisode) -> String {
        """
        {"items":[{"group":"plot","title":"情节","text":"她在渡口得知父亲可能还活着。","quote":"他昨晚还来过。"},
        {"group":"characters","title":"船夫","text":"知道沈父的行踪。","quote":"他昨晚还来过。"}],"conflicts":[]}
        """
    }

    func settings(provider: AIProvider = .deepSeek) -> AISettingsStore {
        AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: URL(string: "https://example.invalid")!, model: "test", thinkingEnabled: false, provider: provider))
    }

    /// A session whose stroke is waiting for the (canned, slow) model.
    func sendingSession() throws -> CreativeRevisionSession {
        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "第1集", text: "她推开门。")
        let session = CreativeRevisionSession(projectID: projectID, documentID: source.documentID, store: store)
        try session.capture(sources: [source], range: NSRange(location: 0, length: source.text.utf16.count),
                            scope: .selection, title: source.title)
        session.instructionDraft = "让她更冷"
        session.send(settings: settings())
        #expect(session.isSending)
        return session
    }

    func automatic(delay: Duration = .zero) -> (StoryDigestCoordinator, DigestTestClient, DigestShelf) {
        let coordinator = StoryDigestCoordinator(defaults: defaults)
        coordinator.quietInterval = .milliseconds(50)
        let client = DigestTestClient(content: """
            {"items":[{"group":"plot","title":"情节","text":"有人说父亲昨晚来过。","quote":"他昨晚还来过。"}],"conflicts":[]}
            """, delay: delay)
        coordinator.testClient = client
        return (coordinator, client, DigestShelf())
    }

    func edit(_ episodeID: UUID, in coordinator: StoryDigestCoordinator, shelf: DigestShelf,
              settings: AISettingsStore? = nil) {
        coordinator.noteEdited(projectID: projectID, episodeID: episodeID, store: store, settings: settings ?? self.settings()) {
            shelf.episode(episodeID)
        }
    }

    func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(25)) }
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: store.root)
        UserDefaults().removePersistentDomain(forName: suite)
    }
}
