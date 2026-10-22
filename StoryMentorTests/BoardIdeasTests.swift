import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// 共创 on the 节拍板: what a request sends and when nothing is sent, what a
/// reply must keep to, and on the board: a picked option as a linked card, a
/// picked frame as the 作品框架, picked beats on the outline in order, undo,
/// and what was turned down going along. Canned replies only.
@MainActor @Suite(.serialized)
struct BoardIdeasTests {
    private static func options(_ count: Int, kind: String = "options") -> String {
        let list = (1...count).map { ["title": "方案\($0)", "text": "第\($0)个方案：林晚在订婚宴上当众翻盘。", "cost": "要前置公章的细节"] }
        return String(decoding: try! JSONSerialization.data(withJSONObject: [kind: list]), as: UTF8.self)
    }

    @Test func aRequestNeedsSomethingToGoOnAndCarriesTheBoard() throws {
        let empty = BoardIdeasRequest(kind: .direction, prompt: "  ", board: BoardGlanceBoard())
        #expect(throws: (any Error).self) { try BoardIdeasService.prepare(empty) }
        // A frame can be asked for on an empty board; so can anything with a line.
        _ = try BoardIdeasService.prepare(BoardIdeasRequest(kind: .frame, prompt: "", board: BoardGlanceBoard()))
        _ = try BoardIdeasService.prepare(BoardIdeasRequest(kind: .direction, prompt: "订婚宴", board: BoardGlanceBoard()))
        #expect(throws: (any Error).self) {
            try BoardIdeasService.prepare(BoardIdeasRequest(kind: .beats, prompt: "x", board: BoardGlanceBoard(), episode: 1))
        }
        let card = BoardPushbackSubject.Card(id: UUID(), title: "订婚宴惊变", text: "陆沉当众逼问林晚。")
        var request = BoardIdeasRequest(kind: .twist, prompt: "反套路",
                                        board: BoardGlanceBoard(frame: "类型与基调：都市短剧", cards: [card], people: ["林晚"]),
                                        focus: card)
        request.rejected = ["跪地认错"]
        let json = try #require(JSONSerialization.jsonObject(with: Data(BoardIdeasService.prepare(request).utf8)) as? [String: Any])
        #expect(json["kind"] as? String == "twist")
        #expect((json["focus"] as? [String: Any])?["title"] as? String == "订婚宴惊变")
        #expect((json["cards"] as? [Any])?.isEmpty == true, "the focus card is not sent twice")
        #expect(json["rejected"] as? [String] == ["跪地认错"])
        #expect(json["frame"] as? String == "类型与基调：都市短剧")
    }

    @Test func aReplyGivesFiveOptionsAndAFrameNeedsItsGenre() throws {
        #expect(try BoardIdeasService.decode(Self.options(7), kind: .direction).count == 5)
        #expect(throws: (any Error).self) { try BoardIdeasService.decode(Self.options(1), kind: .twist) }
        #expect(throws: (any Error).self) { try BoardIdeasService.decode("好的，以下是方案", kind: .twist) }
        let frames = #"{"options":[{"title":"复仇","text":"豪门复仇","genre":"都市复仇短剧","world":"当代","episodes":"80集","lengthMin":300,"lengthMax":500,"unit":"characters"},{"title":"没类型","text":"x"},{"title":"古装","text":"宫斗","genre":"古装权谋","episodes":40.0,"unit":"minutes","lengthMin":2}]}"#
        let decoded = try BoardIdeasService.decode(frames, kind: .frame)
        #expect(decoded.map(\.title) == ["复仇", "古装"])
        #expect(decoded.first?.frame?.episodeCount == 80)
        #expect(decoded.last?.frame?.unit == .minutes)
        #expect(decoded.last?.frame?.lengthMax == 2)
        let beats = try BoardIdeasService.decode(Self.options(8, kind: "beats"), kind: .beats)
        #expect(beats.map(\.title) == (1...8).map { "方案\($0)" })
    }

    @Test func theTasksCarryTheMindfulPolicyAndReadTheBoard() {
        for task in [StoryAITask.boardIdeas, .boardBeats] {
            #expect(task.readsBoard)
            #expect(task.instruction.contains(MindfulWritingPolicy.instruction))
            #expect(task.instruction.contains("先认清自己的局限"))
            #expect(task.instruction.contains("作者不自己写"))
        }
        #expect(BoardIdeaKind.beats.task == .boardBeats)
        #expect(BoardIdeaKind.twist.task == .boardIdeas)
    }

    @Test func pickingPutsCardsOnTheBoardAndTheOutline() async throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "共创")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)
        let ideas = BoardIdeasSession(store: try LockedBundleStore.project(project.id))

        // Ask about a selected card: the round remembers it.
        let banquetID = controller.addBeat()
        controller.editText(banquetID, title: "订婚宴惊变")
        controller.editText(banquetID, body: "陆沉当众逼问林晚。")
        #expect(controller.flushTextEdits())
        controller.select(banquetID)
        let focus = try #require(controller.ideasFocus)
        let client = IdeasClient(replies: [Self.options(5), Self.options(5)])
        ideas.ask(BoardIdeasRequest(kind: .twist, prompt: "反套路", board: controller.glanceBoard(), focus: focus),
                  focusTitle: "订婚宴惊变", settings: nil, client: client)
        for _ in 0..<100 where ideas.isSending { try await Task.sleep(for: .milliseconds(10)) }
        let round = try #require(ideas.rounds.last)
        #expect(round.focusID == banquetID)
        #expect(round.options.count == 5)

        // The controller's own session is the project's shared one; give it the round.
        let shared = controller.ideas
        shared.ask(BoardIdeasRequest(kind: .twist, prompt: "反套路", board: controller.glanceBoard(), focus: focus),
                   focusTitle: "订婚宴惊变", settings: nil, client: client)
        for _ in 0..<100 where shared.isSending { try await Task.sleep(for: .milliseconds(10)) }
        let picked = try #require(shared.rounds.last)
        let cardID = try #require(controller.choose(picked.options[0], in: picked))
        let card = try #require(controller.plan.beats.first { $0.id == cardID })
        #expect(card.title == "方案1")
        #expect(card.body.contains("代价：要前置公章的细节"))
        #expect(controller.plan.connections.contains { $0.sourceID == banquetID && $0.targetID == cardID })
        #expect(controller.glanceBoard().cards.contains { $0.id == cardID }, "a picked card is the author's design")
        #expect(controller.ideaCard(of: shared.rounds.last!.options[0]) == cardID)
        controller.undo()
        #expect(!controller.plan.beats.contains { $0.id == cardID })
        #expect(controller.ideaCard(of: shared.rounds.last!.options[0]) == nil)

        // Turned down goes along with the next request.
        controller.reject(shared.rounds.last!.options[1])
        #expect(shared.rejectedTitles == ["方案2"])
        controller.reject(shared.rounds.last!.options[1])
        #expect(shared.rejectedTitles.isEmpty)

        // Beats: the ones left ticked go on the episode's first outline row, in order.
        let beatsClient = IdeasClient(replies: [Self.options(4, kind: "beats")])
        shared.ask(BoardIdeasRequest(kind: .beats, prompt: "", board: controller.glanceBoard(), episode: 1),
                   focusTitle: nil, settings: nil, client: beatsClient)
        for _ in 0..<100 where shared.isSending { try await Task.sleep(for: .milliseconds(10)) }
        let beats = try #require(shared.rounds.last)
        #expect(beats.kind == .beats)
        controller.reject(beats.options[2])
        let placed = controller.placeBeats(of: shared.rounds.last!)
        #expect(placed.count == 3)
        let lane = try #require(controller.plan.lanes.first?.id)
        let order = controller.plan.slots(episode: 1, lane: lane).map(\.beatID)
        #expect(Array(order.suffix(3)) == placed)
        #expect(placed.compactMap { id in controller.plan.beats.first { $0.id == id }?.title } == ["方案1", "方案2", "方案4"])
        #expect(controller.placeBeats(of: shared.rounds.last!).isEmpty, "placed beats are not placed twice")
    }

    @Test func pickingFramePlacesCardOnBoardAndSavesWorkFrame() async throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "共创框架")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)

        let frameReply = #"{"options":[{"title":"模型背后有人","text":"男主发现大模型的回答不像机器。","cost":"要尽早给出模型异常的细节","genre":"男频权谋，科技惊悚","world":"现代都市","episodes":40,"lengthMin":350,"lengthMax":500,"unit":"characters"},{"title":"一句话换一座城","text":"备用","genre":"男频权谋","episodes":40}]}"#
        let frameClient = IdeasClient(replies: [frameReply])
        controller.ideas.ask(BoardIdeasRequest(kind: .frame, prompt: "现代都市", board: controller.glanceBoard()),
                             focusTitle: nil, settings: nil, client: frameClient)
        for _ in 0..<100 where controller.ideas.isSending { try await Task.sleep(for: .milliseconds(10)) }
        let round = try #require(controller.ideas.rounds.last)
        #expect(round.options.count == 2)

        let cardID = try #require(controller.choose(round.options[0], in: round))
        let card = try #require(controller.plan.beats.first { $0.id == cardID })
        #expect(card.title == "模型背后有人")
        #expect(card.body.contains("男频权谋，科技惊悚"))
        #expect(card.body.contains("男主发现大模型的回答不像机器。"))
        #expect(card.body.contains("代价：要尽早给出模型异常的细节"))
        #expect(controller.frame.genre == "男频权谋，科技惊悚")
        #expect(controller.frame.episodeCount == 40)
        #expect(controller.ideaCard(of: controller.ideas.rounds.last!.options[0]) == cardID)
        #expect(controller.selectedBeatID == cardID)

        // Undoing removes the card from the board while maintaining the round state
        controller.undo()
        #expect(!controller.plan.beats.contains { $0.id == cardID })
        #expect(controller.ideaCard(of: controller.ideas.rounds.last!.options[0]) == nil)
    }
}

private final class IdeasClient: StoryAICompleting {
    private var replies: [String]
    init(replies: [String]) { self.replies = replies }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        #expect(task == .boardIdeas || task == .boardBeats)
        return StoryAICompletion(content: replies.isEmpty ? "{}" : replies.removeFirst(), usage: .zero, task: task)
    }
}
