import Foundation
import Testing
@testable import StoryMentor

/// The 正文 page's desk: the line checks and 本集自检 (by rule), the ledger
/// and its 穿帮 lines, what a ledger update and a capsule must keep to, and
/// the session's update and undo. Canned replies: no model is contacted.
@MainActor @Suite(.serialized)
struct ScriptDeskTests {
    /// A paper of the given elements, one paragraph a line.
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

    private static let engagement: [(FountainElementType, String)] = [
        (.sceneHeading, "3-1 宴会厅 日 内"),
        (.action, "林晚心中冷笑，知道陆沉是在故意试探她。"),
        (.character, "陆沉"),
        (.dialogue, "你把录音笔交出来。"),
        (.character, "林晚"),
        (.dialogue, "我今天来这里，不是为了跟你吵架，也不是为了求你放过我，是为了把话说清楚。"),
        (.action, "林晚把录音笔丢进香槟桶。"),
        (.character, "陆沉"),
        (.dialogue, "好。"),
    ]

    // MARK: Line checks

    @Test func aLineTheCameraCannotSeeIsRedAndSpeechesWithoutActionAreYellow() {
        let paper = Self.paper(Self.engagement)
        let issues = ScriptLineChecks.issues(in: paper.text, paragraphs: paper.paragraphs)
        let inner = issues.filter { $0.kind == .innerLife }
        #expect(inner.count == 1)
        #expect(inner.first?.message.contains("心中") == true)
        #expect(inner.first?.kind.isRed == true)
        #expect(inner.first?.scene == 1)
        // 陆沉 → 林晚 with no action between; after the action line, 陆沉 again is fine.
        let bare = issues.filter { $0.kind == .bareExchange }
        #expect(bare.count == 1)
        #expect(bare.first?.paragraphText == "林晚")
        let speech = (paper.text as NSString).substring(with: bare.first!.insertAfter!)
        #expect(speech == "你把录音笔交出来。")
        let long = issues.filter { $0.kind == .longLine }
        #expect(long.count == 1)
        #expect(long.first.map { (paper.text as NSString).substring(with: $0.range).hasPrefix("我今天来这里") } == true)
        // Writing above a line keeps its issue's ID, so its capsules stay.
        #expect(Set(issues.map(\.id)).count == issues.count)
        let longer = Self.paper([(.action, "雨停了。")] + Self.engagement)
        #expect(ScriptLineChecks.issues(in: longer.text, paragraphs: longer.paragraphs).map(\.id) == issues.map(\.id))
        // Dialogue may say what a character thinks; only action lines are checked for it.
        let spoken = Self.paper([(.character, "林晚"), (.dialogue, "我心里清楚。")])
        #expect(ScriptLineChecks.issues(in: spoken.text, paragraphs: spoken.paragraphs).isEmpty)
    }

    @Test func dialogueIsSplitIntoSentencesKeepingTheirMarks() {
        let pieces = ScriptLineChecks.sentences(in: "你签了吗？没有！……好。")
        #expect(pieces.map(\.text) == ["你签了吗？", "没有！", "好。"])
        #expect(ScriptLineChecks.sentences(in: "好").map(\.text) == ["好"])
    }

    @Test func theCheckupCountsAndNeverJudges() {
        let paper = Self.paper(Self.engagement)
        let issues = ScriptLineChecks.issues(in: paper.text, paragraphs: paper.paragraphs)
        let sheet = ScriptEpisodeCheckup.make(text: paper.text, paragraphs: paper.paragraphs, issues: issues, props: ["录音笔", "麦克风"])
        let rows = Dictionary(uniqueKeysWithValues: sheet.rows.map { ($0.title, $0) })
        #expect(rows["首△抓眼"]?.passes == false)
        #expect(rows["台词含水率"]?.value.contains("超过 25 字的 1 句") == true)
        #expect(rows["账本道具"]?.value == "账本里 2 件，本集写到 1 件")
        #expect(rows["穿帮"]?.passes == true)
        for row in sheet.rows {
            for word in ["精彩", "很好", "张力十足", "分"] where row.title != "台词含水率" {
                #expect(!row.value.contains(word))
            }
        }
    }

    // MARK: Ledger

    @Test func theLedgerFollowsPropsAndAGonePropIsRedLater() {
        var ledger = ScriptLedger()
        let lines = ledger.apply([
            .init(kind: "takes", who: "林晚", what: "录音笔", quote: "林晚把录音笔"),
            .init(kind: "outfit", who: "林晚", value: "白色礼服，裙摆被红酒染脏", quote: "红酒"),
            .init(kind: "secret", value: "林晚是私生女", knownBy: ["陆沉", "苏柔"], quote: "私生女"),
            .init(kind: "prop", what: "录音笔", value: "丢进香槟桶", state: "destroyed", quote: "林晚把录音笔丢进香槟桶。"),
            .init(kind: "flies", who: "林晚", quote: "x"),
        ], at: (3, 1))
        #expect(lines.count == 4)
        #expect(ledger.people.first { $0.name == "林晚" }?.holding.isEmpty == true)
        #expect(ledger.people.map(\.name).contains("苏柔"))
        #expect(ledger.props.first?.state == .destroyed)
        #expect(ledger.gone(before: 2).isEmpty)
        let gone = ledger.gone(before: 3)
        #expect(gone.first?.sameEpisode == true)
        #expect(gone.first?.place == "第3集第1场")

        // Same episode: only a mention after the line it went in is red.
        let paper = Self.paper(Self.engagement + [(.action, "陆沉从桶里捞出录音笔。")])
        let slips = ScriptLineChecks.issues(in: paper.text, paragraphs: paper.paragraphs, gone: gone)
            .filter { $0.kind == .continuity }
        #expect(slips.count == 1)
        #expect(slips.first?.paragraphText == "陆沉从桶里捞出录音笔。")
        #expect(slips.first?.message.contains("第3集第1场") == true)
        // A later episode: any mention is red.
        let later = Self.paper([(.sceneHeading, "5-1 林家 夜 内"), (.action, "林晚从包里掏出那支录音笔。")])
        #expect(ScriptLineChecks.issues(in: later.text, paragraphs: later.paragraphs, gone: ledger.gone(before: 5))
            .contains { $0.kind == .continuity })
        // Taken again, it is in play.
        ledger.apply([.init(kind: "takes", who: "林晚", what: "录音笔", quote: "捡回")], at: (4, 2))
        #expect(ledger.gone(before: 5).isEmpty)
    }

    @Test func aLedgerReplyKeepsOnlyChangesStandingOnTheScene() throws {
        let scene = "林晚把录音笔丢进香槟桶。\n陆沉\n你疯了。"
        let reply = """
        {"changes":[
          {"kind":"prop","what":"录音笔","state":"destroyed","value":"丢进香槟桶","quote":"「林晚把录音笔丢进 香槟桶」"},
          {"kind":"whereabouts","who":"林晚","value":"天台","quote":"林晚走上天台"},
          {"kind":"guess","who":"陆沉","quote":"你疯了"},
          {"kind":"secret","value":"录音笔里有证据","knownBy":"林晚、陆沉","quote":"你疯了。"}
        ]}
        """
        let changes = try ScriptDeskService.decodeLedger(reply, scene: scene)
        #expect(changes.map(\.kind) == ["prop", "secret"])
        #expect(changes.last?.knownBy == ["林晚", "陆沉"])
        #expect(throws: (any Error).self) { try ScriptDeskService.decodeLedger("不是 JSON", scene: scene) }
    }

    // MARK: Capsules

    @Test func capsulesAreOneShootableLineEach() throws {
        let reply = """
        {"options":[
          {"label":"微表情+道具","text":"△ 林晚垂下眼睑，拇指摩挲着香槟杯底座的裂纹。"},
          {"label":"心理","text":"林晚心里明白了一切。"},
          {"label":"反常生理反应","text":"林晚的肩膀松下来，往麦克风前迈了半步。\\n她笑了。"},
          {"label":"多余","text":"第四个"}
        ]}
        """
        let options = try ScriptDeskService.decodeCraft(reply, job: .replace)
        #expect(options.map(\.text) == ["林晚垂下眼睑，拇指摩挲着香槟杯底座的裂纹。", "林晚的肩膀松下来，往麦克风前迈了半步。", "第四个"])
        let one = try ScriptDeskService.decodeCraft(reply, job: .insert)
        #expect(one.count == 1)
        #expect(throws: (any Error).self) {
            try ScriptDeskService.decodeCraft(#"{"options":[{"label":"x","text":"他暗自决定"}]}"#, job: .insert)
        }
    }

    @Test func aCapsuleRequestCarriesTheLineAndTheLedger() throws {
        var ledger = ScriptLedger()
        ledger.apply([.init(kind: "prop", what: "录音笔", state: "lost", quote: "q")], at: (1, 1))
        let request = ScriptLineCraftRequest(job: .replace, issueID: "a", line: "林晚心中冷笑。",
                                             before: String(repeating: "前", count: 3_000), after: "后")
        let input = try ScriptDeskService.craftInput(request, ledger: ledger, frame: "类型：都市短剧", people: ["林晚"])
        let json = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        #expect(json["job"] as? String == "replace")
        #expect(json["line"] as? String == "林晚心中冷笑。")
        #expect((json["before"] as? String)?.utf16.count == ScriptDeskService.aroundUTF16)
        let props = (json["ledger"] as? [String: Any])?["props"] as? [[String: Any]]
        #expect(props?.first?["state"] as? String == "lost")
        let insert = ScriptLineCraftRequest(job: .insert, issueID: "b", line: "林晚", before: "陆沉\n你说。", after: "林晚\n不。")
        let inserted = try #require(JSONSerialization.jsonObject(
            with: Data(ScriptDeskService.craftInput(insert, ledger: ledger, frame: nil, people: []).utf8)) as? [String: Any])
        #expect(inserted["line"] == nil)
    }

    @Test func theDeskTasksCarryTheMindfulPolicy() {
        for task in [StoryAITask.sceneLedger, .lineCraft] {
            #expect(task.onScriptDesk)
            #expect(!task.readsBoard)
            #expect(task.instruction.contains(MindfulWritingPolicy.instruction))
            #expect(task.instruction.contains("先认清自己的局限"))
        }
        #expect(StoryAITask.lineCraft.writesScreenplayText)
        #expect(StoryAITask.lineCraft.instruction.contains(StoryAITask.screenplayCraft))
        #expect(!StoryAITask.sceneLedger.writesScreenplayText)
        #expect(StoryAITask.sceneLedger.instruction.contains("quote"))
    }

    // MARK: Session

    @Test func anUpdateIsSavedAndCanBeTakenBack() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LockedBundleStore(root: root)
        let session = ScriptDeskSession(store: store)
        let client = DeskClient(reply: #"{"changes":[{"kind":"takes","who":"林晚","what":"录音笔","quote":"林晚握着录音笔"}]}"#)
        let scene = ScriptLedgerScene(episode: 3, scene: 1, text: "林晚握着录音笔走进宴会厅。")
        session.updateLedger(scene, frame: nil, people: ["林晚"], settings: nil, client: client)
        for _ in 0..<100 where session.isSending { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.ledger.props.first?.holder == "林晚")
        #expect(session.lastUpdate?.place == "第3集第1场")
        #expect(client.tasks == [.sceneLedger])
        // Saved, and read back by a session opened later.
        #expect(ScriptDeskSession(store: store).ledger == session.ledger)
        session.undoUpdate()
        #expect(session.ledger.isEmpty)
        #expect(ScriptDeskSession(store: store).ledger.isEmpty)
        // An unreadable file is never written over.
        try store.write("{坏了", to: ScriptDeskSession.path)
        let broken = ScriptDeskSession(store: store)
        #expect(broken.storageProblem != nil)
        broken.edit { $0.props.append(.init(name: "麦克风")) }
        #expect(try store.read(ScriptDeskSession.path) == "{坏了")
    }
}

private final class DeskClient: StoryAICompleting {
    let reply: String
    private(set) var tasks: [StoryAITask] = []

    init(reply: String) { self.reply = reply }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        tasks.append(task)
        return StoryAICompletion(content: reply, usage: .zero, task: task)
    }
}
