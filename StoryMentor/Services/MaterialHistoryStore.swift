import Foundation

/// One saved version of a 资料 entry. 资料 has no locks or drafts: an entry
/// is what the author has now, and its versions are what it was before.
nonisolated struct MaterialVersion: Codable, Equatable, Identifiable, Sendable {
    nonisolated enum Source: String, Codable, Sendable {
        /// Typed by the author.
        case author
        /// An AI trial the author kept.
        case ai
        /// News from 正文整理 worked into the entry.
        case digest
        /// An earlier version brought back.
        case restore
        /// A version an earlier release had locked.
        case earlier
        /// Read in from a script the author imported to rework.
        case imported
    }

    let id: UUID
    let number: Int
    let createdAt: Date
    let source: Source
    let title: String
    let text: String
    /// What happened, in the author's words: the trial's request, the episodes worked in.
    let note: String

    var sourceTitle: String {
        switch source {
        case .author: "你写的"
        case .ai: "AI 试稿"
        case .digest: "正文整理"
        case .restore: "恢复"
        case .earlier: "旧版锁定"
        case .imported: "导入"
        }
    }
}

nonisolated struct MaterialHistory: Codable, Equatable, Sendable {
    var schemaVersion = 1
    let entryID: UUID
    var versions: [MaterialVersion] = []

    var latest: MaterialVersion? { versions.last }
}

/// Versions live in the project folder, one file per entry, apart from the
/// 资料 file itself, so what the board and 试一笔 read stays small.
@MainActor
enum MaterialHistoryStore {
    static let directory = "material-versions"

    static func path(_ entryID: UUID) -> String { "\(directory)/\(entryID.uuidString).json" }

    /// The entry's history. The first time, it starts from the versions an
    /// earlier release locked, oldest first, and then the text the entry has
    /// now. A file that exists but cannot be read stops here rather than
    /// being written over.
    static func load(entryID: UUID, title: String, text: String, earlier: [WorkshopLockVersion] = [],
                     store: LockedBundleStore) throws -> MaterialHistory {
        let url = try store.url(path(entryID))
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                let history = try JSONDecoder().decode(MaterialHistory.self, from: Data(contentsOf: url))
                guard history.entryID == entryID, history.schemaVersion == 1 else { throw CocoaError(.fileReadCorruptFile) }
                return history
            } catch {
                throw WorkbenchError.message("这条资料的版本记录无法读取，没有改动它；资料内容本身不受影响。")
            }
        }
        var history = seeded(entryID: entryID, earlier: earlier)
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            append(to: &history, title: title, text: text, source: .author, note: "开始记录版本时的内容")
        }
        return history
    }

    /// Adds a version unless the entry is the same as its latest one.
    @discardableResult
    static func record(entryID: UUID, title: String, text: String, source: MaterialVersion.Source, note: String,
                       earlier: [WorkshopLockVersion] = [], store: LockedBundleStore) throws -> MaterialVersion? {
        let isNew = !FileManager.default.fileExists(atPath: try store.url(path(entryID)).path)
        // A first record starts from the old locks and then is itself the
        // first version, with the source it really has.
        var history = isNew ? seeded(entryID: entryID, earlier: earlier)
            : try load(entryID: entryID, title: title, text: text, earlier: earlier, store: store)
        let firstNote = isNew && source == .author && note.isEmpty ? "开始记录版本时的内容" : note
        let added = append(to: &history, title: title, text: text, source: source, note: firstNote)
        if added != nil || isNew { try save(history, store: store) }
        return added
    }

    /// Takes back the latest version while it is still the one given: 撤回
    /// right after 留下. Returns the version the entry goes back to.
    static func removeLatest(entryID: UUID, ifID id: UUID, store: LockedBundleStore) throws -> MaterialVersion? {
        let url = try store.url(path(entryID))
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var history = try load(entryID: entryID, title: "", text: "", store: store)
        guard history.latest?.id == id else { return nil }
        history.versions.removeLast()
        try save(history, store: store)
        return history.latest
    }

    private static func seeded(entryID: UUID, earlier: [WorkshopLockVersion]) -> MaterialHistory {
        var history = MaterialHistory(entryID: entryID)
        for lock in earlier.sorted(by: { $0.number < $1.number }) {
            append(to: &history, title: lock.title, text: lock.text, source: .earlier,
                   note: "第 \(lock.number) 次锁定的版本", at: lock.createdAt)
        }
        return history
    }

    @discardableResult
    private static func append(to history: inout MaterialHistory, title: String, text: String,
                               source: MaterialVersion.Source, note: String, at date: Date = .now) -> MaterialVersion? {
        if let latest = history.latest, latest.title == title, latest.text == text { return nil }
        let version = MaterialVersion(id: UUID(), number: (history.latest?.number ?? 0) + 1, createdAt: date,
                                      source: source, title: title, text: text, note: note)
        history.versions.append(version)
        return version
    }

    private static func save(_ history: MaterialHistory, store: LockedBundleStore) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: try encoder.encode(history), as: UTF8.self), to: path(history.entryID))
    }
}
