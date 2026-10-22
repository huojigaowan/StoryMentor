import Foundation

nonisolated struct ProjectReviewJob: Codable, Equatable, Identifiable, Sendable {
    enum Phase: String, Codable, Sendable { case ready, running, paused, complete }
    struct Step: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let documentID: String
        let title: String
        let sourceHash: String
        let range: CreativeTextRange
        var finished = false
    }
    var schemaVersion = 1
    let id: UUID
    let projectID: UUID
    let instruction: String
    let form: WritingForm
    let createdAt: Date
    var updatedAt: Date
    var phase: Phase = .ready
    var steps: [Step]
    var synthesis: String = ""
    var error: String = ""
    var completedCount: Int { steps.filter(\.finished).count }
}

nonisolated struct ProjectReviewResult: Codable, Equatable, Sendable {
    let stepID: String
    let title: String
    let referenceURL: String
    let sourceHash: String
    let sourceText: String
    let reply: String
    let evidence: [LibraryAIEvidence]
    let createdAt: Date
    /// Review scope may link to a screenplay owned by a different navigation project.
    var reviewProjectID: UUID? = nil
    var checksum: String? = nil

    func sealed() throws -> Self {
        var value = self
        value.checksum = nil
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        value.checksum = LockedBundleStore.hash(String(decoding: try encoder.encode(value), as: UTF8.self))
        return value
    }

    var isIntact: Bool { checksum != nil && (try? sealed().checksum) == checksum }
}

nonisolated struct ProjectReviewSynthesisCheckpoint: Codable, Sendable {
    let key: String
    let reply: String
    let checksum: String
    init(key: String, reply: String) {
        self.key = key; self.reply = reply
        checksum = LockedBundleStore.hash(key + "\0" + reply)
    }
    var isIntact: Bool { checksum == LockedBundleStore.hash(key + "\0" + reply) }
}
