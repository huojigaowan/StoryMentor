import Foundation
import Testing
@testable import StoryMentor

/// 资料 reaches every 试一笔. Every entry is its current version and binds the
/// model, except other episodes' 分集 entries, which are reference for those episodes.
@MainActor
@Suite(.serialized)
struct StoryMaterialTests {
    @Test func everyEntryBindsAsItIsNowAndArchivedOnesAreLeftOut() throws {
        let fixture = StoryMaterialFixture()
        defer { fixture.cleanup() }
        let workshop = try WorkshopSession(projectID: fixture.projectID, store: fixture.store)
        let character = try workshop.add(.characters)
        try workshop.edit(character, title: "沈清晏", text: "法医。不知道父亲还活着。")
        // Made while episode 3 was open, but a place is about the whole story.
        let place = try workshop.add(.location, ordinal: 3)
        try workshop.edit(place, title: "旧码头", text: "夜里只有一盏灯。")
        let prop = try workshop.add(.prop)
        try workshop.edit(prop, title: "旧怀表", text: "已经不用的设定。")
        try workshop.archive(prop, archived: true)
        let ownEpisode = try workshop.add(.outline, ordinal: 1)
        try workshop.edit(ownEpisode, title: "第1集梗概", text: "她回到渡口。")
        let otherEpisode = try workshop.add(.outline, ordinal: 2)
        try workshop.edit(otherEpisode, title: "第2集梗概", text: "船夫失踪。")
        var plan = ScreenplayStoryPlan()
        plan.beats = [ScreenplayBeat(title: "未归类的灵感", body: "她在雨里等船。"),
                      ScreenplayBeat(title: "雨夜渡口", body: "只有一班船。", templateAreaRaw: WorkshopArea.location.rawValue)]
        try fixture.writePlan(plan)

        let materials = try StoryMaterialCatalog.current(store: fixture.store, episode: 1)
        let person = try #require(materials.first { $0.title == "沈清晏" })
        #expect(person.status == .current)
        #expect(person.isBinding)
        #expect(person.group == .characters)
        #expect(person.text == "法医。不知道父亲还活着。")
        let dock = try #require(materials.first { $0.title == "旧码头" })
        #expect(dock.status == .current)
        #expect(dock.episode == nil)
        #expect(dock.group == .legacy)
        // A beat-board idea is brainstorming, not 资料. A typed entry without a card is.
        #expect(!materials.contains { $0.title == "未归类的灵感" })
        let typed = try #require(materials.first { $0.title == "雨夜渡口" })
        #expect(typed.status == .current)
        #expect(typed.group == .legacy)
        #expect(typed.kind == WorkshopArea.location.title)
        #expect(!materials.contains { $0.title == "旧怀表" })
        // 分集 entries bind only the episode they belong to.
        let mine = try #require(materials.first { $0.title == "第1集梗概" })
        #expect(mine.status == .current)
        #expect(mine.episode == 1)
        let theirs = try #require(materials.first { $0.title == "第2集梗概" })
        #expect(theirs.status == .reference)
        #expect(!theirs.isBinding)
        #expect(theirs.episode == 2)
        // Without an episode, as on the 资料 page, everything binds.
        #expect(try StoryMaterialCatalog.current(store: fixture.store).allSatisfy(\.isBinding))
    }

    @Test func aCardLockedByAnEarlierVersionGivesTheTextItWasLockedWith() {
        var card = WorkshopCard(area: .rule, title: "规则：渡口")
        card.draft = "后来改过的草稿。"
        let lock = WorkshopLockVersion(id: UUID(), number: 1, title: card.title, text: "渡口每晚只开一班船。",
                                       episodeOrdinal: 1, dependencyHash: "old", contentHash: "x", createdAt: .now)
        card.versions = [lock]
        card.activeLockID = lock.id
        let document = StoryWorkshop(projectID: UUID(), cards: [card], spec: SeriesPlanSpec(episodeCount: 10, ending: ""))
        let materials = StoryMaterialCatalog.materials(plan: ScreenplayStoryPlan(), workshop: document)
        #expect(materials.count == 1)
        #expect(materials.first?.status == .current)
        #expect(materials.first?.isBinding == true)
        #expect(materials.first?.text == "渡口每晚只开一班船。")
    }

    @Test func noShelfIsEmptyButAnUnreadableShelfStopsTheRequest() throws {
        let fixture = StoryMaterialFixture()
        defer { fixture.cleanup() }
        #expect(try StoryMaterialCatalog.current(store: fixture.store).isEmpty)
        try fixture.store.write("{", to: SeriesStoryPlanStore.path)
        #expect(throws: WorkbenchError.self) { try StoryMaterialCatalog.current(store: fixture.store) }
    }

    @Test func bindingMaterialsGoInFullAndThoseThatDoNotFitAreNamedInTheReply() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "第1集", text: "沈清晏推开停尸间的门。")
        let person = material("沈清晏", status: .current, group: .characters, text: "法医。不知道父亲还活着。")
        let huge = material("世界总设定", status: .current, group: .world,
                            text: String(repeating: "很长的世界设定。", count: 5_000))
        let relevantOther = material("停尸间", status: .reference, group: .episodes, text: "第2集：地下一层，灯总是坏。")
        let unrelatedOther = material("海边别墅", status: .reference, group: .episodes, text: "第三集才出现。")
        let intent = CreativeIntent(projectID: UUID(), instruction: "让沈清晏在停尸间里先开口",
            scope: [.init(documentID: source.documentID, range: .init(location: 0, length: source.text.utf16.count))],
            storyMaterials: [person, huge, relevantOther, unrelatedOther])
        let packet = try CreativeWritingContextBuilder.make(intent: intent, sources: [source],
            conversation: [.init(role: "user", content: intent.instruction)], currentProposal: nil)
        let input = try #require(JSONSerialization.jsonObject(with: Data(packet.input.utf8)) as? [String: Any])
        let sent = try #require(input["storyMaterials"] as? [[String: Any]])
        #expect(sent.compactMap { $0["title"] as? String } == ["沈清晏", "停尸间"])
        #expect(sent.first?["binding"] as? Bool == true)
        #expect(sent.first?["text"] as? String == "法医。不知道父亲还活着。")
        #expect(sent.last?["binding"] as? Bool == false)
        #expect(packet.materials.omittedBindingTitles == ["世界总设定"])
        #expect(packet.materials.bindingTotal == 2)
        #expect(packet.materials.bindingProvided == 1)

        let reply = try CreativeWritingService.decode(#"{"reply":"先让她开口。","proposal":"沈清晏\n谁在那儿？","evidence":[]}"#,
                                                      packet: packet)
        #expect(reply.reply.contains("「世界总设定」"))
        #expect(reply.reply.contains("没有提供给 AI"))
    }

    @Test func theStoryTypeGoesInEvenWhenTheRequestIsAboutSomethingElse() throws {
        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "第1集", text: "沈清晏推开门。")
        let genre = material("故事类型", status: .current, group: .genre, text: "45集竖屏短剧，古装重生。")
        // Two entries the request names fill the room the genre entry needs.
        let first = material("沈清晏", status: .current, group: .characters,
                             text: "沈清晏" + String(repeating: "她", count: 15_990))
        let second = material("沈清晏的门", status: .current, group: .world,
                              text: "沈清晏" + String(repeating: "门", count: 15_990))
        let intent = CreativeIntent(projectID: UUID(), instruction: "让沈清晏开口",
            scope: [.init(documentID: source.documentID, range: .init(location: 0, length: source.text.utf16.count))],
            storyMaterials: [first, second, genre])
        let packet = try CreativeWritingContextBuilder.make(intent: intent, sources: [source],
            conversation: [.init(role: "user", content: intent.instruction)], currentProposal: nil)
        let input = try #require(JSONSerialization.jsonObject(with: Data(packet.input.utf8)) as? [String: Any])
        let sent = try #require(input["storyMaterials"] as? [[String: Any]])
        #expect(sent.first?["title"] as? String == "故事类型")
        #expect(!packet.materials.omittedBindingTitles.contains("故事类型"))
        #expect(StoryAITask.creativeWriting.instruction.contains("故事类型"))
    }

    @Test func theCreativeInstructionMakesMaterialsBinding() {
        let instruction = StoryAITask.creativeWriting.instruction
        #expect(instruction.contains("storyMaterials"))
        #expect(instruction.contains("候选不得违背"))
        #expect(instruction.contains("omittedBindingTitles"))
        #expect(!instruction.contains("锁定资料"))
    }

    @Test func everyStrokeCarriesTheShelfAndAnUnreadableShelfSendsNothing() async throws {
        let fixture = StoryMaterialFixture()
        defer { fixture.cleanup() }
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let workshop = try WorkshopSession(projectID: fixture.projectID, store: fixture.store)
        let character = try workshop.add(.characters)
        try workshop.edit(character, title: "沈清晏", text: "法医。不知道父亲还活着。")

        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "第1集", text: "沈清晏推开门。")
        let session = CreativeRevisionSession(projectID: fixture.projectID, documentID: source.documentID, store: fixture.store)
        try session.capture(sources: [source], range: NSRange(location: 0, length: source.text.utf16.count),
                            scope: .selection, title: source.title)
        session.instructionDraft = "让她更冷"
        session.send(settings: fixture.settings())
        #expect(session.isSending)
        for _ in 0..<100 where session.isSending { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!session.isSending)
        let sent = try #require(session.contextRecord?.requestIntent?.storyMaterials)
        #expect(sent.contains { $0.title == "沈清晏" && $0.status == .current })
        #expect(session.branch?.intent.storyMaterials?.contains { $0.title == "沈清晏" } == true)

        try fixture.store.write("{", to: SeriesStoryPlanStore.path)
        session.followupDraft = "再冷一点"
        session.send(settings: fixture.settings())
        #expect(!session.isSending)
        #expect(session.errorMessage.contains("资料读取失败"))
    }

    @Test func anEpisodesTimelineGoesWithItInOrderAndTheBoardNeverDoes() throws {
        let fixture = StoryMaterialFixture()
        defer { fixture.cleanup() }
        var plan = ScreenplayStoryPlan()
        let act1 = ScreenplayBeat(title: "第一幕：雨夜", body: "她在码头等船。")
        let act2 = ScreenplayBeat(title: "第二幕：追查", body: "她查到父亲的旧案。")
        let scene = ScreenplayBeat(title: "码头", body: "外. 码头 - 夜")
        let sequence = ScreenplayBeat(title: "等船", body: "从雨夜等船到上船。")
        let later = ScreenplayBeat(title: "父亲现身", body: "第二集才揭开。")
        let idea = ScreenplayBeat(title: "灵感：反派是姐姐", body: "还没决定的头脑风暴。")
        plan.beats = [idea, act2, later, scene, act1, sequence]
        plan.lanes.append(.legacyScenes)
        plan.place(act1.id, episode: 1, lane: "beats", start: 1)
        plan.resize(act1.id, length: 2)
        plan.place(act2.id, episode: 1, lane: "beats")
        plan.place(sequence.id, episode: 1, lane: "sequences")
        plan.place(scene.id, episode: 1, lane: "scenes")
        plan.place(later.id, episode: 2, lane: "beats")
        try fixture.writePlan(plan)

        // Untyped cards are not 资料; they reach a request only through the outline.
        #expect(try StoryMaterialCatalog.current(store: fixture.store).isEmpty)
        let first = try #require(try StoryMaterialCatalog.episodePlan(store: fixture.store, episode: 1))
        #expect(first.lanes.map(\.title) == ["大纲 1", "大纲 2", "大纲 3"])
        #expect(first.lanes.map(\.level) == [1, 2, 3])
        #expect(first.lanes[0].cards.map(\.title) == ["第一幕：雨夜", "第二幕：追查"])
        // Each card says the pages it covers on the outline, so the lanes nest.
        #expect(first.lanes[0].cards.map(\.pages) == ["1–3", "3–3.5"])
        #expect(first.lanes[1].cards.map(\.title) == ["等船"])
        #expect(first.lanes[1].cards.map(\.pages) == ["1–1.5"])
        #expect(first.lanes[2].cards.map(\.title) == ["码头"])
        #expect(first.otherEpisodes == [.init(episode: 2, titles: ["父亲现身"])])
        let second = try #require(try StoryMaterialCatalog.episodePlan(store: fixture.store, episode: 2))
        #expect(second.cards.map(\.text) == ["第二集才揭开。"])
        #expect(second.otherEpisodes == [.init(episode: 1, titles: ["第一幕：雨夜", "第二幕：追查", "等船", "码头"])])

        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "第1集", text: "她站在雨里。")
        let scope = [CreativeWriteScope(documentID: source.documentID, range: .init(location: 0, length: source.text.utf16.count))]
        let intent = CreativeIntent(projectID: UUID(), instruction: "按大纲写开场", scope: scope, episodePlan: first)
        let packet = try CreativeWritingContextBuilder.make(intent: intent, sources: [source],
            conversation: [.init(role: "user", content: intent.instruction)], currentProposal: nil)
        let input = try #require(JSONSerialization.jsonObject(with: Data(packet.input.utf8)) as? [String: Any])
        let sent = try #require(input["episodePlan"] as? [String: Any])
        #expect(sent["episode"] as? Int == 1)
        let lanes = try #require(sent["lanes"] as? [[String: Any]])
        #expect(lanes.compactMap { $0["title"] as? String } == ["大纲 1", "大纲 2", "大纲 3"])
        #expect(lanes.compactMap { $0["level"] as? Int } == [1, 2, 3])
        let top = try #require(lanes.first?["cards"] as? [[String: Any]])
        #expect(top.compactMap { $0["title"] as? String } == ["第一幕：雨夜", "第二幕：追查"])
        #expect(top.first?["text"] as? String == "她在码头等船。")
        #expect(top.first?["pages"] as? String == "1–3")
        #expect((lanes[1]["cards"] as? [[String: Any]])?.compactMap { $0["title"] as? String } == ["等船"])
        #expect((lanes[2]["cards"] as? [[String: Any]])?.compactMap { $0["title"] as? String } == ["码头"])
        #expect(packet.input.contains("父亲现身"))
        #expect(!packet.input.contains("第二集才揭开"))
        #expect(!packet.input.contains("还没决定的头脑风暴"))
        #expect(!packet.input.contains("反派是姐姐"))
        #expect(packet.omittedPlanTitles.isEmpty)

        // Without a timeline the request is exactly as before.
        let plain = CreativeIntent(projectID: UUID(), instruction: intent.instruction, scope: scope)
        let plainPacket = try CreativeWritingContextBuilder.make(intent: plain, sources: [source],
            conversation: [.init(role: "user", content: plain.instruction)], currentProposal: nil)
        #expect(!plainPacket.input.contains("episodePlan"))
        #expect(try StoryMaterialCatalog.episodePlan(store: StoryMaterialFixture().store, episode: 1) == nil)
    }

    @Test func aTimelineTooLongForOneRequestKeepsEveryTitleAndNamesTheTextLeftOut() throws {
        let long = CreativeEpisodePlan.Card(id: UUID(), title: "大段节拍", text: String(repeating: "很长的节拍。", count: 3_000))
        let short = CreativeEpisodePlan.Card(id: UUID(), title: "短节拍", text: "她转身。")
        let plan = CreativeEpisodePlan(episode: 3, lanes: [.init(title: "大纲 1", level: 1, cards: [long, short])],
                                       otherEpisodes: [])
        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "第3集", text: "她站在雨里。")
        let intent = CreativeIntent(projectID: UUID(), instruction: "接着写",
            scope: [.init(documentID: source.documentID, range: .init(location: 0, length: source.text.utf16.count))],
            episodePlan: plan)
        let packet = try CreativeWritingContextBuilder.make(intent: intent, sources: [source],
            conversation: [.init(role: "user", content: intent.instruction)], currentProposal: nil)
        let input = try #require(JSONSerialization.jsonObject(with: Data(packet.input.utf8)) as? [String: Any])
        let lanes = try #require((input["episodePlan"] as? [String: Any])?["lanes"] as? [[String: Any]])
        let beats = try #require(lanes.first?["cards"] as? [[String: Any]])
        #expect(beats.compactMap { $0["title"] as? String } == ["大段节拍", "短节拍"])
        #expect(beats[0]["text"] == nil)
        #expect(beats[1]["text"] as? String == "她转身。")
        #expect(packet.omittedPlanTitles == ["大段节拍"])
        let reply = try CreativeWritingService.decode(#"{"reply":"好。","proposal":null,"evidence":[]}"#, packet: packet)
        #expect(reply.reply.contains("「大段节拍」"))
        #expect(StoryAITask.creativeWriting.instruction.contains("episodePlan"))
        #expect(StoryAITask.creativeWriting.instruction.contains("otherEpisodes"))
        #expect(StoryAITask.creativeWriting.instruction.contains("lanes 是从上到下的大纲泳道"))
    }

    @Test func aRequestRecordedBeforeTheOutlineHadThreeRowsStillReads() throws {
        let id = UUID()
        let json = #"{"episode":2,"beats":[{"id":"\#(id)","title":"雨夜","text":"等船。"}],"scenes":[],"otherEpisodes":[]}"#
        let plan = try JSONDecoder().decode(CreativeEpisodePlan.self, from: Data(json.utf8))
        #expect(plan.lanes.map(\.title) == ["大纲 1"])
        #expect(plan.lanes.map(\.level) == [1])
        #expect(plan.cards.map(\.title) == ["雨夜"])
        #expect(plan.cards.first?.pages == nil)
        #expect(!plan.isEmpty)
        let again = try JSONDecoder().decode(CreativeEpisodePlan.self, from: JSONEncoder().encode(plan))
        #expect(again == plan)
    }

    @Test func everyStrokeCarriesItsEpisodesTimelineAsItIsNow() async throws {
        let fixture = StoryMaterialFixture()
        defer { fixture.cleanup() }
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        var plan = ScreenplayStoryPlan()
        let beat = ScreenplayBeat(title: "她发现信", body: "信没寄出。")
        let other = ScreenplayBeat(title: "父亲回避", body: "第三集。")
        plan.beats = [beat, other]
        plan.place(beat.id, episode: 2, lane: "beats", start: 2)
        plan.place(other.id, episode: 3, lane: "beats")
        try fixture.writePlan(plan)

        let source = CreativeDocumentSnapshot(documentID: UUID(), title: "第2集", text: "她推开门。")
        let session = CreativeRevisionSession(projectID: fixture.projectID, documentID: source.documentID, store: fixture.store)
        session.episodeOrdinal = 2
        try session.capture(sources: [source], range: NSRange(location: 0, length: source.text.utf16.count),
                            scope: .selection, title: source.title)
        session.instructionDraft = "按大纲写"
        session.send(settings: fixture.settings())
        for _ in 0..<100 where session.isSending { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!session.isSending)
        let sent = try #require(session.contextRecord?.requestIntent?.episodePlan)
        #expect(sent.episode == 2)
        #expect(sent.cards.map(\.title) == ["她发现信"])
        #expect(sent.otherEpisodes.map(\.episode) == [3])
        #expect(session.branch?.intent.episodePlan?.cards.map(\.title) == ["她发现信"])

        // A change on the outline reaches the next stroke.
        plan.place(other.id, episode: 2, lane: "beats", start: 1)
        try fixture.writePlan(plan)
        session.followupDraft = "再来"
        session.send(settings: fixture.settings())
        for _ in 0..<100 where session.isSending { try await Task.sleep(for: .milliseconds(50)) }
        #expect(session.contextRecord?.requestIntent?.episodePlan?.cards.map(\.title) == ["父亲回避", "她发现信"])
    }

    private func material(_ title: String, status: CreativeStoryMaterial.Status, group: StoryMaterialGroup,
                          text: String) -> CreativeStoryMaterial {
        CreativeStoryMaterial(id: UUID(), group: group, kind: group.title, title: title, status: status, text: text)
    }
}

private struct StoryMaterialFixture {
    let projectID = UUID()
    let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))

    func writePlan(_ plan: ScreenplayStoryPlan) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try store.write(String(decoding: try encoder.encode(plan), as: UTF8.self), to: SeriesStoryPlanStore.path)
    }

    func settings() -> AISettingsStore {
        AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: URL(string: "https://example.invalid")!, model: "test", thinkingEnabled: false))
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: store.root)
    }
}
