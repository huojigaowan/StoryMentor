import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct WorkshopElementTests {
    private func session() throws -> WorkshopSession {
        try WorkshopSession(projectID: UUID(), store: LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
    }
    private func card(_ area: WorkshopArea, _ text: String, in session: WorkshopSession, locked: Bool = false) throws -> UUID {
        let id = try session.add(area)
        try session.edit(id, text: text)
        if locked { try session.lock(id) }
        return id
    }

    @Test func unfinishedChosenBasisBlocksConfirmationButNotExploration() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let secret = try card(.information, "父亲为何来信，尚未决定。", in: session)
        let event = try card(.events, "女儿拆信。", in: session)
        try session.setLinks(event, links: [.init(sourceID: secret, role: .basis)])
        #expect(throws: WorkbenchError.self) { try session.lock(event) }
        let input = WorkshopAIService.input(card: session.card(event)!, document: session.document, drafting: false)
        #expect(input.contains("未确认的探索"))
        #expect(input.contains("尚未决定"))
        try session.setLinks(event, links: [.init(sourceID: secret, role: .related)])
        try session.lock(event)
        #expect(session.card(event)?.lock != nil)
    }

    @Test func referencesCannotBeCyclicOrEditAConfirmedElement() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let a = try card(.relationships, "姐妹互相隐瞒。", in: session)
        let b = try card(.information, "信的来历。", in: session)
        try session.setLinks(a, links: [.init(sourceID: b, role: .basis)])
        #expect(throws: WorkbenchError.self) { try session.setLinks(b, links: [.init(sourceID: a, role: .basis)]) }
        #expect(throws: WorkbenchError.self) { try session.setLinks(b, links: [.init(sourceID: b, role: .related)]) }
        #expect(throws: WorkbenchError.self) { try session.setLinks(b, links: [.init(sourceID: UUID(), role: .related)]) }
        try session.setLinks(a, links: [.init(sourceID: b, role: .related)])
        try session.setLinks(b, links: [.init(sourceID: a, role: .related)]) // Mutual discussion is allowed.
        try session.lock(a)
        #expect(throws: WorkbenchError.self) { try session.setLinks(a, links: []) }
        let restored = try WorkshopSession(projectID: session.document.projectID, store: session.store)
        #expect(restored.card(a)?.links == session.card(a)?.links)
    }

    @Test func changingALinkedExplorationInvalidatesThePendingAIProposal() async throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        let person = try card(.characters, "姐姐暂定是医生。", in: session)
        let scene = try card(.scenes, "姐妹谈话。", in: session)
        try session.setLinks(scene, links: [.init(sourceID: person, role: .related)])
        let before = WorkshopPolicy.fingerprint(session.card(scene)!, in: session.document)
        try session.edit(person, text: "姐姐改为摄影师。")
        #expect(before != WorkshopPolicy.fingerprint(session.card(scene)!, in: session.document))
    }

    @Test func alternativesAndFactualTimeAreIndependentOfSceneContainers() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        _ = try card(.conflict, "姐妹争夺信。", in: session, locked: true)
        _ = try card(.conflict, "女儿与邮局争夺送达记录。", in: session, locked: true)
        _ = try card(.outline, "第一集方案A", in: session)
        _ = try card(.outline, "第一集方案B", in: session)
        let timeline = try card(.timeline, "信于父亲失踪前一天写成。", in: session, locked: true)
        let location = try card(.location, "照相馆只有一个出口。", in: session, locked: true)
        #expect(session.document.cards(in: .outline).count == 2)
        #expect(session.card(timeline)?.area != .world)
        #expect(session.card(location)?.area != .scenes)
    }

    @Test func versionOneMigratesWithoutRewritingLocksOrConversationsAndBacksUpBeforeSaving() throws {
        let session = try session(); defer { try? FileManager.default.removeItem(at: session.store.root) }
        var old = session.document
        old.schemaVersion = 1
        var conflict = WorkshopCard(area: .conflict, title: "旧主冲突")
        conflict.draft = "父女之间存在误解。"
        conflict.messages = [.init(role: "user", text: "保留这段讨论。")]
        let base = LockedBundleStore.hash(old.legacyFingerprint)
        let version = WorkshopLockVersion(id: UUID(), number: 1, title: conflict.title, text: conflict.draft, episodeOrdinal: 1,
            dependencyHash: base, contentHash: LockedBundleStore.hash(conflict.title + "|1|" + conflict.draft + base), createdAt: .now)
        conflict.versions = [version]; conflict.activeLockID = version.id
        var person = WorkshopCard(area: .characters, title: "旧人物")
        person.draft = "女儿寻找真相。"
        let dep = LockedBundleStore.hash(old.legacyFingerprint + "\(conflict.id)|\(version.id)|\(version.title)|1|\(version.text)")
        let personVersion = WorkshopLockVersion(id: UUID(), number: 1, title: person.title, text: person.draft, episodeOrdinal: 1,
            dependencyHash: dep, contentHash: LockedBundleStore.hash(person.title + "|1|" + person.draft + dep), createdAt: .now)
        person.versions = [personVersion]; person.activeLockID = personVersion.id
        old.cards = [conflict, person]
        // Match actual v1 JSON: these keys did not exist in that schema.
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        var cards = try #require(json["cards"] as? [[String: Any]])
        for i in cards.indices { cards[i].removeValue(forKey: "links"); cards[i].removeValue(forKey: "usesLegacyContext") }
        json["cards"] = cards
        let raw = String(decoding: try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]), as: UTF8.self)
        try session.store.write(raw, to: WorkshopStore.path)
        let migrated = try WorkshopSession(projectID: old.projectID, store: session.store)
        #expect(migrated.document.schemaVersion == 2)
        #expect(migrated.card(conflict.id)?.messages.first?.text == "保留这段讨论。")
        #expect(migrated.card(person.id)?.lock?.id == personVersion.id)
        #expect(migrated.card(person.id)?.lock?.contentHash == personVersion.contentHash)
        #expect(migrated.card(person.id)?.links == [.init(sourceID: conflict.id, role: .basis)])
        #expect(WorkshopPolicy.state(of: migrated.card(person.id)!, in: migrated.document) == .locked)
        _ = try migrated.add(.ending)
        #expect(try session.store.read("workshop/workspace-v1-backup.json") == raw)
        let restored = try WorkshopSession(projectID: old.projectID, store: session.store)
        #expect(throws: WorkbenchError.self) { try restored.unlock(conflict.id) }
        #expect(WorkshopPolicy.state(of: restored.card(conflict.id)!, in: restored.document) == .locked)
    }
}
