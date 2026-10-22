import Foundation
import Observation

/// Project-level ideas remain exploratory, separate from every manuscript and
/// confirmed story fact. Keeping an idea never writes to an editor.
@MainActor @Observable
final class LibraryBrainstormSession: StrokeRequestOwner {
    let projectID: UUID
    let store: LockedBundleStore
    var topic = LibraryBrainstormTopic.plot { didSet { scheduleSave() } }
    var seed = "" { didSet { scheduleSave() } }
    var useContext = false { didSet { scheduleSave() } }
    private(set) var ideas: [LibraryBrainstormIdea] = []
    private(set) var keepers: [LibraryBrainstormIdea] = []
    private(set) var excluded: [LibraryBrainstormIdea] = []
    private(set) var lastRequest: LibraryBrainstormRequest?
    /// The request that produced the displayed batch, independent of a later
    /// pending, failed or cancelled request retained for traceability.
    private(set) var resultRequest: LibraryBrainstormRequest?
    private(set) var isSending = false
    private(set) var progress = ""
    private(set) var error = ""
    private(set) var status = ""
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var isLoading = false
    @ObservationIgnored private var requestToken: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(projectID: UUID, store: LockedBundleStore) {
        self.projectID = projectID
        self.store = store
        do {
            isLoading = true
            if let saved = try load() {
                revision = saved.revision
                topic = saved.topic; seed = saved.seed; useContext = saved.useContext
                ideas = saved.ideas; keepers = saved.keepers; excluded = saved.excluded
                lastRequest = saved.lastRequest
                resultRequest = saved.resultRequest
                if saved.wasGenerating { status = "上次发散没有完成；保留的想法仍在，不会自动重发。" }
            }
            isLoading = false
        } catch {
            isLoading = false
            self.error = "创意记录无法读取，原文件保留：\(error.localizedDescription)"
        }
    }

    var canGenerate: Bool { !isSending && !seed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var contextDescription: String {
        let scope = "新一轮最多带入最近 4 个保留想法和 10 个排除方向；完整创意池仍会保存。"
        guard let resultRequest else {
            return (useContext ? "发送时只参考当前选段；没有选区时取光标附近段落及有限前后文。"
                : "自由构思：只使用这里的想法和你的取舍，不读取正文或素材。") + scope
        }
        let passage = resultRequest.context.map { "这一组参考「\($0.title)」的局部正文。" } ?? "这一组没有读取正文。"
        return passage + "带入 \(resultRequest.keptIdeas.count) 个保留想法、\(resultRequest.rejectedDirections.count) 个排除方向"
            + (resultRequest.focusIdea == nil ? "。" : "，并沿选中的想法继续发散。") + "\n" + scope
    }

    func report(_ failure: Error) { error = failure.localizedDescription }

    func generate(context: LibraryAIRequest?, settings: AISettingsStore,
                  focusID: UUID? = nil, client injected: (any StoryAICompleting)? = nil) {
        guard !isSending else { return }
        do {
            guard !useContext || context != nil else {
                throw WorkbenchError.message("尚未取到当前正文，请选好范围，或关闭参考正文后自由构思。")
            }
            let focus = focusID.flatMap(find)
            guard focusID == nil || focus != nil else { throw WorkbenchError.message("这个想法已不在当前创意记录中。") }
            let request = try LibraryBrainstormService.prepare(topic: topic, seed: seed,
                context: useContext ? context : nil, keptIdeas: Array(keepers.suffix(4)),
                rejectedDirections: excluded.suffix(10).map(\.direction), focusIdea: focus)
            let token = UUID()
            let provider = settings.provider
            let selectedModel = settings.selectedModel
            lastRequest = request
            isSending = true
            do { try flush() }
            catch { isSending = false; throw error }
            requestToken = token
            error = ""; status = ""
            progress = focus == nil ? "正在探索不同方向…" : "正在沿这个想法探索新的分支…"
            StoryDigestCoordinator.shared.strokeStarted(self)
            task = Task { @MainActor [weak self] in
                guard let self else { return }
                defer {
                    if self.requestToken == token {
                        self.requestToken = nil; self.task = nil; self.isSending = false; self.progress = ""
                        StoryDigestCoordinator.shared.strokeFinished()
                        do { try self.flush() } catch { self.report(error) }
                    }
                }
                do {
                    try Task.checkCancellation()
                    let client: any StoryAICompleting
                    if let injected { client = injected }
                    else {
                        #if DEBUG
                        if CreativePreviewClient.isEnabled { client = LibraryBrainstormPreviewClient() }
                        else {
                            let configuration = try await settings.readyConfiguration(for: .draft)
                            guard settings.provider == provider, settings.selectedModel == selectedModel else {
                                throw WorkbenchError.message("准备时模型连接发生变化，请按当前设置再试。")
                            }
                            client = DeepSeekClient(configuration: configuration)
                        }
                        #else
                        let configuration = try await settings.readyConfiguration(for: .draft)
                        guard settings.provider == provider, settings.selectedModel == selectedModel else {
                            throw WorkbenchError.message("准备时模型连接发生变化，请按当前设置再试。")
                        }
                        client = DeepSeekClient(configuration: configuration)
                        #endif
                    }
                    try Task.checkCancellation()
                    let reply = try await LibraryBrainstormService.respond(request: request, store: self.store,
                        client: client, requestID: token)
                    try Task.checkCancellation()
                    guard self.requestToken == token else { return }
                    // Archive the batch before changing the current display.
                    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
                    try self.store.write(String(decoding: encoder.encode(reply), as: UTF8.self),
                        to: "library-brainstorm/batches/\(request.id.uuidString).json")
                    self.ideas = reply.ideas
                    self.resultRequest = reply.request
                    self.status = "新方向已保存。保留只收进创意池，不会成为正文或已定设定。"
                } catch {
                    guard self.requestToken == token else { return }
                    self.error = Task.isCancelled ? "这轮已停止，已有想法保留。" : error.localizedDescription
                }
            }
        } catch { report(error) }
    }

    func keep(_ id: UUID) {
        guard let idea = find(id) else { return }
        if !keepers.contains(where: { $0.id == id }) { keepers.append(idea) }
        excluded.removeAll { $0.id == id }
        saveSelection("已收进保留区，下一轮会作为你偏好的方向；还不是故事事实。")
    }

    func exclude(_ id: UUID) {
        guard let idea = find(id) else { return }
        if !excluded.contains(where: { $0.id == id }) { excluded.append(idea) }
        keepers.removeAll { $0.id == id }
        saveSelection("已排除这个方向，后续发散会避开；可以随时恢复。")
    }

    func restore(_ id: UUID) {
        guard let idea = excluded.first(where: { $0.id == id }) else { return }
        excluded.removeAll { $0.id == id }
        if !ideas.contains(where: { $0.id == id }) { ideas.append(idea) }
        saveSelection("已恢复到待选方向。")
    }

    func writingDirection(_ id: UUID) -> String? {
        guard let idea = find(id) else { return nil }
        return "探索下面这个尚未定案的方向，不自动增加故事事实：\n"
            + idea.title + "\n" + idea.direction + "\n冲突：" + idea.conflict
            + "\n可能的后果：" + idea.consequence + "\n需要权衡：" + idea.tradeoff
            + "\n尚待决定：" + idea.openQuestion
            + "\n遵守已有正文与本次范围；涉及新的重大设定时先列出需要作者决定的事项。"
    }

    func stop() {
        guard isSending else { return }
        requestToken = nil; task?.cancel(); task = nil
        isSending = false; progress = ""
        StoryDigestCoordinator.shared.strokeFinished()
        saveSelection("已停止这一轮，保留区和排除记录没有改变。")
    }

    func flush() throws {
        saveTask?.cancel(); saveTask = nil
        let previous = try load()
        guard (previous?.revision ?? 0) == revision else {
            throw WorkbenchError.message("创意记录已被另一处修改，当前输入仍保留，请重新打开后核对。")
        }
        var state = State(projectID: projectID, revision: revision + 1, topic: topic, seed: seed,
            useContext: useContext, ideas: ideas, keepers: keepers, excluded: excluded,
            lastRequest: lastRequest, resultRequest: resultRequest, wasGenerating: isSending)
        state.schemaVersion = 1
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(state)
        try store.write(String(decoding: data, as: UTF8.self), to: Self.path)
        revision = state.revision
    }

    private func find(_ id: UUID) -> LibraryBrainstormIdea? {
        (ideas + keepers + excluded).first { $0.id == id }
    }

    private func saveSelection(_ message: String) {
        do { try flush(); status = message; error = "" }
        catch { report(error) }
    }

    private func scheduleSave() {
        guard !isLoading else { return }
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self else { return }
            do { try self.flush() } catch { self.report(error) }
        }
    }

    private static let path = "library-brainstorm/session.json"
    private struct State: Codable {
        var schemaVersion = 1
        let projectID: UUID
        let revision: Int
        let topic: LibraryBrainstormTopic
        let seed: String
        let useContext: Bool
        let ideas: [LibraryBrainstormIdea]
        let keepers: [LibraryBrainstormIdea]
        let excluded: [LibraryBrainstormIdea]
        let lastRequest: LibraryBrainstormRequest?
        // Optional decoding preserves older records without guessing whether
        // their last request actually completed.
        let resultRequest: LibraryBrainstormRequest?
        let wasGenerating: Bool
    }

    private func load() throws -> State? {
        guard FileManager.default.fileExists(atPath: try store.url(Self.path).path) else { return nil }
        let state = try JSONDecoder().decode(State.self, from: Data(store.read(Self.path).utf8))
        guard state.schemaVersion == 1, state.projectID == projectID, state.revision > 0,
              Set(state.keepers.map(\.id)).count == state.keepers.count,
              Set(state.excluded.map(\.id)).count == state.excluded.count else {
            throw WorkbenchError.message("头脑风暴记录身份或结构无效，未覆盖原文件。")
        }
        return state
    }
}
