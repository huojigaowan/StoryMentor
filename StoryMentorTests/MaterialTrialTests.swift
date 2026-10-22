import Foundation
import Testing
@testable import StoryMentor

/// 资料 without locks: versions, 资料试写, and what a trial changed.
@MainActor
@Suite(.serialized)
struct MaterialTrialTests {
    @Test func locksFromEarlierVersionsAreRetiredOnceWithABackup() throws {
        let fixture = MaterialFixture()
        defer { fixture.cleanup() }
        let workshop = try WorkshopSession(projectID: fixture.projectID, store: fixture.store)
        let rule = try workshop.add(.rule)
        try workshop.edit(rule, title: "渡口规则", text: "渡口每晚只开一班船。")
        try workshop.lock(rule)
        let person = try workshop.add(.characters)
        try workshop.edit(person, title: "沈清晏", text: "法医。")
        try workshop.lock(person)
        #expect(WorkshopGlobalPolicy.isFinalized(try #require(workshop.card(rule))))

        #expect(try workshop.retireMaterialLocks())
        for id in [rule, person] {
            let card = try #require(workshop.card(id))
            #expect(card.activeLockID == nil)
            #expect(card.versions.count == 1)
        }
        #expect(workshop.card(rule)?.draft == "渡口每晚只开一班船。")
        // Everything is editable again, including what was a 全局定案.
        try workshop.edit(rule, text: "渡口每晚开两班船。")
        let backup = try fixture.store.read("workshop/workspace-before-retiring-locks.json")
        #expect(backup.contains("activeLockID"))
        #expect(!(try workshop.retireMaterialLocks()))
    }

    @Test func historyStartsFromEarlierLocksAndOnlyRecordsChanges() throws {
        let fixture = MaterialFixture()
        defer { fixture.cleanup() }
        let entry = UUID()
        let lock = WorkshopLockVersion(id: UUID(), number: 1, title: "沈清晏", text: "法医。", episodeOrdinal: 1,
                                       dependencyHash: "", contentHash: "", createdAt: .distantPast)
        let seeded = try MaterialHistoryStore.load(entryID: entry, title: "沈清晏", text: "法医。不知道父亲还活着。",
                                                   earlier: [lock], store: fixture.store)
        #expect(seeded.versions.map(\.source) == [.earlier, .author])
        #expect(seeded.versions.map(\.number) == [1, 2])

        // The first record writes the old locks and then itself.
        let first = try MaterialHistoryStore.record(entryID: entry, title: "沈清晏", text: "法医。不知道父亲还活着。",
                                                    source: .author, note: "", earlier: [lock], store: fixture.store)
        #expect(first?.number == 2)
        #expect(first?.note == "开始记录版本时的内容")
        // Nothing new adds nothing.
        #expect(try MaterialHistoryStore.record(entryID: entry, title: "沈清晏", text: "法医。不知道父亲还活着。",
                                                source: .author, note: "", store: fixture.store) == nil)
        let kept = try #require(try MaterialHistoryStore.record(entryID: entry, title: "沈清晏",
            text: "法医。开始怀疑父亲没死。", source: .ai, note: "补全空白", store: fixture.store))
        #expect(kept.number == 3)
        #expect(kept.sourceTitle == "AI 试稿")
        // 撤回 takes back only the version just kept.
        #expect(try MaterialHistoryStore.removeLatest(entryID: entry, ifID: UUID(), store: fixture.store) == nil)
        let back = try MaterialHistoryStore.removeLatest(entryID: entry, ifID: kept.id, store: fixture.store)
        #expect(back?.text == "法医。不知道父亲还活着。")

        try fixture.store.write("{", to: MaterialHistoryStore.path(entry))
        #expect(throws: WorkbenchError.self) {
            try MaterialHistoryStore.record(entryID: entry, title: "沈清晏", text: "新内容", source: .author,
                                            note: "", store: fixture.store)
        }
        #expect(try fixture.store.read(MaterialHistoryStore.path(entry)) == "{")
    }

    @Test func aRequestCarriesTheEntryItsCraftAndTheRestOfTheStoryButNoAssumedForm() throws {
        let entryID = UUID()
        let premise = CreativeStoryMaterial(id: UUID(), group: .direction, kind: "故事前提", title: "前提",
            status: .current, text: "类型与基调：角色扮演游戏，魔力即将枯竭的浮空群岛。")
        let itself = CreativeStoryMaterial(id: entryID, group: .world, kind: "时代与社会环境", title: "群岛",
            status: .current, text: "旧内容")
        let request = MaterialWritingRequest(entryID: entryID, area: .world, title: "群岛",
            text: "时代与地域背景：浮空群岛。\n社会阶层与权力关系：\n", scope: .init(kind: .fill), instruction: "",
            notes: [], conversation: [], currentProposal: nil, materials: [premise, itself])
        let prepared = try MaterialWritingService.prepare(request)
        let input = try #require(JSONSerialization.jsonObject(with: Data(prepared.input.utf8)) as? [String: Any])
        let entry = try #require(input["entry"] as? [String: Any])
        #expect(entry["text"] as? String == request.text)
        #expect((entry["focus"] as? [String]) == WorkshopArea.world.craftFocus)
        #expect((entry["fields"] as? [String])?.first == "时代与地域背景")
        let sent = try #require(input["storyMaterials"] as? [[String: Any]])
        #expect(sent.count == 1)
        #expect(sent.first?["text"] as? String == premise.text)
        #expect((input["scope"] as? [String: Any])?["kind"] as? String == "fill")

        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let prompt = try PromptAssembler.prepare(task: .materialWriting, input: prepared.input, store: store)
        // The form comes from the 资料; nothing presets a short drama, a length or a board.
        #expect(prompt.preview.contains("角色扮演游戏"))
        #expect(!prompt.preview.contains("短剧创作助手"))
        #expect(!prompt.preview.contains("90秒"))
        #expect((input["boardCards"] as? [Any])?.isEmpty == true)
        #expect(!WorkshopArea.allCases.flatMap(\.craftFocus).joined().contains("90秒"))
    }

    @Test func everyBoardCardReachesTheTrialAndTheFormItStatesBinds() throws {
        var plan = ScreenplayStoryPlan()
        let genre = ScreenplayBeat(title: "类型", body: "古代传奇人生，大男主，权谋", x: 280, y: 300)
        let length = ScreenplayBeat(title: "字数", body: "每集 375–500 字；一共 40 集", x: 280, y: 440)
        let idea = ScreenplayBeat(title: "刑部停尸房", body: "男主是刑部大牢的扛尸奴。", x: 200, y: 640)
        let placed = ScreenplayBeat(title: "亲手缝合的替死鬼", body: "尸体是男主的至亲。", x: 200, y: 1040)
        let theme = ScreenplayBeat(title: "主题", body: "", x: 900, y: 270, templateAreaRaw: WorkshopArea.theme.rawValue)
        plan.beats = [placed, idea, ScreenplayBeat(title: " ", body: ""), length, genre, theme]
        plan.place(placed.id, episode: 1, lane: ScreenplayOutlineLane.standard[0].id, start: 1)
        plan.connections = [.init(sourceID: idea.id, targetID: placed.id)]

        let board = StoryMaterialCatalog.board(plan: plan, workshop: nil)
        #expect(board.cards.map(\.title) == ["类型", "字数", "刑部停尸房", "亲手缝合的替死鬼"])
        #expect(board.cards[2].outline == nil)
        #expect(board.cards[3].outline?.hasPrefix("第1集 · ") == true)
        #expect(board.connections == ["刑部停尸房 → 亲手缝合的替死鬼"])

        let request = MaterialWritingRequest(entryID: theme.id, area: .theme, title: "主题", text: "",
            scope: .init(kind: .draft), instruction: "", notes: [], conversation: [], currentProposal: nil,
            materials: [], board: board)
        let prepared = try MaterialWritingService.prepare(request)
        let input = try #require(JSONSerialization.jsonObject(with: Data(prepared.input.utf8)) as? [String: Any])
        let cards = try #require(input["boardCards"] as? [[String: Any]])
        #expect(cards.first?["text"] as? String == "古代传奇人生，大男主，权谋")
        #expect(cards.count == 4)
        #expect((input["boardConnections"] as? [String])?.count == 1)
        #expect(prepared.omittedBoard.isEmpty)
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let prompt = try PromptAssembler.prepare(task: .materialWriting, input: prepared.input, store: store)
        #expect(prompt.preview.contains("卡片写明的类型、题材、时代、基调、集数与篇幅必须遵守"))

        // Titles always go; a card whose text no longer fits is named in the reply.
        let long = MaterialBoardCard(title: "长卡片", text: String(repeating: "字", count: MaterialWritingService.boardUTF16),
                                     outline: nil)
        var crowded = request
        crowded.board = MaterialBoard(cards: board.cards + [long])
        let trimmed = try MaterialWritingService.prepare(crowded)
        #expect(trimmed.omittedBoard == ["长卡片"])
        let reply = try MaterialWritingService.decode(#"{"reply":"写了第一版。","proposal":"主题：x"}"#,
                                                      omitted: [], omittedBoard: trimmed.omittedBoard)
        #expect(reply.reply.contains("节拍板上有 1 张卡片因篇幅这次只给了标题：「长卡片」"))
    }

    @Test func cardsDeletedDuringARoundAreNamedSoEarlierRepliesDoNotBringThemBack() throws {
        let genre = MaterialBoardCard(title: "类型", text: "古代传奇人生，大男主，权谋", outline: nil)
        let idea = MaterialBoardCard(title: "亲手缝合的替死鬼", text: "尸体是男主的至亲。", outline: nil)
        let rewritten = MaterialBoardCard(title: "字数", text: "每集 375–500 字", outline: nil)
        let sent = MaterialBoard.union([genre, idea], [genre, rewritten])
        #expect(sent.count == 3)
        // Moving a card on the outline is not a change of what it says.
        let moved = MaterialBoardCard(title: "类型", text: genre.text, outline: "第1集 · 大纲 1 · 1–1.5")
        let now = [moved, MaterialBoardCard(title: "字数", text: "每集 300 字", outline: nil)]
        #expect(MaterialBoard.dropped(from: sent, now: now) == [idea, rewritten])

        let request = MaterialWritingRequest(entryID: UUID(), area: .theme, title: "主题", text: "",
            scope: .init(kind: .draft), instruction: "", notes: [],
            conversation: [ChatMessage(role: "assistant", content: "用至亲遗骸做局。")], currentProposal: nil,
            materials: [], board: MaterialBoard(cards: now), droppedBoard: [idea])
        let prepared = try MaterialWritingService.prepare(request)
        let input = try #require(JSONSerialization.jsonObject(with: Data(prepared.input.utf8)) as? [String: Any])
        let dropped = try #require(input["droppedBoardCards"] as? [[String: Any]])
        #expect(dropped.map { $0["title"] as? String } == ["亲手缝合的替死鬼"])
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let prompt = try PromptAssembler.prepare(task: .materialWriting, input: prepared.input, store: store)
        #expect(prompt.preview.contains("一律不再沿用"))

        // Older records have no list and decode as before.
        let old = #"{"schemaVersion":1,"entryID":"\#(UUID().uuidString)","baseTitle":"主题","baseText":"","scope":{"kind":"draft"},"notes":[],"messages":[],"revisions":[],"lastReply":""}"#
        #expect(try JSONDecoder().decode(MaterialTrialRecord.self, from: Data(old.utf8)).boardSent == nil)
    }

    @Test func aSelectionRoundNeedsASelectionAndSendsOnlyItsSurroundings() throws {
        let text = String(repeating: "前文。", count: 100) + "要改的这一段。" + String(repeating: "后文。", count: 100)
        let range = (text as NSString).range(of: "要改的这一段。")
        func request(_ scope: MaterialTrialScope) -> MaterialWritingRequest {
            MaterialWritingRequest(entryID: UUID(), area: .characters, title: "人物", text: text, scope: scope,
                instruction: "更冷一点", notes: [], conversation: [], currentProposal: nil, materials: [])
        }
        #expect(throws: WorkbenchError.self) { try MaterialWritingService.prepare(request(.init(kind: .selection))) }
        let prepared = try MaterialWritingService.prepare(request(.init(kind: .selection, range: .init(range))))
        let input = try #require(JSONSerialization.jsonObject(with: Data(prepared.input.utf8)) as? [String: Any])
        let selection = try #require((input["scope"] as? [String: Any])?["selection"] as? [String: Any])
        #expect(selection["text"] as? String == "要改的这一段。")
        #expect((selection["before"] as? String)?.utf16.count == MaterialWritingService.selectionContextUTF16)
        #expect((selection["after"] as? String)?.hasPrefix("后文。") == true)
    }

    @Test func aReplyNeedsWordsAndATalkOnlyReplyHasNoTrial() throws {
        let talk = try MaterialWritingService.decode(#"{"reply":"想先确认：魔力能不能再生？","proposal":null}"#, omitted: [])
        #expect(talk.proposal == nil)
        let trial = try MaterialWritingService.decode(#"{"reply":"补了两栏。","proposal":"新的全文"}"#, omitted: ["世界总设定"])
        #expect(trial.proposal == "新的全文")
        #expect(trial.reply.contains("「世界总设定」"))
        #expect(throws: WorkbenchError.self) { try MaterialWritingService.decode(#"{"reply":"  ","proposal":"x"}"#, omitted: []) }
        #expect(throws: WorkbenchError.self) { try MaterialWritingService.decode("不是 JSON", omitted: []) }
        #expect(try MaterialWritingService.decode(#"{"reply":"好","proposal":"  "}"#, omitted: []).proposal == nil)
    }

    @Test func theDiffMarksAdditionsInUTF16AndListsWhatWasDropped() {
        let base = "姓名：林乔👩‍⚕️\n欲望：找回妹妹\n弱点：怕水"
        let candidate = "姓名：林乔👩‍⚕️\n欲望：找回妹妹，哪怕交出记忆\n弱点："
        let diff = MaterialTextDiff.between(base, candidate)
        let added = diff.inserted.map { (candidate as NSString).substring(with: $0) }
        #expect(added == ["，哪怕交出记忆"])
        #expect(diff.insertedCount == 7)
        #expect(diff.removed == ["怕水"])
        #expect(diff.removedCount == 2)
        #expect(MaterialTextDiff.between(base, base).isEmpty)
        // Long entries are compared line by line.
        let long = String(repeating: "很长的一行设定。\n", count: 600)
        let longDiff = MaterialTextDiff.between(long, long + "新增的一行。\n")
        #expect(longDiff.inserted.count == 1)
        #expect(longDiff.removedCount == 0)
    }

}

private struct MaterialFixture {
    let projectID = UUID()
    let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))

    func settings() -> AISettingsStore {
        AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: URL(string: "https://example.invalid")!, model: "test", thinkingEnabled: false))
    }

    func cleanup() { try? FileManager.default.removeItem(at: store.root) }
}
