import Foundation
import Observation

/// The 标记 the author picked and the ones they made (新建标记…), kept per
/// Mac like the themes. Picking or changing one hands it to the parser
/// (`LibraryMarkupRegistry`) and bumps `revision`, so the 文库 counts its
/// sheets again and the open editors restyle.
@MainActor
@Observable
final class LibraryMarkupStore {
    static let shared = LibraryMarkupStore()
    static let activeKey = "storymentor.library.markup"
    static let customKey = "storymentor.library.customMarkups"

    private(set) var custom: [LibraryMarkupSet] = []
    private(set) var activeID = LibraryMarkupSet.markdownXL.id
    /// Goes up whenever what is read as a mark changes.
    private(set) var revision = 0

    private init() {
        reload()
    }

    var all: [LibraryMarkupSet] { LibraryMarkupSet.builtIn + custom }

    var active: LibraryMarkupSet { markup(activeID) }

    func markup(_ id: String) -> LibraryMarkupSet {
        LibraryMarkupSet.builtIn(id) ?? custom.first { $0.id == id } ?? .markdownXL
    }

    /// Reads what is stored; tests and a new launch start here.
    func reload() {
        let defaults = EditorPreferences.defaults
        if let data = defaults.data(forKey: Self.customKey),
           let sets = try? JSONDecoder().decode([LibraryMarkupSet].self, from: data) {
            custom = sets.map { set in
                var mine = set
                mine.isBuiltIn = false
                return mine
            }
        } else {
            custom = []
        }
        let stored = defaults.string(forKey: Self.activeKey) ?? ""
        activeID = all.contains { $0.id == stored } ? stored : LibraryMarkupSet.markdownXL.id
        LibraryMarkupRegistry.activate(active)
        revision += 1
    }

    func activate(_ id: String) {
        guard id != activeID, all.contains(where: { $0.id == id }) else { return }
        activeID = id
        EditorPreferences.defaults.set(id, forKey: Self.activeKey)
        changed()
    }

    /// 新建标记…: a copy of the markup in use, picked at once.
    @discardableResult
    func addCopy(of set: LibraryMarkupSet) -> LibraryMarkupSet {
        let base = "自定义标记"
        var title = base
        var number = 2
        while all.contains(where: { $0.title == title }) {
            title = "\(base) \(number)"
            number += 1
        }
        let copy = set.copy(titled: title)
        custom.append(copy)
        persist()
        activate(copy.id)
        return copy
    }

    func update(_ set: LibraryMarkupSet) {
        guard !set.isBuiltIn, let index = custom.firstIndex(where: { $0.id == set.id }), custom[index] != set else { return }
        custom[index] = set
        persist()
        if set.id == activeID { changed() }
    }

    func delete(_ id: String) {
        custom.removeAll { $0.id == id }
        persist()
        if id == activeID {
            activeID = LibraryMarkupSet.markdownXL.id
            EditorPreferences.defaults.set(activeID, forKey: Self.activeKey)
            changed()
        }
    }

    private func changed() {
        LibraryMarkupRegistry.activate(active)
        revision += 1
    }

    private func persist() {
        let defaults = EditorPreferences.defaults
        if custom.isEmpty {
            defaults.removeObject(forKey: Self.customKey)
        } else if let data = try? JSONEncoder().encode(custom) {
            defaults.set(data, forKey: Self.customKey)
        }
    }
}
