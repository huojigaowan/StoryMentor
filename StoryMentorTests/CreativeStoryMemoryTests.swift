import Foundation
import Testing
@testable import StoryMentor

@MainActor
struct CreativeStoryMemoryTests {
    @Test func authorPlansAndQuestionsCanBeAddedEditedRemovedAndReloadedWithoutChangingUnicode() throws {
        let store = fixtureStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let projectID = UUID()
        let documentID = UUID()
        var snapshot = try CreativeStoryMemoryStore.load(projectID: projectID, store: store)
        #expect(snapshot.revision == 0 && snapshot.notes.isEmpty)
        let text = "她想起 cafe\u{0301} 的钥匙 👨‍👩‍👧‍👦\r\n但还没决定开门。"
        let plan = CreativeStoryNote(projectID: projectID, scope: .project(projectID), kind: .planned, text: text)
        let question = CreativeStoryNote(projectID: projectID, scope: .document(documentID), kind: .question, text: "谁先知道？")
        snapshot.notes = [plan, question]
        snapshot = try CreativeStoryMemoryStore.save(snapshot, store: store, expectedRevision: 0)
        #expect(snapshot.revision == 1)
        let read = try CreativeStoryMemoryStore.load(projectID: projectID, store: store)
        #expect(read.notes.map(\.id) == [plan.id, question.id])
        #expect(read.notes[0].text.utf16.elementsEqual(text.utf16))

        let changed = CreativeStoryNote(id: plan.id, projectID: projectID, scope: .document(documentID),
            kind: .question, text: "也许改为她主动开门？", createdAt: plan.createdAt,
            updatedAt: plan.updatedAt.addingTimeInterval(1))
        snapshot.notes = [changed]
        snapshot = try CreativeStoryMemoryStore.save(snapshot, store: store, expectedRevision: snapshot.revision)
        #expect(snapshot.revision == 2)
        let afterEditAndRemoval = try CreativeStoryMemoryStore.load(projectID: projectID, store: store)
        #expect(afterEditAndRemoval.notes == [changed])
        #expect(afterEditAndRemoval.notes[0].kind == .question)
    }

    @Test func staleWindowCannotOverwriteAnotherWindowOrResurrectItsDeletedNote() throws {
        let store = fixtureStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let projectID = UUID()
        let note = CreativeStoryNote(projectID: projectID, scope: .project(projectID), kind: .planned, text: "明天再见")
        let initial = try CreativeStoryMemoryStore.save(.init(projectID: projectID, notes: [note]), store: store, expectedRevision: 0)
        var firstWindow = initial
        firstWindow.notes = []
        let saved = try CreativeStoryMemoryStore.save(firstWindow, store: store, expectedRevision: firstWindow.revision)
        let secondWindow = initial
        #expect(throws: WorkbenchError.self) {
            try CreativeStoryMemoryStore.save(secondWindow, store: store, expectedRevision: secondWindow.revision)
        }
        #expect(try CreativeStoryMemoryStore.load(projectID: projectID, store: store) == saved)
        #expect(throws: WorkbenchError.self) {
            try CreativeStoryMemoryStore.save(.init(projectID: projectID, notes: [note]), store: store, expectedRevision: 0)
        }
        #expect(try CreativeStoryMemoryStore.load(projectID: projectID, store: store).notes.isEmpty)
    }

    @Test func projectIdentityDuplicateIDsAndCorruptFilesAreRejectedWithoutReplacement() throws {
        let store = fixtureStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let projectID = UUID()
        let note = CreativeStoryNote(projectID: projectID, scope: .project(projectID), kind: .planned, text: "保留结尾")
        let saved = try CreativeStoryMemoryStore.save(.init(projectID: projectID, notes: [note]), store: store, expectedRevision: 0)
        let original = try store.read(CreativeStoryMemoryStore.path)
        #expect(throws: WorkbenchError.self) {
            try CreativeStoryMemoryStore.load(projectID: UUID(), store: store)
        }
        #expect(throws: WorkbenchError.self) {
            try CreativeStoryMemoryStore.save(.init(projectID: projectID, revision: saved.revision,
                notes: [note, note]), store: store, expectedRevision: saved.revision)
        }
        let foreign = CreativeStoryNote(projectID: projectID, scope: .project(UUID()), kind: .question, text: "另一个项目")
        #expect(throws: WorkbenchError.self) {
            try CreativeStoryMemoryStore.save(.init(projectID: projectID, revision: saved.revision,
                notes: [foreign]), store: store, expectedRevision: saved.revision)
        }
        #expect(try store.read(CreativeStoryMemoryStore.path) == original)
        var json = try #require(JSONSerialization.jsonObject(with: Data(original.utf8)) as? [String: Any])
        json["contentHash"] = "incorrect hash"
        let corrupt = String(decoding: try JSONSerialization.data(withJSONObject: json), as: UTF8.self)
        try store.write(corrupt, to: CreativeStoryMemoryStore.path)
        #expect(throws: WorkbenchError.self) {
            try CreativeStoryMemoryStore.save(saved, store: store, expectedRevision: saved.revision)
        }
        #expect(try store.read(CreativeStoryMemoryStore.path) == corrupt)
    }

    @Test func onlyTheExactProjectAndDocumentScopeAppliesIncludingOrphanedEpisodes() throws {
        let store = fixtureStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let projectID = UUID()
        let documentID = UUID()
        let removedDocumentID = UUID()
        let global = CreativeStoryNote(projectID: projectID, scope: .project(projectID), kind: .planned, text: "最后重逢")
        let local = CreativeStoryNote(projectID: projectID, scope: .document(documentID), kind: .question, text: "这场谁先说话？")
        let orphan = CreativeStoryNote(projectID: projectID, scope: .document(removedDocumentID), kind: .planned, text: "已删除集的计划")
        _ = try CreativeStoryMemoryStore.save(.init(projectID: projectID, notes: [global, local, orphan]), store: store, expectedRevision: 0)
        #expect(try CreativeStoryMemoryStore.applicable(projectID: projectID, documentID: documentID, store: store).map(\.id) == [global.id, local.id])
        #expect(!global.applies(projectID: UUID(), documentID: documentID))
        #expect(!orphan.applies(projectID: projectID, documentID: documentID))
        #expect(try CreativeStoryMemoryStore.load(projectID: projectID, store: store).notes.count == 3)
    }

    @Test func sceneIndexRetainsPreambleCRLFAndExactUnicodeRanges() throws {
        let text = "作者前记 cafe\u{0301} 👨‍👩‍👧‍👦\r\n\r\n内. 厨房 - 夜\r\n她攥着钥匙。\r\n\r\n外. 门口 - 日\r\n他终于到了。\r\n"
        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "第1集", text: text)
        let entries = try CreativeStoryMemoryIndex.scenes(in: [source])
        #expect(entries.count == 3)
        #expect(entries.first?.heading == "开场前正文")
        let pieces = try entries.map { try CreativeStoryMemoryIndex.text(for: $0, source: source) }
        #expect(pieces.joined().utf16.elementsEqual(text.utf16))
        for entry in entries {
            let evidence = try CreativeStoryMemoryIndex.evidence(for: entry, source: source)
            #expect(evidence.range == entry.range)
            #expect(evidence.quote.utf16.count == entry.range.length)
            #expect(evidence.sourceHash == source.contentHash)
        }
    }

    @Test func wholeProjectIndexIncludesLateEpisodesUnheadedTextAndDistinctDocumentIdentities() throws {
        var sources = (1...49).map { number in
            CreativeDocumentSnapshot(documentID: UUID(), title: "第\(number)集", text: "内. 房间 - 日\n相同的开头。\n")
        }
        let late = CreativeDocumentSnapshot(documentID: UUID(), title: "第50集", text: "结尾还没有场景标题，但这段原文不能丢失 🐈")
        sources.append(late)
        sources.append(.init(documentID: UUID(), title: "空集", text: " \r\n"))
        let entries = try CreativeStoryMemoryIndex.scenes(in: sources)
        #expect(entries.count == 50)
        #expect(Set(entries.map(\.id)).count == 50)
        let last = try #require(entries.last)
        #expect(last.documentID == late.documentID && last.heading == "未标场正文")
        #expect(try CreativeStoryMemoryIndex.text(for: last, source: late) == late.text)
        #expect(throws: WorkbenchError.self) {
            try CreativeStoryMemoryIndex.scenes(in: [late, late])
        }
    }

    @Test func staleSourceCannotBeOpenedEvenWhenSwiftConsidersItsUnicodeEqual() throws {
        let documentID = UUID()
        let old = CreativeDocumentSnapshot(documentID: documentID, text: "她去了 café。")
        let current = CreativeDocumentSnapshot(documentID: documentID, text: "她去了 cafe\u{0301}。")
        #expect(old.text == current.text)
        #expect(old.contentHash != current.contentHash)
        let reference = try #require(try CreativeStoryMemoryIndex.scenes(in: [old]).first)
        #expect(throws: WorkbenchError.self) {
            try CreativeStoryMemoryIndex.evidence(for: reference, source: current)
        }
        let differentDocument = CreativeDocumentSnapshot(documentID: UUID(), text: old.text)
        #expect(throws: WorkbenchError.self) {
            try CreativeStoryMemoryIndex.text(for: reference, source: differentDocument)
        }
        let refreshed = try #require(try CreativeStoryMemoryIndex.scenes(in: [current]).first)
        #expect(refreshed.id != reference.id)
        #expect(try CreativeStoryMemoryIndex.text(for: refreshed, source: current).utf16.elementsEqual(current.text.utf16))
    }

    @Test func boundedPreviewKeepsWholeCharactersAndInvalidEvidenceRangesAreRejected() throws {
        #expect(CreativeStoryMemoryIndex.preview("\n 👨‍👩‍👧‍👦\r\n cafe\u{0301}", limit: 2) == "👨‍👩‍👧‍👦 c…")
        #expect(CreativeStoryMemoryIndex.preview("word", limit: 0).isEmpty)
        let source = CreativeDocumentSnapshot(documentID: UUID(), text: "🐈在门口。")
        let invalid = CreativeStorySceneReference(documentID: source.documentID, documentTitle: "原文", heading: "未标场正文",
            range: .init(location: 1, length: 1), sourceHash: source.contentHash, preview: "")
        #expect(throws: WorkbenchError.self) {
            try CreativeStoryMemoryIndex.evidence(for: invalid, source: source)
        }
    }

    private func fixtureStore() -> LockedBundleStore {
        LockedBundleStore(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("CreativeStoryMemoryTests-\(UUID().uuidString)", isDirectory: true))
    }
}
