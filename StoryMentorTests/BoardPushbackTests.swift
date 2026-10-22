import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// 推回 and 换镜头 on cards, lines, outlines and 资料; answers as the
/// author's own cards; set-aside angles; 约束牌 and 换条件牌; 用旧的词; and
/// the 主题 sentence staying the author's. Controlled or canned replies:
/// these tests never contact a model.
@MainActor @Suite(.serialized)
struct BoardPushbackTests {
    private typealias Card = BoardPushbackSubject.Card

    private static let card = Card(id: UUID(), title: "林舟回到旧站", text: "雨夜，她带着一封没寄出的信。")
    private static let postman = Card(id: UUID(), title: "邮差其实没走", text: "他一直住在站里。")

    private static func board() -> MaterialBoard {
        MaterialBoard(cards: [MaterialBoardCard(title: "类型", text: "悬疑短剧，每集两分钟。", outline: nil)],
                      connections: ["林舟回到旧站 → 邮差其实没走"])
    }

    private static let theme = CreativeStoryMaterial(id: UUID(), group: .theme, kind: "主题", title: "主题",
                                                     status: .current, text: "主题：谎言救不了人。")

    private static func json(_ input: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
    }

    private static func round(_ n: Int, answer: String? = nil) -> BoardPushbackRound {
        BoardPushbackRound(id: UUID(), fingerprint: "f\(n)", before: "旧\(n)", quote: "旧\(n)", quotedCardID: nil,
                           quotedCardTitle: nil, guess: "猜\(n)", question: "问\(n)？", answer: answer,
                           answerCardID: nil, createdAt: .now)
    }

    private static func reply(quote: String, guess: String = "她把信交给了收信人。",
                              question: String = "谁不想让这封信寄到？") -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["quote": quote, "guess": guess, "question": question])
        return String(decoding: data, as: UTF8.self)
    }

    private static func encoded(_ body: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    }

    private static func lens(_ readings: [(String, String, String)], question: String = "哪一种是你要的？") -> String {
        encoded(["readings": readings.map { ["lens": $0.0, "quote": $0.1, "reading": $0.2] }, "question": question])
    }

    // MARK: What is sent

    @Test func aCardGoesWithTheRestOfTheBoardTheMaterialsAndItsLastThreeRounds() throws {
        let earlier = (1...4).map { Self.round($0) } + [Self.round(5, answer: "她把信烧了")]
        let request = BoardPushbackRequest(subject: .init(shape: .card(Self.card)), materials: [Self.theme],
                                           board: Self.board(), earlier: earlier)
        let json = try Self.json(BoardPushbackService.prepare(request).input)
        #expect(json["target"] as? String == "card")
        let card = try #require(json["card"] as? [String: Any])
        #expect(card["title"] as? String == "林舟回到旧站")
        #expect(card["kind"] == nil)
        let story = try #require(json["story"] as? [String: Any])
        #expect((story["board"] as? [[String: Any]])?.compactMap { $0["title"] as? String } == ["类型"])
        #expect(story["connections"] as? [String] == ["林舟回到旧站 → 邮差其实没走"])
        #expect((story["materials"] as? [[String: Any]])?.compactMap { $0["title"] as? String } == ["主题"])
        let sent = try #require(json["earlier"] as? [[String: Any]])
        #expect(sent.compactMap { ($0["guesses"] as? [String])?.first } == ["猜3", "猜4", "猜5"])
        #expect(sent.allSatisfy { $0["kind"] as? String == "pushback" })
        #expect(sent.last?["answer"] as? String == "她把信烧了")
        #expect(sent.last?["before"] as? String == "旧5")
        #expect((json["declined"] as? [Any])?.isEmpty == true)
    }

    @Test func anglesSetAsideElsewhereGoAlongSoTheyAreNotTriedAgain() throws {
        var aside = Self.round(9)
        aside.setAside = true
        var lens = Self.round(10)
        lens.kind = .lens
        lens.readings = [.init(lens: "对手的眼睛", quote: "雨夜", cardID: nil, reading: "可以读成示弱。")]
        let request = BoardPushbackRequest(subject: .init(shape: .card(Self.card)), materials: [], board: MaterialBoard(),
                                           earlier: [lens], declined: [aside])
        let json = try Self.json(BoardPushbackService.prepare(request).input)
        let declined = try #require(json["declined"] as? [[String: Any]])
        #expect(declined.first?["guesses"] as? [String] == ["猜9"])
        let earlier = try #require((json["earlier"] as? [[String: Any]])?.first)
        #expect(earlier["kind"] as? String == "lens")
        #expect(earlier["lenses"] as? [String] == ["对手的眼睛：可以读成示弱。"])
        #expect(earlier["guesses"] == nil)
    }

    @Test func aLineSendsBothCardsAndAnOutlineItsLanesInOrder() throws {
        let link = BoardPushbackSubject(shape: .link(from: Self.card, to: Self.postman, bidirectional: true))
        #expect(link.title == "林舟回到旧站 ↔ 邮差其实没走")
        let sentLink = try #require(Self.json(BoardPushbackService.prepare(
            .init(subject: link, materials: [], board: MaterialBoard(), earlier: [])).input)["link"] as? [String: Any])
        #expect((sentLink["from"] as? [String: Any])?["title"] as? String == "林舟回到旧站")
        #expect((sentLink["to"] as? [String: Any])?["text"] as? String == "他一直住在站里。")
        #expect(sentLink["bidirectional"] as? Bool == true)

        let opening = Card(id: UUID(), title: "雨夜回站", text: "她站在站台上。", pages: "1–2")
        let turn = Card(id: UUID(), title: "信被拆开", text: "", pages: "3–4")
        let outline = BoardPushbackSubject(shape: .outline(episode: 2, lanes: [.init(title: "大纲 1", level: 1, cards: [opening, turn])]))
        let json = try Self.json(BoardPushbackService.prepare(
            .init(subject: outline, materials: [], board: MaterialBoard(), earlier: [])).input)
        #expect(json["target"] as? String == "outline")
        let lanes = try #require((json["outline"] as? [String: Any])?["lanes"] as? [[String: Any]])
        #expect((lanes.first?["cards"] as? [[String: Any]])?.compactMap { $0["title"] as? String } == ["雨夜回站", "信被拆开"])
        #expect((lanes.first?["cards"] as? [[String: Any]])?.first?["pages"] as? String == "1–2")
        // The quote says which card it came from.
        let found = try BoardPushbackService.decode(Self.reply(quote: "信被拆开"), subject: outline)
        #expect(found.card.id == turn.id)
    }

    @Test func aBlankSubjectSendsNothing() {
        let blank = BoardPushbackSubject(shape: .card(Card(id: UUID(), title: "", text: "")))
        #expect(throws: WorkbenchError.self) {
            try BoardPushbackService.prepare(.init(subject: blank, materials: [], board: MaterialBoard(), earlier: []))
        }
        // An empty 主题 table carries only its label; a board card's title is the author's words.
        #expect(BoardPushbackSubject(shape: .card(Card(id: UUID(), title: "主题", text: "", kind: "主题"))).isBlank)
        #expect(!BoardPushbackSubject(shape: .card(Card(id: UUID(), title: "她撕了信", text: ""))).isBlank)
    }

    // MARK: What is shown

    @Test func aReplyMustQuoteTheSubjectAskAndLeaveTheAnswerToTheAuthor() throws {
        let subject = BoardPushbackSubject(shape: .card(Self.card))
        let parsed = try BoardPushbackService.decode(Self.reply(quote: "「一封 没寄出的信」"), subject: subject)
        #expect(parsed.quote == "一封 没寄出的信")
        #expect(parsed.card.id == Self.card.id)
        for content in [Self.reply(quote: "一封寄出的信"),
                        Self.reply(quote: "雨夜", question: "比如让邮差先拆开信？"),
                        Self.reply(quote: "雨夜", question: "让邮差先开口。"),
                        Self.reply(quote: "雨夜", guess: String(repeating: "长", count: 200)),
                        #"{"quote":"雨夜","guess":"她哭了。"}"#] {
            #expect(throws: WorkbenchError.self) { try BoardPushbackService.decode(content, subject: subject) }
        }
    }

    @Test func aFewLikelyPathsAndWhatTheAuthorTookForGrantedButNoVerdict() throws {
        let subject = BoardPushbackSubject(shape: .card(Self.card))
        let parsed = try BoardPushbackService.decode(Self.encoded([
            "quote": "雨夜", "guesses": ["她把信交给了收信人。", "信在雨里湿透了。"],
            "assumption": ["quote": "没寄出的信", "note": "默认这封信只能由她来寄。"],
            "question": "谁不想让这封信寄到？"]), subject: subject)
        #expect(parsed.guesses == ["她把信交给了收信人。", "信在雨里湿透了。"])
        #expect(parsed.assumption?.quote == "没寄出的信")
        #expect(parsed.assumption?.card.id == Self.card.id)
        // An assumption not on the author's words is dropped; the rest still shows.
        let unanchored = try BoardPushbackService.decode(Self.encoded([
            "quote": "雨夜", "guesses": ["她哭了。"], "assumption": ["quote": "邮差", "note": "默认邮差走了。"],
            "question": "谁先离开？"]), subject: subject)
        #expect(unanchored.assumption == nil)
        #expect(try BoardPushbackService.decode(Self.encoded([
            "quote": "雨夜", "guesses": ["她哭了。"], "assumption": NSNull(), "question": "谁先离开？"]),
            subject: subject).assumption == nil)
        for content in [Self.encoded(["quote": "雨夜", "guesses": ["这一拍很老套，观众早猜到了。"], "question": "谁先离开？"]),
                        Self.encoded(["quote": "雨夜", "guesses": [], "question": "谁先离开？"])] {
            #expect(throws: WorkbenchError.self) { try BoardPushbackService.decode(content, subject: subject) }
        }
    }

    /// One slip does not throw a whole reply away: what keeps the rules shows.
    @Test func whatKeepsTheRulesStillShows() throws {
        let subject = BoardPushbackSubject(shape: .card(Self.card))
        // Past three paths, three show; a path that passes a verdict is left out.
        let many = try BoardPushbackService.decode(Self.encoded([
            "quote": "雨夜", "guesses": ["一", "这一拍很老套。", "二", "三", "四"], "question": "谁先离开？"]), subject: subject)
        #expect(many.guesses == ["一", "二", "三"])
        // A question without its mark gets one; an example after it is cut off.
        #expect(try BoardPushbackService.decode(Self.reply(quote: "雨夜", question: "谁先离开"), subject: subject)
            .question == "谁先离开？")
        #expect(try BoardPushbackService.decode(Self.reply(quote: "雨夜", question: "谁先离开？比如邮差？"), subject: subject)
            .question == "谁先离开？")
        // A comma swapped or an ellipsis in the middle: the words are still the author's, in order.
        let card = Card(id: UUID(), title: "雨夜回站", text: "她在雨里等了一夜，手里攥着那封没寄出的信。")
        let loose = BoardPushbackSubject(shape: .card(card))
        #expect(try BoardPushbackService.decode(Self.reply(quote: "她在雨里等了一夜,手里攥着"), subject: loose).card.id == card.id)
        #expect(try BoardPushbackService.decode(Self.reply(quote: "她在雨里……没寄出的信"), subject: loose).card.id == card.id)
        #expect(throws: WorkbenchError.self) {
            try BoardPushbackService.decode(Self.reply(quote: "没寄出的信……她在雨里"), subject: loose)
        }
        // A lens that breaks a rule is left out while two remain.
        let link = BoardPushbackSubject(shape: .link(from: Self.card, to: Self.postman, bidirectional: false))
        let lens = try BoardPushbackService.decodeLens(Self.lens([
            ("对手的眼睛", "住在站里", "从邮差看，他不是躲着，是在守着什么。"),
            ("当成威胁", "雨夜", "建议把雨夜改成白天。"),
            ("当成回忆", "没寄出的信", "当成回忆读，信早就寄出过一次。")]), subject: link)
        #expect(lens.readings.map(\.lens) == ["对手的眼睛", "当成回忆"])
    }

    /// A reply that breaks the rules is asked for again once before the author hears of it.
    @Test func aSlipIsAskedForAgainOnce() async throws {
        let subject = BoardPushbackSubject(shape: .card(Self.card))
        let request = BoardPushbackRequest(subject: subject, materials: [], board: MaterialBoard(), earlier: [])
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = SlippingClient(replies: [Self.reply(quote: "不在卡上的话"), Self.reply(quote: "雨夜")])
        let round = try await BoardPushbackService.respond(request, store: store, client: client, requestID: UUID())
        #expect(round.quote == "雨夜")
        #expect(client.calls == 2)
        let stubborn = SlippingClient(replies: [Self.reply(quote: "不在卡上的话"), Self.reply(quote: "还是不在")])
        await #expect(throws: WorkbenchError.self) {
            try await BoardPushbackService.respond(request, store: store, client: stubborn, requestID: UUID())
        }
        #expect(stubborn.calls == 2)
    }

    @Test func aLensReadsTheAuthorsOwnWordsTwoOrThreeWaysWithoutAdvice() throws {
        let subject = BoardPushbackSubject(shape: .link(from: Self.card, to: Self.postman, bidirectional: false))
        let parsed = try BoardPushbackService.decodeLens(Self.lens([
            ("对手的眼睛", "住在站里", "从邮差看，他不是躲着，是在守着什么。"),
            ("当成威胁", "没寄出的信", "当成威胁读，这封信是她留的后手。")]), subject: subject)
        #expect(parsed.readings.map(\.cardID) == [Self.postman.id, Self.card.id])
        #expect(parsed.question == "哪一种是你要的？")
        for content in [Self.lens([("对手的眼睛", "住在站里", "可以读成守候。")]),
                        Self.lens([("对手的眼睛", "住在站里", "可以读成守候。"), ("对手的眼睛", "雨夜", "可以读成等待。")]),
                        Self.lens([("对手的眼睛", "住在站里", "建议把他改成站长。"), ("当成威胁", "雨夜", "可以读成警告。")]),
                        Self.lens([("对手的眼睛", "不在卡上的话", "可以读成守候。"), ("当成威胁", "雨夜", "可以读成警告。")]),
                        Self.lens([("对手的眼睛", "住在站里", "可以读成守候。"), ("当成威胁", "雨夜", "可以读成警告。")],
                                  question: "比如让他先开口？")] {
            #expect(throws: WorkbenchError.self) { try BoardPushbackService.decodeLens(content, subject: subject) }
        }
    }

    // MARK: Rounds

    @Test func roundsAreSavedWithTheProjectAndAnUnreadableRecordIsLeftAlone() async throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let session = BoardPushbackSession(store: store)
        let client = PushbackClient()
        let target = BoardPushbackTarget.card(Self.card.id)
        func push() async throws {
            session.push(target, settings: nil, client: client) {
                (store, BoardPushbackSubject(shape: .card(Self.card)), [Self.theme], Self.board())
            }
            try await Self.finish(session)
        }
        try await push()
        try await push()
        #expect(session.rounds[target]?.count == 2)
        // The second round carried the first.
        #expect((try Self.json(#require(client.inputs.last))["earlier"] as? [[String: Any]])?.count == 1)
        let first = try #require(session.rounds[target]?.first)
        let answerID = UUID()
        session.noteAnswer("她把信烧了", cardID: answerID, round: first.id, on: target)

        // 换镜头 shares the record; setting a round aside is saved and goes
        // along with rounds elsewhere on the board.
        session.push(target, kind: .lens, settings: nil, client: client) {
            (store, BoardPushbackSubject(shape: .card(Self.card)), [], MaterialBoard())
        }
        try await Self.finish(session)
        let lens = try #require(session.latest(target))
        #expect(lens.isLens)
        #expect(lens.readings?.count == 2)
        session.setAside(lens.id, on: target, true)
        let elsewhere = BoardPushbackTarget.card(UUID())
        #expect(session.declined(besides: elsewhere).map(\.id) == [lens.id])
        #expect(session.declined(besides: target).isEmpty)

        let reopened = BoardPushbackSession(store: store)
        #expect(reopened.rounds[target]?.count == 3)
        #expect(reopened.rounds[target]?.first?.answer == "她把信烧了")
        #expect(reopened.rounds[target]?.first?.answerCardID == answerID)
        #expect(reopened.latest(target)?.isSetAside == true)
        #expect(reopened.latest(target)?.readings == lens.readings)
        reopened.prune(keepingCards: [], links: [])
        #expect(BoardPushbackSession(store: store).rounds.isEmpty)

        // A read that fails sends nothing and says so on the subject.
        session.push(target, settings: nil, client: client) { throw WorkbenchError.message("读不到") }
        #expect(session.errors[target] == "读不到")
        #expect(client.inputs.count == 3)

        let url = try store.url(BoardPushbackSession.path)
        try Data("不是 JSON".utf8).write(to: url)
        let unreadable = BoardPushbackSession(store: store)
        #expect(unreadable.storageProblem != nil)
        unreadable.push(target, settings: nil, client: client) {
            (store, BoardPushbackSubject(shape: .card(Self.card)), [], MaterialBoard())
        }
        try await Self.finish(unreadable)
        #expect(String(decoding: try Data(contentsOf: url), as: UTF8.self) == "不是 JSON")
    }

    @Test func onTheBoardAnswersAreTheAuthorsCardsAndConstraintsSitBesideTheirCard() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let project = StoryProject(title: "推回")
        context.insert(project)
        defer { if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) } }
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context, editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)

        let cardID = controller.addBeat(episode: 1)
        controller.editText(cardID, title: "林舟回到旧站")
        controller.editText(cardID, body: "雨夜，她带着一封没寄出的信。")
        #expect(controller.flushTextEdits())
        #expect(controller.pushbackSubject(.outline(1))?.cards.map(\.id) == [cardID])

        controller.pushBack(.card(cardID), settings: AISettingsStore())
        #expect(controller.materialPanel == .pushback(.card(cardID)))
        try await Self.finish(controller.pushbacks, wait: 4)
        let round = try #require(controller.pushbacks.latest(.card(cardID)))
        #expect(round.quote == "林舟回到旧站")

        let answerID = try #require(controller.answerPushback(round, on: .card(cardID), with: "她先撕了信\n雨还在下"))
        let answer = try #require(controller.plan.beats.first { $0.id == answerID })
        #expect(answer.title == "她先撕了信")
        #expect(answer.body == "雨还在下")
        #expect(controller.plan.connections.contains { $0.sourceID == cardID && $0.targetID == answerID })
        let card = try #require(controller.plan.beats.first { $0.id == cardID })
        #expect(!answer.boardFrame.intersects(card.boardFrame))
        #expect(controller.pushbacks.latest(.card(cardID))?.answerCardID == answerID)
        // One answer per round; ⌘Z takes the card and its line back and
        // opens the question again, redo answers it again.
        let answered = try #require(controller.pushbacks.latest(.card(cardID)))
        #expect(controller.answerCard(of: answered) == answerID)
        #expect(controller.answerPushback(answered, on: .card(cardID), with: "再来") == nil)
        controller.undo()
        #expect(!controller.plan.beats.contains { $0.id == answerID })
        #expect(controller.answerCard(of: answered) == nil)
        controller.redo()
        #expect(controller.answerCard(of: answered) == answerID)
        controller.undo()
        let againID = try #require(controller.answerPushback(answered, on: .card(cardID), with: "她把信寄了"))
        #expect(controller.pushbacks.latest(.card(cardID))?.answerCardID == againID)
        controller.undo()

        let constraintID = try #require(controller.drawConstraint(for: cardID))
        let constraint = try #require(controller.plan.beats.first { $0.id == constraintID })
        #expect(constraint.title == ScreenplayConstraintDeck.title)
        #expect(ScreenplayConstraintDeck.cards.contains(constraint.body))
        let line = try #require(controller.plan.connections.first { $0.sourceID == constraintID && $0.targetID == cardID })
        #expect(controller.pushbackSubject(.link(line.id)).map { $0.cards.map(\.id) } == [constraintID, cardID])

        // 换个条件 sits beside the card too; neither deck's card is counted as the author's words.
        let conditionID = try #require(controller.drawCondition(for: cardID))
        let condition = try #require(controller.plan.beats.first { $0.id == conditionID })
        #expect(condition.title == ScreenplayConstraintDeck.conditionTitle)
        #expect(ScreenplayConstraintDeck.conditions.contains(condition.body))
        #expect(controller.plan.connections.contains { $0.sourceID == conditionID && $0.targetID == cardID })
        #expect(!controller.wornWordSources().sources.contains { $0.id == conditionID || $0.id == constraintID })
        #expect(controller.wornWordSources().sources.contains { $0.id == cardID })

        // 换镜头 opens the same panel; a round set aside can be taken back.
        controller.changeLens(.card(cardID), settings: AISettingsStore())
        try await Self.finish(controller.pushbacks, wait: 4)
        let lens = try #require(controller.pushbacks.latest(.card(cardID)))
        #expect(lens.isLens)
        #expect(controller.materialPanel == .pushback(.card(cardID)))
        controller.setAside(lens, on: .card(cardID))
        #expect(controller.pushbacks.latest(.card(cardID))?.isSetAside == true)
        controller.setAside(try #require(controller.pushbacks.latest(.card(cardID))), on: .card(cardID))
        #expect(controller.pushbacks.latest(.card(cardID))?.isSetAside == false)

        // Reopened, the project's rounds are there; those on deleted cards are not.
        controller.deleteBeat(cardID)
        let reopened = ScreenplayPlanningController(session: session)
        #expect(reopened.pushbacks.rounds[.card(cardID)] == nil)
    }

    @Test func theDeckDealsWhatIsNotOnTheBoardYet() {
        var generator = SystemRandomNumberGenerator()
        let onBoard = Set(ScreenplayConstraintDeck.cards.dropLast())
        #expect(ScreenplayConstraintDeck.draw(excluding: onBoard, using: &generator) == ScreenplayConstraintDeck.cards.last)
        // Once every card is out, any card comes again.
        let all = Set(ScreenplayConstraintDeck.cards)
        #expect(all.contains(ScreenplayConstraintDeck.draw(excluding: all, using: &generator)))
        let conditions = Set(ScreenplayConstraintDeck.conditions.dropFirst())
        #expect(ScreenplayConstraintDeck.draw(from: .conditions, excluding: conditions, using: &generator)
                == ScreenplayConstraintDeck.conditions.first)
    }

    // MARK: 用旧的词

    @Test func wornWordsAreTheAuthorsRepeatedDescriptionsNotNamesLabelsOrFiller() {
        let first = UUID()
        let second = UUID()
        let sources: [WornWords.Source] = [
            .init(id: first, title: "雨夜", text: "她低下头。林舟低下头，看了一眼窗外。\n动机：她想低下头"),
            .init(id: second, title: "邮差", text: "他低下头，看了一眼表。他们的时候。他们的时候。他们的时候。"),
            .init(id: nil, title: "本集正文", text: "林舟林舟林舟。看了一眼。He looked away. She looked away. They looked away."),
        ]
        let found = WornWords.find(in: sources, ignoring: ["林舟"])
        let texts = found.map(\.text)
        #expect(texts.first == "低下头")
        #expect(found.first?.count == 4)
        #expect(found.first?.places.map(\.id) == [first, second])
        #expect(found.first?.places.first?.count == 3)
        #expect(texts.contains("看了一眼"))
        #expect(texts.contains("looked away"))
        // A shorter piece of a phrase that is kept does not show again.
        #expect(!texts.contains("看了一"))
        // Names, field labels and filler such as 的时候 are not descriptions.
        #expect(!texts.contains { $0.contains("林舟") || $0.contains("动机") || $0.contains("时候") })
        #expect(WornWords.find(in: [.init(id: nil, title: "", text: "低下头，低下头。")]).isEmpty)
    }

    // MARK: 主题 stays the author's

    @Test func anEmptyThemeColumnIsNotFilledWithASentenceNobodyWrote() {
        func request(text: String, board: [MaterialBoardCard] = []) -> MaterialWritingRequest {
            MaterialWritingRequest(entryID: UUID(), area: .theme, title: "主题", text: text, scope: .init(kind: .fill),
                                   instruction: "", notes: [], conversation: [], currentProposal: nil, materials: [],
                                   board: MaterialBoard(cards: board))
        }
        let invented = MaterialWritingReply(reply: "补了主题。", proposal: "主题：爱能战胜一切\n怎样呈现：雨夜的站台")
        let stripped = MaterialWritingService.keepingTheAuthorsTheme(invented, request: request(text: "怎样呈现：雨夜"))
        #expect(StoryForm.parse(stripped.proposal ?? "", as: .theme)["主题"].isEmpty)
        #expect(StoryForm.parse(stripped.proposal ?? "", as: .theme)["怎样呈现"] == "雨夜的站台")
        #expect(stripped.reply.contains("留给你自己写"))
        // The author's own words may go into the column; an author's sentence may be reworked.
        let ownCard = MaterialBoardCard(title: "我想说的", text: "爱能战胜一切", outline: nil)
        #expect(MaterialWritingService.keepingTheAuthorsTheme(invented, request: request(text: "", board: [ownCard])) == invented)
        #expect(MaterialWritingService.keepingTheAuthorsTheme(invented, request: request(text: "主题：爱会输")) == invented)
        // No table offers a one-tap request that writes it for the author.
        #expect(StoryPillar.allCases.allSatisfy { $0.quickAsks.isEmpty })
        #expect(StoryPillar.theme.quickChecks.allSatisfy { $0.instruction.contains("proposal 必须为 null") })
    }

    @Test func thePushbackInstructionCarriesTheMindfulPolicy() {
        let instruction = StoryAITask.boardPushback.instruction
        #expect(instruction.contains("推回"))
        #expect(instruction.contains("Ellen J. Langer"))
        let lens = StoryAITask.boardLens.instruction
        #expect(lens.contains("换镜头"))
        #expect(lens.contains("Ellen J. Langer"))
        #expect(lens.contains("可以读成"))
        #expect(StoryAITask.materialWriting.instruction.contains("「主题」栏那句判断属于作者"))
    }

    private static func finish(_ session: BoardPushbackSession, wait seconds: Double = 3) async throws {
        let deadline = Date.now.addingTimeInterval(seconds)
        while session.isSending, Date.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!session.isSending, "The controlled pushback did not finish.")
    }
}

@MainActor
private final class SlippingClient: StoryAICompleting {
    private var replies: [String]
    private(set) var calls = 0

    init(replies: [String]) { self.replies = replies }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        calls += 1
        let content = replies.isEmpty ? "" : replies.removeFirst()
        return StoryAICompletion(content: content, usage: .zero, task: task)
    }
}

@MainActor
private final class PushbackClient: StoryAICompleting {
    var inputs: [String] = []

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        #expect(task == .boardPushback || task == .boardLens)
        inputs.append(input)
        let body: [String: Any] = task == .boardLens
            ? ["readings": [["lens": "对手的眼睛", "quote": "雨夜", "reading": "从对手看，雨夜是她挑的时机。"],
                            ["lens": "当成回忆", "quote": "没寄出的信", "reading": "当成回忆读，信早就寄出过一次。"]],
               "question": "这封信，在谁的记忆里？"]
            : ["quote": "雨夜", "guess": "她在站台等到了收信人。", "question": "雨停之前，谁先离开？"]
        let data = try JSONSerialization.data(withJSONObject: body)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }
}
