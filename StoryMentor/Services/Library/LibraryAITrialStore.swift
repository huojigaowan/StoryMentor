import Foundation

/// Atomic, optimistic writes keep two windows from replacing each other's
/// candidate history. These files are included in the existing Projects backup.
@MainActor
enum LibraryAITrialStore {
    private struct Envelope: Codable {
        var schemaVersion = 1
        let hash: String
        let trial: LibraryAITrial
    }

    static func path(_ id: UUID, sheetID: UUID) -> String {
        "library-ai/\(sheetID.uuidString)/\(id.uuidString).json"
    }

    static func load(_ id: UUID, sheetID: UUID, store: LockedBundleStore) throws -> LibraryAITrial? {
        let url = try store.url(path(id, sheetID: sheetID))
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let envelope = try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: url))
        guard envelope.schemaVersion == 1, envelope.trial.id == id,
              envelope.trial.sheetID == sheetID, envelope.trial.request.sheetID == sheetID,
              envelope.hash == LockedBundleStore.hash(try canonical(envelope.trial)),
              envelope.trial.revision > 0 else {
            throw WorkbenchError.message("小说试稿的身份或校验值不符，原文件已保留。")
        }
        return envelope.trial
    }

    static func recent(sheetID: UUID, store: LockedBundleStore) throws -> [LibraryAITrial] {
        let directory = try store.url("library-ai/\(sheetID.uuidString)")
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]).filter {
                $0.pathExtension == "json" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil
            }
        let ordered = files.sorted {
            let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return left == right ? $0.lastPathComponent < $1.lastPathComponent : left > right
        }
        return try ordered.prefix(20).compactMap { file in
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { return nil }
            return try load(id, sheetID: sheetID, store: store)
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func save(_ trial: LibraryAITrial, expectedRevision: Int?, store: LockedBundleStore) throws -> LibraryAITrial {
        let previous = try load(trial.id, sheetID: trial.sheetID, store: store)
        guard previous?.revision == expectedRevision, trial.revision == (expectedRevision ?? 0) else {
            throw WorkbenchError.message("另一窗口已保存新的小说试稿；你的文字仍保留，请重新打开历史后核对。")
        }
        guard trial.request.sheetID == trial.sheetID, trial.revision < Int.max else {
            throw WorkbenchError.message("小说试稿的文稿身份或版本无效。")
        }
        var next = trial
        next.revision += 1
        next.updatedAt = .now
        let envelope = Envelope(hash: LockedBundleStore.hash(try canonical(next)), trial: next)
        try store.write(try canonical(envelope), to: path(next.id, sheetID: next.sheetID))
        return next
    }

    static func composer(sheetID: UUID, store: LockedBundleStore) throws -> LibraryAIComposerDraft {
        let path = "library-ai/\(sheetID.uuidString)/composer.json"
        guard FileManager.default.fileExists(atPath: try store.url(path).path) else { return .init() }
        return try JSONDecoder().decode(LibraryAIComposerDraft.self, from: Data(store.read(path).utf8))
    }

    static func saveComposer(_ draft: LibraryAIComposerDraft, sheetID: UUID, store: LockedBundleStore) throws {
        try store.write(try canonical(draft), to: "library-ai/\(sheetID.uuidString)/composer.json")
    }

    private static func canonical<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
