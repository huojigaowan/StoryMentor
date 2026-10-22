import CryptoKit
import Foundation
import SwiftData

nonisolated struct WorkspaceBackupManifest: Codable, Sendable {
    nonisolated struct File: Codable, Equatable, Sendable {
        let path: String
        let bytes: Int64
        let sha256: String
    }
    var schemaVersion = 1
    let id: UUID
    let createdAt: Date
    let projectCount: Int
    let sheetCount: Int
    let attachmentCount: Int
    let files: [File]
    let fingerprint: String
}

/// Makes new, immutable backup folders. A manifest is published only after every file is complete.
nonisolated enum WorkspaceBackupArchive {
    static let fileExtension = "storybackup"
    static let manifestName = "manifest.json"
    static let snapshotName = "snapshot.json"

    static func sourceRoots(in root: URL) -> [(name: String, url: URL)] {
        [
            ("Projects", root.appendingPathComponent(ProductIdentity.applicationSupportFolder + "/Projects")),
            ("Versions", root.appendingPathComponent(ProductIdentity.applicationSupportFolder + "/Versions")),
            ("LegacyVersions", root.appendingPathComponent(ProductIdentity.legacyApplicationSupportFolder + "/Versions"))
        ]
    }

    @MainActor static func capture(context: ModelContext, dataRoot: URL, stagingRoot: URL,
                                   preferences: [String: Data]) throws -> URL {
        try stage(WorkspaceBackupSnapshot.captureValues(context, preferences: preferences),
                  dataRoot: dataRoot, stagingRoot: stagingRoot)
    }

    /// No actor-bound models enter this path. Failed or cancelled captures
    /// never publish a manifest or replace an existing backup.
    static func stage(_ captured: WorkspaceBackupSnapshot.Captured, dataRoot: URL,
                      stagingRoot: URL) throws -> URL {
        let folder = stagingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try Task.checkCancellation()
            try captured.snapshot.validate()
            try captured.writeAttachments(to: folder.appendingPathComponent("Attachments"))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(captured.snapshot).write(to: folder.appendingPathComponent(snapshotName), options: .atomic)
            for source in sourceRoots(in: dataRoot) {
                try Task.checkCancellation()
                guard FileManager.default.fileExists(atPath: source.url.path) else { continue }
                try copyTree(from: source.url, to: folder.appendingPathComponent("Data/" + source.name))
            }
            return folder
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    static func seal(_ folder: URL) throws -> WorkspaceBackupManifest {
        let snapshot = try readSnapshot(folder)
        let files = try inventory(folder)
        let manifest = WorkspaceBackupManifest(id: UUID(), createdAt: .now,
            projectCount: snapshot.projects.count, sheetCount: snapshot.sheets.count,
            attachmentCount: snapshot.attachments.count, files: files, fingerprint: fingerprint(files))
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent(manifestName), options: .atomic)
        _ = try verify(folder)
        return manifest
    }

    static func readManifest(_ folder: URL) throws -> WorkspaceBackupManifest {
        try JSONDecoder().decode(WorkspaceBackupManifest.self, from: Data(contentsOf: folder.appendingPathComponent(manifestName)))
    }

    static func readSnapshot(_ folder: URL) throws -> WorkspaceBackupSnapshot {
        let snapshot = try JSONDecoder().decode(WorkspaceBackupSnapshot.self,
            from: Data(contentsOf: folder.appendingPathComponent(snapshotName)))
        try snapshot.validate()
        return snapshot
    }

    /// Missing cloud files, unexpected files, path traversal and symlinks all stop restoration.
    static func verify(_ folder: URL) throws -> WorkspaceBackupManifest {
        let rootValues = try folder.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw WorkspaceBackupError.invalid("备份必须是普通文件夹。")
        }
        let manifestURL = try safeURL(manifestName, in: folder)
        let manifest = try JSONDecoder().decode(WorkspaceBackupManifest.self, from: Data(contentsOf: manifestURL))
        guard manifest.schemaVersion == 1, manifest.files.count <= 100_000,
              Set(manifest.files.map(\.path)).count == manifest.files.count,
              manifest.fingerprint == fingerprint(manifest.files) else {
            throw WorkspaceBackupError.invalid("备份清单无效或已损坏。")
        }
        for file in manifest.files {
            guard file.bytes >= 0 else { throw WorkspaceBackupError.invalid("备份文件长度无效。") }
            let url = try safeURL(file.path, in: folder)
            let actual = try fileRecord(url, path: file.path)
            guard actual == file else { throw WorkspaceBackupError.invalid("备份校验失败：\(file.path)。原数据没有改动。") }
        }
        let actualPaths = Set(try fileURLs(in: folder).map { relative($0, to: folder) }).subtracting([manifestName])
        guard actualPaths == Set(manifest.files.map(\.path)), actualPaths.contains(snapshotName) else {
            throw WorkspaceBackupError.invalid("备份文件尚未下载完整，或内容与清单不一致。")
        }
        let snapshot = try readSnapshot(folder)
        guard snapshot.projects.count == manifest.projectCount, snapshot.sheets.count == manifest.sheetCount,
              snapshot.attachments.count == manifest.attachmentCount else {
            throw WorkspaceBackupError.invalid("备份内容数量与清单不一致。")
        }
        for attachment in snapshot.attachments {
            guard actualPaths.contains("Attachments/" + attachment.id.uuidString + ".bin") else {
                throw WorkspaceBackupError.invalid("备份缺少文库附件。")
            }
        }
        return manifest
    }

    static func publish(_ staging: URL, manifest: WorkspaceBackupManifest, to directory: URL) throws -> URL {
        let stamp = ISO8601DateFormatter().string(from: manifest.createdAt).replacingOccurrences(of: ":", with: "-")
        let final = directory.appendingPathComponent("剧本工作室-" + stamp + "-" + manifest.id.uuidString + "." + fileExtension)
        let partial = directory.appendingPathComponent(".upload-" + UUID().uuidString)
        do {
            try FileManager.default.copyItem(at: staging, to: partial)
            _ = try verify(partial)
            // A unique name means no existing backup is ever replaced.
            try FileManager.default.moveItem(at: partial, to: final)
            return final
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }

    /// Restore to an isolated generation with unchanged IDs, so all embedded references remain valid.
    @MainActor static func restoreCopy(from folder: URL, to destination: URL) throws -> WorkspaceBackupSnapshot {
        _ = try verify(folder)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw WorkspaceBackupError.invalid("恢复副本已经存在，未覆盖。")
        }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        do {
            let snapshot = try readSnapshot(folder)
            try writeDatabase(snapshot, package: folder, destination: destination)
            for target in sourceRoots(in: destination) {
                let source = folder.appendingPathComponent("Data/" + target.name)
                if FileManager.default.fileExists(atPath: source.path) { try copyTree(from: source, to: target.url) }
            }
            try JSONEncoder().encode(snapshot.preferences).write(to: destination.appendingPathComponent("backup-preferences.json"), options: .atomic)
            // Opening the freshly saved stores again is part of the restore verification.
            let checkFolder = destination.appendingPathComponent(".verify-attachments")
            defer { try? FileManager.default.removeItem(at: checkFolder) }
            let reopened = try LibraryStore.makeContainer(inMemory: false, directory: destination)
            let actual = try WorkspaceBackupSnapshot.capture(reopened.mainContext, attachmentsAt: checkFolder,
                                                             preferences: snapshot.preferences)
            guard actual == snapshot else { throw WorkspaceBackupError.invalid("恢复后的数据与备份不一致，未切换数据。") }
            for record in snapshot.attachments {
                let name = record.id.uuidString + ".bin"
                guard try hash(folder.appendingPathComponent("Attachments/" + name)) == hash(checkFolder.appendingPathComponent(name)) else {
                    throw WorkspaceBackupError.invalid("恢复后的附件与备份不一致。")
                }
            }
            try Data("verified".utf8).write(to: destination.appendingPathComponent("restore-ready"), options: .atomic)
            return snapshot
        } catch {
            // Only this newly created, inactive generation is removed on failure.
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    @MainActor private static func writeDatabase(_ snapshot: WorkspaceBackupSnapshot, package: URL, destination: URL) throws {
        let container = try LibraryStore.makeContainer(inMemory: false, directory: destination)
        container.mainContext.autosaveEnabled = false
        try snapshot.restore(into: container.mainContext, attachmentsAt: package.appendingPathComponent("Attachments"))
    }

    static func safeURL(_ path: String, in root: URL) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.hasPrefix("/"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }),
              !path.contains("\0") else { throw WorkspaceBackupError.invalid("备份路径无效。") }
        var url = root
        for part in parts {
            url.appendPathComponent(String(part))
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values.isSymbolicLink != true else { throw WorkspaceBackupError.invalid("备份包含符号链接，已停止读取。") }
        }
        return url
    }

    static func fileURLs(in root: URL) throws -> [URL] {
        let rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw WorkspaceBackupError.invalid("数据目录不是普通文件夹，未跟随外部链接。")
        }
        var failure: Error?
        guard let enumerator = FileManager.default.enumerator(at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey],
            errorHandler: { _, error in failure = error; return false }) else {
            throw WorkspaceBackupError.invalid("无法读取备份目录。")
        }
        var result: [URL] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey])
            guard values.isSymbolicLink != true else { throw WorkspaceBackupError.invalid("目录含符号链接，未创建不完整备份。") }
            if values.isRegularFile == true {
                // Finder metadata is not author data and may be created while browsing a backup.
                if url.lastPathComponent != ".DS_Store" { result.append(url) }
            } else if values.isDirectory != true {
                throw WorkspaceBackupError.invalid("目录包含无法备份的文件。")
            }
        }
        if let failure { throw failure }
        return result.sorted { $0.path < $1.path }
    }

    private static func copyTree(from source: URL, to destination: URL) throws {
        let files = try fileURLs(in: source)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for file in files {
            try Task.checkCancellation()
            let target = destination.appendingPathComponent(relative(file, to: source))
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: target)
        }
        // Detect a writer that changed a source while it was copied.
        guard try inventory(source) == inventory(destination) else {
            throw WorkspaceBackupError.invalid("资料在备份期间发生变化，请稍后重试。")
        }
    }

    private static func relative(_ url: URL, to root: URL) -> String {
        String(url.path.dropFirst(root.path.count + 1))
    }

    private static func inventory(_ root: URL) throws -> [WorkspaceBackupManifest.File] {
        try fileURLs(in: root).filter { relative($0, to: root) != manifestName }.map {
            try fileRecord($0, path: relative($0, to: root))
        }.sorted { $0.path < $1.path }
    }

    private static func fileRecord(_ url: URL, path: String) throws -> WorkspaceBackupManifest.File {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize else { throw WorkspaceBackupError.invalid("无法读取备份文件：\(path)") }
        return .init(path: path, bytes: Int64(size), sha256: try hash(url))
    }

    private static func fingerprint(_ files: [WorkspaceBackupManifest.File]) -> String {
        LockedBundleStore.hash(files.sorted { $0.path < $1.path }.map { "\($0.path)|\($0.bytes)|\($0.sha256)" }.joined(separator: "\n"))
    }

    static func hash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
