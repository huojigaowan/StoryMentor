import Foundation

/// Restoring chooses a new local data generation on the next launch.
/// The running app's root is immutable, so open editors never start writing into the restored copy.
nonisolated enum ApplicationDataLocation {
    static let selectionKey = "storymentor.data.generation"
    static let appliedPreferencesKey = "storymentor.data.appliedPreferences"
    static let sessionGeneration = UserDefaults.standard.string(forKey: selectionKey) ?? "original"
    static var support: URL { .applicationSupportDirectory }
    static func root(for generation: String, supportRoot: URL = support) -> URL {
        generation == "original" ? supportRoot : supportRoot.appendingPathComponent(ProductIdentity.applicationSupportFolder + "/RestoredData/" + generation)
    }
    static var currentRoot: URL { root(for: sessionGeneration) }

    static func validate(_ generation: String, supportRoot: URL = support) throws {
        guard generation == "original" || UUID(uuidString: generation) != nil else {
            throw WorkspaceBackupError.invalid("数据副本标识无效，已停止打开。")
        }
        if generation != "original" {
            guard ["restore-ready", "default.store", "library.store"].allSatisfy({
                FileManager.default.fileExists(atPath: root(for: generation, supportRoot: supportRoot).appendingPathComponent($0).path)
            }) else {
                throw WorkspaceBackupError.invalid("恢复副本尚未校验完成或已经移走，请重新选择备份恢复。")
            }
        }
    }

    static func prepareForLaunch(generation: String = sessionGeneration, defaults: UserDefaults = .standard,
                                 supportRoot: URL = support) throws {
        try validate(generation, supportRoot: supportRoot)
        guard defaults.string(forKey: appliedPreferencesKey) != generation else { return }
        let file = root(for: generation, supportRoot: supportRoot).appendingPathComponent("backup-preferences.json")
        if FileManager.default.fileExists(atPath: file.path) {
            let values = try JSONDecoder().decode([String: Data].self, from: Data(contentsOf: file))
            try WorkspaceBackupPreferences.apply(values, to: defaults)
        }
        defaults.set(generation, forKey: appliedPreferencesKey)
    }

    static func scheduleSwitch(to generation: String, from current: String = sessionGeneration,
                               defaults: UserDefaults = .standard, supportRoot: URL = support) throws {
        try validate(generation, supportRoot: supportRoot)
        // Retain the current generation's interpretation settings for switching back.
        if (try? validate(current, supportRoot: supportRoot)) != nil {
            let currentRoot = root(for: current, supportRoot: supportRoot)
            try FileManager.default.createDirectory(at: currentRoot, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(WorkspaceBackupPreferences.capture(defaults))
            try data.write(to: currentRoot.appendingPathComponent("backup-preferences.json"), options: .atomic)
        }
        defaults.set(generation, forKey: selectionKey)
    }
}
