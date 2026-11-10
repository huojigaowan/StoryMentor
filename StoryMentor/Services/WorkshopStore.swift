import Foundation
import Observation

nonisolated enum WorkshopStore {
    static let path = "workshop/workspace.json"
    static func existing(_ store: LockedBundleStore) throws -> StoryWorkshop? {
        guard FileManager.default.fileExists(atPath: try store.url(path).path) else { return nil }
        var document = try JSONDecoder().decode(StoryWorkshop.self, from: Data(contentsOf: store.url(path)))
        document.legacyFingerprint = try LockedBundleStore.hash(store.injection().text)
        try validate(document)
        let upgraded = WorkshopMigration.upgrade(document)
        try validate(upgraded)
        return upgraded
    }
    static func validate(_ document: StoryWorkshop) throws {
        guard (1...2).contains(document.schemaVersion), document.revision >= 0,
              (1...120).contains(document.spec.episodeCount),
              (30...600).contains(document.spec.targetDurationSeconds),
              (100...8000).contains(document.spec.targetBodyCharacters),
              Set(document.cards.map(\.id)).count == document.cards.count else {
            throw WorkbenchError.message("资料文件结构无效，请保留文件并从备份恢复。")
        }
        try WorkshopPolicy.validateLinks(document)
        if let changes = document.revisionChanges {
            guard Set(changes.map(\.id)).count == changes.count,
                  changes.allSatisfy({ $0.before.cardID == $0.after.cardID && $0.after.area != .manuscript }) else {
                throw WorkbenchError.message("卡片变更记录无效，请保留项目文件。")
            }
        }
        if let refinement = document.refinement {
            guard !refinement.cardIDs.isEmpty, Set(refinement.cardIDs).count == refinement.cardIDs.count,
                  !refinement.sourceHash.isEmpty,
                  refinement.cardIDs.allSatisfy({ id in document.cards.contains { $0.id == id && $0.area != .manuscript } }) else {
                throw WorkbenchError.message("导入稿审核清单损坏，请保留文件并从备份恢复。")
            }
        }
        for card in document.cards {
            guard (1...120).contains(card.episodeOrdinal),
                  Set(card.versions.map(\.id)).count == card.versions.count,
                  card.versions.map(\.number) == Array(1..<(card.versions.count + 1)),
                  card.activeLockID == nil || card.lock != nil,
                  card.lock == nil || (card.lock?.text == card.draft && card.lock?.title == card.title && card.lock?.episodeOrdinal == card.episodeOrdinal) else {
                throw WorkbenchError.message("元素锁定版本损坏，已停止读取。")
            }
            for version in card.versions {
                guard version.contentHash == LockedBundleStore.hash(version.title + "|\(version.episodeOrdinal)|" + version.text + version.dependencyHash) else {
                    throw WorkbenchError.message("历史锁定原文被外部改动，已停止读取。")
                }
            }
        }
    }
    static func save(_ document: StoryWorkshop, store: LockedBundleStore, expectedRevision: Int?) throws {
        try validate(document)
        let existing = try existing(store)
        guard existing?.revision == expectedRevision else {
            throw WorkbenchError.message("另一处修改了资料，请重新载入后继续。")
        }
        try WorkshopGlobalPolicy.validateTransition(from: existing, to: document)
        if let raw = try? store.read(path),
           let old = try? JSONDecoder().decode(StoryWorkshop.self, from: Data(raw.utf8)), old.schemaVersion == 1 {
            let backup = "workshop/workspace-v1-backup.json"
            if !FileManager.default.fileExists(atPath: try store.url(backup).path) { try store.write(raw, to: backup) }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(document), as: UTF8.self), to: path)
    }
}

@Observable @MainActor
final class WorkshopSession {
    private(set) var document: StoryWorkshop
    let store: LockedBundleStore
    var error = ""

    init(projectID: UUID, store: LockedBundleStore) throws {
        self.store = store
        if let saved = try WorkshopStore.existing(store) {
            guard saved.projectID == projectID else { throw WorkbenchError.message("资料不属于当前项目。") }
            document = saved
        } else {
            document = StoryWorkshop(projectID: projectID, spec: try SeriesPlanPolicy.spec(store))
            document.legacyFingerprint = try LockedBundleStore.hash(store.injection().text)
        }
    }
    func card(_ id: UUID?) -> WorkshopCard? { document.cards.first { $0.id == id } }

    func reload() throws {
        if let saved = try WorkshopStore.existing(store) {
            guard saved.projectID == document.projectID else { throw WorkbenchError.message("资料不属于当前项目。") }
            document = saved
        }
        error = ""
    }
    func change(recordRevisionChanges: Bool = true, _ update: (inout StoryWorkshop) throws -> Void) throws {
        let legacyHash = try LockedBundleStore.hash(store.injection().text)
        guard legacyHash == document.legacyFingerprint else {
            document.legacyFingerprint = legacyHash
            throw WorkbenchError.message("历史锁定设定已变化，请复核受影响的资料。")
        }
        var next = document
        try update(&next)
        if recordRevisionChanges { WorkshopRevisionPolicy.recordChanges(before: document, after: &next) }
        next.revision += 1
        let hasFile = FileManager.default.fileExists(atPath: try store.url(WorkshopStore.path).path)
        try WorkshopStore.save(next, store: store, expectedRevision: hasFile ? document.revision : nil)
        document = next
    }
    @discardableResult
    func add(_ area: WorkshopArea, ordinal: Int = 1, sourceText: String = "") throws -> UUID {
        if area.usesEpisode {
            guard (1...document.spec.episodeCount).contains(ordinal) else { throw WorkbenchError.message("集号超出项目规格。") }
        }
        if area == .manuscript {
            guard !document.cards(in: area).contains(where: { $0.episodeOrdinal == ordinal }) else { throw WorkbenchError.message("这一集已有元素，请选择已有项继续。") }
        }
        let number = document.cards(in: area).count + 1
        let title = area == .manuscript ? "第\(ordinal)集" : (area.usesEpisode ? "第\(ordinal)集 · \(area.itemName) \(number)" : "\(area.itemName) \(number)")
        var card = WorkshopCard(area: area, title: title, episodeOrdinal: ordinal)
        if area == .manuscript { card.sourceTextHash = LockedBundleStore.hash(sourceText) }
        try change { $0.cards.append(card) }
        return card.id
    }
    func edit(_ id: UUID, title: String? = nil, text: String? = nil, ordinal: Int? = nil, sourceText: String? = nil) throws {
        try change { document in
            guard let index = document.cards.firstIndex(where: { $0.id == id }), document.cards[index].activeLockID == nil else {
                throw WorkbenchError.message("这个元素已锁定，请先手动解锁。")
            }
            if let ordinal {
                guard (1...document.spec.episodeCount).contains(ordinal) else { throw WorkbenchError.message("集号超出项目规格。") }
                if document.cards[index].area == .manuscript {
                    guard !document.cards(in: document.cards[index].area).contains(where: { $0.id != id && $0.episodeOrdinal == ordinal }) else {
                        throw WorkbenchError.message("这一集已有元素，不能使用重复集号。")
                    }
                }
                document.cards[index].episodeOrdinal = ordinal
                if let sourceText { document.cards[index].sourceTextHash = LockedBundleStore.hash(sourceText) }
            }
            if let title { document.cards[index].title = title }
            if let text { document.cards[index].draft = text }
            document.cards[index].updatedAt = .now
        }
    }
    /// 资料 has no locks any more: an entry is simply its current version.
    /// Cards locked before become ordinary entries holding the text they were
    /// locked with, and their lock versions stay as history. The file as it
    /// was is copied aside once. Episode manuscripts are not 资料 and keep
    /// their own rules. Returns whether anything changed.
    @discardableResult func retireMaterialLocks() throws -> Bool {
        guard document.cards.contains(where: { $0.area != .manuscript && $0.activeLockID != nil }) else { return false }
        let backup = "workshop/workspace-before-retiring-locks.json"
        if !FileManager.default.fileExists(atPath: try store.url(backup).path), let saved = try? store.read(WorkshopStore.path) {
            try store.write(saved, to: backup)
        }
        func retire(_ document: inout StoryWorkshop) {
            for index in document.cards.indices where document.cards[index].area != .manuscript {
                let card = document.cards[index]
                guard card.activeLockID != nil else { continue }
                document.cards[index].draft = card.lock?.text ?? card.draft
                document.cards[index].activeLockID = nil
                document.cards[index].migratedDependencyHash = nil
                document.cards[index].proposal = nil
                document.cards[index].proposalFingerprint = nil
            }
        }
        do {
            try change(recordRevisionChanges: false, retire)
        } catch let error as WorkbenchError where error.errorDescription?.contains("历史锁定设定已变化") == true {
            // change() adopts the new fingerprint before refusing, so a second try goes through.
            try change(recordRevisionChanges: false, retire)
        }
        return true
    }
    func archive(_ id: UUID, archived: Bool) throws {
        try change { document in
            guard let index = document.cards.firstIndex(where: { $0.id == id }), document.cards[index].activeLockID == nil else {
                throw WorkbenchError.message("请先手动解锁，再归档这个元素。")
            }
            try WorkshopGlobalPolicy.requireMutable(document.cards[index])
            let card = document.cards[index]
            if !archived {
                guard !card.area.usesEpisode || card.episodeOrdinal <= document.spec.episodeCount else { throw WorkbenchError.message("请先恢复足够的计划集数。") }
                if card.area == .manuscript {
                    guard !document.cards(in: card.area).contains(where: { $0.id != id && $0.episodeOrdinal == card.episodeOrdinal }) else {
                        throw WorkbenchError.message("已有同一项，请先归档现有项。")
                    }
                }
            }
            document.cards[index].archived = archived
        }
    }
}

/// One session per project, so the 资料 page and the board read the same cards.
@MainActor
enum WorkshopSessionRegistry {
    private static var sessions: [UUID: WorkshopSession] = [:]
    static func session(projectID: UUID, store: LockedBundleStore) throws -> WorkshopSession {
        if let session = sessions[projectID] { try session.reload(); return session }
        let session = try WorkshopSession(projectID: projectID, store: store)
        sessions[projectID] = session
        return session
    }
    static func remove(_ projectID: UUID) {
        sessions.removeValue(forKey: projectID)
    }
}
