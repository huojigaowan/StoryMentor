import Foundation
import Testing
@testable import StoryMentor

/// 正文整理 fills the 主题、人物 and 情节 tables column by column.
@MainActor
struct StoryDigestTablesTests {
    private let episode = StoryDigestEpisode(id: UUID(), title: "第1集", ordinal: 1,
        text: "顾府账房，夜。\n\n老管家\n太子明日一早亲临顾府。\n\n谢婉\n那就让他看。")

    @Test func theModelAnswersInTheTablesColumns() throws {
        let theme = CreativeStoryMaterial(id: UUID(), group: .theme, kind: "主题", title: "主题",
                                          status: .current, text: "主题：忠诚终将得到回报")
        let prepared = try StoryDigestService.prepare(episode: episode, materials: [theme])
        let input = try #require(JSONSerialization.jsonObject(with: Data(prepared.input.utf8)) as? [String: Any])
        let groups = try #require(input["groups"] as? [[String: Any]])
        let columns = (groups.first { $0["key"] as? String == "characters" }?["columns"] as? [[String: Any]])?
            .compactMap { $0["label"] as? String }
        #expect(columns == StoryPillar.character.fields.map(\.label))

        let content = """
        {"items":[
          {"group":"theme","title":"主题","materialID":"","fields":[
            {"label":"主题","value":"忠诚换不来安稳","reason":"原来是忠诚终将得到回报，现在谢婉不再等人庇护","quote":"那就让他看。"},
            {"label":"不存在的栏目","value":"丢掉","reason":"","quote":""}]},
          {"group":"characters","title":"老管家","materialID":"","fields":[
            {"label":"社会维度","value":"顾府老管家","reason":"","quote":"不在正文里"},
            {"label":"想要什么","value":"  ","reason":"","quote":""}]}
        ],"conflicts":[]}
        """
        let digest = try StoryDigestService.decode(content, episode: episode, prepared: prepared, provider: nil, model: nil)
        #expect(digest.items.map(\.title) == ["主题", "老管家"])
        #expect(digest.items[0].columns.map(\.label) == ["主题"])
        #expect(digest.items[0].columns[0].quote == "那就让他看。")
        #expect(digest.items[0].text == "主题：忠诚换不来安稳")
        #expect(digest.items[1].columns.map(\.label) == ["社会维度"])
        #expect(digest.items[1].columns[0].quote == nil)
    }

    @Test func segmentsGrowTheSameTablesAndOnlyChangedColumnsComeBack() {
        let character = CreativeStoryMaterial(id: UUID(), group: .characters, kind: "人物", title: "谢婉",
                                              status: .current, text: "社会维度：顾府少夫人")
        let plot = CreativeStoryMaterial(id: UUID(), group: .plot, kind: "情节", title: "情节",
                                         status: .current, text: "")
        var tables = StoryDigestTables(materials: [character, plot])
        func field(_ label: String, _ value: String) -> StoryDigestField {
            StoryDigestField(label: label, value: value, reason: "依据", quote: nil)
        }
        // The first segment: no materialID, yet 情节 has one table and 谢婉 is named.
        tables.apply([
            StoryDigestItem(group: .plot, title: "全剧情节", text: "", quote: nil, fields: [field("主动机线", "谢婉要保住陪嫁庄铺")]),
            StoryDigestItem(group: .characters, title: "谢婉", text: "", quote: nil,
                            fields: [field("社会维度", "顾府少夫人"), field("想要什么", "保住庄铺")]),
            StoryDigestItem(group: .characters, title: "老管家", text: "", quote: nil, fields: [field("社会维度", "顾府老管家")]),
        ])
        // The next segment reads the tables as they now are, new people included.
        let sent = tables.materials
        #expect(sent.first { $0.id == plot.id }?.text == "主动机线：谢婉要保住陪嫁庄铺")
        guard let steward = sent.first(where: { $0.title == "老管家" }) else { Issue.record("老管家 has no table"); return }
        #expect(!tables.isEntry(steward.id) && tables.isEntry(character.id))
        tables.apply([StoryDigestItem(group: .characters, title: "老管家", text: "", quote: nil, targetID: steward.id,
                                      fields: [field("社会维度", "顾府老管家，替太子传话")])])

        let digest = tables.digest(id: UUID(), title: "全剧", ordinal: 0, sourceHash: "", provider: nil, model: nil,
                                   conflicts: [], dropped: 0)
        #expect(digest.isWholeStory && digest.label == "全剧")
        #expect(digest.items.map(\.title) == ["谢婉", "情节", "老管家"])
        // 社会维度 came back unchanged, so only 想要什么 is news for 谢婉.
        #expect(digest.items[0].columns.map(\.label) == ["想要什么"])
        #expect(digest.items[0].targetID == character.id)
        #expect(digest.items[1].targetID == plot.id)
        #expect(digest.items[2].targetID == nil)
        #expect(digest.items[2].columns.first?.value == "顾府老管家，替太子传话")
    }

    @Test func columnsGoIntoTheTableAndTwoForOneColumnWaitForTheModel() {
        let text = "社会维度：顾府少夫人\n原资料：\n旧的人物小传"
        let want = [StoryDigestField(label: "想要什么", value: "保住庄铺", reason: "", quote: nil)]
        let filled = StoryForm.filling(text, with: [want], as: .character)
        #expect(filled == "社会维度：顾府少夫人\n想要什么：保住庄铺\n原资料：\n旧的人物小传")
        #expect(StoryForm.changedLabels(from: text, to: filled!, as: .character) == ["想要什么"])
        #expect(StoryForm.filling(text, with: [want, want], as: .character) == nil)
    }

    @Test func newsForThemeOrPlotFindsTheOneTableAndTheWholeStoryIsNeverStale() {
        let projectID = UUID()
        let plot = ScreenplayBeat(title: "情节", templateAreaRaw: WorkshopArea.structure.rawValue)
        let item = StoryDigestItem(group: .plot, title: "剧情主线", text: "主动机线：她要回家", quote: nil,
                                   fields: [StoryDigestField(label: "主动机线", value: "她要回家", reason: "", quote: nil)])
        let whole = StoryDigest(id: projectID, episodeTitle: "全剧", episodeOrdinal: 0, sourceHash: "x",
                                provider: nil, model: nil, items: [item], conflicts: [])
        let found = StoryDigestPresentation.resolve([whole], beats: [plot], texts: [:])
        #expect(found.notesByEntry[plot.id]?.map(\.id) == [item.id])
        #expect(found.notesByEntry[plot.id]?.first?.isStale == false)
        #expect(found.notesByEntry[plot.id]?.first?.episodeLabel == "全剧")
    }

    @Test func aWholeScriptIsReadSegmentBySegmentIntoTheSameTables() async throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let first = "谢婉推开账房的门。" + String(repeating: "雨夜。", count: 15_000)
        let second = "太子在正堂坐下。" + String(repeating: "天明。", count: 15_000)
        let whole = StoryDigestEpisode(id: UUID(), title: "全剧", ordinal: 0, text: first + "\n" + second)
        let client = SegmentClient(replies: [
            #"{"items":[{"group":"characters","title":"谢婉","materialID":"","fields":[{"label":"社会维度","value":"顾府少夫人","reason":"","quote":"谢婉推开账房的门。"}]}],"conflicts":[]}"#,
            #"{"items":[{"group":"characters","title":"谢婉","materialID":"","fields":[{"label":"想要什么","value":"保住庄铺","reason":"","quote":""}]}],"conflicts":[]}"#,
        ])
        let digest = try await StoryDigestService.run(episode: whole, materials: [], client: client, store: store,
                                                      requestID: UUID(), provider: nil, model: nil)
        let count = client.inputs.count
        #expect(count >= 2)
        // Each later segment sees 谢婉's table as the segments before it left it.
        #expect(!client.inputs[0].contains("社会维度：顾府少夫人"))
        #expect(client.inputs[1].contains("社会维度：顾府少夫人"))
        #expect(client.inputs[count - 1].contains("\"part\":{\"index\":\(count),\"total\":\(count)}"))
        #expect(digest.items.count == 1)
        #expect(digest.items[0].title == "谢婉" && digest.items[0].targetID == nil)
        #expect(digest.items[0].columns.map(\.label) == ["社会维度", "想要什么"])
    }
}

private final class SegmentClient: StoryAICompleting {
    let replies: [String]
    var inputs: [String] = []

    init(replies: [String]) { self.replies = replies }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        inputs.append(input)
        return StoryAICompletion(content: replies[min(inputs.count, replies.count) - 1], usage: .zero, task: task)
    }
}
