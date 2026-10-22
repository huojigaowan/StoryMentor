import AppKit
import Foundation
import Observation
import SwiftData

@MainActor @Observable
final class ICloudBackupController {
    private static let bookmarkKey = "storymentor.backup.icloudBookmark"
    private static let enabledKey = "storymentor.backup.enabled"
    private static let lastBackupKey = "storymentor.backup.lastBackup"
    private static let fingerprintKey = "storymentor.backup.fingerprint"
    private static let restoredKey = "storymentor.backup.restoredCopies"

    nonisolated struct RestoredCopy: Codable, Identifiable, Sendable {
        let id: String
        let title: String
        let createdAt: Date
    }

    var automatic: Bool {
        didSet { defaults.set(automatic, forKey: Self.enabledKey) }
    }
    private(set) var folderLabel: String
    private(set) var isBusy = false
    private(set) var status = ""
    private(set) var errorMessage = ""
    private(set) var backups: [ICloudBackupItem] = []
    private(set) var restoredCopies: [RestoredCopy] = []
    private(set) var lastBackup: Date?
    private(set) var pendingGeneration: String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var flushEditors: (() throws -> Void)?
    @ObservationIgnored private var lastAttempt = Date.distantPast
    @ObservationIgnored private var lastWrittenURL: URL?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        automatic = defaults.bool(forKey: Self.enabledKey)
        folderLabel = defaults.string(forKey: "storymentor.backup.folderLabel") ?? "尚未选择 iCloud Drive 文件夹"
        lastBackup = defaults.object(forKey: Self.lastBackupKey) as? Date
        if let data = defaults.data(forKey: Self.restoredKey),
           let values = try? JSONDecoder().decode([RestoredCopy].self, from: data) { restoredCopies = values }
        let next = defaults.string(forKey: ApplicationDataLocation.selectionKey) ?? "original"
        if next != ApplicationDataLocation.sessionGeneration { pendingGeneration = next }
    }

    var isConfigured: Bool { defaults.data(forKey: Self.bookmarkKey) != nil }
    var canBackUp: Bool { context != nil && flushEditors != nil && LibraryStore.openProblem == nil && LibraryStore.screenplayOpenProblem == nil }
    var currentGeneration: String { ApplicationDataLocation.sessionGeneration }
    private var stagingRoot: URL { ApplicationDataLocation.support.appendingPathComponent(ProductIdentity.applicationSupportFolder + "/BackupStaging") }

    func configure(context: ModelContext, flush: @escaping () throws -> Void) {
        self.context = context
        flushEditors = flush
    }

    func selectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "用作备份位置"
        panel.message = "请在侧栏选择 iCloud Drive，并新建或选择“剧本工作室备份”文件夹。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            guard try ICloudBackupIO.isCloudFolder(url) else {
                throw WorkspaceBackupError.invalid("系统尚未将此文件夹识别为 iCloud Drive。请确认已开启 iCloud Drive，并在其内部选择文件夹。")
            }
            let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            defaults.set(data, forKey: Self.bookmarkKey)
            folderLabel = url.lastPathComponent
            defaults.set(folderLabel, forKey: "storymentor.backup.folderLabel")
            automatic = true
            errorMessage = ""
            status = "已授权备份文件夹；可以立即备份"
            Task { await refresh() }
        } catch { errorMessage = error.localizedDescription }
    }

    private func folder() async throws -> URL {
        guard let data = defaults.data(forKey: Self.bookmarkKey) else { throw WorkspaceBackupError.invalid("请先选择 iCloud Drive 备份文件夹。") }
        let (url, renewed) = try await Task.detached(priority: .userInitiated) {
            var stale = false
            let resolved = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                  relativeTo: nil, bookmarkDataIsStale: &stale)
            var renewedData: Data?
            if stale {
                let access = resolved.startAccessingSecurityScopedResource()
                defer { if access { resolved.stopAccessingSecurityScopedResource() } }
                renewedData = try? resolved.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            }
            return (resolved, renewedData)
        }.value
        if let renewed {
            defaults.set(renewed, forKey: Self.bookmarkKey)
        }
        return url
    }

    func backUp(manual: Bool = true) async {
        guard !isBusy, canBackUp, let context else { return }
        isBusy = true
        errorMessage = ""
        status = "正在保存编辑内容并生成完整备份…"
        lastAttempt = .now
        defer { isBusy = false }
        do {
            let directory = try await folder()
            guard directory.startAccessingSecurityScopedResource() else { throw WorkspaceBackupError.invalid("备份文件夹授权失效，请重新选择。") }
            defer { directory.stopAccessingSecurityScopedResource() }
            guard try ICloudBackupIO.isCloudFolder(directory) else { throw WorkspaceBackupError.invalid("iCloud Drive 当前不可用，未改变已有备份。") }
            try LibraryEditorSync.publishOpenEditors()
            try flushEditors?()
            try WorkspaceBackupFlushRegistry.flush()
            let projects = try context.fetch(FetchDescriptor<StoryProject>())
            projects.forEach { StoryEpisodeStore.captureCurrent(project: $0) }
            // Save without rollback: a failure must leave unsaved author edits intact.
            try context.save()
            try await LibraryDocumentHistory.shared.drain()
            let captured = try WorkspaceBackupSnapshot.captureValues(context,
                preferences: WorkspaceBackupPreferences.capture(defaults))
            let dataRoot = ApplicationDataLocation.currentRoot
            let localStagingRoot = stagingRoot
            status = "正在后台编码并校验正文、资料和附件…"
            let (staging, manifest) = try await Task.detached(priority: .utility) {
                let staging = try WorkspaceBackupArchive.stage(captured, dataRoot: dataRoot, stagingRoot: localStagingRoot)
                do { return (staging, try WorkspaceBackupArchive.seal(staging)) }
                catch { try? FileManager.default.removeItem(at: staging); throw error }
            }.value
            defer {
                Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: staging) }
            }
            let current = try WorkspaceBackupSnapshot.captureValues(context,
                preferences: WorkspaceBackupPreferences.capture(defaults))
            let stayedConsistent = await Task.detached(priority: .utility) {
                current.snapshot == captured.snapshot && current.attachmentData == captured.attachmentData
            }.value
            guard stayedConsistent else {
                throw WorkspaceBackupError.invalid("正文或附件在备份期间发生变化，请稍后重试；已有备份保持完整。")
            }
            if !manual, defaults.string(forKey: Self.fingerprintKey) == manifest.fingerprint {
                status = "内容未变化，保留现有备份"
                return
            }
            status = "备份校验完成，正在写入 iCloud Drive…"
            let written = try await Task.detached(priority: .utility) {
                try ICloudBackupIO.publish(staging, manifest: manifest, directory: directory)
            }.value
            lastWrittenURL = written
            lastBackup = manifest.createdAt
            defaults.set(manifest.createdAt, forKey: Self.lastBackupKey)
            defaults.set(manifest.fingerprint, forKey: Self.fingerprintKey)
            status = "备份已生成，等待 iCloud 上传确认"
            backups = try await Task.detached(priority: .utility) { try ICloudBackupIO.list(in: directory) }.value
        } catch {
            errorMessage = "备份没有完成：\(error.localizedDescription)"
            status = "未生成新的完整备份，已有备份保留"
        }
    }

    func refresh() async {
        guard !isBusy, isConfigured else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let directory = try await folder()
            guard directory.startAccessingSecurityScopedResource() else { throw WorkspaceBackupError.invalid("请重新授权备份文件夹。") }
            defer { directory.stopAccessingSecurityScopedResource() }
            backups = try await Task.detached(priority: .utility) { try ICloudBackupIO.list(in: directory) }.value
            if let url = lastWrittenURL ?? backups.first?.url {
                status = try await Task.detached(priority: .utility) { try ICloudBackupIO.uploadStatus(of: url) }.value
            }
            errorMessage = ""
        } catch { errorMessage = "无法确认 iCloud 状态：\(error.localizedDescription)" }
    }

    func restore(_ item: ICloudBackupItem) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = ""
        status = "正在下载并校验备份…"
        defer { isBusy = false }
        do {
            let directory = try await folder()
            guard directory.startAccessingSecurityScopedResource() else { throw WorkspaceBackupError.invalid("请重新授权备份文件夹。") }
            defer { directory.stopAccessingSecurityScopedResource() }
            let localRoot = stagingRoot
            let local = try await Task.detached(priority: .utility) {
                try ICloudBackupIO.localCopy(of: item.url, into: localRoot)
            }.value
            defer { try? FileManager.default.removeItem(at: local) }
            let id = UUID().uuidString
            let destination = ApplicationDataLocation.root(for: id)
            status = "正在建立并回读校验本机恢复副本…"
            _ = try WorkspaceBackupArchive.restoreCopy(from: local, to: destination)
            // Keep current editor buffers durable before scheduling the next launch.
            if canBackUp {
                try LibraryEditorSync.publishOpenEditors()
                try flushEditors?()
                try WorkspaceBackupFlushRegistry.flush()
                try context?.save()
            }
            try ApplicationDataLocation.scheduleSwitch(to: id)
            restoredCopies.append(RestoredCopy(id: id, title: item.url.lastPathComponent, createdAt: .now))
            defaults.set(try JSONEncoder().encode(restoredCopies), forKey: Self.restoredKey)
            pendingGeneration = id
            status = "恢复副本已校验。下次启动将使用它；当前数据仍完整保留。"
        } catch { errorMessage = "未切换数据：\(error.localizedDescription)" }
    }

    func switchOnNextLaunch(to id: String) {
        do {
            if canBackUp { try LibraryEditorSync.publishOpenEditors(); try flushEditors?(); try WorkspaceBackupFlushRegistry.flush(); try context?.save() }
            try ApplicationDataLocation.scheduleSwitch(to: id)
            pendingGeneration = id == currentGeneration ? nil : id
            status = pendingGeneration == nil ? "已取消下次启动的数据切换" : "下次启动将切换到所选数据，当前数据保留"
            errorMessage = ""
        } catch { errorMessage = error.localizedDescription }
    }

    func revealFolder() {
        Task {
            do {
                let url = try await folder()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                NSWorkspace.shared.open(url)
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func automaticLoop() async {
        while !Task.isCancelled {
            if automatic, isConfigured, canBackUp, !isBusy, !StoryDigestCoordinator.shared.isStrokeInFlight,
               Date.now.timeIntervalSince(lastAttempt) >= 1_800,
               Date.now.timeIntervalSince(lastBackup ?? .distantPast) >= 1_800 {
                await backUp(manual: false)
            }
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
        }
    }
}
