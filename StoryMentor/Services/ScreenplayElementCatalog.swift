import Foundation

extension Notification.Name {
    static let screenplayElementCatalogDidChange = Notification.Name("StoryMentor.ElementCatalogDidChange")
}

/// One element catalog for every project. Deletions are recorded separately so
/// a later migration or a new document cannot put a removed element back.
@MainActor
enum ScreenplayElementCatalog {
    private static let stylesKey = "storymentor.element-catalog.styles"
    private static let removedKey = "storymentor.element-catalog.removed-ids"
    private static let shortcutsVersionKey = "storymentor.element-catalog.shortcuts-version"
    static var storage: UserDefaults = .standard

    static var hasSavedCatalog: Bool { storage.data(forKey: stylesKey) != nil }

    static var removedIDs: Set<String> {
        Set(storage.stringArray(forKey: removedKey) ?? [])
    }

    static func styles(for format: StoryProjectFormat = .standard) -> [ScreenplayElementStyleDefinition] {
        let removed = removedIDs
        let stored = load()
        let source = stored.isEmpty
            ? ScreenplayElementStyleDefinition.defaultStyles(for: format)
            : stored
        return source.filter { !removed.contains($0.id) }
    }

    /// First open adopts that project's formatting as the shared catalog.
    static func adoptIfNeeded(_ styles: [ScreenplayElementStyleDefinition]) {
        guard !hasSavedCatalog, !styles.isEmpty else { return }
        write(styles.filter { !removedIDs.contains($0.id) })
    }

    static func replace(_ styles: [ScreenplayElementStyleDefinition]) {
        write(styles.filter { !removedIDs.contains($0.id) })
        NotificationCenter.default.post(name: .screenplayElementCatalogDidChange, object: nil)
    }

    static func removeForever(_ id: String) {
        var removed = removedIDs
        guard removed.insert(id).inserted || load().contains(where: { $0.id == id }) else { return }
        storage.set(removed.sorted(), forKey: removedKey)
        if hasSavedCatalog {
            write(load().filter { $0.id != id })
        }
        NotificationCenter.default.post(name: .screenplayElementCatalogDidChange, object: nil)
    }

    private static func write(_ styles: [ScreenplayElementStyleDefinition]) {
        guard let data = try? JSONEncoder().encode(styles) else { return }
        storage.set(data, forKey: stylesKey)
    }

    private static func load() -> [ScreenplayElementStyleDefinition] {
        guard let data = storage.data(forKey: stylesKey),
              let styles = try? JSONDecoder().decode([ScreenplayElementStyleDefinition].self, from: data) else {
            return []
        }
        // Once: 注释 ⌘⌃0 → ⌘⌃4 and 梗概 on ⌘⌃0, as in Final Draft.
        guard storage.integer(forKey: shortcutsVersionKey) < 1 else { return styles }
        let migrated = ScreenplayElementStyleDefinition.migratingToFinalDraftOutlineShortcuts(styles)
        storage.set(1, forKey: shortcutsVersionKey)
        if migrated != styles { write(migrated) }
        return migrated
    }
}
