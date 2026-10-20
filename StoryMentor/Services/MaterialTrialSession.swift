import Foundation
import Observation

/// One round of trying on a 资料 entry: what was asked, each version the AI
/// gave, and the trial as it is on the paper now. It stays on disk until the
/// author keeps or drops it, so 暂放 survives quitting the app.
nonisolated struct MaterialTrialRecord: Codable, Equatable, Sendable {
    nonisolated struct Revision: Codable, Equatable, Sendable {
        let number: Int
        let request: String
        let reply: String
        let proposal: String
        let createdAt: Date
    }

    nonisolated struct Message: Codable, Equatable, Sendable {
        let role: String
        let text: String
    }

    var schemaVersion = 1
    let entryID: UUID
    /// The entry when the round began. Keeping is refused once the entry has changed.
    let baseTitle: String
    let baseText: String
    var scope: MaterialTrialScope
    var notes: [MaterialTrialNote]
    var messages: [Message] = []
    var revisions: [Revision] = []
    var activeNumber: Int?
    /// The trial on the paper, with the author's own edits.
    var draft: String?
    /// The last answer that came without a trial: a question or a remark.
    var lastReply = ""

    var activeRevision: Revision? { revisions.first { $0.number == activeNumber } }
}

/// A trial just kept on an entry, while it can still be taken back.
nonisolated struct KeptMaterialTrial: Equatable, Sendable {
    let beatID: UUID
    let versionID: UUID
    let number: Int
    /// 正文整理 suggestions this keep worked in; taking it back lists them again.
    let workedIn: [MaterialTrialNote]
}

@MainActor
@Observable
final class MaterialTrialSession: StrokeRequestOwner {
    nonisolated static let directory = "material-trials"

    let entryID: UUID
    let store: LockedBundleStore
    private(set) var record: MaterialTrialRecord?
    private(set) var isSending = false
    private(set) var progressMessage = ""
    private(set) var errorMessage = ""
    /// 暂放: the trial is kept but the paper shows the entry.
    var isSetAside = false
    var followupDraft = ""

    @ObservationIgnored private var requestTask: Task<Void, Never>?
    @ObservationIgnored private var requestID: UUID?
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(entryID: UUID, store: LockedBundleStore) {
        self.entryID = entryID
        self.store = store
        if let raw = try? store.read(Self.path(entryID)),
           let saved = try? JSONDecoder().decode(MaterialTrialRecord.self, from: Data(raw.utf8)),
           saved.entryID == entryID, saved.schemaVersion == 1 {
            record = saved
            // A trial found on disk was set aside when the app last closed.
            isSetAside = saved.draft != nil
        }
    }

    nonisolated static func path(_ entryID: UUID) -> String { "\(directory)/\(entryID.uuidString).json" }

    var candidate: String? { record?.draft }
    var hasTrial: Bool { record?.draft != nil }
    var isShowingTrial: Bool { hasTrial && !isSetAside }
    var latestReply: String {
        guard let record else { return "" }
        if !record.lastReply.isEmpty { return record.lastReply }
        return record.activeRevision?.reply ?? ""
    }
    var hasManualEdits: Bool {
        guard let record, let draft = record.draft, let revision = record.activeRevision else { return false }
        return draft != revision.proposal
    }

    /// The entry's text changed after the round began; the trial can be read but not kept.
    func isStale(text: String) -> Bool {
        guard let record else { return false }
        return record.baseText != text
    }

    /// A new round on the entry as it is now. An earlier trial is dropped.
    func begin(area: WorkshopArea, episode: Int?, title: String, text: String, scope: MaterialTrialScope,
               instruction: String, notes: [MaterialTrialNote] = [], settings: AISettingsStore) {
        guard !isSending else { return }
        record = MaterialTrialRecord(entryID: entryID, baseTitle: title, baseText: text, scope: scope, notes: notes)
        isSetAside = false
        followupDraft = ""
        send(area: area, episode: episode, instruction: instruction, currentProposal: nil, settings: settings)
    }

    /// The next request on the trial on the paper, edits included.
    func followUp(area: WorkshopArea, episode: Int?, settings: AISettingsStore) {
        let instruction = followupDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty, let record else { return }
        send(area: area, episode: episode, instruction: instruction, currentProposal: record.draft, settings: settings)
    }

    /// The same request again from the entry as it was, handled differently.
    func tryAnother(area: WorkshopArea, episode: Int?, settings: AISettingsStore) {
        guard let record else { return }
        let last = record.activeRevision?.request ?? record.messages.last(where: { $0.role == "user" })?.text ?? ""
        let instruction = (last.isEmpty ? "" : last + "\n") + "再试一版：同样的要求，换一种明显不同的处理。"
        send(area: area, episode: episode, instruction: instruction, currentProposal: nil, settings: settings)
    }

    /// The author's edits on the trial paper.
    func editDraft(_ text: String) {
        guard record?.draft != nil, record?.draft != text else { return }
        record?.draft = text
        scheduleSave()
    }

    func stop() {
        let wasSending = requestID != nil
        requestID = nil
        requestTask?.cancel()
        requestTask = nil
        isSending = false
        progressMessage = ""
        if wasSending { StoryDigestCoordinator.shared.strokeFinished() }
    }

    /// Kept or dropped: the round is over and its file goes.
    func finish() {
        stop()
        saveTask?.cancel()
        record = nil
        isSetAside = false
        followupDraft = ""
        errorMessage = ""
        if let url = try? store.url(Self.path(entryID)) { try? FileManager.default.removeItem(at: url) }
    }

    func clearError() { errorMessage = "" }

    private func send(area: WorkshopArea, episode: Int?, instruction: String, currentProposal: String?,
                      settings: AISettingsStore) {
        guard let record, !isSending else { return }
        let request: MaterialWritingRequest
        do {
            let materials = try StoryMaterialCatalog.current(store: store, episode: episode)
            request = MaterialWritingRequest(
                entryID: entryID, area: area, title: record.baseTitle, text: record.baseText, scope: record.scope,
                instruction: instruction, notes: record.notes,
                conversation: record.messages.map { ChatMessage(role: $0.role, content: $0.text) },
                currentProposal: currentProposal, materials: materials)
            _ = try MaterialWritingService.prepare(request)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        let token = UUID()
        requestID = token
        isSending = true
        errorMessage = ""
        progressMessage = "准备当前 AI 连接…"
        // A 资料 trial goes first too: background 正文整理 waits for it.
        StoryDigestCoordinator.shared.strokeStarted(self)
        requestTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.requestID == token {
                    self.requestID = nil
                    self.requestTask = nil
                    self.isSending = false
                    self.progressMessage = ""
                    StoryDigestCoordinator.shared.strokeFinished()
                }
            }
            do {
                let client = try await Self.client(settings: settings)
                try Task.checkCancellation()
                guard self.requestID == token else { return }
                self.progressMessage = "正在请求当前模型，等待试稿…"
                let reply = try await MaterialWritingService.respond(request, store: self.store, client: client,
                                                                     requestID: token)
                guard self.requestID == token, var current = self.record else { return }
                current.messages.append(.init(role: "user", text: instruction.isEmpty ? current.scope.title : instruction))
                current.messages.append(.init(role: "assistant", text: reply.reply))
                if let proposal = reply.proposal {
                    let number = (current.revisions.last?.number ?? 0) + 1
                    current.revisions.append(.init(number: number, request: instruction, reply: reply.reply,
                                                   proposal: proposal, createdAt: .now))
                    current.activeNumber = number
                    current.draft = proposal
                    current.lastReply = ""
                } else {
                    current.lastReply = reply.reply
                }
                self.record = current
                self.isSetAside = false
                self.followupDraft = ""
                self.save()
            } catch is CancellationError {
            } catch {
                guard self.requestID == token else { return }
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private static func client(settings: AISettingsStore) async throws -> any StoryAICompleting {
        #if DEBUG
        if CreativePreviewClient.isEnabled { return CreativePreviewClient() }
        #endif
        return DeepSeekClient(configuration: try await settings.readyConfiguration(for: .draft))
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func save() {
        guard let record else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(record) else { return }
        do { try store.write(String(decoding: data, as: UTF8.self), to: Self.path(entryID)) }
        catch { errorMessage = "试稿没能保存：\(error.localizedDescription)" }
    }
}
