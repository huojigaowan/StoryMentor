import Foundation

@MainActor
enum ProjectRevisionBatchStore {
    static let path = "project-revisions/current.json"
    private struct Envelope: Codable {
        let hash: String
        let batch: ProjectRevisionBatch
    }

    static func load(projectID: UUID, store: LockedBundleStore) throws -> ProjectRevisionBatch? {
        let url = try store.url(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let envelope = try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: url))
        let batch = envelope.batch
        guard batch.schemaVersion == 1, batch.projectID == projectID, batch.revision > 0,
              Set(batch.items.map(\.id)).count == batch.items.count,
              batch.items.allSatisfy({ ($0.reviewProjectID ?? $0.reference.projectID) == projectID }),
              envelope.hash == LockedBundleStore.hash(try canonical(batch)) else {
            throw WorkbenchError.message("修改清单的项目、版本或校验值不符，原文件已保留。")
        }
        return batch
    }

    static func save(_ batch: ProjectRevisionBatch, store: LockedBundleStore) throws -> ProjectRevisionBatch {
        let previous = try load(projectID: batch.projectID, store: store)
        guard (previous?.revision ?? 0) == batch.revision, batch.revision < Int.max else {
            throw WorkbenchError.message("另一窗口已更新修改清单，请重新载入后核对。正文没有改动。")
        }
        var next = batch
        next.revision += 1
        next.updatedAt = .now
        let envelope = Envelope(hash: LockedBundleStore.hash(try canonical(next)), batch: next)
        try store.write(try canonical(envelope), to: path)
        return next
    }

    private static func canonical(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
