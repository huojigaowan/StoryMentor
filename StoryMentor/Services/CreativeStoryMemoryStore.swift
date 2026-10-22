import Foundation

private nonisolated struct CreativeStoryMemoryEnvelope: Codable {
    let schemaVersion: Int
    let contentHash: String
    let snapshot: CreativeStoryMemorySnapshot
}

/// The synchronous MainActor transaction serializes windows in this process. A stale window must
/// reload instead of overwriting another window's notes. LockedBundleStore writes one atomic file.
@MainActor
enum CreativeStoryMemoryStore {
    static let path = "creative-revisions/story-memory.json"

    static func load(projectID: UUID, store: LockedBundleStore) throws -> CreativeStoryMemorySnapshot {
        let url = try store.url(path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return CreativeStoryMemorySnapshot(projectID: projectID)
        }
        let envelope = try JSONDecoder().decode(CreativeStoryMemoryEnvelope.self, from: Data(contentsOf: url))
        guard envelope.schemaVersion == 1, envelope.snapshot.projectID == projectID,
              envelope.snapshot.revision > 0,
              envelope.contentHash == LockedBundleStore.hash(try canonical(envelope.snapshot)) else {
            throw WorkbenchError.message("故事记忆文件的项目、版本或校验值不符，未覆盖文件。")
        }
        try validate(envelope.snapshot)
        return envelope.snapshot
    }

    static func applicable(projectID: UUID, documentID: UUID,
                           store: LockedBundleStore) throws -> [CreativeStoryNote] {
        try load(projectID: projectID, store: store).notes.filter {
            $0.applies(projectID: projectID, documentID: documentID)
        }
    }

    /// Keep the returned revision with the editing buffer. Save never silently merges a stale draft.
    @discardableResult
    static func save(_ snapshot: CreativeStoryMemorySnapshot, store: LockedBundleStore,
                     expectedRevision: Int) throws -> CreativeStoryMemorySnapshot {
        let previous = try load(projectID: snapshot.projectID, store: store)
        guard expectedRevision >= 0, previous.revision == expectedRevision,
              snapshot.revision == expectedRevision else {
            throw WorkbenchError.message("另一窗口已更新故事记忆。你的输入仍保留，请先重新载入再保存。")
        }
        guard expectedRevision < Int.max else {
            throw WorkbenchError.message("故事记忆的版本号已超出可保存范围。")
        }
        try validate(snapshot)
        for note in snapshot.notes {
            if let original = previous.notes.first(where: { $0.id == note.id }) {
                guard note.createdAt == original.createdAt, note.updatedAt >= original.updatedAt else {
                    throw WorkbenchError.message("故事记忆的条目身份或修改时间无效，未覆盖旧内容。")
                }
            }
        }
        var next = snapshot
        next.revision += 1
        let envelope = CreativeStoryMemoryEnvelope(schemaVersion: 1,
            contentHash: LockedBundleStore.hash(try canonical(next)), snapshot: next)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(envelope), as: UTF8.self), to: path)
        CreativeReferenceChanges.post(store: store)
        return next
    }

    private static func validate(_ snapshot: CreativeStoryMemorySnapshot) throws {
        guard snapshot.revision >= 0,
              Set(snapshot.notes.map(\.id)).count == snapshot.notes.count else {
            throw WorkbenchError.message("故事记忆中存在重复条目或无效版本。")
        }
        for note in snapshot.notes {
            guard note.projectID == snapshot.projectID,
                  !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  note.createdAt.timeIntervalSinceReferenceDate.isFinite,
                  note.updatedAt.timeIntervalSinceReferenceDate.isFinite,
                  note.updatedAt >= note.createdAt else {
                throw WorkbenchError.message("故事记忆的项目、文字或时间无效。")
            }
            if case .project(let id) = note.scope, id != snapshot.projectID {
                throw WorkbenchError.message("全剧计划不能作用于另一个项目。")
            }
        }
    }

    private static func canonical(_ snapshot: CreativeStoryMemorySnapshot) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(snapshot), as: UTF8.self)
    }
}
