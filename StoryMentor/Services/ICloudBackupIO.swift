import Foundation

nonisolated struct ICloudBackupItem: Identifiable, Sendable {
    let url: URL
    let manifest: WorkspaceBackupManifest?
    var id: String { url.lastPathComponent }
}

nonisolated enum ICloudBackupIO {
    static func isCloudFolder(_ url: URL) throws -> Bool {
        try url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem == true
    }

    static func list(in directory: URL) throws -> [ICloudBackupItem] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { $0.pathExtension == WorkspaceBackupArchive.fileExtension }
            .map { ICloudBackupItem(url: $0, manifest: try? WorkspaceBackupArchive.readManifest($0)) }
            .sorted { ($0.manifest?.createdAt ?? .distantPast) > ($1.manifest?.createdAt ?? .distantPast) }
    }

    static func publish(_ source: URL, manifest: WorkspaceBackupManifest, directory: URL) throws -> URL {
        var coordinationError: NSError?
        var result: Result<URL, Error>?
        NSFileCoordinator().coordinate(writingItemAt: directory, options: .forMerging, error: &coordinationError) { coordinated in
            result = Result { try WorkspaceBackupArchive.publish(source, manifest: manifest, to: coordinated) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw WorkspaceBackupError.invalid("iCloud 文件夹未完成写入协调。") }
        return try result.get()
    }

    /// Work from a verified local copy, so a cloud change cannot race the restore.
    static func localCopy(of source: URL, into stagingRoot: URL) throws -> URL {
        if try isCloudFolder(source) { try FileManager.default.startDownloadingUbiquitousItem(at: source) }
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let copy = stagingRoot.appendingPathComponent(UUID().uuidString)
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { coordinated in
            result = Result {
                _ = try WorkspaceBackupArchive.verify(coordinated)
                try FileManager.default.copyItem(at: coordinated, to: copy)
                _ = try WorkspaceBackupArchive.verify(copy)
            }
        }
        if let coordinationError { try? FileManager.default.removeItem(at: copy); throw coordinationError }
        guard let result else { throw WorkspaceBackupError.invalid("备份尚未下载完整，请稍后重试。") }
        do { try result.get(); return copy }
        catch { try? FileManager.default.removeItem(at: copy); throw error }
    }

    static func uploadStatus(of folder: URL) throws -> String {
        let manifest = try WorkspaceBackupArchive.readManifest(folder)
        let urls = try manifest.files.map { try WorkspaceBackupArchive.safeURL($0.path, in: folder) }
            + [folder.appendingPathComponent(WorkspaceBackupArchive.manifestName)]
        var uploaded = 0
        for url in urls {
            let values = try url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey, .ubiquitousItemUploadingErrorKey])
            if let error = values.ubiquitousItemUploadingError { throw error }
            guard values.isUbiquitousItem == true else { return "备份已写入文件夹，尚未获得 iCloud 上传确认" }
            if values.ubiquitousItemIsUploaded == true { uploaded += 1 }
        }
        return uploaded == urls.count ? "iCloud 已确认全部文件上传" : "备份已生成，iCloud 上传中（\(uploaded)/\(urls.count)）"
    }
}
