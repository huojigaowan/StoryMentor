import Foundation

private nonisolated struct CreativeCandidateDraft: Codable {
    let projectID: UUID
    let documentID: UUID
    let branchID: UUID
    let parentRevisionID: UUID
    let candidateCount: Int
    let text: String
    let contentHash: String
}

/// Preserve the author's literal in-progress text before formatting validation.
/// Only a validated candidate can be adopted; this file never authorizes a write.
nonisolated enum CreativeCandidateDraftStore {
    static func save(_ text: String, for branch: CreativeRevisionBranch,
                     store: LockedBundleStore) throws {
        guard let parentID = branch.activeRevisionID else { return }
        let draft = CreativeCandidateDraft(projectID: branch.projectID,
            documentID: branch.documentID, branchID: branch.id, parentRevisionID: parentID,
            candidateCount: branch.revisions.count,
            text: text, contentHash: LockedBundleStore.hash(text))
        let data = try JSONEncoder().encode(draft)
        try store.write(String(decoding: data, as: UTF8.self), to: path(for: branch))
    }

    static func load(for branch: CreativeRevisionBranch,
                     store: LockedBundleStore) throws -> String? {
        let url = try store.url(path(for: branch))
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let draft = try JSONDecoder().decode(CreativeCandidateDraft.self, from: Data(contentsOf: url))
        guard draft.projectID == branch.projectID, draft.documentID == branch.documentID,
              draft.branchID == branch.id, draft.contentHash == LockedBundleStore.hash(draft.text) else {
            throw WorkbenchError.message("手改草稿校验不符，请保留草稿文件。")
        }
        guard draft.parentRevisionID == branch.activeRevisionID,
              draft.candidateCount == branch.revisions.count,
              [.ready, .interrupted].contains(branch.status) else { return nil }
        return draft.text
    }

    static func clear(for branch: CreativeRevisionBranch, store: LockedBundleStore) throws {
        let url = try store.url(path(for: branch))
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private static func path(for branch: CreativeRevisionBranch) -> String {
        "creative-session/drafts/\(branch.documentID.uuidString)/\(branch.id.uuidString).json"
    }
}

/// Element choices made on the trial paper, bound to the exact candidate text
/// whose paragraphs they name. Offsets mean nothing for any other text, so a
/// choice set never travels to a different candidate by accident.
nonisolated struct CreativeCandidateElements: Codable, Equatable, Sendable {
    let candidateHash: String
    let choices: [ProposalElementChoice]

    init(candidate: String, choices: [ProposalElementChoice]) {
        self.candidateHash = LockedBundleStore.hash(candidate)
        self.choices = choices.sorted { $0.offset < $1.offset }
    }

    func refers(to candidate: String) -> Bool {
        candidateHash == LockedBundleStore.hash(candidate)
    }

    /// The same choices after `old` was rewritten as `new`; nil when these
    /// choices were not made on `old`.
    func carried(from old: String, to new: String) -> CreativeCandidateElements? {
        guard refers(to: old) else { return nil }
        return CreativeCandidateElements(candidate: new,
            choices: ProposalElementChoice.carried(choices, from: old, to: new))
    }
}

private nonisolated struct CreativeCandidateElementDraft: Codable {
    let projectID: UUID
    let documentID: UUID
    let branchID: UUID
    let sets: [CreativeCandidateElements]
    let contentHash: String
}

/// Keeps the trial paper's element choices beside the candidate history, one
/// set per candidate text, so setting a trial aside, trying another version,
/// switching episodes or relaunching does not lose them. Like the text draft,
/// this file never authorizes a write.
nonisolated enum CreativeCandidateElementStore {
    static func save(_ sets: [CreativeCandidateElements], for branch: CreativeRevisionBranch,
                     store: LockedBundleStore) throws {
        let draft = CreativeCandidateElementDraft(projectID: branch.projectID, documentID: branch.documentID,
            branchID: branch.id, sets: sets, contentHash: hash(sets))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try store.write(String(decoding: try encoder.encode(draft), as: UTF8.self), to: path(for: branch))
    }

    static func load(for branch: CreativeRevisionBranch,
                     store: LockedBundleStore) throws -> [CreativeCandidateElements] {
        let url = try store.url(path(for: branch))
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let draft = try JSONDecoder().decode(CreativeCandidateElementDraft.self, from: Data(contentsOf: url))
        guard draft.projectID == branch.projectID, draft.documentID == branch.documentID,
              draft.branchID == branch.id, draft.contentHash == hash(draft.sets),
              Set(draft.sets.map(\.candidateHash)).count == draft.sets.count,
              draft.sets.allSatisfy({ $0.choices.allSatisfy { $0.offset >= 0 } }) else {
            throw WorkbenchError.message("试稿元素草稿校验不符，请保留草稿文件。")
        }
        return draft.sets
    }

    static func path(for branch: CreativeRevisionBranch) -> String {
        "creative-session/elements/\(branch.documentID.uuidString)/\(branch.id.uuidString).json"
    }

    private static func hash(_ sets: [CreativeCandidateElements]) -> String {
        LockedBundleStore.hash("creative-elements-v1\n" + sets.map { set in
            set.candidateHash + "\n" + set.choices.map { "\($0.offset)|\($0.elementStyleID)" }.joined(separator: "\n")
        }.joined(separator: "\n--\n"))
    }
}

/// Keep unsent author input and failed candidate saves when switching episodes
/// during this app launch. Reopening takes the same session without sending it;
/// fully saved sessions with no unsent input can be discarded. This is not disk
/// persistence for an unsent instruction or a promise to survive app termination.
@MainActor
enum CreativeSessionRecoveryCache {
    private struct Key: Hashable { let projectID: UUID; let documentID: UUID }
    private static var sessions: [Key: CreativeRevisionSession] = [:]

    static func retain(_ session: CreativeRevisionSession) {
        sessions[Key(projectID: session.projectID, documentID: session.documentID)] = session
    }

    static func take(projectID: UUID, documentID: UUID) -> CreativeRevisionSession? {
        sessions.removeValue(forKey: Key(projectID: projectID, documentID: documentID))
    }

    static func discard(_ session: CreativeRevisionSession) {
        let key = Key(projectID: session.projectID, documentID: session.documentID)
        if sessions[key] === session { sessions.removeValue(forKey: key) }
    }
}
