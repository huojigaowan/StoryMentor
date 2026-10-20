import Foundation

/// A discussion response which was saved by the web transport but never made
/// it back into the workshop card.
nonisolated struct WorkshopRecoveredDiscussion: Sendable, Equatable {
    let requestID: UUID
    let userMessageID: UUID
    let reply: String
}

@MainActor
extension WorkshopSession {
    /// Finds a completed web request which belongs to the latest user turn of
    /// one unarchived, non-manuscript card. This is deliberately read-only.
    func savedWebDiscussion(_ id: UUID) throws -> WorkshopRecoveredDiscussion? {
        guard !busy else { return nil }
        try reload()
        guard let candidate = try recoveryCandidate(id) else { return nil }
        return try readSavedDiscussion(candidate)
    }

    /// Rechecks the on-disk workshop and request journal immediately before
    /// changing the card, then appends exactly one assistant message.
    @discardableResult
    func recoverSavedWebDiscussion(_ id: UUID, requestID: UUID) throws -> WorkshopRecoveredDiscussion? {
        guard !busy else { throw WorkbenchError.message("当前仍有任务正在运行，请稍后再恢复网页讨论。") }
        try reload()
        if let existing = try alreadyRecovered(id, requestID: requestID) {
            error = ""
            status = ""
            return existing
        }
        guard let candidate = try recoveryCandidate(id), candidate.requestID == requestID,
              let recovered = try readSavedDiscussion(candidate) else {
            throw WorkbenchError.message("已保存的网页回复与当前讨论不匹配，未写入。")
        }

        // A second invocation is harmless. Do not add another assistant turn
        // when this response was already restored.
        if let card = card(id), let userIndex = card.messages.lastIndex(where: { $0.id == recovered.userMessageID && $0.role == "user" }),
           card.messages[(userIndex + 1)...].contains(where: { $0.role == "assistant" && $0.text == recovered.reply }) {
            error = ""
            status = ""
            return recovered
        }

        // `change` is synchronous on the main actor. The closure therefore
        // observes the same document that was validated above; no network or
        // draft/proposal write is involved.
        try change { value in
            guard let index = value.cards.firstIndex(where: { $0.id == id }),
                  let userIndex = value.cards[index].messages.lastIndex(where: { $0.id == recovered.userMessageID && $0.role == "user" }) else {
                throw WorkbenchError.message("当前讨论已变化，未写入网页回复。")
            }
            guard !value.cards[index].messages[(userIndex + 1)...].contains(where: { $0.role == "assistant" && $0.text == recovered.reply }) else { return }
            value.cards[index].messages.append(.init(role: "assistant", text: recovered.reply))
        }
        error = ""
        status = ""
        return recovered
    }

    private struct RecoveryCandidate {
        let card: WorkshopCard
        let userMessage: WorkshopMessage
        let input: String
        let context: String
        let injection: String
        let requestID: UUID
    }

    private func recoveryCandidate(_ id: UUID) throws -> RecoveryCandidate? {
        guard let card = card(id), card.area != .manuscript, !card.archived,
              let user = card.messages.last, user.role == "user" else { return nil }
        let peers = document.cards.filter { !$0.archived && $0.area != .manuscript && $0.area == card.area && $0.title == card.title }
        guard peers.count == 1 else { return nil }

        let input = WorkshopAIService.input(card: card, document: document, drafting: false)
        let context = try PromptAssembler.workshopContext(document: document, store: store,
                                                          targetIDs: [id], focusText: input + "\n").text
        let injection = try store.injection().text
        let root = try store.url("web-requests")
        guard FileManager.default.fileExists(atPath: root.path) else { return nil }
        var matches: [DeepSeekWebRequestRecord] = []
        for url in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            where url.pathExtension == "json" {
            guard let record = decodeRecord(at: url), record.status == .completed,
                  record.response != nil, record.createdAt >= user.createdAt,
                  record.webProvider == .deepSeekWeb || record.webProvider == .geminiSafari,
                  record.provider == AIProvider.deepSeekWeb.rawValue || record.provider == AIProvider.geminiSafari.rawValue,
                  record.promptHash == LockedBundleStore.hash(record.prompt),
                  record.prompt.contains(input), record.prompt.contains(context),
                  (injection.isEmpty || record.prompt.contains(injection)) else { continue }
            matches.append(record)
        }
        guard matches.count == 1, let record = matches.first else { return nil }
        return RecoveryCandidate(card: card, userMessage: user, input: input, context: context,
                                 injection: injection, requestID: record.id)
    }

    private func readSavedDiscussion(_ candidate: RecoveryCandidate) throws -> WorkshopRecoveredDiscussion? {
        let root = try store.url("web-requests")
        let url = root.appendingPathComponent("\(candidate.requestID.uuidString).json")
        guard let record = decodeRecord(at: url), record.status == .completed,
              record.id == candidate.requestID,
              let raw = record.response, record.createdAt >= candidate.userMessage.createdAt,
              record.webProvider == .deepSeekWeb || record.webProvider == .geminiSafari,
              record.provider == AIProvider.deepSeekWeb.rawValue || record.provider == AIProvider.geminiSafari.rawValue,
              record.promptHash == LockedBundleStore.hash(record.prompt),
              record.prompt.contains(candidate.input), record.prompt.contains(candidate.context),
              (candidate.injection.isEmpty || record.prompt.contains(candidate.injection)) else { return nil }
        do {
            let normalized = try GeminiWebBridge.normalizedSafariJSON(raw)
            let reply = try JSONDecoder().decode(WorkshopAIReply.self, from: Data(normalized.utf8))
            guard !reply.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, reply.proposal == nil else { return nil }
            return WorkshopRecoveredDiscussion(requestID: record.id, userMessageID: candidate.userMessage.id, reply: reply.reply)
        } catch {
            return nil
        }
    }

    private func alreadyRecovered(_ id: UUID, requestID: UUID) throws -> WorkshopRecoveredDiscussion? {
        guard let card = card(id), let userIndex = card.messages.lastIndex(where: { $0.role == "user" }) else { return nil }
        let url = try store.url("web-requests/\(requestID.uuidString).json")
        guard let record = decodeRecord(at: url), record.status == .completed,
              record.id == requestID,
              record.provider == AIProvider.deepSeekWeb.rawValue || record.provider == AIProvider.geminiSafari.rawValue,
              record.promptHash == LockedBundleStore.hash(record.prompt),
              let raw = record.response else { return nil }
        guard let normalized = try? GeminiWebBridge.normalizedSafariJSON(raw),
              let reply = try? JSONDecoder().decode(WorkshopAIReply.self, from: Data(normalized.utf8)),
              reply.proposal == nil, !reply.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let assistant = card.messages[(userIndex + 1)...].last(where: { $0.role == "assistant" && $0.text == reply.reply }) else { return nil }
        return WorkshopRecoveredDiscussion(requestID: record.id, userMessageID: card.messages[userIndex].id, reply: assistant.text)
    }

    private nonisolated func decodeRecord(at url: URL) -> DeepSeekWebRequestRecord? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        if let record = try? decoder.decode(DeepSeekWebRequestRecord.self, from: data) { return record }
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DeepSeekWebRequestRecord.self, from: data)
    }
}
