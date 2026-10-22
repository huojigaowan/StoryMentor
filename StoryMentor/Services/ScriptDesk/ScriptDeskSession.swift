import Foundation

/// A capsule: one line of action the author may put on the paper with a click.
nonisolated struct ScriptLineOption: Identifiable, Equatable, Sendable {
    let id = UUID()
    let label: String
    let text: String
}

/// The scene a ledger update reads, as the paper has it now.
nonisolated struct ScriptLedgerScene: Equatable, Sendable {
    let episode: Int
    let scene: Int
    let text: String

    var place: String { ScriptLedger.Place(episode: episode, scene: scene, quote: "").label }
}

/// What a capsule request is about: the line to replace, or the two
/// speeches to put an action between.
nonisolated struct ScriptLineCraftRequest: Equatable, Sendable {
    /// `repair` rewrites one paragraph 核对这一场 pointed at and nothing
    /// around it (ConWriter's local patch repair).
    nonisolated enum Job: String, Sendable { case replace, insert, repair }
    let job: Job
    let issueID: String
    let line: String
    let before: String
    let after: String
    /// For `repair`: what is wrong with the line, as 核对 said it.
    var problem: String? = nil
    /// For `repair`: whether the line is spoken, where a thought may be said aloud.
    var spoken = false
}

/// The two requests of the 正文 page's desk. Both are sent only when the
/// author clicks; both go through `StoryAITask.instruction`, so the
/// mindfulness policy is in each.
@MainActor
enum ScriptDeskService {
    static let sceneUTF16 = 16_000
    static let aroundUTF16 = 1_600
    static let maximumQuote = 60
    static let maximumValue = 40
    static let maximumLine = 80
    static let ledgerKinds: Set<String> = ["whereabouts", "outfit", "takes", "drops", "prop", "secret",
                                           "condition", "rule", "setup", "payoff"]

    private static let unusable = "模型没给出能用的结果，正文和账本都没有改动，可以再试一次。"

    // MARK: 账本

    static func ledgerInput(_ scene: ScriptLedgerScene, ledger: ScriptLedger, frame: String?,
                            people: [String]) throws -> String {
        guard !scene.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("这一场还没有正文。")
        }
        guard scene.text.utf16.count <= sceneUTF16 else {
            throw WorkbenchError.message("这一场太长（超过 \(sceneUTF16 / 1000) 千字），先把光标放进较短的一场。")
        }
        let input: [String: Any] = [
            "scene": ["place": scene.place, "text": scene.text],
            "ledger": summary(of: ledger),
            "frame": frame ?? NSNull(),
            "people": people,
        ]
        return try json(input)
    }

    /// The changes in a reply whose words are on the scene; the rest are
    /// dropped. A reply that is not JSON throws.
    static func decodeLedger(_ content: String, scene: String) throws -> [ScriptLedger.Change] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(GeminiWebBridge.normalizedJSON(content).utf8)),
              let root = object as? [String: Any], let list = root["changes"] as? [Any] else {
            throw WorkbenchError.message(unusable)
        }
        let source = squeezed(scene)
        let maxQuote = maximumQuote
        let maxValue = maximumValue
        let kinds = ledgerKinds
        return list.compactMap { entry -> ScriptLedger.Change? in
            guard let item = entry as? [String: Any],
                  let kind = (item["kind"] as? String)?.trimmingCharacters(in: .whitespaces), kinds.contains(kind),
                  let quote = (item["quote"] as? String).map(unquoted), !quote.isEmpty, quote.count <= maxQuote,
                  source.contains(squeezed(quote)) else { return nil }
            func field(_ key: String) -> String? {
                guard let value = (item[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !value.isEmpty, value.count <= maxValue else { return nil }
                return value
            }
            var knownBy: [String]?
            if let names = item["knownBy"] as? [String] {
                knownBy = names
            } else if let names = item["knownBy"] as? String {
                knownBy = names.components(separatedBy: CharacterSet(charactersIn: "、,，/ ")).filter { !$0.isEmpty }
            }
            return ScriptLedger.Change(kind: kind, who: field("who"), what: field("what"), value: field("value"),
                                       state: field("state"), knownBy: knownBy, quote: quote)
        }
    }

    // MARK: 替换胶囊与补动作

    static func craftInput(_ request: ScriptLineCraftRequest, ledger: ScriptLedger, frame: String?,
                           people: [String]) throws -> String {
        var input: [String: Any] = [
            "job": request.job.rawValue,
            "before": tail(request.before, aroundUTF16),
            "after": head(request.after, aroundUTF16 / 2),
            "frame": frame ?? NSNull(),
            "people": people,
            "ledger": summary(of: ledger),
        ]
        if request.job != .insert { input["line"] = request.line }
        if request.job == .repair {
            input["problem"] = request.problem ?? NSNull()
            input["spoken"] = request.spoken
            input["knowing"] = ledger.knowing(among: people)
        }
        return try json(input)
    }

    /// Lines of action fit to go on the paper: one line each, without a
    /// thought the camera cannot see, not too long. `replace` keeps up to
    /// three, `insert` one.
    static func decodeCraft(_ content: String, job: ScriptLineCraftRequest.Job, spoken: Bool = false) throws -> [ScriptLineOption] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(GeminiWebBridge.normalizedJSON(content).utf8)),
              let root = object as? [String: Any], let list = root["options"] as? [Any] else {
            throw WorkbenchError.message(unusable)
        }
        var options: [ScriptLineOption] = []
        for entry in list {
            guard let item = entry as? [String: Any], let raw = item["text"] as? String else { continue }
            var text = raw.components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
            text = text.trimmingCharacters(in: .whitespaces)
            while let first = text.first, "△▲".contains(first) { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
            guard !text.isEmpty, text.count <= maximumLine, spoken || ScriptLineChecks.innerWord(in: text) == nil,
                  !options.contains(where: { $0.text == text }) else { continue }
            let label = ((item["label"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            options.append(ScriptLineOption(label: String(label.prefix(12)), text: text))
            if options.count == (job == .insert ? 1 : 3) { break }
        }
        guard !options.isEmpty else { throw WorkbenchError.message(unusable) }
        return options
    }

    // MARK: Shared

    /// The ledger as requests read it: the author's locked rules first, then
    /// the rest of the world's rules, people, props, secrets and the setups
    /// still open.
    static func summary(of ledger: ScriptLedger) -> [String: Any] {
        [
            "rules": (ledger.rules.filter(\.locked) + ledger.rules.filter { !$0.locked }).map { rule -> [String: Any] in
                ["text": rule.text, "locked": rule.locked]
            },
            "people": ledger.people.map { person -> [String: Any] in
                var entry: [String: Any] = ["name": person.name]
                if let place = person.whereabouts?.text { entry["whereabouts"] = place }
                if let outfit = person.outfit?.text { entry["outfit"] = outfit }
                if !person.holding.isEmpty { entry["holding"] = person.holding }
                if let condition = person.condition?.text { entry["condition"] = condition }
                if let died = person.diedAt { entry["died"] = died.label }
                return entry
            },
            "openSetups": ledger.openSetups.map { setup -> [String: Any] in
                var entry: [String: Any] = ["text": setup.text]
                if let at = setup.at { entry["at"] = at.label }
                return entry
            },
            "props": ledger.props.map { prop -> [String: Any] in
                var entry: [String: Any] = ["name": prop.name, "state": prop.state.rawValue]
                if let holder = prop.holder { entry["holder"] = holder }
                if let note = prop.note { entry["note"] = note }
                return entry
            },
            "secrets": ledger.secrets.map { ["text": $0.text, "knownBy": $0.knownBy] as [String: Any] },
        ]
    }

    /// The last `limit` UTF-16 units, a character never cut in two.
    nonisolated static func tail(_ text: String, _ limit: Int) -> String {
        let value = text as NSString
        guard value.length > limit else { return text }
        var start = value.length - limit
        if UTF16.isTrailSurrogate(value.character(at: start)) { start += 1 }
        return value.substring(from: start)
    }

    nonisolated static func head(_ text: String, _ limit: Int) -> String {
        let value = text as NSString
        guard value.length > limit else { return text }
        var end = limit
        if UTF16.isLeadSurrogate(value.character(at: end - 1)) { end -= 1 }
        return value.substring(to: end)
    }

    private static func json(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    nonisolated static func squeezed(_ text: String) -> String {
        String(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.map(Character.init))
    }

    nonisolated static func unquoted(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "「」“”\"'『』 \n"))
    }
}

/// The project's ledger and the desk's requests. One request at a time; the
/// ledger changes only by an update the author asked for or by their hand,
/// and the last update can be taken back.
@MainActor
@Observable
final class ScriptDeskSession: StrokeRequestOwner {
    nonisolated static let path = "script-ledger/ledger.json"

    nonisolated enum Sending: Equatable, Sendable {
        case ledger
        case craft(String)
        case directions
        case draft
        case check
    }

    nonisolated static let movesKept = 60

    private static var open: [UUID: ScriptDeskSession] = [:]

    static func shared(for projectID: UUID) -> ScriptDeskSession {
        if let session = open[projectID] { return session }
        let session = ScriptDeskSession(store: try? LockedBundleStore.project(projectID))
        open[projectID] = session
        return session
    }

    private(set) var ledger = ScriptLedger()
    /// The ledger before the newest update, for 撤销这次更新. Not saved.
    private(set) var beforeUpdate: ScriptLedger?
    /// What the newest update did, one line a change.
    private(set) var lastUpdate: (place: String, lines: [String])?
    /// Capsules by issue ID, until the paper changes under them. Not saved.
    private(set) var options: [String: [ScriptLineOption]] = [:]
    /// 接着写: the three 走向 for the point, then the lines of the one picked.
    /// Not saved; a new 接着写 or the lines going on the paper clears them.
    private(set) var point: ScriptContinuePoint?
    private(set) var directions: [ScriptDirection] = []
    private(set) var draft: ScriptDraft?
    /// 核对这一场's newest result. Not saved.
    private(set) var check: ScriptSceneCheck?
    /// The paragraph a repair capsule was asked for, by its issue ID.
    private(set) var repairing: [String: String] = [:]
    private(set) var sending: Sending?
    private(set) var error: String?
    private(set) var storageProblem: String?
    var isSending: Bool { sending != nil }

    @ObservationIgnored private let store: LockedBundleStore?
    @ObservationIgnored private var readOnly = false
    @ObservationIgnored private var requestTask: Task<Void, Never>?
    @ObservationIgnored private var requestID: UUID?

    init(store: LockedBundleStore? = nil) {
        self.store = store
        guard let store, let url = try? store.url(Self.path), FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let saved = try JSONDecoder().decode(ScriptLedger.self, from: Data(contentsOf: url))
            guard saved.schemaVersion == 1 else { throw WorkbenchError.message("版本不对") }
            ledger = saved
        } catch {
            readOnly = true
            storageProblem = "以前的账本读不出来，原文件没有动；这次的改动不会保存。"
        }
    }

    /// 更新账本: the scene read and its changes applied.
    func updateLedger(_ scene: ScriptLedgerScene, frame: String?, people: [String], settings: AISettingsStore?,
                      client injected: (any StoryAICompleting)? = nil) {
        guard !isSending else { return }
        guard let store else {
            error = "这个项目的文件夹打不开，账本和胶囊都用不了。"
            return
        }
        let input: String
        do {
            input = try ScriptDeskService.ledgerInput(scene, ledger: ledger, frame: frame, people: people)
        } catch {
            self.error = error.localizedDescription
            return
        }
        error = nil
        start(.ledger, settings: settings, client: injected) { [weak self] client, token in
            var changes: [ScriptLedger.Change]?
            var slip: Error?
            for attempt in 0..<2 where changes == nil {
                let completion = try await client.perform(task: .sceneLedger, input: input, store: store, revising: nil,
                                                          context: nil, requestID: attempt == 0 ? token : UUID())
                try Task.checkCancellation()
                do { changes = try ScriptDeskService.decodeLedger(completion.content, scene: scene.text) } catch { slip = error }
            }
            guard let self, self.requestID == token else { return }
            guard let changes else { throw slip ?? WorkbenchError.message("账本没有更新。") }
            var next = self.ledger
            let lines = next.apply(changes, at: (scene.episode, scene.scene))
            self.lastUpdate = (scene.place, lines)
            guard next != self.ledger else { return }
            self.beforeUpdate = self.ledger
            self.ledger = next
            self.save()
        } failed: { [weak self] message in
            self?.error = message
        }
    }

    /// 撤销这次更新.
    func undoUpdate() {
        guard let beforeUpdate else { return }
        ledger = beforeUpdate
        self.beforeUpdate = nil
        lastUpdate = nil
        save()
    }

    /// The author's own change to a line of the ledger.
    func edit(_ change: (inout ScriptLedger) -> Void) {
        var next = ledger
        change(&next)
        guard next != ledger else { return }
        ledger = next
        beforeUpdate = nil
        save()
    }

    /// 替换胶囊 or 补一行动作.
    func craft(_ request: ScriptLineCraftRequest, frame: String?, people: [String], settings: AISettingsStore?,
               client injected: (any StoryAICompleting)? = nil,
               done: @escaping @MainActor @Sendable ([ScriptLineOption]) -> Void = { _ in }) {
        guard !isSending else { return }
        guard let store else {
            error = "这个项目的文件夹打不开，账本和胶囊都用不了。"
            return
        }
        let input: String
        do {
            input = try ScriptDeskService.craftInput(request, ledger: ledger, frame: frame, people: people)
        } catch {
            self.error = error.localizedDescription
            return
        }
        error = nil
        start(.craft(request.issueID), settings: settings, client: injected) { [weak self] client, token in
            var found: [ScriptLineOption]?
            var slip: Error?
            for attempt in 0..<2 where found == nil {
                let completion = try await client.perform(task: .lineCraft, input: input, store: store, revising: nil,
                                                          context: nil, requestID: attempt == 0 ? token : UUID())
                try Task.checkCancellation()
                do {
                    found = try ScriptDeskService.decodeCraft(completion.content, job: request.job, spoken: request.spoken)
                } catch { slip = error }
            }
            guard let self, self.requestID == token else { return }
            guard let found else { throw slip ?? WorkbenchError.message("没有写出能用的一行。") }
            self.options[request.issueID] = found
            if request.job == .repair { self.repairing[request.issueID] = request.line }
            done(found)
        } failed: { [weak self] message in
            self?.error = message
        }
    }

    // MARK: 接着写

    /// Three 走向 for where the caret is; nothing is written yet.
    func askDirections(_ point: ScriptContinuePoint, frame: String?, people: [String], settings: AISettingsStore?,
                       client injected: (any StoryAICompleting)? = nil) {
        guard !isSending else { return }
        guard let store else {
            error = "这个项目的文件夹打不开，接着写用不了。"
            return
        }
        let input: String
        do {
            input = try ScriptWritingService.directionsInput(point, ledger: ledger, frame: frame, people: people)
        } catch {
            self.error = error.localizedDescription
            return
        }
        error = nil
        start(.directions, settings: settings, client: injected) { [weak self] client, token in
            var found: [ScriptDirection]?
            var slip: Error?
            for attempt in 0..<2 where found == nil {
                let completion = try await client.perform(task: .sceneDirections, input: input, store: store, revising: nil,
                                                          context: nil, requestID: attempt == 0 ? token : UUID())
                try Task.checkCancellation()
                do { found = try ScriptWritingService.decodeDirections(completion.content) } catch { slip = error }
            }
            guard let self, self.requestID == token else { return }
            guard let found else { throw slip ?? WorkbenchError.message("没有给出走向。") }
            self.point = point
            self.directions = found
            self.draft = nil
        } failed: { [weak self] message in
            self?.error = message
        }
    }

    /// The lines of the 走向 the author picked, checked before they are shown.
    func write(_ direction: ScriptDirection, frame: String?, people: [String], settings: AISettingsStore?,
               client injected: (any StoryAICompleting)? = nil) {
        guard !isSending, let point else { return }
        guard let store else {
            error = "这个项目的文件夹打不开，接着写用不了。"
            return
        }
        let input: String
        do {
            input = try ScriptWritingService.continueInput(point, direction: direction, ledger: ledger, frame: frame,
                                                           people: people)
        } catch {
            self.error = error.localizedDescription
            return
        }
        error = nil
        let ledger = self.ledger
        start(.draft, settings: settings, client: injected) { [weak self] client, token in
            var found: [ScriptDraftLine]?
            var slip: Error?
            for attempt in 0..<2 where found == nil {
                let completion = try await client.perform(task: .sceneContinue, input: input, store: store, revising: nil,
                                                          context: nil, requestID: attempt == 0 ? token : UUID())
                try Task.checkCancellation()
                do {
                    found = try ScriptWritingService.decodeLines(completion.content, people: people, ledger: ledger,
                                                                 episode: point.episode)
                } catch { slip = error }
            }
            guard let self, self.requestID == token else { return }
            guard let found else { throw slip ?? WorkbenchError.message("没有写出能上纸的几行。") }
            self.draft = ScriptDraft(direction: direction, lines: found)
        } failed: { [weak self] message in
            self?.error = message
        }
    }

    /// The draft went on the paper: its 走向 is remembered so later ones try
    /// another means (DraMaze's trope memory), and the round is over.
    func noteTaken(_ direction: ScriptDirection, episode: Int) {
        var next = ledger
        next.moves.append(.init(episode: episode, title: direction.title, mechanism: direction.mechanism))
        if next.moves.count > Self.movesKept { next.moves.removeFirst(next.moves.count - Self.movesKept) }
        ledger = next
        save()
        clearContinuation()
    }

    /// Back to the three 走向 from the lines.
    func dropDraft() { draft = nil }

    func clearContinuation() {
        point = nil
        directions = []
        draft = nil
    }

    // MARK: 核对这一场

    func checkScene(_ scene: ScriptLedgerScene, before: String, frame: String?, people: [String],
                    settings: AISettingsStore?, client injected: (any StoryAICompleting)? = nil) {
        guard !isSending else { return }
        guard let store else {
            error = "这个项目的文件夹打不开，核对用不了。"
            return
        }
        let input: String
        do {
            input = try ScriptWritingService.checkInput(scene, before: before, ledger: ledger, frame: frame, people: people)
        } catch {
            self.error = error.localizedDescription
            return
        }
        error = nil
        start(.check, settings: settings, client: injected) { [weak self] client, token in
            var found: [ScriptSceneFinding]?
            var slip: Error?
            for attempt in 0..<2 where found == nil {
                let completion = try await client.perform(task: .sceneCheck, input: input, store: store, revising: nil,
                                                          context: nil, requestID: attempt == 0 ? token : UUID())
                try Task.checkCancellation()
                do { found = try ScriptWritingService.decodeCheck(completion.content, scene: scene.text) } catch { slip = error }
            }
            guard let self, self.requestID == token else { return }
            guard let found else { throw slip ?? WorkbenchError.message("没有核对出结果。") }
            self.check = ScriptSceneCheck(place: scene.place, findings: found)
        } failed: { [weak self] message in
            self?.error = message
        }
    }

    func dropFinding(_ id: UUID) {
        guard let check else { return }
        self.check = ScriptSceneCheck(place: check.place, findings: check.findings.filter { $0.id != id })
        dropOptions("finding:\(id.uuidString)")
    }

    func clearCheck() { check = nil }

    /// Capsules for issues no longer on the paper go.
    func keepOptions(for issueIDs: Set<String>) {
        let kept = options.filter { issueIDs.contains($0.key) || $0.key.hasPrefix("finding:") }
        if kept.count != options.count { options = kept }
    }

    func dropOptions(_ issueID: String) {
        options[issueID] = nil
        repairing[issueID] = nil
    }

    func clearError() { error = nil }

    func reportError(_ message: String) { error = message }

    func stop() {
        let wasSending = requestID != nil
        requestID = nil
        requestTask?.cancel()
        requestTask = nil
        sending = nil
        if wasSending { StoryDigestCoordinator.shared.strokeFinished() }
    }

    private func start(_ kind: Sending, settings: AISettingsStore?, client injected: (any StoryAICompleting)?,
                       run: @escaping @MainActor @Sendable (any StoryAICompleting, UUID) async throws -> Void,
                       failed: @escaping @MainActor @Sendable (String) -> Void) {
        let token = UUID()
        requestID = token
        sending = kind
        StoryDigestCoordinator.shared.strokeStarted(self)
        requestTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.requestID == token {
                    self.requestID = nil
                    self.requestTask = nil
                    self.sending = nil
                    StoryDigestCoordinator.shared.strokeFinished()
                }
            }
            do {
                let client: any StoryAICompleting
                if let injected { client = injected } else { client = try await Self.client(settings: settings) }
                try Task.checkCancellation()
                guard self.requestID == token else { return }
                try await run(client, token)
            } catch is CancellationError {
            } catch {
                guard self.requestID == token else { return }
                failed(error.localizedDescription)
            }
        }
    }

    private func save() {
        guard let store, !readOnly else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            try store.write(String(decoding: try encoder.encode(ledger), as: UTF8.self), to: Self.path)
            storageProblem = nil
        } catch {
            storageProblem = "账本没能保存：\(error.localizedDescription)"
        }
    }

    private static func client(settings: AISettingsStore?) async throws -> any StoryAICompleting {
        #if DEBUG
        if CreativePreviewClient.isEnabled { return CreativePreviewClient() }
        #endif
        guard let settings else { throw WorkbenchError.message("还没有可用的 AI 连接。") }
        return DeepSeekClient(configuration: try await settings.readyConfiguration(for: .draft))
    }
}
