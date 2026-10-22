import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// The story-state round of the 正文 desk and the 共创 panel (2026-10-31,
/// after the research the author brought): the ledger's rules, setups and
/// deaths; the speaking-dead red line; the three-stretch counts of 本集自检;
/// 接着写's two stages and what the lines must keep to; 核对这一场; and on
/// the board 从结局倒推, 按理论看结构 and the 手段 memory. Canned replies only.
@MainActor @Suite(.serialized)
struct ScriptStoryTests {
    private static func paper(_ lines: [(FountainElementType, String)]) -> (text: String, paragraphs: [ScreenplayResolvedParagraph]) {
        var text = ""
        var paragraphs: [ScreenplayResolvedParagraph] = []
        for (index, line) in lines.enumerated() {
            let start = (text as NSString).length
            text += line.1 + "\n"
            paragraphs.append(ScreenplayResolvedParagraph(
                index: index, range: NSRange(location: start, length: (line.1 as NSString).length + 1),
                text: line.1, type: line.0, styleID: nil))
        }
        return (text, paragraphs)
    }

    private static func ledger() -> ScriptLedger {
        var ledger = ScriptLedger()
        ledger.apply([
            .init(kind: "secret", value: "账本藏在祠堂", knownBy: ["林晚"], quote: "q"),
            .init(kind: "condition", who: "老周", value: "中枪倒地，没了气", state: "dead", quote: "老周倒下"),
            .init(kind: "rule", value: "鬼魂不能踏进有盐的屋子", quote: "q"),
            .init(kind: "setup", value: "林晚把钥匙缝进袖口", quote: "q"),
            .init(kind: "prop", what: "录音笔", state: "destroyed", quote: "q"),
        ], at: (1, 2))
        ledger.people.append(.init(name: "陆沉"))
        return ledger
    }

    // MARK: Ledger

    @Test func theLedgerKeepsRulesSetupsAndDeaths() throws {
        var ledger = Self.ledger()
        #expect(ledger.rules.map(\.text) == ["鬼魂不能踏进有盐的屋子"])
        #expect(ledger.rules.first?.locked == false, "the author locks a rule, not the model")
        #expect(ledger.openSetups.count == 1)
        let dead = try #require(ledger.people.first { $0.name == "老周" })
        #expect(dead.diedAt?.label == "第1集第2场")
        #expect(ledger.departed(before: 1).map(\.name) == ["老周"])
        #expect(ledger.departed(before: 1).first?.sameEpisode == true)
        // A payoff names its setup nearly as the ledger has it.
        let said = ledger.apply([.init(kind: "payoff", value: "钥匙缝进袖口", quote: "q")], at: (3, 1))
        #expect(said == ["回收：林晚把钥匙缝进袖口"])
        #expect(ledger.openSetups.isEmpty)
        #expect(ledger.setups.first?.paidAt?.episode == 3)
        // An unknown payoff changes nothing.
        #expect(ledger.apply([.init(kind: "payoff", value: "完全无关", quote: "q")], at: (3, 1)).isEmpty)
    }

    @Test func aLedgerSavedBeforeRulesAndSetupsStillReads() throws {
        let old = #"{"schemaVersion":1,"people":[{"id":"\#(UUID().uuidString)","name":"林晚","holding":[]}],"props":[],"secrets":[]}"#
        let ledger = try JSONDecoder().decode(ScriptLedger.self, from: Data(old.utf8))
        #expect(ledger.people.map(\.name) == ["林晚"])
        #expect(ledger.rules.isEmpty && ledger.setups.isEmpty && ledger.moves.isEmpty)
        let again = try JSONDecoder().decode(ScriptLedger.self, from: JSONEncoder().encode(Self.ledger()))
        #expect(again == Self.ledger().withIDs(of: again))
    }

    @Test func eachPersonIsToldWhatTheyDoNotKnow() {
        let lines = Self.ledger().knowing(among: ["林晚", "陆沉", "顾珩"])
        #expect(lines.contains("林晚：知道「账本藏在祠堂」"))
        #expect(lines.contains("陆沉：不知道「账本藏在祠堂」"))
        #expect(lines.contains("顾珩：不知道「账本藏在祠堂」"), "a cast name not yet in the ledger is told too")
        #expect(ScriptLedger().knowing(among: ["林晚"]).isEmpty)
    }

    // MARK: Line checks and 本集自检

    @Test func theDeadSpeakingIsRedButBeingTalkedAboutIsNot() {
        let ledger = Self.ledger()
        let paper = Self.paper([
            (.sceneHeading, "1-2 码头 夜 外"),
            (.action, "老周倒下。"),
            (.character, "林晚"),
            (.dialogue, "老周不会白死。"),
            (.character, "老周"),
            (.dialogue, "我还没死。"),
        ])
        let issues = ScriptLineChecks.issues(in: paper.text, paragraphs: paper.paragraphs,
                                             departed: ledger.departed(before: 1))
        let dead = issues.filter { $0.kind == .continuity }
        #expect(dead.count == 1)
        #expect(dead.first?.paragraphText == "老周")
        #expect(dead.first?.message.contains("已经死了") == true)
        // Before the line he died in, he may speak.
        let earlier = Self.paper([(.character, "老周"), (.dialogue, "走。"), (.action, "老周倒下。")])
        #expect(ScriptLineChecks.issues(in: earlier.text, paragraphs: earlier.paragraphs,
                                        departed: ledger.departed(before: 1)).allSatisfy { $0.kind != .continuity })
    }

    @Test func theCheckupCountsThreeStretchesAndNeverJudges() throws {
        var lines: [(FountainElementType, String)] = [(.sceneHeading, "1-1 宴会厅 日 内")]
        lines += Array(repeating: (.action, "她安静地整理桌上的餐巾和杯子。"), count: 4)
        lines += [(.character, "陆沉"), (.dialogue, "滚！你凭什么威胁我？我恨你。")]
        lines += Array(repeating: (.action, "他砸碎酒杯，血滴在桌布上。"), count: 3)
        lines += [(.character, "林晚"), (.dialogue, "可是你没想到，录音还在？")]
        let paper = Self.paper(lines)
        let tension = try #require(ScriptTension(paragraphs: paper.paragraphs))
        #expect(tension.conflict.count == 3)
        #expect(tension.conflict[0] == 0)
        #expect(tension.conflict.reduce(0, +) > 0)
        #expect(tension.swing > 0)
        #expect(tension.questionsAtEnd >= 1)
        #expect(tension.turnsAtEnd >= 2)
        let sheet = ScriptEpisodeCheckup.make(text: paper.text, paragraphs: paper.paragraphs, issues: [], props: [],
                                              openSetups: Self.ledger().openSetups)
        for title in ["三段冲突词", "三段情绪词", "末段", "台词平均句长", "没回收的伏笔"] {
            let row = try #require(sheet.rows.first { $0.title == title }, "\(title)")
            #expect(row.passes == nil, "\(title) only counts")
        }
        #expect(sheet.rows.first { $0.title == "没回收的伏笔" }?.value.contains("第1集第2场") == true)
        // Too few words to cut in three: no rows.
        #expect(ScriptTension(paragraphs: Self.paper([(.action, "雨停了。")]).paragraphs) == nil)
    }

    // MARK: 接着写

    private static let point = ScriptContinuePoint(
        episode: 1, anchor: 0, anchorText: "林晚把录音笔丢进香槟桶。", before: "林晚把录音笔丢进香槟桶。", after: "",
        beat: "摊牌：林晚当众放出录音", nextBeat: "陆沉反咬", beats: ["摊牌", "陆沉反咬"], marksAction: false)

    @Test func theDirectionsRequestCarriesTheBeatTheLedgerAndWhoDoesNotKnow() throws {
        var ledger = Self.ledger()
        ledger.rules.insert(.init(text: "不锁定的规矩"), at: 0)
        ledger.rules[1].locked = true
        ledger.moves = [.init(episode: 1, title: "当场摊牌", mechanism: "摊牌")]
        let input = try ScriptWritingService.directionsInput(Self.point, ledger: ledger, frame: "类型：都市短剧",
                                                             people: ["林晚", "陆沉"])
        let json = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        #expect(json["beat"] as? String == "摊牌：林晚当众放出录音")
        #expect(json["nextBeat"] as? String == "陆沉反咬")
        #expect(json["used"] as? [String] == ["当场摊牌（摊牌）"])
        #expect((json["knowing"] as? [String])?.contains("陆沉：不知道「账本藏在祠堂」") == true)
        let rules = try #require((json["ledger"] as? [String: Any])?["rules"] as? [[String: Any]])
        #expect(rules.first?["locked"] as? Bool == true, "locked rules go first")
        #expect(((json["ledger"] as? [String: Any])?["openSetups"] as? [Any])?.count == 1)
    }

    @Test func directionsKeepThreeWhole() throws {
        let one = ["pacing": "压住", "emotion": "林晚从怕到狠", "blocking": "走到台前", "disclosure": "观众先知道"]
        let reply = try JSONSerialization.data(withJSONObject: ["directions": [
            one.merging(["title": "当众放录音", "mechanism": "物证"]) { _, new in new },
            one.merging(["title": "缺字段"]) { _, new in new }.filter { $0.key != "blocking" },
            one.merging(["title": "沉默离场"]) { _, new in new },
            one.merging(["title": "反咬一口"]) { _, new in new },
            one.merging(["title": "第四个"]) { _, new in new },
        ]])
        let found = try ScriptWritingService.decodeDirections(String(decoding: reply, as: UTF8.self))
        #expect(found.map(\.title) == ["当众放录音", "沉默离场", "反咬一口"])
        #expect(found.first?.mechanism == "物证")
        #expect(throws: (any Error).self) { try ScriptWritingService.decodeDirections(#"{"directions":[]}"#) }
    }

    private static func lines(_ items: [(String, String)]) -> String {
        let list = items.map { ["element": $0.0, "text": $0.1] }
        return String(decoding: try! JSONSerialization.data(withJSONObject: ["lines": list]), as: UTF8.self)
    }

    @Test func linesGoOnlyWhenEveryOneMayGoOnThePaper() throws {
        let ledger = Self.ledger()
        let people = ["林晚", "陆沉"]
        let good = try ScriptWritingService.decodeLines(Self.lines([
            ("action", "△林晚按下播放键。"), ("character", "陆沉"), ("parenthetical", "笑"), ("dialogue", "假的。"),
            ("action", "林晚把手机推到他面前。"), ("character", "林晚"),
        ]), people: people, ledger: ledger, episode: 1)
        #expect(good.map(\.element) == [.action, .character, .parenthetical, .dialogue, .action])
        #expect(good.first?.text == "林晚按下播放键。", "△ comes off; the paper adds its own")
        #expect(good[2].text == "（笑）")
        // A thought in an action line, a new person, the dead speaking, a gone
        // prop, a speech with no one to say it: the whole reply is refused.
        let refused: [[(String, String)]] = [
            [("action", "林晚心中一沉。"), ("action", "她站起来。")],
            [("character", "顾珩"), ("dialogue", "我来晚了。")],
            [("character", "老周"), ("dialogue", "我还活着。")],
            [("action", "林晚举起录音笔。"), ("action", "她转身。")],
            [("dialogue", "没人说的话。"), ("action", "她转身。")],
        ]
        for reply in refused {
            #expect(throws: (any Error).self) {
                try ScriptWritingService.decodeLines(Self.lines(reply), people: people, ledger: ledger, episode: 1)
            }
        }
        #expect(throws: (any Error).self) {
            try ScriptWritingService.decodeLines("不是 JSON", people: people, ledger: ledger, episode: 1)
        }
    }

    @Test func theCheckKeepsOnlyFindingsOnTheScenesWords() throws {
        let scene = "陆沉\n账本就在祠堂，我早知道了。\n"
        let reply = #"{"findings":[{"kind":"knowing","quote":"账本就在祠堂","fact":"陆沉不知道「账本藏在祠堂」","why":"陆沉还不知道账本在哪"},{"kind":"knowing","quote":"不在这一场的话","why":"x"},{"kind":"verdict","quote":"我早知道了","why":"写得不好"}]}"#
        let found = try ScriptWritingService.decodeCheck(reply, scene: scene)
        #expect(found.count == 1)
        #expect(found.first?.kind == .knowing)
        #expect(found.first?.fact == "陆沉不知道「账本藏在祠堂」")
        #expect(try ScriptWritingService.decodeCheck(#"{"findings":[]}"#, scene: scene).isEmpty)
        let input = try ScriptWritingService.checkInput(ScriptLedgerScene(episode: 1, scene: 3, text: scene),
                                                        before: "前文", ledger: Self.ledger(), frame: nil, people: ["陆沉"])
        let json = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        #expect((json["knowing"] as? [String])?.contains("陆沉：不知道「账本藏在祠堂」") == true)
        #expect(json["before"] as? String == "前文")
    }

    @Test func theNewDeskTasksCarryTheMindfulPolicy() {
        for task in [StoryAITask.sceneDirections, .sceneContinue, .sceneCheck] {
            #expect(task.onScriptDesk)
            #expect(!task.readsBoard)
            #expect(task.instruction.contains(MindfulWritingPolicy.instruction))
            #expect(task.instruction.contains("先认清自己的局限"))
            #expect(task.instruction.contains("knowing"), "\(task.rawValue) is told who does not know what")
        }
        #expect(StoryAITask.sceneContinue.writesScreenplayText)
        #expect(StoryAITask.sceneContinue.instruction.contains(StoryAITask.screenplayCraft))
        #expect(!StoryAITask.sceneDirections.writesScreenplayText)
        #expect(!StoryAITask.sceneCheck.writesScreenplayText)
        #expect(StoryAITask.sceneCheck.instruction.contains("不打分"))
        #expect(StoryAITask.lineCraft.instruction.contains("repair"))
    }

    // MARK: Session

    @Test func continuingRemembersTheMeansAndCheckingKeepsFindings() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let session = ScriptDeskSession(store: store)
        let one = ["pacing": "压住", "emotion": "从怕到狠", "blocking": "走到台前", "disclosure": "观众先知道"]
        let directions = String(decoding: try JSONSerialization.data(withJSONObject: ["directions": [
            one.merging(["title": "当众放录音", "mechanism": "物证"]) { _, new in new },
            one.merging(["title": "沉默离场"]) { _, new in new },
            one.merging(["title": "反咬一口"]) { _, new in new },
        ]]), as: UTF8.self)
        let client = StoryClient(replies: [
            directions,
            Self.lines([("action", "林晚按下播放键。"), ("character", "陆沉"), ("dialogue", "假的。")]),
            #"{"findings":[{"kind":"state","quote":"林晚按下播放键","why":"录音笔已经毁了"}]}"#,
            #"{"options":[{"label":"改成手机","text":"林晚按下手机的播放键。"}]}"#,
        ])
        session.askDirections(Self.point, frame: nil, people: ["林晚", "陆沉"], settings: nil, client: client)
        for _ in 0..<100 where session.isSending { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.directions.count == 3)
        #expect(session.point == Self.point)
        let picked = session.directions[0]
        session.write(picked, frame: nil, people: ["林晚", "陆沉"], settings: nil, client: client)
        for _ in 0..<100 where session.isSending { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.draft?.lines.count == 3)
        #expect(session.draft?.direction == picked)
        session.noteTaken(picked, episode: 1)
        #expect(session.ledger.moves.map(\.mechanism) == ["物证"])
        #expect(session.draft == nil && session.directions.isEmpty)
        #expect(ScriptDeskSession(store: store).ledger.moves.count == 1, "the means taken are saved")

        let scene = ScriptLedgerScene(episode: 1, scene: 2, text: "林晚按下播放键。\n")
        session.checkScene(scene, before: "", frame: nil, people: ["林晚"], settings: nil, client: client)
        for _ in 0..<100 where session.isSending { try await Task.sleep(for: .milliseconds(10)) }
        let finding = try #require(session.check?.findings.first)
        #expect(session.check?.place == "第1集第2场")
        let key = "finding:\(finding.id.uuidString)"
        session.craft(ScriptLineCraftRequest(job: .repair, issueID: key, line: "林晚按下播放键。", before: "", after: "",
                                             problem: finding.why), frame: nil, people: ["林晚"], settings: nil, client: client)
        for _ in 0..<100 where session.isSending { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.options[key]?.first?.text == "林晚按下手机的播放键。")
        #expect(session.repairing[key] == "林晚按下播放键。")
        // The paper's own capsules come and go; a finding's stay until it is dealt with.
        session.keepOptions(for: [])
        #expect(session.options[key] != nil)
        session.dropFinding(finding.id)
        #expect(session.check?.findings.isEmpty == true)
        #expect(session.options[key] == nil && session.repairing[key] == nil)
        #expect(client.tasks == [.sceneDirections, .sceneContinue, .sceneCheck, .lineCraft])
    }

    // MARK: 共创

    @Test func backwardAndDoctorNeedSomethingToReadAndKeepToTheBoard() throws {
        let ending = BoardPushbackSubject.Card(id: UUID(), title: "哥哥入狱", text: "林晚亲手把哥哥送进监狱。")
        let board = BoardGlanceBoard(frame: "类型与基调：都市短剧", cards: [ending], people: ["林晚"])
        #expect(throws: (any Error).self) {
            try BoardIdeasService.prepare(BoardIdeasRequest(kind: .backward, prompt: "", board: board))
        }
        _ = try BoardIdeasService.prepare(BoardIdeasRequest(kind: .backward, prompt: "", board: board, focus: ending))
        #expect(throws: (any Error).self) {
            try BoardIdeasService.prepare(BoardIdeasRequest(kind: .doctor, prompt: "x", board: BoardGlanceBoard(frame: "f")))
        }
        var doctor = BoardIdeasRequest(kind: .doctor, prompt: "", board: board)
        doctor.lens = .mckee
        doctor.usedMechanisms = ["误会"]
        let json = try #require(JSONSerialization.jsonObject(with: Data(BoardIdeasService.prepare(doctor).utf8)) as? [String: Any])
        #expect((json["lens"] as? String)?.hasPrefix("McKee") == true)
        #expect(json["usedMechanisms"] as? [String] == ["误会"])

        let reply = #"{"options":[{"title":"中点没转","text":"按 McKee 看，价值没变。","card":"「哥哥入狱」","fix":"让哥哥当众认罪","cost":"要前置认罪的动机","mechanism":"认罪"},{"title":"不在板上","text":"x","card":"没有这张卡"},{"title":"第二处","text":"按 McKee 看……","card":"哥哥入狱","fix":"换个场合"}]}"#
        let found = try BoardIdeasService.decode(reply, kind: .doctor, cardTitles: ["哥哥入狱"])
        #expect(found.map(\.title) == ["中点没转", "第二处"])
        #expect(found.first?.card == "哥哥入狱")
        #expect(found.first?.mechanism == "认罪")
        #expect(found.first?.cardBody.contains("可以这样改：让哥哥当众认罪") == true)

        let chain = #"{"options":[{"title":"证据到手","text":"林晚拿到账本。","plantBy":"5"},{"title":"哥哥露馅","text":"哥哥说漏一句。","plantBy":3},{"title":"祠堂起火","text":"x"},{"title":"四","text":"x"},{"title":"五","text":"x"},{"title":"六","text":"x"},{"title":"七","text":"x"}]}"#
        let links = try BoardIdeasService.decode(chain, kind: .backward)
        #expect(links.count == 6)
        #expect(links.map(\.plantBy).prefix(2) == [5, 3])
        #expect(links.first?.cardBody.contains("最晚埋在第5集") == true)
        #expect(BoardIdeaKind.backward.isOrdered && !BoardIdeaKind.doctor.isOrdered)
        #expect(StoryAITask.boardIdeas.instruction.contains("usedMechanisms"))
        #expect(StoryAITask.boardBeats.instruction.contains("usedMechanisms"))
    }

    @Test func aBackwardChainIsLinkedTowardTheEndingAndPickedMeansGoAlong() async throws {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "倒推")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)

        let endingID = controller.addBeat()
        controller.editText(endingID, title: "哥哥入狱")
        controller.editText(endingID, body: "林晚亲手把哥哥送进监狱。")
        #expect(controller.flushTextEdits())
        controller.select(endingID)
        let focus = try #require(controller.ideasFocus)
        let chain = #"{"options":[{"title":"证据到手","text":"林晚拿到账本。","mechanism":"物证"},{"title":"哥哥露馅","text":"哥哥说漏一句。","mechanism":"失言"},{"title":"祠堂起火","text":"有人烧祠堂。","mechanism":"嫁祸"}]}"#
        let client = StoryClient(replies: [chain, #"{"options":[{"title":"a","text":"a"},{"title":"b","text":"b"}]}"#])
        controller.ideas.ask(BoardIdeasRequest(kind: .backward, prompt: "", board: controller.glanceBoard(), focus: focus),
                             focusTitle: "哥哥入狱", settings: nil, client: client)
        for _ in 0..<100 where controller.ideas.isSending { try await Task.sleep(for: .milliseconds(10)) }
        let round = try #require(controller.ideas.rounds.last)
        controller.reject(round.options[2])
        let placed = controller.placeChain(of: controller.ideas.rounds.last!)
        #expect(placed.count == 2)
        let links = controller.plan.connections
        #expect(links.contains { $0.sourceID == placed[0] && $0.targetID == endingID }, "the first link leads into the ending")
        #expect(links.contains { $0.sourceID == placed[1] && $0.targetID == placed[0] }, "each link leads into the one it makes possible")
        #expect(controller.placeChain(of: controller.ideas.rounds.last!).isEmpty)
        // The means picked go along with the next request.
        controller.ideas.ask(BoardIdeasRequest(kind: .twist, prompt: "x", board: controller.glanceBoard()),
                             focusTitle: nil, settings: nil, client: client)
        for _ in 0..<100 where controller.ideas.isSending { try await Task.sleep(for: .milliseconds(10)) }
        let sent = try #require(client.inputs.last.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] })
        #expect(Set(sent["usedMechanisms"] as? [String] ?? []) == ["物证", "失言"])
        controller.undo()
        #expect(!controller.plan.beats.contains { placed.contains($0.id) })
    }
}

private extension ScriptLedger {
    /// The same ledger with the IDs another copy was decoded with, to compare contents.
    func withIDs(of other: ScriptLedger) -> ScriptLedger {
        var copy = self
        for index in copy.people.indices where index < other.people.count { copy.people[index].id = other.people[index].id }
        for index in copy.props.indices where index < other.props.count { copy.props[index].id = other.props[index].id }
        for index in copy.secrets.indices where index < other.secrets.count { copy.secrets[index].id = other.secrets[index].id }
        for index in copy.rules.indices where index < other.rules.count { copy.rules[index].id = other.rules[index].id }
        for index in copy.setups.indices where index < other.setups.count { copy.setups[index].id = other.setups[index].id }
        return copy
    }
}

private final class StoryClient: StoryAICompleting {
    private var replies: [String]
    private(set) var tasks: [StoryAITask] = []
    private(set) var inputs: [String] = []

    init(replies: [String]) { self.replies = replies }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        tasks.append(task)
        inputs.append(input)
        return StoryAICompletion(content: replies.isEmpty ? "{}" : replies.removeFirst(), usage: .zero, task: task)
    }
}
