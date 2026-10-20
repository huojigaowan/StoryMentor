import Foundation

/// A verbatim excerpt the author locked. Adoption must still contain that excerpt.
/// The hash is checked when the file is read, so a hand-edited lock fails closed.
nonisolated struct TextSpanLock: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var excerpt: String
    var contentHash: String
    var createdAt: Date
}

nonisolated enum TextSpanLockStore {
    static let path = "locks/span-locks.json"

    static func load(_ store: LockedBundleStore) throws -> [TextSpanLock] {
        let url = try store.url(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let locks = try JSONDecoder().decode([TextSpanLock].self, from: Data(contentsOf: url))
        for lock in locks {
            guard !lock.excerpt.isEmpty, LockedBundleStore.hash(lock.excerpt) == lock.contentHash else {
                throw WorkbenchError.message("文本锁已被改动，请复核后再采用。")
            }
        }
        return locks
    }

    static func save(_ locks: [TextSpanLock], store: LockedBundleStore) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(locks), as: UTF8.self), to: path)
    }

    @discardableResult
    static func lock(excerpt: String, store: LockedBundleStore) throws -> TextSpanLock {
        let text = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw WorkbenchError.message("没有可锁定的文字。") }
        var locks = try load(store)
        if let existing = locks.first(where: { $0.excerpt == text }) { return existing }
        let lock = TextSpanLock(id: UUID(), excerpt: text, contentHash: LockedBundleStore.hash(text), createdAt: .now)
        locks.append(lock)
        try save(locks, store: store)
        return lock
    }

    static func unlock(id: UUID, store: LockedBundleStore) throws {
        var locks = try load(store)
        locks.removeAll { $0.id == id }
        try save(locks, store: store)
    }

    /// Locks whose exact excerpt is absent from the candidate. Presence is the local rule; the prompt is only a reminder.
    static func violations(in candidate: String, store: LockedBundleStore) throws -> [TextSpanLock] {
        try load(store).filter { !candidate.contains($0.excerpt) }
    }
}
