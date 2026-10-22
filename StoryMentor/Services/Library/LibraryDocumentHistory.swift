import AppKit
import Foundation
import SwiftData

nonisolated struct LibraryDocumentVersion: Codable, Equatable, Identifiable, Sendable {
    var schemaVersion = 1
    let id: UUID
    let sheetID: UUID
    let createdAt: Date
    let title: String
    let reason: String
    let contentHash: String
    let utf16Count: Int
}

/// Independent of AI trials and SwiftData. Text blobs are compressed and
/// content-addressed; publishing metadata is the final atomic operation.
nonisolated enum LibraryDocumentHistoryIO {
    static func directory(_ sheetID: UUID, root: URL) -> URL {
        root.appendingPathComponent(sheetID.uuidString, isDirectory: true)
    }

    static func write(text: String, sheetID: UUID, title: String, reason: String,
                      root: URL, checkpoint: Bool, date: Date = .now) throws -> LibraryDocumentVersion {
        let folder = directory(sheetID, root: root)
        let latest = folder.appendingPathComponent("latest.json")
        let previous = try? JSONDecoder().decode(LibraryDocumentVersion.self, from: Data(contentsOf: latest))
        let blobs = folder.appendingPathComponent("contents", isDirectory: true)
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        let hash = LockedBundleStore.hash(text)
        let body = blobs.appendingPathComponent(hash + ".lzfse")
        if !FileManager.default.fileExists(atPath: body.path) {
            let compressed = try (Data(text.utf8) as NSData).compressed(using: .lzfse) as Data
            try compressed.write(to: body, options: .atomic)
        }
        let record = LibraryDocumentVersion(id: UUID(), sheetID: sheetID, createdAt: date,
            title: title, reason: reason, contentHash: hash, utf16Count: text.utf16.count)
        let data = try JSONEncoder().encode(record)
        if checkpoint {
            let versions = folder.appendingPathComponent("versions", isDirectory: true)
            try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
            try data.write(to: versions.appendingPathComponent(record.id.uuidString + ".json"), options: .atomic)
        }
        try data.write(to: latest, options: .atomic)
        // A frequently updated recovery draft need not leave an entire orphan
        // manuscript behind on every pause. Named versions are never pruned.
        if let previous, previous.contentHash != hash,
           let retained = try? list(sheetID: sheetID, root: root),
           !retained.contains(where: { $0.contentHash == previous.contentHash }),
           previous.contentHash.count == 64, previous.contentHash.allSatisfy({ $0.isHexDigit }) {
            try? FileManager.default.removeItem(at: blobs.appendingPathComponent(previous.contentHash + ".lzfse"))
        }
        return record
    }

    static func list(sheetID: UUID, root: URL) throws -> [LibraryDocumentVersion] {
        let folder = directory(sheetID, root: root)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        let versions = folder.appendingPathComponent("versions")
        var files = FileManager.default.fileExists(atPath: versions.path)
            ? try FileManager.default.contentsOfDirectory(at: versions, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" } : []
        let latest = folder.appendingPathComponent("latest.json")
        if FileManager.default.fileExists(atPath: latest.path) { files.append(latest) }
        var result: [UUID: LibraryDocumentVersion] = [:]
        for file in files {
            let record = try JSONDecoder().decode(LibraryDocumentVersion.self, from: Data(contentsOf: file))
            guard record.schemaVersion == 1, record.sheetID == sheetID,
                  record.utf16Count >= 0, record.contentHash.count == 64,
                  record.contentHash.allSatisfy({ $0.isHexDigit }) else {
                throw WorkbenchError.message("正文历史记录损坏，原文件已保留。")
            }
            result[record.id] = record
        }
        return result.values.sorted { $0.createdAt > $1.createdAt }
    }

    static func read(_ record: LibraryDocumentVersion, root: URL) throws -> String {
        guard record.contentHash.count == 64, record.contentHash.allSatisfy({ $0.isHexDigit }) else {
            throw WorkbenchError.message("正文历史校验值无效。")
        }
        let file = directory(record.sheetID, root: root).appendingPathComponent("contents/" + record.contentHash + ".lzfse")
        let data = try (Data(contentsOf: file) as NSData).decompressed(using: .lzfse) as Data
        guard let text = String(data: data, encoding: .utf8),
              text.utf16.count == record.utf16Count, LockedBundleStore.hash(text) == record.contentHash else {
            throw WorkbenchError.message("正文历史校验失败，当前正文没有改动。")
        }
        return text
    }
}

/// A serial disk queue also makes explicit close/quit flushing deterministic.
/// No persistent models or text views cross this boundary.
nonisolated final class LibraryDocumentHistoryWriter: @unchecked Sendable {
    let root: URL
    private let queue = DispatchQueue(label: "storymentor.document-history", qos: .utility)
    private var failures: [UUID: String] = [:]
    private var checkpointDates: [UUID: Date] = [:]
    private var lastHashes: [UUID: String] = [:]

    init(root: URL) { self.root = root }

    func record(sheetID: UUID, title: String, before: String, text: String, checkpoint: Bool = false,
                reason: String = "自动保存", completion: @escaping @Sendable (String?) -> Void = { _ in }) {
        queue.async { [self] in
            do {
                let folder = LibraryDocumentHistoryIO.directory(sheetID, root: root)
                if lastHashes[sheetID] == nil {
                    // Preserve the previous process's recovery draft before a
                    // new edit can replace it, including after an abrupt exit.
                    let latest = folder.appendingPathComponent("latest.json")
                    if FileManager.default.fileExists(atPath: latest.path) {
                        let record = try JSONDecoder().decode(LibraryDocumentVersion.self, from: Data(contentsOf: latest))
                        _ = try LibraryDocumentHistoryIO.read(record, root: root)
                        let versions = folder.appendingPathComponent("versions")
                        try FileManager.default.createDirectory(at: versions, withIntermediateDirectories: true)
                        try JSONEncoder().encode(record).write(to: versions.appendingPathComponent(record.id.uuidString + ".json"), options: .atomic)
                    }
                }
                if !FileManager.default.fileExists(atPath: folder.appendingPathComponent("latest.json").path) {
                    _ = try LibraryDocumentHistoryIO.write(text: before, sheetID: sheetID, title: title,
                        reason: "首次编辑前", root: root, checkpoint: true)
                }
                let hash = LockedBundleStore.hash(text)
                if checkpoint || lastHashes[sheetID] != hash {
                    let now = Date.now
                    let keep = checkpoint || now.timeIntervalSince(checkpointDates[sheetID] ?? .distantPast) >= 60
                    _ = try LibraryDocumentHistoryIO.write(text: text, sheetID: sheetID, title: title,
                        reason: reason, root: root, checkpoint: keep, date: now)
                    if keep { checkpointDates[sheetID] = now }
                    lastHashes[sheetID] = hash
                }
                failures[sheetID] = nil
                completion(nil)
            } catch {
                failures[sheetID] = error.localizedDescription
                completion(error.localizedDescription)
            }
        }
    }

    func flush() throws {
        let error = queue.sync { failures.values.sorted().first }
        if let error { throw WorkbenchError.message("正文恢复记录未保存：" + error) }
    }

    func drain() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                if let error = failures.values.sorted().first {
                    continuation.resume(throwing: WorkbenchError.message("正文恢复记录未保存：" + error))
                } else { continuation.resume() }
            }
        }
    }

    func versions(sheetID: UUID) async throws -> [LibraryDocumentVersion] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                continuation.resume(with: Result { try LibraryDocumentHistoryIO.list(sheetID: sheetID, root: root) })
            }
        }
    }

    func text(for version: LibraryDocumentVersion) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                continuation.resume(with: Result { try LibraryDocumentHistoryIO.read(version, root: root) })
            }
        }
    }
}

@MainActor
enum LibraryDocumentHistory {
    static let shared = LibraryDocumentHistoryWriter(root: AppRuntime.usesIsolatedData
        ? FileManager.default.temporaryDirectory.appendingPathComponent("storymentor-history-" + UUID().uuidString)
        : ApplicationDataLocation.currentRoot.appendingPathComponent(ProductIdentity.applicationSupportFolder + "/Projects/DocumentHistory"))

    static func restore(text: String, range: CreativeTextRange?, snapshot: LibraryAIEditorSnapshot,
                        editor: LibraryEditorSession, sheet: LibrarySheet,
                        model: LibraryWorkspaceModel, context: ModelContext) throws {
        guard sheet.id == snapshot.sheetID, !sheet.isDeleted, !LibraryStore.isInTrash(sheet),
              sheet.modelContext === context, let commit = editor.historyCommitHandler else {
            throw WorkbenchError.message("请在原文稿的可编辑窗口中恢复历史。")
        }
        let live = try editor.captureAIContext()
        guard live.sheetID == snapshot.sheetID, live.contentHash == snapshot.contentHash else {
            throw WorkbenchError.message("正文已变化，请重新打开历史并核对恢复范围。")
        }
        model.publishAll()
        try LibraryStore.save(context)
        let replacementRange = range ?? CreativeTextRange(location: 0, length: snapshot.text.utf16.count)
        shared.record(sheetID: sheet.id, title: sheet.title, before: snapshot.text, text: snapshot.text,
                      checkpoint: true, reason: "恢复历史前")
        try shared.flush()
        _ = try commit(LibraryDocumentRestoreCommit(snapshot: snapshot, range: replacementRange, replacement: text) { id, result in
            guard id == sheet.id, !sheet.isDeleted else { throw WorkbenchError.message("文稿已关闭或删除。") }
            let previous = sheet.text
            let previousAliases = sheet.linkAliasesData
            let counts = sheet.statistics
            let date = sheet.updatedAt
            do {
                sheet.replaceText(with: result)
                try LibraryStore.save(context)
            } catch {
                sheet.text = previous; sheet.linkAliasesData = previousAliases
                sheet.updateCounts(counts); sheet.updatedAt = date
                throw error
            }
        })
        shared.record(sheetID: sheet.id, title: sheet.title, before: snapshot.text, text: sheet.text,
                      checkpoint: true, reason: "恢复历史后")
    }
}

@MainActor
struct LibraryDocumentRestoreCommit {
    let snapshot: LibraryAIEditorSnapshot
    let range: CreativeTextRange
    let replacement: String
    let persist: (UUID, String) throws -> Void
}
