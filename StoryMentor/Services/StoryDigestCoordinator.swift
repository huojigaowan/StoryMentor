import Foundation
import Observation

/// Something that sends a 试一笔 the author is waiting for: a stroke on the
/// 正文 paper or a trial on a 资料 entry. While one is out, 整理 holds back.
@MainActor
protocol StrokeRequestOwner: AnyObject {
    var isSending: Bool { get }
}

/// Runs 正文整理 one episode at a time in the background, only for episodes
/// the author edited, and never while a 试一笔 is waiting for its answer.
/// A running 整理 is never cut off: the web pages and the local Gemini service
/// take one request at a time and cannot drop one cleanly, so on those
/// connections automatic 整理 waits for a quiet spell instead. Results are
/// saved beside the 资料 and never change the episode or the author's entries.
@MainActor
@Observable
final class StoryDigestCoordinator {
    static let shared = StoryDigestCoordinator()

    nonisolated static let automaticKey = "storymentor.digest.automatic"

    private(set) var digestsByProject: [UUID: [StoryDigest]] = [:]
    private(set) var unreadableByProject: [UUID: Int] = [:]
    private(set) var runningEpisodeID: UUID?
    private(set) var runningProjectID: UUID?
    /// One quiet line per project: what happened last.
    private(set) var statusByProject: [UUID: String] = [:]
    private(set) var failedByProject: [UUID: Bool] = [:]
    /// Whether 整理 runs by itself. Off means only 整理本集 runs it.
    var isAutomatic: Bool {
        didSet {
            defaults.set(isAutomatic, forKey: Self.automaticKey)
            if isAutomatic { runNext() }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let strokeSessions = NSHashTable<AnyObject>.weakObjects()

    /// How to read an episode again when its turn comes: always the text as
    /// it is then, never a copy taken when it was queued.
    private struct Pending {
        let projectID: UUID
        let episodeID: UUID
        let store: LockedBundleStore
        let settings: AISettingsStore
        let episode: @MainActor () -> StoryDigestEpisode?
    }
    /// Episodes edited and not yet queued, by project. Only edited episodes are
    /// ever 整理'd automatically; looking at an episode is not editing it.
    @ObservationIgnored private var edited: [UUID: [UUID: Pending]] = [:]
    @ObservationIgnored private var queue: [Pending] = []
    @ObservationIgnored private var lastActivityAt = Date.distantPast
    @ObservationIgnored private var quietTask: Task<Void, Never>?
    /// No typing and no 试一笔 for this long counts as a natural stopping point.
    @ObservationIgnored var quietInterval: Duration = .seconds(180)
    #if DEBUG
    /// UI harness and unit tests answer 整理 without a model.
    @ObservationIgnored var testClient: (any StoryAICompleting)?
    #endif

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isAutomatic = defaults.object(forKey: Self.automaticKey) as? Bool ?? true
    }

    /// Connections that handle one request at a time, where a 试一笔 sent
    /// during a 整理 has to wait for it to finish.
    nonisolated static func takesOneRequestAtATime(_ provider: AIProvider) -> Bool {
        provider != .deepSeek
    }

    // MARK: Reading

    func load(projectID: UUID, store: LockedBundleStore) {
        let result = StoryDigestStore.all(store: store)
        digestsByProject[projectID] = result.digests
        unreadableByProject[projectID] = result.unreadable
    }

    func digests(for projectID: UUID) -> [StoryDigest] { digestsByProject[projectID] ?? [] }

    func digest(episodeID: UUID, projectID: UUID) -> StoryDigest? {
        digests(for: projectID).first { $0.id == episodeID }
    }

    /// The episode whose 整理 holds this entry while it is still on the 资料
    /// page (not adopted, not ignored), or nil.
    func episodeID(ofOpenEntry entryID: UUID, projectID: UUID) -> UUID? {
        digests(for: projectID).first { digest in
            digest.items.contains { $0.id == entryID && $0.isOpen }
                || digest.conflicts.contains { $0.id == entryID && !$0.dismissed }
        }?.id
    }

    /// The text has not changed since its last 整理.
    func isCurrent(_ episode: StoryDigestEpisode, projectID: UUID) -> Bool {
        digest(episodeID: episode.id, projectID: projectID)?.isCurrent(for: episode.text) == true
    }

    // MARK: 试一笔 goes first

    var isStrokeInFlight: Bool {
        strokeSessions.allObjects.contains { ($0 as? any StrokeRequestOwner)?.isSending == true }
    }

    /// A stroke was sent. No 整理 starts until it has its answer and the
    /// author has had a quiet spell.
    func strokeStarted(_ owner: any StrokeRequestOwner) {
        strokeSessions.add(owner)
        noteActivity()
    }

    func strokeFinished() {
        noteActivity()
    }

    // MARK: Automatic 整理

    /// The author is writing in this episode.
    func noteEdited(projectID: UUID, episodeID: UUID, store: LockedBundleStore, settings: AISettingsStore,
                    episode: @escaping @MainActor () -> StoryDigestEpisode?) {
        edited[projectID, default: [:]][episodeID] = Pending(projectID: projectID, episodeID: episodeID,
            store: store, settings: settings, episode: episode)
        noteActivity()
    }

    /// The author left an episode. If they wrote in it, it is next in line:
    /// at once over the API, after a quiet spell on one-at-a-time connections.
    func noteLeft(projectID: UUID, episodeID: UUID) {
        guard let pending = edited[projectID]?[episodeID] else { return }
        edited[projectID]?[episodeID] = nil
        enqueue(pending)
        runNext()
    }

    private var isQuiet: Bool {
        let seconds = Double(quietInterval.components.seconds) + Double(quietInterval.components.attoseconds) / 1e18
        return Date.now.timeIntervalSince(lastActivityAt) >= seconds - 0.01
    }

    private func noteActivity() {
        lastActivityAt = .now
        quietTask?.cancel()
        quietTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.quietInterval)
            guard !Task.isCancelled else { return }
            self.quietTask = nil
            self.becameQuiet()
        }
    }

    /// Everything edited so far is ready for 整理.
    private func becameQuiet() {
        for (projectID, episodes) in edited {
            for pending in episodes.values { enqueue(pending) }
            edited[projectID] = [:]
        }
        runNext()
    }

    private func enqueue(_ pending: Pending) {
        queue.removeAll { $0.projectID == pending.projectID && $0.episodeID == pending.episodeID }
        queue.append(pending)
    }

    private func runNext() {
        guard isAutomatic, runningEpisodeID == nil, !isStrokeInFlight else { return }
        while let next = queue.first {
            // On a one-at-a-time connection a 整理 started now could hold up the
            // author's next 试一笔. Wait for the quiet timer instead.
            if Self.takesOneRequestAtATime(next.settings.provider), !isQuiet { return }
            queue.removeFirst()
            // An episode that is gone, or has not changed since its last 整理, needs nothing.
            guard let episode = next.episode(), episode.id == next.episodeID,
                  !isCurrent(episode, projectID: next.projectID) else { continue }
            var client: (any StoryAICompleting)?
            #if DEBUG
            client = testClient
            #endif
            if start(episode, projectID: next.projectID, store: next.store, settings: next.settings, client: client) {
                return
            }
        }
    }

    // MARK: Running

    /// Starts 整理 for one episode. Unless `force`, an episode whose text has
    /// not changed since its last 整理 is left alone.
    @discardableResult
    func start(_ episode: StoryDigestEpisode, projectID: UUID, store: LockedBundleStore,
               settings: AISettingsStore, force: Bool = false,
               client override: (any StoryAICompleting)? = nil) -> Bool {
        guard runningEpisodeID == nil else { return false }
        if digestsByProject[projectID] == nil { load(projectID: projectID, store: store) }
        guard force || !isCurrent(episode, projectID: projectID) else { return false }
        guard !isStrokeInFlight else {
            statusByProject[projectID] = "试一笔正在进行，整理稍后再开始。"
            return false
        }
        let materials: [CreativeStoryMaterial]
        do {
            // Long text is read in segments; empty text has nothing to read.
            guard !episode.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkbenchError.message(episode.ordinal == 0 ? "正文和导入的原稿都还没有内容，暂时没有可整理的。"
                                                                  : "这一集还没有正文，暂时没有可整理的内容。")
            }
            materials = try StoryMaterialCatalog.current(store: store, episode: episode.ordinal == 0 ? nil : episode.ordinal)
        } catch {
            report(error.localizedDescription, projectID: projectID)
            return false
        }
        runningEpisodeID = episode.id
        runningProjectID = projectID
        failedByProject[projectID] = false
        statusByProject[projectID] = "正在整理\(episode.title.isEmpty ? "第\(episode.ordinal)集" : episode.title)…"
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.runningEpisodeID == episode.id {
                    self.runningEpisodeID = nil
                    self.runningProjectID = nil
                    self.task = nil
                    self.runNext()
                }
            }
            do {
                let route = try await Self.route(settings: settings, override: override)
                var digest = try await StoryDigestService.run(episode: episode, materials: materials,
                    client: route.client, store: store, requestID: UUID(),
                    provider: route.provider?.rawValue ?? route.name, model: route.model,
                    progress: { completed, total in
                        self.statusByProject[projectID] = "正在分段整理\(episode.title)：\(completed)/\(total)，已完成部分可续用…"
                    })
                if let previous = self.digest(episodeID: episode.id, projectID: projectID) {
                    digest = digest.carryingChoices(from: previous)
                }
                try StoryDigestStore.save(digest, store: store)
                self.replace(digest, projectID: projectID)
                let conflicts = digest.conflicts.filter { !$0.dismissed }.count
                self.statusByProject[projectID] = "已整理\(digest.label)" + (conflicts > 0 ? "，发现 \(conflicts) 处与资料不一致。" : "。")
            } catch {
                self.report("整理\(episode.title.isEmpty ? "本集" : episode.title)没有完成：\(error.localizedDescription)",
                            projectID: projectID)
            }
        }
        return true
    }

    /// 整理全剧: the whole text (every episode, or the imported script) read
    /// into the three tables, segment by segment. Saved under the project's ID.
    @discardableResult
    func startWholeStory(text: String, projectID: UUID, store: LockedBundleStore, settings: AISettingsStore,
                         client override: (any StoryAICompleting)? = nil) -> Bool {
        var client = override
        #if DEBUG
        client = client ?? testClient
        #endif
        return start(StoryDigestEpisode(id: projectID, title: "全剧", ordinal: 0, text: text), projectID: projectID,
                     store: store, settings: settings, force: true, client: client)
    }

    // MARK: The author's choices

    /// The author made this item a 资料 entry of their own.
    func markAdopted(itemID: UUID, beatID: UUID, episodeID: UUID, projectID: UUID, store: LockedBundleStore) throws {
        try update(episodeID: episodeID, projectID: projectID, store: store) { digest in
            guard let index = digest.items.firstIndex(where: { $0.id == itemID }) else { return }
            digest.items[index].adoptedBeatID = beatID
        }
    }

    /// The item is news about this entry from now on.
    func retarget(itemID: UUID, episodeID: UUID, to beatID: UUID, projectID: UUID, store: LockedBundleStore) throws {
        try update(episodeID: episodeID, projectID: projectID, store: store) { digest in
            guard let index = digest.items.firstIndex(where: { $0.id == itemID }) else { return }
            digest.items[index].targetID = beatID
        }
    }

    /// Back on the page: the trial that worked it in was taken back.
    func reopen(itemID: UUID, episodeID: UUID, projectID: UUID, store: LockedBundleStore) throws {
        try update(episodeID: episodeID, projectID: projectID, store: store) { digest in
            guard let index = digest.items.firstIndex(where: { $0.id == itemID }) else { return }
            digest.items[index].adoptedBeatID = nil
        }
    }

    func dismiss(entryID: UUID, episodeID: UUID, projectID: UUID, store: LockedBundleStore) throws {
        try update(episodeID: episodeID, projectID: projectID, store: store) { digest in
            if let index = digest.items.firstIndex(where: { $0.id == entryID }) { digest.items[index].dismissed = true }
            if let index = digest.conflicts.firstIndex(where: { $0.id == entryID }) { digest.conflicts[index].dismissed = true }
        }
    }

    // MARK: Private

    private func update(episodeID: UUID, projectID: UUID, store: LockedBundleStore,
                        _ change: (inout StoryDigest) -> Void) throws {
        guard var digest = digest(episodeID: episodeID, projectID: projectID) else { return }
        change(&digest)
        try StoryDigestStore.save(digest, store: store)
        replace(digest, projectID: projectID)
    }

    private func replace(_ digest: StoryDigest, projectID: UUID) {
        var list = digests(for: projectID).filter { $0.id != digest.id }
        list.append(digest)
        digestsByProject[projectID] = list.sorted { $0.episodeOrdinal < $1.episodeOrdinal }
    }

    private func report(_ message: String, projectID: UUID) {
        statusByProject[projectID] = message
        failedByProject[projectID] = true
    }

    private static func route(settings: AISettingsStore, override: (any StoryAICompleting)?) async throws
        -> (client: any StoryAICompleting, provider: AIProvider?, name: String, model: String) {
        if let override { return (override, nil, "test", "test") }
        #if DEBUG
        if CreativePreviewClient.isEnabled { return (CreativePreviewClient(), nil, "preview", "canned") }
        #endif
        let configuration = try await settings.readyConfiguration(for: .draft)
        return (DeepSeekClient(configuration: configuration), configuration.provider,
                configuration.provider.rawValue, configuration.model)
    }
}
