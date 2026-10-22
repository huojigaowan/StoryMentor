import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// 看一眼 and 换个分法: what is sent, what a reply must keep to, what is
/// saved, and on the board: a kept item as a 发现 card that undo takes back,
/// and a way of dividing that is only a view. Controlled or canned replies:
/// these tests never contact a model.
@MainActor @Suite(.serialized)
struct BoardGlanceTests {
    private typealias Card = BoardPushbackSubject.Card

    private static let station = Card(id: UUID(), title: "林舟回到旧站", text: "雨夜，她带着一封没寄出的信。")
    private static let postman = Card(id: UUID(), title: "邮差其实没走", text: "他一直住在站里，替人收信。")
    private static let lin = Card(id: UUID(), title: "林舟", text: "动机：想被原谅", kind: "人物")
    private static let constraint = Card(id: UUID(), title: "约束", text: "让对手说对一件事。")

    private static func board() -> BoardGlanceBoard {
        BoardGlanceBoard(frame: "类型与基调：悬疑短剧", cards: [station, postman, lin], practice: [constraint],
                         connections: ["林舟回到旧站 → 邮差其实没走"], people: ["林舟"])
    }

    private static func json(_ input: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
    }

    private static func encoded(_ body: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    }

    private static func item(_ kind: String, _ quotes: [String], _ text: String, seat: String? = nil) -> [String: Any] {
        var item: [String: Any] = ["kind": kind, "quotes": quotes, "text": text]
        if let seat { item["seat"] = seat }
        return item
    }

    // MARK: What is sent

    @Test func theWholeBoardGoesWithWhatChangedSinceTheLastLook() throws {
        let board = Self.board()
        var fingerprints = board.fingerprints
        fingerprints[Self.postman.id.uuidString] = "older"
        fingerprints[Self.lin.id.uuidString] = nil
        let quote = BoardGlanceItem.Quote(words: "雨夜", cardID: Self.station.id, cardTitle: Self.station.title)
        let earlier = BoardGlance(id: UUID(), createdAt: .now, fingerprints: fingerprints, items: [
            BoardGlanceItem(id: UUID(), kind: .audience, quotes: [quote], text: "观众还不知道信是写给谁的。", status: .dismissed),
        ])
        let changed = board.changed(since: earlier)
        #expect(changed == [Self.postman.id, Self.lin.id])
        #expect(board.changed(since: nil).isEmpty)

        let request = BoardGlanceRequest(board: board, changed: changed, earlier: [earlier], declined: ["她会回头；谁在看着？"])
        let json = try Self.json(BoardGlanceService.prepare(request).input)
        let cards = try #require(json["cards"] as? [[String: Any]])
        #expect(cards.compactMap { $0["id"] as? String } == ["1", "2", "3"])
        #expect(cards.compactMap { $0["title"] as? String } == ["林舟回到旧站", "邮差其实没走", "林舟"])
        #expect(cards[0]["changed"] == nil)
        #expect(cards[1]["changed"] as? Bool == true)
        // A card no longer says what type of 资料 it was.
        #expect(cards[2]["kind"] == nil)
        #expect(json["look"] as? String == "board")
        #expect(json["frame"] as? String == "类型与基调：悬疑短剧")
        #expect(json["people"] as? [String] == ["林舟"])
        #expect(json["connections"] as? [String] == ["林舟回到旧站 → 邮差其实没走"])
        // A deck's card goes along, apart from the author's.
        #expect((json["practice"] as? [[String: Any]])?.compactMap { $0["title"] as? String } == ["约束"])
        let sent = try #require(json["earlier"] as? [[String: Any]])
        #expect(sent.first?["kind"] as? String == "audience")
        #expect(sent.first?["status"] as? String == "dismissed")
        #expect(json["declined"] as? [String] == ["她会回头；谁在看着？"])
    }

    @Test func whatTheAuthorJustTouchedGetsItsWordsFirst() throws {
        let long = String(repeating: "雨", count: 19_000)
        let older = Card(id: UUID(), title: "旧的", text: long)
        let newer = Card(id: UUID(), title: "新的", text: long + "。")
        let board = BoardGlanceBoard(cards: [older, newer])
        let plain = try Self.json(BoardGlanceService.prepare(BoardGlanceRequest(board: board)).input)
        #expect((plain["cards"] as? [[String: Any]])?.map { $0["text"] != nil } == [true, false])
        #expect(plain["omitted"] as? [String] == ["新的"])
        let touched = try Self.json(BoardGlanceService.prepare(BoardGlanceRequest(board: board, changed: [newer.id])).input)
        #expect((touched["cards"] as? [[String: Any]])?.map { $0["text"] != nil } == [false, true])
        #expect(touched["omitted"] as? [String] == ["旧的"])
    }

    @Test func aBoardWithoutTheAuthorsWordsSendsNothing() {
        #expect(throws: WorkbenchError.self) {
            try BoardGlanceService.prepare(BoardGlanceRequest(board: BoardGlanceBoard()))
        }
        // A deck's card alone is not something the author wrote.
        let practice = BoardGlanceBoard(cards: [Card(id: UUID(), title: "", text: "")], practice: [Self.constraint])
        #expect(throws: WorkbenchError.self) { try BoardGlanceService.prepare(BoardGlanceRequest(board: practice)) }
        // Dividing takes two cards at least.
        #expect(throws: WorkbenchError.self) {
            try BoardGlanceService.prepareRegroup(BoardRegroupRequest(board: BoardGlanceBoard(cards: [Self.station])))
        }
    }

    // MARK: What is shown

    @Test func eachItemStandsOnTheAuthorsOwnWords() throws {
        let reply = Self.encoded(["items": [
            Self.item("angle", ["没寄出的信"], "从邮差看，这封信是他每天经手的东西之一。", seat: "邮差"),
            Self.item("link", ["雨夜", "替人收信"], "她带的信，可能正是邮差替人收下又没送出的那一封。"),
            Self.item("reality", ["邮差"], "旧时邮局投递不出的信，会退回寄信人或集中保存。"),
            Self.item("question", ["没寄出的信"], "这封信，她想让谁先读到？"),
            // Words from a deck's card are not the author's.
            Self.item("audience", ["让对手说对一件事"], "观众会以为对手在说谎。"),
            // A category stands on two cards or more.
            Self.item("category", ["雨夜"], "雨夜和信都是等待。"),
        ]])
        let items = try BoardGlanceService.decode(reply, board: Self.board())
        #expect(items.map(\.kind) == [.angle, .link, .reality, .question])
        #expect(items[0].seat == "邮差")
        #expect(items[0].anchorID == Self.station.id)
        #expect(items[0].cardText == "角度（邮差）：从邮差看，这封信是他每天经手的东西之一。")
        #expect(items[1].quotes.map(\.cardID) == [Self.station.id, Self.postman.id])
        #expect(items[1].cardText.hasPrefix("连接："))
        #expect(items[2].anchorID == Self.postman.id)
        #expect(items.allSatisfy { $0.status == nil })
    }

    @Test func whatDecidesTheStoryOrJudgesTheWritingIsLeftOut() throws {
        func decode(_ items: [[String: Any]]) throws -> [BoardGlanceItem] {
            try BoardGlanceService.decode(Self.encoded(["items": items]), board: Self.board())
        }
        let kept = try decode([
            Self.item("consequence", ["雨夜", "想被原谅"], "建议让她在雨夜把信烧掉。"),
            Self.item("audience", ["没寄出的信"], "这个开场有点老套。"),
            Self.item("angle", ["没寄出的信"], "从旁观者看，这只是一封信。"),
            Self.item("audience", ["没寄出的信"], "观众会不会以为她是寄信人？"),
            // The kind in Chinese, and a quote with a space in it.
            Self.item("角度", ["雨 夜"], "从对手看，雨夜是她挑的时机。", seat: "对手"),
            Self.item("question", ["邮差其实…没走"], "邮差留下，是为了等谁？"),
            Self.item("question", ["没寄出的信"], "信上写的是谁的名字？"),
        ])
        #expect(kept.map(\.kind) == [.angle, .question])
        #expect(kept[0].quotes.first?.words == "雨 夜")
        #expect(kept[1].anchorID == Self.postman.id)
        #expect(kept[1].text == "邮差留下，是为了等谁？")
        // Fewer than two that keep the rules: nothing shows.
        #expect(throws: WorkbenchError.self) {
            try decode([Self.item("question", ["没寄出的信"], "信上写的是谁的名字？")])
        }
        #expect(throws: WorkbenchError.self) { try BoardGlanceService.decode("不是 JSON", board: Self.board()) }
    }

    @Test func aSlipIsAskedForAgainOnce() async throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let good = Self.encoded(["items": [
            Self.item("angle", ["没寄出的信"], "从邮差看，这封信是他每天经手的。", seat: "邮差"),
            Self.item("question", ["没寄出的信"], "信上写的是谁的名字？"),
        ]])
        let client = GlanceClient(replies: ["{\"items\": []}", good])
        let look = try await BoardGlanceService.look(BoardGlanceRequest(board: Self.board()), store: store, client: client,
                                                    requestID: UUID())
        #expect(client.inputs.count == 2)
        #expect(look.items.count == 2)
        #expect(look.fingerprints == Self.board().fingerprints)
    }

    @Test func aWayDividesTheAuthorsCardsAnotherWayThanTheBoardDoes() throws {
        let ids = ["1": Self.station.id, "2": Self.postman.id, "3": Self.lin.id]
        let reply = Self.encoded(["ways": [
            ["name": "谁知道信的事", "note": "这样分开，可能看得出只有一个人不知道。",
             "groups": [["label": "知道", "cards": ["1", 2]], ["label": "不知道", "cards": ["3", "1"]]]],
            // The board's own sorts are not a new way.
            ["name": "人物", "groups": [["label": "甲", "cards": ["1"]], ["label": "乙", "cards": ["2"]]]],
            ["name": "白天与夜里", "note": "建议把邮差那场改到白天。",
             "groups": [["label": "夜里", "cards": ["1", "2", "3"]], ["label": "白天", "cards": [String]()]]],
            ["name": "只有一组", "groups": [["label": "全部", "cards": ["1", "2"]]]],
        ]])
        let ways = try BoardGlanceService.decodeRegroup(reply, ids: ids, axis: nil)
        #expect(ways.map(\.name) == ["谁知道信的事", "白天与夜里"])
        // Each card once in a way.
        #expect(ways[0].groups.map(\.cardIDs) == [[Self.station.id, Self.postman.id], [Self.lin.id]])
        #expect(ways[0].note != nil)
        // An empty group can be what the way shows; advice is not a note.
        #expect(ways[1].groups[1].cardIDs.isEmpty)
        #expect(ways[1].note == nil)
        #expect(ways.allSatisfy { !$0.isAuthors })
        #expect(ways[0].group(of: Self.lin.id) == 1)

        let mine = try BoardGlanceService.decodeRegroup(reply, ids: ids, axis: "谁在说谎")
        #expect(mine.map(\.name) == ["谁在说谎"])
        #expect(mine.first?.isAuthors == true)
        #expect(throws: WorkbenchError.self) {
            try BoardGlanceService.decodeRegroup(Self.encoded(["ways": [["name": "按情节分", "groups": [[String: Any]]()]]]),
                                                 ids: ids, axis: nil)
        }
    }

    // MARK: What is kept

    @Test func looksAndWaysAreSavedWithTheProjectAndAnUnreadableRecordIsLeftAlone() async throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let session = BoardGlanceSession(store: store)
        let client = GlanceClient()
        session.look(settings: nil, client: client) { (store, BoardGlanceRequest(board: Self.board())) }
        try await Self.finish(session)
        let first = try #require(session.latest)
        #expect(first.items.count == 2)

        // Set aside, an item goes with the next look; so does what changed.
        session.mark(first.items[0].id, .setAside)
        var board = Self.board()
        board.cards[1] = Card(id: Self.postman.id, title: "邮差其实没走", text: "他把信藏在灯里。")
        session.look(settings: nil, client: client) { (store, BoardGlanceRequest(board: board, declined: ["对手的眼睛：可以读成示弱。"])) }
        try await Self.finish(session)
        let sent = try Self.json(#require(client.inputs.last))
        #expect(sent["declined"] as? [String] == ["对手的眼睛：可以读成示弱。", first.items[0].cardText])
        #expect((sent["cards"] as? [[String: Any]])?.compactMap { $0["changed"] as? Bool } == [true])
        #expect((sent["earlier"] as? [[String: Any]])?.first?["status"] as? String == "setAside")

        session.regroup(axis: nil, settings: nil, client: client) { (store, Self.board()) }
        try await Self.finish(session)
        let way = try #require(session.ways.last)
        #expect(session.shownWayID == way.id)
        let keptCard = UUID()
        session.mark(first.items[1].id, .kept, cardID: keptCard)

        let reopened = BoardGlanceSession(store: store)
        #expect(reopened.glances.count == 2)
        #expect(reopened.glances.first?.items[0].status == .setAside)
        #expect(reopened.glances.first?.items[1].cardID == keptCard)
        #expect(reopened.ways == session.ways)
        #expect(reopened.shownWayID == nil)

        // A read that fails sends nothing and says so.
        session.look(settings: nil, client: client) { throw WorkbenchError.message("读不到") }
        #expect(session.error == "读不到")
        #expect(client.inputs.count == 3)

        let url = try store.url(BoardGlanceSession.path)
        try Data("不是 JSON".utf8).write(to: url)
        let unreadable = BoardGlanceSession(store: store)
        #expect(unreadable.storageProblem != nil)
        unreadable.look(settings: nil, client: client) { (store, BoardGlanceRequest(board: Self.board())) }
        try await Self.finish(unreadable)
        #expect(String(decoding: try Data(contentsOf: url), as: UTF8.self) == "不是 JSON")
    }

    // MARK: On the board

    @Test func aKeptItemIsADiscoveryCardAndAWayIsOnlyAView() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "看一眼")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)

        let stationID = controller.addBeat()
        controller.editText(stationID, title: "林舟回到旧站")
        controller.editText(stationID, body: "雨夜，她带着一封没寄出的信。")
        let postmanID = controller.addBeat()
        controller.editText(postmanID, title: "邮差其实没走")
        #expect(controller.flushTextEdits())
        let constraintID = try #require(controller.drawConstraint(for: stationID))
        let board = controller.glanceBoard()
        #expect(Set(board.cards.map(\.id)) == [stationID, postmanID])
        #expect(board.practice.map(\.id) == [constraintID])

        controller.glance(settings: AISettingsStore())
        #expect(controller.materialPanel == .glance)
        try await Self.finish(controller.glances, wait: 4)
        let look = try #require(controller.glances.latest)
        #expect(controller.openGlanceCounts().values.reduce(0, +) == look.items.count)

        // 放上节拍板: a 发现 card beside the card, a line from each card it quotes.
        let link = try #require(look.items.first { $0.kind == .link })
        let discoveryID = try #require(controller.keepGlanceItem(link))
        let discovery = try #require(controller.plan.beats.first { $0.id == discoveryID })
        #expect(discovery.title == BoardGlance.cardTitle)
        #expect(discovery.body == link.cardText)
        #expect(controller.plan.connections.contains { $0.sourceID == stationID && $0.targetID == discoveryID })
        #expect(controller.plan.connections.contains { $0.sourceID == postmanID && $0.targetID == discoveryID })
        let anchor = try #require(controller.plan.beats.first { $0.id == link.anchorID })
        #expect(!discovery.boardFrame.intersects(anchor.boardFrame))
        let kept = try #require(controller.glances.latest?.items.first { $0.id == link.id })
        #expect(controller.discoveryCard(of: kept) == discoveryID)
        #expect(!controller.isOpen(kept))
        #expect(controller.keepGlanceItem(kept) == nil)
        // A 发现 is not the author's words: never quoted, never counted as theirs.
        #expect(controller.glanceBoard().practice.contains { $0.id == discoveryID })
        #expect(!controller.glanceBoard().cards.contains { $0.id == discoveryID })
        #expect(!controller.wornWordSources().sources.contains { $0.id == discoveryID })

        // ⌘Z takes the card and its lines away and the item is open again; redo keeps it again.
        controller.undo()
        #expect(!controller.plan.beats.contains { $0.id == discoveryID })
        let undone = try #require(controller.glances.latest?.items.first { $0.id == link.id })
        #expect(controller.isOpen(undone))
        controller.redo()
        let redone = try #require(controller.glances.latest?.items.first { $0.id == link.id })
        #expect(controller.discoveryCard(of: redone) == discoveryID)

        // Noted, an item leaves its card; set aside, later looks keep off it.
        controller.dismissGlanceItem(try #require(look.items.first { $0.kind == .angle }))
        // A kind the model named itself is one more item like the rest.
        controller.dismissGlanceItem(try #require(look.items.first { $0.kind == .coined && $0.kindName != nil }))
        let question = try #require(look.items.first { $0.kind == .question })
        controller.setAsideGlanceItem(question)
        #expect(controller.openGlanceCounts().isEmpty)
        #expect(controller.glances.declined == [question.cardText])

        // 换个分法 is a view: the board shows the way while the panel is open, and nothing moves.
        let before = controller.plan
        controller.regroup(settings: AISettingsStore())
        #expect(controller.materialPanel == .regroup)
        try await Self.finish(controller.glances, wait: 4)
        let way = try #require(controller.glances.shownWay)
        #expect(way.groups.count == 2)
        let marks = try #require(controller.regroupMarks())
        #expect(Set(marks.keys) == [stationID, postmanID])
        controller.closeMaterialPanel()
        #expect(controller.regroupMarks() == nil)
        #expect(controller.plan == before)
        controller.openRegroup()
        #expect(controller.regroupMarks() != nil)
        // Picking a card leaves the board-wide panels open.
        #expect(!ScreenplayPlanningController.MaterialPanelContent.regroup.followsSelection)
        #expect(!ScreenplayPlanningController.MaterialPanelContent.glance.followsSelection)
        #expect(ScreenplayPlanningController.MaterialPanelContent.entry(stationID).followsSelection)

        let reopened = ScreenplayPlanningController(session: session)
        #expect(reopened.glances.glances.count == 1)
        #expect(reopened.glances.ways.count == 1)
    }

    @Test func confirmingAWayAppliesColorsToBeatBoardCardsAndUndoes() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "换个分法确认")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)

        let stationID = controller.addBeat()
        let postmanID = controller.addBeat()
        #expect(controller.plan.beats.allSatisfy { $0.color == .none })

        let way = BoardRegroupWay(
            id: UUID(),
            name: "力量归谁",
            groups: [
                .init(label: "人的创造", cardIDs: [stationID]),
                .init(label: "造物反噬", cardIDs: [postmanID])
            ],
            note: "力量的方向",
            isAuthors: false,
            createdAt: Date()
        )

        let updated = controller.applyRegroup(way)
        #expect(updated == [stationID, postmanID])
        let stationBeat = try #require(controller.plan.beats.first { $0.id == stationID })
        let postmanBeat = try #require(controller.plan.beats.first { $0.id == postmanID })
        #expect(stationBeat.color == ScreenplayGroupMark.beatColor(0))
        #expect(stationBeat.color == .orange)
        #expect(postmanBeat.color == ScreenplayGroupMark.beatColor(1))
        #expect(postmanBeat.color == .blue)

        // ⌘Z undo restores previous colors
        controller.undo()
        let undoneStation = try #require(controller.plan.beats.first { $0.id == stationID })
        let undonePostman = try #require(controller.plan.beats.first { $0.id == postmanID })
        #expect(undoneStation.color == .none)
        #expect(undonePostman.color == .none)

        // Redo reapplies colors
        controller.redo()
        let redoneStation = try #require(controller.plan.beats.first { $0.id == stationID })
        let redonePostman = try #require(controller.plan.beats.first { $0.id == postmanID })
        #expect(redoneStation.color == .orange)
        #expect(redonePostman.color == .blue)
    }

    @Test func theInstructionsCarryTheMindfulPolicyAndLeaveTheStoryToTheAuthor() {
        let glance = StoryAITask.boardGlance.instruction
        #expect(glance.contains("看一眼"))
        #expect(glance.contains("不替作者决定故事"))
        #expect(glance.contains("Ellen J. Langer"))
        let regroup = StoryAITask.boardRegroup.instruction
        #expect(regroup.contains("换个分法"))
        #expect(regroup.contains("不移动"))
        #expect(regroup.contains("Ellen J. Langer"))
        #expect(StoryAITask.boardGlance.readsBoard && StoryAITask.boardRegroup.readsBoard)
        // 正文 has its own look, with the same policy; every task but the connection test knows its limits.
        let manuscript = StoryAITask.manuscriptGlance.instruction
        #expect(StoryAITask.manuscriptGlance.readsBoard)
        #expect(manuscript.contains("Ellen J. Langer"))
        #expect(manuscript.contains("不替作者决定故事"))
        for task in StoryAITask.allCases where task != .connection {
            #expect(task.instruction.contains("先认清自己的局限"), "\(task.rawValue)")
        }
        // The other requests that read the board know a 发现 is not a setting.
        for task in [StoryAITask.boardPushback, .boardLens, .materialWriting] {
            #expect(task.instruction.contains("「发现」"))
        }
        #expect(ScreenplayConstraintDeck.titles.contains(BoardGlance.cardTitle))
    }

    // MARK: One place, from one place

    @Test func oneCardIsLookedAtFromTheSeatTheAuthorPicked() throws {
        let subject = BoardPushbackSubject(shape: .card(Self.station))
        let request = BoardGlanceRequest(board: Self.board(), scope: .card(Self.station.id), subject: subject,
                                         seat: .character("邮差"))
        #expect(request.task == .boardGlance)
        #expect(request.subjectTitle == "「林舟回到旧站」")
        let json = try Self.json(BoardGlanceService.prepare(request).input)
        #expect(json["look"] as? String == "card")
        #expect((json["seat"] as? [String: Any])?["name"] as? String == "邮差")
        #expect((json["subject"] as? [String: Any])?["kind"] as? String == "card")
        // The other cards go along around it, the one looked at not twice.
        #expect((json["cards"] as? [[String: Any]])?.compactMap { $0["title"] as? String } == ["邮差其实没走", "林舟"])
        // The first quote is on the card looked at; the seat is the one picked.
        let reply = Self.encoded(["items": [
            Self.item("angle", ["没寄出的信"], "从邮差看，这封信是他每天经手的。", seat: "别人"),
            Self.item("audience", ["替人收信"], "观众会以为邮差是好人。"),
            Self.item("guess", ["雨夜"], "熟悉这类戏的观众会猜到信是写给邮差的。"),
        ]])
        let items = try BoardGlanceService.decode(reply, request: request)
        #expect(items.map(\.kind) == [.angle, .guess])
        #expect(items.allSatisfy { $0.seat == "邮差" })
        // The actor and the camera look at 正文 only.
        var actor = request
        actor.seat = .actor
        #expect(throws: WorkbenchError.self) { try BoardGlanceService.prepare(actor) }
    }

    @Test func whatIsTakenForGrantedIsSaidAsSuchAndNoThemeIsWrittenForTheAuthor() throws {
        let reply = Self.encoded(["items": [
            Self.item("assumption", ["没寄出的信"], "这里默认了信一直在她身上。"),
            Self.item("assumption", ["雨夜"], "她选在雨夜回去。"),
            Self.item("category", ["雨夜", "替人收信"], "这部戏的主题是等待。"),
            Self.item("reality", ["邮差"], "旧时邮局投递不出的信，会退回寄信人或集中保存。"),
        ]])
        let items = try BoardGlanceService.decode(reply, board: Self.board())
        #expect(items.map(\.kind) == [.assumption, .reality])
        #expect(!items[0].isUnchecked)
        #expect(items[1].isUnchecked)
        #expect(BoardGlanceService.claimsTheme("真正的主题其实是原谅"))
    }

    @Test func theMarketWaitsForTheGenreAndIsNeverChecked() throws {
        var unknown = Self.board()
        unknown.frame = "时代与世界：民国"
        #expect(throws: WorkbenchError.self) {
            try BoardGlanceService.prepare(BoardGlanceRequest(board: unknown, seat: .market))
        }
        let market = BoardGlanceRequest(board: Self.board(), seat: .market)
        _ = try BoardGlanceService.prepare(market)
        let reply = Self.encoded(["items": [
            Self.item("audience", ["没寄出的信"], "同类悬疑短剧的观众，常在第一集末尾等着知道信的收件人。"),
            Self.item("angle", ["替人收信"], "平台上的观众熟悉邮差这类守门人角色。"),
        ]])
        let items = try BoardGlanceService.decode(reply, request: market)
        #expect(items.count == 2)
        #expect(items.allSatisfy { $0.isUnchecked && $0.seat == "市场" })
    }

    @Test func theManuscriptIsReadWhereTheAuthorIsAndAQuoteFindsItsWayBack() throws {
        let opening = "外景 旧站 夜\n雨夜。林舟推门进来，手里攥着一封没寄出的信。\n"
        let ending = "林舟：这封信，是写给你的。\n"
        let text = opening + String(repeating: "邮差在灯下分信。\n", count: 3_000) + ending
        let whole = GlanceManuscript(episode: 2, reach: .episode, text: text, location: 0, length: text.utf16.count,
                                     place: "第2集")
        // Too long: its beginning and its end, and how much is left out between.
        let excerpt = whole.excerpt
        let tail = try #require(excerpt.tail)
        #expect(excerpt.omitted > 0)
        #expect(excerpt.head.text.hasPrefix("外景 旧站 夜"))
        #expect(tail.text.hasSuffix(ending))
        #expect(excerpt.head.text.utf16.count + tail.text.utf16.count <= GlanceReach.episode.budget)

        let request = BoardGlanceRequest(board: Self.board(), scope: .manuscript(.episode), manuscript: whole)
        #expect(request.task == .manuscriptGlance)
        let json = try Self.json(BoardGlanceService.prepare(request).input)
        let subject = try #require(json["subject"] as? [String: Any])
        #expect(subject["kind"] as? String == "manuscript")
        #expect((subject["omittedUTF16"] as? Int ?? 0) > 0)
        #expect(subject["textAfterOmission"] as? String == tail.text)

        let reply = Self.encoded(["items": [
            Self.item("angle", ["手里攥着一封没寄出的信"], "从邮差看，信封上可能是他认得的笔迹。", seat: "邮差"),
            Self.item("link", ["这封信，是写给你的", "替人收信"], "结尾这句和邮差替人收信，可以读成同一件事。"),
            // The first quote must be in the 正文 looked at.
            Self.item("audience", ["动机：想被原谅"], "观众还不知道她想被谁原谅。"),
        ]])
        let items = try BoardGlanceService.decode(reply, request: request)
        #expect(items.map(\.kind) == [.angle, .link])
        #expect(items[0].anchorID == nil)
        let quote = try #require(items[0].quotes.first)
        let spot = (text as NSString).range(of: "手里攥着一封没寄出的信")
        #expect(quote.isManuscript && quote.episode == 2)
        #expect(quote.location == spot.location && quote.length == spot.length)
        #expect(items[1].quotes.map(\.isManuscript) == [true, false])
        // Unchanged, it is where it was; changed, found again by its words; gone, nothing.
        #expect(BoardGlanceService.place(of: quote, in: text, unchanged: true) == spot)
        let edited = "前情。\n" + text
        #expect(BoardGlanceService.place(of: quote, in: edited, unchanged: false)
                == (edited as NSString).range(of: "手里攥着一封没寄出的信"))
        #expect(BoardGlanceService.place(of: quote, in: "全删了。", unchanged: false) == nil)
    }

    @Test func lookingFromAnotherEpisodeTakesThatEpisodeAlong() throws {
        let subject = BoardPushbackSubject(shape: .card(Self.station))
        var request = BoardGlanceRequest(board: Self.board(), scope: .card(Self.station.id), subject: subject,
                                         seat: .episode(3))
        #expect(throws: WorkbenchError.self) { try BoardGlanceService.prepare(request) }
        request.otherEpisode = GlanceOtherEpisode(episode: 3, text: "邮差把信交给了警察。", outline: "大纲 1：邮差自首")
        let json = try Self.json(BoardGlanceService.prepare(request).input)
        let other = try #require(json["otherEpisode"] as? [String: Any])
        #expect(other["episode"] as? Int == 3)
        #expect(other["outline"] as? String == "大纲 1：邮差自首")
        let reply = Self.encoded(["items": [
            Self.item("consequence", ["没寄出的信", "把信交给了警察"], "到了第3集信在警察手上，回看这一夜，她带的信就是证物。"),
            Self.item("question", ["雨夜"], "雨夜之后，谁先知道信的去向？"),
        ]])
        let items = try BoardGlanceService.decode(reply, request: request)
        #expect(items.map(\.kind) == [.consequence, .question])
        #expect(items[0].quotes.last?.episode == 3)
        #expect(items.allSatisfy { $0.seat == "第3集" })
    }

    @Test func aLookSavedBeforeThereWasAChoiceIsStillTheWholeBoard() async throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let session = BoardGlanceSession(store: store)
        session.look(settings: nil, client: GlanceClient()) { (store, BoardGlanceRequest(board: Self.board())) }
        try await Self.finish(session)
        // The file as an older version wrote it: none of the new fields.
        let url = try store.url(BoardGlanceSession.path)
        var file = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var looks = try #require(file["glances"] as? [[String: Any]])
        for key in ["scope", "subject", "seat", "episode", "manuscriptHash"] { looks[0][key] = nil }
        looks[0]["items"] = (looks[0]["items"] as? [[String: Any]])?.map { item in
            var item = item
            for key in ["unchecked", "answer", "answerCardID"] { item[key] = nil }
            return item
        }
        file["glances"] = looks
        try JSONSerialization.data(withJSONObject: file).write(to: url)
        let reopened = BoardGlanceSession(store: store)
        #expect(reopened.storageProblem == nil)
        let old = try #require(reopened.glances.first)
        #expect(old.scope == nil)
        #expect(old.isOfBoard)
        #expect(old.subjectTitle == "整块节拍板")
        #expect(old.items.count == 2)
    }

    @Test func anAnswerIsTheAuthorsOwnCardAndWorkshopMaterialIsTheirsToo() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "回答")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)

        let stationID = controller.addBeat()
        controller.editText(stationID, title: "林舟回到旧站")
        controller.editText(stationID, body: "雨夜，她带着一封没寄出的信。")
        // 资料 held by the workshop: since it merges, the words on the card are the author's.
        let materialID = controller.addBeat()
        controller.editText(materialID, title: "邮差")
        controller.editText(materialID, body: "他一直住在站里，替人收信。")
        #expect(controller.flushTextEdits())
        controller.change { plan in
            guard let index = plan.beats.firstIndex(where: { $0.id == materialID }) else { return }
            plan.beats[index].templateAreaRaw = StoryPillar.character.area.rawValue
            plan.beats[index].workshopCardID = UUID()
        }
        #expect(controller.glanceBoard().cards.contains { $0.id == materialID })
        #expect(controller.glanceSubject(.card(materialID)) != nil)
        // A card without the author's words is nothing to look at.
        let blankID = controller.addBeat()
        #expect(controller.glanceSubject(.card(blankID)) == nil)

        controller.glance(.card(stationID), settings: AISettingsStore())
        #expect(controller.materialPanel == .glance)
        try await Self.finish(controller.glances, wait: 4)
        let look = try #require(controller.glances.latest)
        #expect(look.scope == .card(stationID))
        #expect(look.subjectTitle == "「林舟回到旧站」")
        let question = try #require(look.items.first { $0.kind == .question })
        #expect(question.anchorID == stationID)

        // The answer: a card of the author's beside the card asked about, a line to it, one undo step.
        let answerID = try #require(controller.answerGlanceQuestion(question, with: "她自己\n她想先读到的是她自己。"))
        let answer = try #require(controller.plan.beats.first { $0.id == answerID })
        let station = try #require(controller.plan.beats.first { $0.id == stationID })
        #expect(answer.title == "她自己")
        #expect(answer.body == "她想先读到的是她自己。")
        #expect(!answer.boardFrame.intersects(station.boardFrame))
        #expect(controller.plan.connections.contains { $0.sourceID == stationID && $0.targetID == answerID })
        #expect(controller.glances.latest?.items.first { $0.id == question.id }?.answer == "她自己\n她想先读到的是她自己。")
        #expect(controller.glanceBoard().cards.contains { $0.id == answerID })
        let answered = try #require(controller.glances.latest?.items.first { $0.id == question.id })
        #expect(controller.answerCard(of: answered) == answerID)
        #expect(controller.answerGlanceQuestion(answered, with: "再答一次") == nil)
        controller.undo()
        #expect(!controller.plan.beats.contains { $0.id == answerID })
        #expect(controller.answerCard(of: answered) == nil)
    }

    private static func finish(_ session: BoardGlanceSession, wait seconds: Double = 3) async throws {
        let deadline = Date.now.addingTimeInterval(seconds)
        while session.isSending, Date.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!session.isSending, "The controlled request did not finish.")
    }

    // MARK: Kinds and places the model finds

    @Test func theModelNamesKindsOfItsOwnBesideTheOnesThereAre() throws {
        var request = BoardGlanceRequest(board: Self.board())
        request.coinedKinds = ["谁在等"]
        let reply = Self.encoded(["items": [
            Self.item("knowing", ["替人收信"], "林舟不知道邮差一直住在站里。"),
            Self.item("absence", ["雨夜"], "这一处只有雨声，没写站里有没有灯。"),
            ["kind": "new", "name": "钱的流向", "quotes": ["没寄出的信"], "text": "寄信要花钱，没寄出的信省下了一张邮票。"],
            // The name in `kind` itself is a kind of its own too.
            Self.item("那扇门", ["林舟回到旧站"], "她推开的是旧站的门，邮差每天开的也是这扇门。"),
            // A third of its own is one too many.
            ["kind": "new", "name": "天气", "quotes": ["雨夜"], "text": "雨下了一整夜。"],
            // No name, a sort the app had, or a name used before: left out.
            ["kind": "new", "quotes": ["雨夜"], "text": "雨夜里的信。"],
            ["kind": "new", "name": "人物", "quotes": ["林舟"], "text": "林舟一个人回来。"],
            ["kind": "new", "name": "谁在等", "quotes": ["替人收信"], "text": "邮差在等寄信的人回来。"],
        ]])
        let items = try BoardGlanceService.decode(reply, request: request)
        #expect(items.map(\.kind) == [.knowing, .absence, .coined, .coined])
        #expect(items.compactMap(\.kindName) == ["钱的流向", "那扇门"])
        #expect(items[2].cardText == "钱的流向：寄信要花钱，没寄出的信省下了一张邮票。")
        #expect(items[1].kindTitle == "空白")
        #expect(!BoardGlanceService.coinable("新类别"))
        #expect(!BoardGlanceService.coinable("这里有什么？"))
        #expect(!BoardGlanceService.coinable("angles"))
        // The prompt asks for them, and the earlier names go along so new ones are found.
        let json = try Self.json(BoardGlanceService.prepare(request).input)
        #expect(json["coinedKinds"] as? [String] == ["谁在等"])
        #expect(StoryAITask.boardGlance.instruction.contains("你自创的新类别"))
        #expect(StoryAITask.manuscriptGlance.instruction.contains("主动创造新类别"))
    }

    @Test func aKindOfItsOwnCanBeLookedForAgain() throws {
        var request = BoardGlanceRequest(board: Self.board(), kindFocus: " 钱的流向 ")
        let json = try Self.json(BoardGlanceService.prepare(request).input)
        #expect(json["kindFocus"] as? String == "钱的流向")
        let reply = Self.encoded(["items": [
            ["kind": "new", "name": "别的名字", "quotes": ["没寄出的信"], "text": "信没寄出，邮费还在她身上。"],
            Self.item("钱的流向", ["替人收信"], "邮差替人收信，没人付他钱。"),
            ["kind": "new", "name": "钱的流向", "quotes": ["雨夜"], "text": "雨夜的车票比白天贵。"],
            // Another kind is not what was asked for.
            Self.item("question", ["雨夜"], "雨停之前，谁先离开？"),
        ]])
        let items = try BoardGlanceService.decode(reply, request: request)
        #expect(items.count == 3)
        #expect(items.allSatisfy { $0.kind == .coined && $0.kindName == "钱的流向" })
        request.kindFocus = String(repeating: "钱", count: 20)
        #expect(throws: WorkbenchError.self) { try BoardGlanceService.prepare(request) }
    }

    @Test func theModelFindsAPlaceOfItsOwnToLookFrom() async throws {
        var request = BoardGlanceRequest(board: Self.board(), seat: .coined)
        request.coinedSeats = ["十年后的邮差"]
        let json = try Self.json(BoardGlanceService.prepare(request).input)
        #expect((json["seat"] as? [String: Any])?["kind"] as? String == "coined")
        #expect(json["coinedSeats"] as? [String] == ["十年后的邮差"])
        let items: [[String: Any]] = [
            Self.item("angle", ["没寄出的信"], "从收信的桌子看，这封信从没放上来过。", seat: "别的"),
            Self.item("object", ["替人收信"], "桌上堆着邮差替人收下的信。"),
        ]
        let found = try BoardGlanceService.decodeLook(
            Self.encoded(["seat": ["name": "收信的那张桌子", "why": "它一直在站里，见过每一封信。"], "items": items]), request: request)
        #expect(found.seat == .init(name: "收信的那张桌子", why: "它一直在站里，见过每一封信。"))
        #expect(found.items.allSatisfy { $0.seat == "收信的那张桌子" })
        // No place named, or one found before: asked for again.
        #expect(throws: WorkbenchError.self) { try BoardGlanceService.decodeLook(Self.encoded(["items": items]), request: request) }
        #expect(throws: WorkbenchError.self) {
            try BoardGlanceService.decodeLook(Self.encoded(["seat": "十年后的邮差", "items": items]), request: request)
        }
        #expect(throws: WorkbenchError.self) {
            try BoardGlanceService.decodeLook(Self.encoded(["seat": "知道结局的观众", "items": items]), request: request)
        }

        // The look keeps the place and why; the session offers it again and sends it as found before.
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let reply = Self.encoded(["seat": ["name": "收信的那张桌子", "why": "它一直在站里。"],
                                  "items": [Self.item("question", ["没寄出的信"], "信没有寄出，谁在替她隐瞒？")] + items + [["kind": "new", "name": "钱的流向", "quotes": ["雨夜"], "text": "雨夜的车票比白天贵。"]]])
        let session = BoardGlanceSession(store: store)
        let client = GlanceClient(replies: [reply])
        session.look(settings: nil, client: client) { (store, BoardGlanceRequest(board: Self.board(), seat: .coined)) }
        try await Self.finish(session)
        let look = try #require(session.latest)
        #expect(look.seat == "收信的那张桌子")
        #expect(look.isFromCoinedSeat)
        #expect(look.seatWhy == "它一直在站里。")
        #expect(session.coinedSeats == ["收信的那张桌子"])
        #expect(session.coinedKinds == ["钱的流向"])
        #expect(session.foundSeats == ["收信的那张桌子"])
        session.look(settings: nil, client: client) { (store, BoardGlanceRequest(board: Self.board())) }
        try await Self.finish(session)
        let sent = try Self.json(#require(client.inputs.last))
        #expect(sent["coinedSeats"] as? [String] == ["收信的那张桌子"])
        #expect(sent["coinedKinds"] as? [String] == ["钱的流向"])
        // The angles' seats of a look the model picked for are offered too, newest first.
        #expect(session.foundSeats == ["邮差", "收信的那张桌子"])
        let reopened = BoardGlanceSession(store: store)
        #expect(reopened.glances.first?.isFromCoinedSeat == true)
        #expect(reopened.glances.first?.items.last?.kindName == "钱的流向")
    }

    @Test func theCrewAndTheFieldsOfKnowledgeAreMorePlacesToLookFrom() throws {
        let subject = BoardPushbackSubject(shape: .card(Self.station))
        var request = BoardGlanceRequest(board: Self.board(), scope: .card(Self.station.id), subject: subject,
                                         seat: .vantage(.editor))
        #expect(throws: WorkbenchError.self) { try BoardGlanceService.prepare(request) }
        request.seat = .vantage(.producer)
        let json = try Self.json(BoardGlanceService.prepare(request).input)
        #expect((json["seat"] as? [String: Any])?["kind"] as? String == "producer")
        request.seat = .vantage(.expert)
        let reply = Self.encoded(["items": [
            Self.item("reality", ["没寄出的信"], "邮局对无法投递的信有专门的保存期限。"),
            Self.item("wording", ["没寄出的信"], "“没寄出”可以是没来得及，也可以是不肯。"),
        ]])
        let items = try BoardGlanceService.decode(reply, request: request)
        #expect(items.allSatisfy { $0.isUnchecked && $0.seat == "那一行的内行" })
        #expect(GlanceSeat.market == .vantage(.market))
        // Every place is described to the model, and none twice.
        for vantage in GlanceVantage.allCases {
            #expect(StoryAITask.boardGlance.instruction.contains(vantage.rawValue + "："), "\(vantage)")
        }
        #expect(Set(BoardGlanceService.knownSeats).count == BoardGlanceService.knownSeats.count)
        #expect(GlanceAudience.allCases.count == 5)
    }

    @Test func glanceMustIncludeOneQuestionForTheAuthorsPartOfPlanning() async throws {
        let instruction = StoryAITask.boardGlance.instruction
        #expect(instruction.contains("必须包含恰好一个 kind 为 question 的问题项"))
        #expect(instruction.contains("前期规划"))
        #expect(instruction.contains("心流"))
        #expect(instruction.contains("不问知识"))
        // Every planning step is described to the model.
        for step in GlancePlanningStep.allCases {
            #expect(instruction.contains(step.rawValue + "（" + step.title + "）："), "\(step)")
        }

        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let withoutQuestion = Self.encoded(["items": [
            Self.item("angle", ["没寄出的信"], "从收信的桌子看，这封信从没放上来过。", seat: "邮差"),
            Self.item("object", ["替人收信"], "桌上堆着邮差替人收下的信。"),
        ]])
        let withQuestion = Self.encoded(["items": [
            Self.item("angle", ["没寄出的信"], "从收信的桌子看，这封信从没放上来过。", seat: "邮差"),
            Self.item("question", ["没寄出的信"], "若她选择毁信保全所有人，谁将付出最大的代价？"),
        ]])

        let retryingClient = GlanceClient(replies: [withoutQuestion, withQuestion])
        let look = try await BoardGlanceService.look(BoardGlanceRequest(board: Self.board()), store: store, client: retryingClient, requestID: UUID())
        #expect(look.items.contains(where: { $0.kind == .question }))

        let failingClient = GlanceClient(replies: [withoutQuestion, withoutQuestion])
        await #expect(throws: WorkbenchError.self) {
            try await BoardGlanceService.look(BoardGlanceRequest(board: Self.board()), store: store, client: failingClient, requestID: UUID())
        }
    }
    @Test func theQuestionAsksOnlyWhatTheAuthorDecides() async throws {
        let request = BoardGlanceRequest(board: Self.board())
        let angle = Self.item("angle", ["没寄出的信"], "从收信的桌子看，这封信从没放上来过。", seat: "邮差")
        func question(_ text: String, step: String? = nil) -> [String: Any] {
            var item = Self.item("question", ["没寄出的信"], text)
            if let step { item["step"] = step }
            return item
        }
        // Knowledge, structure and logic are the model's own work.
        let object = Self.item("object", ["替人收信"], "邮差替人收下的信都留在站里。")
        for asked in ["按史实，这封信寄得到吗？", "邮差的转折点放在第几集？",
                      "她怎么知道邮差没走？", "邮差住在站里合理吗？"] {
            let items = try BoardGlanceService.decode(Self.encoded(["items": [angle, object, question(asked)]]), request: request)
            #expect(!items.contains { $0.kind == .question }, "\(asked)")
        }
        #expect(BoardGlanceService.asksMachineWork("这一场的结构是什么？"))
        // Flow: one small thing at a time.
        let two = try BoardGlanceService.decode(Self.encoded(["items": [angle, object, question("她怕什么？她想要什么？")]]),
                                                request: request)
        #expect(!two.contains { $0.kind == .question })
        // A question of feeling keeps its planning step, by name or title.
        for step in ["desire", "渴望与恐惧"] {
            let items = try BoardGlanceService.decode(
                Self.encoded(["items": [angle, question("这封没寄出的信，她最怕被谁读到？", step: step)]]), request: request)
            let asked = try #require(items.first { $0.kind == .question })
            #expect(asked.planningStep == .desire)
        }
        let unnamed = try BoardGlanceService.decode(
            Self.encoded(["items": [angle, question("这封没寄出的信，她最怕被谁读到？", step: "plot")]]), request: request)
        #expect(unnamed.first { $0.kind == .question }?.planningStep == nil)

        // A look whose only question asks for logic is asked for again.
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = GlanceClient(replies: [Self.encoded(["items": [angle, question("邮差住在站里合理吗？")]]),
                                            Self.encoded(["items": [angle, question("雨夜回到旧站，她心里最先涌上来的是什么？",
                                                                                    step: "heart")]])])
        let look = try await BoardGlanceService.look(request, store: store, client: client, requestID: UUID())
        #expect(look.items.first { $0.kind == .question }?.planningStep == .heart)
        #expect(client.inputs.count == 2)
    }

    @Test func theAuthorsAnswersGoAlongAsThePlanningSoFar() async throws {
        let quote = BoardGlanceItem.Quote(words: "雨夜", cardID: Self.station.id, cardTitle: Self.station.title)
        let answered = BoardGlanceItem(id: UUID(), kind: .question, quotes: [quote], text: "雨夜回到旧站，她心里最先涌上来的是什么？",
                                       answer: "羞愧\n她怕被人认出来。", step: GlancePlanningStep.heart.rawValue)
        let open = BoardGlanceItem(id: UUID(), kind: .question, quotes: [quote], text: "她最怕被谁读到？")
        var request = BoardGlanceRequest(board: Self.board())
        request.answered = [answered, open].filter { $0.answer != nil }
        let json = try Self.json(BoardGlanceService.prepare(request).input)
        let sent = try #require(json["answered"] as? [[String: Any]])
        #expect(sent.count == 1)
        #expect(sent.first?["step"] as? String == "heart")
        #expect(sent.first?["answer"] as? String == "羞愧\n她怕被人认出来。")
        #expect(GlancePlanningStep.heart.number == 1)
        #expect(GlancePlanningStep(named: "余味") == .ending)

        // The session sends the questions the author answered with the next look.
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let session = BoardGlanceSession(store: store)
        let client = GlanceClient()
        session.look(settings: nil, client: client) { (store, BoardGlanceRequest(board: Self.board())) }
        try await Self.finish(session)
        let asked = try #require(session.latest?.items.first { $0.kind == .question })
        session.noteAnswer("她自己", cardID: UUID(), item: asked.id)
        session.look(settings: nil, client: client) { (store, BoardGlanceRequest(board: Self.board())) }
        try await Self.finish(session)
        let next = try Self.json(#require(client.inputs.last))
        #expect((next["answered"] as? [[String: Any]])?.compactMap { $0["answer"] as? String } == ["她自己"])
    }
}

/// Replies given in turn, then a look or a way that keeps the rules.
@MainActor
private final class GlanceClient: StoryAICompleting {
    private var replies: [String]
    private(set) var inputs: [String] = []

    init(replies: [String] = []) { self.replies = replies }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        #expect(task == .boardGlance || task == .manuscriptGlance || task == .boardRegroup)
        inputs.append(input)
        if !replies.isEmpty { return StoryAICompletion(content: replies.removeFirst(), usage: .zero, task: task) }
        let body: [String: Any] = task == .boardRegroup
            ? ["ways": [["name": "谁知道信的事", "note": NSNull(),
                         "groups": [["label": "知道", "cards": ["1"]], ["label": "不知道", "cards": ["2", "3"]]]]]]
            : ["items": [["kind": "angle", "seat": "邮差", "quotes": ["没寄出的信"], "text": "从邮差看，这封信是他每天经手的。"],
                         ["kind": "question", "quotes": ["雨夜"], "text": "雨停之前，谁先离开？"]]]
        let data = try JSONSerialization.data(withJSONObject: body)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }
}
