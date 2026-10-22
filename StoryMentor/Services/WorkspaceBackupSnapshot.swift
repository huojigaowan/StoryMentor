import Foundation
import SwiftData

nonisolated struct WorkspaceBackupSnapshot: Codable, Equatable, Sendable {
    var schemaVersion = 1
    var projects: [BackupStoryProject]
    var episodes: [BackupStoryEpisode]
    var workspaces: [BackupScreenplayWorkspaceState]
    var groups: [BackupLibraryGroup]
    var sheets: [BackupLibrarySheet]
    var attachments: [BackupLibraryAttachment]
    var preferences: [String: Data]

    nonisolated struct Captured: Sendable {
        let snapshot: WorkspaceBackupSnapshot
        let attachmentData: [UUID: Data]

        func writeAttachments(to folder: URL) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (id, data) in attachmentData {
                try data.write(to: folder.appendingPathComponent(id.uuidString + ".bin"), options: .atomic)
            }
        }
    }

    /// Capture models once on their owner actor. Encoding, hashing and file IO
    /// consume this immutable value on a utility task, never live SwiftData.
    @MainActor static func captureValues(_ context: ModelContext,
                                         preferences: [String: Data] = [:]) throws -> Captured {
        func records<T: PersistentModel>(_ type: T.Type) throws -> [T] { try context.fetch(FetchDescriptor<T>()) }
        let attachments = try records(LibraryAttachment.self).sorted { $0.id.uuidString < $1.id.uuidString }
        let snapshot = Self(
            projects: try records(StoryProject.self).sorted { $0.id.uuidString < $1.id.uuidString }.map(BackupStoryProject.init),
            episodes: try records(StoryEpisode.self).sorted { $0.id.uuidString < $1.id.uuidString }.map(BackupStoryEpisode.init),
            workspaces: try records(ScreenplayWorkspaceState.self).sorted { $0.id.uuidString < $1.id.uuidString }.map(BackupScreenplayWorkspaceState.init),
            groups: try records(LibraryGroup.self).sorted { $0.id.uuidString < $1.id.uuidString }.map(BackupLibraryGroup.init),
            sheets: try records(LibrarySheet.self).sorted { $0.id.uuidString < $1.id.uuidString }.map(BackupLibrarySheet.init),
            attachments: attachments.map(BackupLibraryAttachment.init), preferences: preferences)
        return Captured(snapshot: snapshot,
                        attachmentData: Dictionary(uniqueKeysWithValues: attachments.map { ($0.id, $0.data) }))
    }

    /// Synchronous compatibility for isolated restore verification and tests.
    @MainActor static func capture(_ context: ModelContext, attachmentsAt folder: URL,
                                   preferences: [String: Data] = [:]) throws -> Self {
        let captured = try captureValues(context, preferences: preferences)
        try captured.snapshot.validate()
        try captured.writeAttachments(to: folder)
        return captured.snapshot
    }

    func validate() throws {
        func unique(_ ids: [UUID]) throws -> Set<UUID> {
            guard Set(ids).count == ids.count else { throw WorkspaceBackupError.invalid("备份中有重复身份。") }
            return Set(ids)
        }
        guard schemaVersion == 1 else { throw WorkspaceBackupError.invalid("不支持这个备份版本。") }
        let projectIDs = try unique(projects.map(\.id))
        let episodeIDs = try unique(episodes.map(\.id))
        _ = try unique(workspaces.map(\.id))
        let groupIDs = try unique(groups.map(\.id))
        let sheetIDs = try unique(sheets.map(\.id))
        _ = try unique(attachments.map(\.id))
        func check(_ id: UUID?, in ids: Set<UUID>) throws {
            if let id, !ids.contains(id) { throw WorkspaceBackupError.invalid("备份中的关联对象缺失。") }
        }
        for episode in episodes { try check(episode.projectRecordID, in: projectIDs) }
        for project in projects {
            try check(project.activeEpisodeID, in: episodeIDs)
            if let active = project.activeEpisodeID,
               episodes.first(where: { $0.id == active })?.projectRecordID != project.id {
                throw WorkspaceBackupError.invalid("活动分集不属于对应项目。")
            }
        }
        for group in groups { try check(group.parentRecordID, in: groupIDs) }
        for sheet in sheets { try check(sheet.groupRecordID, in: groupIDs) }
        for attachment in attachments { try check(attachment.sheetRecordID, in: sheetIDs) }
        let parents = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0.parentRecordID) })
        for group in groups {
            var visited = Set<UUID>()
            var cursor: UUID? = group.id
            while let id = cursor {
                guard visited.insert(id).inserted else { throw WorkspaceBackupError.invalid("文库分组存在循环关联。") }
                cursor = parents[id] ?? nil
            }
        }
        guard Set(preferences.keys).isSubset(of: Set(WorkspaceBackupPreferences.keys)) else {
            throw WorkspaceBackupError.invalid("备份包含不允许恢复的设置。")
        }
    }

    /// Only accepts an empty, newly created destination. Never imports over live data.
    @MainActor func restore(into context: ModelContext, attachmentsAt folder: URL) throws {
        try validate()
        guard try context.fetchCount(FetchDescriptor<StoryProject>()) == 0,
              try context.fetchCount(FetchDescriptor<StoryEpisode>()) == 0,
              try context.fetchCount(FetchDescriptor<ScreenplayWorkspaceState>()) == 0,
              try context.fetchCount(FetchDescriptor<LibraryGroup>()) == 0,
              try context.fetchCount(FetchDescriptor<LibrarySheet>()) == 0,
              try context.fetchCount(FetchDescriptor<LibraryAttachment>()) == 0 else {
            throw WorkspaceBackupError.invalid("恢复目标必须是空的数据副本。")
        }
        let madeProjects = projects.map { $0.make() }
        let madeEpisodes = episodes.map { $0.make() }
        let madeGroups = groups.map { $0.make() }
        let madeSheets = sheets.map { $0.make() }
        let projectMap = Dictionary(uniqueKeysWithValues: madeProjects.map { ($0.id, $0) })
        let groupMap = Dictionary(uniqueKeysWithValues: madeGroups.map { ($0.id, $0) })
        let sheetMap = Dictionary(uniqueKeysWithValues: madeSheets.map { ($0.id, $0) })
        madeProjects.forEach(context.insert)
        madeEpisodes.forEach(context.insert)
        workspaces.map { $0.make() }.forEach(context.insert)
        madeGroups.forEach(context.insert)
        madeSheets.forEach(context.insert)
        for (record, value) in zip(episodes, madeEpisodes) { value.project = record.projectRecordID.flatMap { projectMap[$0] } }
        for (record, value) in zip(groups, madeGroups) { value.parent = record.parentRecordID.flatMap { groupMap[$0] } }
        for (record, value) in zip(sheets, madeSheets) { value.group = record.groupRecordID.flatMap { groupMap[$0] } }
        for record in attachments {
            let data = try Data(contentsOf: folder.appendingPathComponent(record.id.uuidString + ".bin"))
            let value = record.make(data: data)
            context.insert(value)
            value.sheet = record.sheetRecordID.flatMap { sheetMap[$0] }
        }
        try context.save()
    }
}

nonisolated enum WorkspaceBackupError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
}

/// An allowlist keeps credentials, account tokens and folder grants out of cloud backups.
nonisolated enum WorkspaceBackupPreferences {
    static let keys = [
        "StoryMentor.tombstonedProjectIDs", "StoryMentor.didMigrateLegacyWhitePageColor",
        "storymentor.library.markup", "storymentor.library.customMarkups",
        "storymentor.library.theme", "storymentor.library.customThemes"
    ]

    static func capture(_ defaults: UserDefaults = .standard) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for key in keys {
            if let value = defaults.object(forKey: key) {
                result[key] = try PropertyListSerialization.data(fromPropertyList: ["value": value], format: .binary, options: 0)
            }
        }
        return result
    }

    static func apply(_ values: [String: Data], to defaults: UserDefaults = .standard) throws {
        var decoded: [String: Any] = [:]
        for (key, data) in values {
            guard keys.contains(key),
                  let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let value = object["value"] else { throw WorkspaceBackupError.invalid("备份设置无法读取。") }
            decoded[key] = value
        }
        for key in keys {
            if let value = decoded[key] { defaults.set(value, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
    }
}
