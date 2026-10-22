import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct WorkspaceBackupTests {
    @Test func completeBackupRestoresAnIndependentDatabaseAndExternalAttachments() throws {
        let rig = try BackupRig()
        defer { rig.cleanup() }
        let context = rig.container.mainContext
        let project = StoryProject(title: "西游记")
        let episode = StoryEpisode(ordinal: 7, title: "渡河", bodyText: "孙悟空把船让给陌生人。")
        context.insert(project); context.insert(episode)
        episode.project = project; project.activeEpisodeID = episode.id; project.screenplayText = episode.bodyText
        project.episodeSourcesData = Data("opaque-project-source".utf8)
        episode.adoptedScenesData = Data("opaque-adopted-scenes".utf8)
        let workspace = ScreenplayWorkspaceState(projectID: episode.id)
        workspace.memoryLedgerData = Data("opaque-ledger".utf8)
        workspace.documentOptionsData = Data("opaque-document".utf8)
        workspace.revisionsData = Data("opaque-history".utf8)
        context.insert(workspace)
        let group = LibraryGroup(title: "参考", kind: .project)
        let child = LibraryGroup(title: "人物", kind: .group)
        let sheet = LibrarySheet(text: "# 孙悟空\n原始资料。")
        context.insert(group); context.insert(child); context.insert(sheet)
        child.parent = group; sheet.group = child
        sheet.notes = [LibrarySheetNote(text: "不能丢失的备注")]
        sheet.glueID = UUID()
        sheet.trashedAt = Date(timeIntervalSince1970: 1234)
        let bytes = Data(repeating: 0x5A, count: 2_100_000)
        let attachment = LibraryAttachment(kind: .file, fileName: "参考.bin", typeIdentifier: "public.data", data: bytes)
        context.insert(attachment); attachment.sheet = sheet
        try context.save()
        let vault = LockedBundleStore(root: rig.source.appendingPathComponent(ProductIdentity.applicationSupportFolder + "/Projects/" + project.id.uuidString))
        try vault.write("重要关联与候选", to: "planning/series-plan.json")
        try vault.write("旧版本原文", to: "material-versions/original.json")
        let stage = try rig.capture()
        let before = try WorkspaceBackupArchive.readSnapshot(stage)
        let manifest = try WorkspaceBackupArchive.seal(stage)
        let published = try WorkspaceBackupArchive.publish(stage, manifest: manifest, to: rig.cloud)
        let destination = rig.root.appendingPathComponent("restored")
        let restored = try WorkspaceBackupArchive.restoreCopy(from: published, to: destination)
        #expect(restored == before)
        #expect(try vault.read("planning/series-plan.json") == "重要关联与候选")
        let restoredVault = LockedBundleStore(root: destination.appendingPathComponent(ProductIdentity.applicationSupportFolder + "/Projects/" + project.id.uuidString))
        #expect(try restoredVault.read("material-versions/original.json") == "旧版本原文")
        let reopened = try LibraryStore.makeContainer(inMemory: false, directory: destination)
        let savedAttachment = try #require(reopened.mainContext.fetch(FetchDescriptor<LibraryAttachment>()).first)
        #expect(savedAttachment.data == bytes)
        #expect(savedAttachment.sheet?.id == sheet.id)
        let savedEpisode = try #require(reopened.mainContext.fetch(FetchDescriptor<StoryEpisode>()).first)
        #expect(savedEpisode.project?.id == project.id)
        #expect(savedEpisode.bodyText == episode.bodyText)
        #expect(FileManager.default.fileExists(atPath: destination.appendingPathComponent("restore-ready").path))
    }

    @Test func truncatedOrMissingFilesNeverCreateARestoreDestination() throws {
        let rig = try BackupRig()
        defer { rig.cleanup() }
        rig.container.mainContext.insert(StoryProject(title: "重要作品"))
        try rig.container.mainContext.save()
        let stage = try rig.capture()
        _ = try WorkspaceBackupArchive.seal(stage)
        try Data("{".utf8).write(to: stage.appendingPathComponent("snapshot.json"))
        let destination = rig.root.appendingPathComponent("never-created")
        #expect(throws: (any Error).self) { try WorkspaceBackupArchive.restoreCopy(from: stage, to: destination) }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(try rig.container.mainContext.fetchCount(FetchDescriptor<StoryProject>()) == 1)

        let missing = try rig.capture()
        _ = try WorkspaceBackupArchive.seal(missing)
        try FileManager.default.removeItem(at: missing.appendingPathComponent("snapshot.json"))
        #expect(throws: (any Error).self) { try WorkspaceBackupArchive.verify(missing) }
    }

    @Test func publicationNeverOverwritesAnExistingBackup() throws {
        let rig = try BackupRig()
        defer { rig.cleanup() }
        let stage = try rig.capture()
        let manifest = try WorkspaceBackupArchive.seal(stage)
        let destination = try WorkspaceBackupArchive.publish(stage, manifest: manifest, to: rig.cloud)
        #expect(throws: (any Error).self) { try WorkspaceBackupArchive.publish(stage, manifest: manifest, to: rig.cloud) }
        #expect(try WorkspaceBackupArchive.verify(destination).id == manifest.id)
        #expect(try FileManager.default.contentsOfDirectory(atPath: rig.cloud.path).count == 1)
    }

    @Test func pathTraversalSymlinksAndNonemptyRestoreTargetsAreRejected() throws {
        let rig = try BackupRig()
        defer { rig.cleanup() }
        let stage = try rig.capture()
        _ = try WorkspaceBackupArchive.seal(stage)
        #expect(throws: (any Error).self) { try WorkspaceBackupArchive.safeURL("../secret", in: stage) }
        try FileManager.default.createSymbolicLink(at: stage.appendingPathComponent("outside"), withDestinationURL: rig.source)
        #expect(throws: (any Error).self) { try WorkspaceBackupArchive.verify(stage) }
        let snapshot = try WorkspaceBackupArchive.readSnapshot(stage)
        let occupied = try LibraryStore.makeContainer(inMemory: true)
        occupied.mainContext.insert(StoryProject(title: "当前文稿"))
        #expect(throws: (any Error).self) { try snapshot.restore(into: occupied.mainContext, attachmentsAt: stage) }
        #expect(try occupied.mainContext.fetch(FetchDescriptor<StoryProject>()).first?.title == "当前文稿")
    }

    @Test func nextLaunchSwitchKeepsOriginalDataAndRestoresItsSettingsWhenReturning() throws {
        let rig = try BackupRig()
        defer { rig.cleanup() }
        let suite = "WorkspaceBackupSwitch." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("restored-theme", forKey: "storymentor.library.theme")
        let preferences = try WorkspaceBackupPreferences.capture(defaults)
        let stage = try WorkspaceBackupArchive.capture(context: rig.container.mainContext, dataRoot: rig.source,
            stagingRoot: rig.root.appendingPathComponent("staging"), preferences: preferences)
        _ = try WorkspaceBackupArchive.seal(stage)
        let generation = UUID().uuidString
        let destination = ApplicationDataLocation.root(for: generation, supportRoot: rig.source)
        _ = try WorkspaceBackupArchive.restoreCopy(from: stage, to: destination)
        defaults.set("original-theme", forKey: "storymentor.library.theme")
        try ApplicationDataLocation.scheduleSwitch(to: generation, from: "original", defaults: defaults, supportRoot: rig.source)
        #expect(defaults.string(forKey: "storymentor.library.theme") == "original-theme")
        #expect(defaults.string(forKey: ApplicationDataLocation.selectionKey) == generation)
        #expect(FileManager.default.fileExists(atPath: rig.source.appendingPathComponent("default.store").path))
        try ApplicationDataLocation.prepareForLaunch(generation: generation, defaults: defaults, supportRoot: rig.source)
        #expect(defaults.string(forKey: "storymentor.library.theme") == "restored-theme")
        try ApplicationDataLocation.scheduleSwitch(to: "original", from: generation, defaults: defaults, supportRoot: rig.source)
        try ApplicationDataLocation.prepareForLaunch(generation: "original", defaults: defaults, supportRoot: rig.source)
        #expect(defaults.string(forKey: "storymentor.library.theme") == "original-theme")
        let missing = UUID().uuidString
        #expect(throws: (any Error).self) {
            try ApplicationDataLocation.scheduleSwitch(to: missing, from: "original", defaults: defaults, supportRoot: rig.source)
        }
        #expect(defaults.string(forKey: ApplicationDataLocation.selectionKey) == "original")
    }

    @Test func credentialsNeverEnterThePreferenceSnapshot() throws {
        let name = "WorkspaceBackupTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("do-not-export", forKey: "ai.apiKey")
        defaults.set("custom-theme", forKey: "storymentor.library.theme")
        let values = try WorkspaceBackupPreferences.capture(defaults)
        #expect(values.keys.sorted() == ["storymentor.library.theme"])
        #expect(!String(decoding: try JSONEncoder().encode(values), as: UTF8.self).contains("do-not-export"))
        try WorkspaceBackupPreferences.apply(values, to: defaults)
        #expect(defaults.string(forKey: "ai.apiKey") == "do-not-export")
    }

    @Test func missingAttachmentsAndCyclicLibraryGroupsAreRejected() throws {
        let rig = try BackupRig()
        defer { rig.cleanup() }
        let group = LibraryGroup(title: "组", kind: .notes)
        let sheet = LibrarySheet(text: "内容")
        rig.container.mainContext.insert(group); rig.container.mainContext.insert(sheet); sheet.group = group
        let attachment = LibraryAttachment(kind: .file, fileName: "a", typeIdentifier: "public.data", data: Data([1, 2, 3]))
        rig.container.mainContext.insert(attachment); attachment.sheet = sheet
        try rig.container.mainContext.save()
        let stage = try rig.capture()
        _ = try WorkspaceBackupArchive.seal(stage)
        try FileManager.default.removeItem(at: stage.appendingPathComponent("Attachments/" + attachment.id.uuidString + ".bin"))
        #expect(throws: (any Error).self) { try WorkspaceBackupArchive.verify(stage) }
        group.parent = group
        #expect(throws: (any Error).self) { try rig.capture() }
        group.parent = nil
    }
}

@MainActor private struct BackupRig {
    let root: URL
    let source: URL
    let cloud: URL
    let container: ModelContainer

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WorkspaceBackup-" + UUID().uuidString)
        source = root.appendingPathComponent("source")
        cloud = root.appendingPathComponent("cloud-simulation")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        container = try LibraryStore.makeContainer(inMemory: false, directory: source)
    }
    func capture() throws -> URL {
        try WorkspaceBackupArchive.capture(context: container.mainContext, dataRoot: source,
                                            stagingRoot: root.appendingPathComponent("staging"), preferences: [:])
    }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
}
