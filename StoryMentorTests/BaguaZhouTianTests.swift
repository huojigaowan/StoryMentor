import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor @Suite(.serialized)
struct BaguaZhouTianTests {
    @Test func hexagramTableCoversSixtyFourWithoutGaps() {
        let entries = BaguaHexagramTable.entries
        #expect(entries.count == 64)
        #expect(Set(entries.map(\.ordinal)) == Set(1...64))
        #expect(Set(entries.map { "\($0.upper.rawValue)\($0.lower.rawValue)" }).count == 64)
        #expect(Set(entries.map(\.name)).count == 64)

        // 通行本次序的几处锚点
        #expect(BaguaHexagram(upper: .qian, lower: .qian).ordinal == 1)
        #expect(BaguaHexagram(upper: .kan, lower: .zhen).fullName == "水雷屯")
        #expect(BaguaHexagram(upper: .kun, lower: .qian).fullName == "地天泰")
        #expect(BaguaHexagram(upper: .li, lower: .kan).fullName == "火水未济")
        #expect(BaguaHexagram(upper: .kan, lower: .li).ordinal == 63)
        #expect(BaguaHexagram(upper: .li, lower: .li).fullName == "离为火")
    }

    @Test func divinationIsReproducibleAndUsesSixSevenEightNine() {
        let first = BaguaDivination.lines(seed: "一个人要在三天内把旧账递到公堂")
        let second = BaguaDivination.lines(seed: "一个人要在三天内把旧账递到公堂")
        #expect(first == second)
        #expect(first.count == 6)
        #expect(Set(first.map(\.rawValue)).isSubset(of: Set([6, 7, 8, 9])))

        let others = (0..<8).map { BaguaDivination.lines(seed: "另一件事-" + String($0)) }
        #expect(others.contains(where: { $0 != first }))
    }

    @Test func divinationDistributionStaysNearTheOldStalkCounts() {
        var counts: [Int: Int] = [:]
        for index in 0..<400 {
            for line in BaguaDivination.lines(seed: "起卦-\(index)") {
                counts[line.rawValue, default: 0] += 1
            }
        }
        let oldYang = counts[9] ?? 0
        let oldYin = counts[6] ?? 0
        let youngYang = counts[7] ?? 0
        let youngYin = counts[8] ?? 0

        // 大衍筮法：老阳、少阴各约 3/8、3/8，少阳 2/8，老阴 1/8
        #expect(youngYang > oldYang)
        #expect(youngYin > oldYin)
        #expect(youngYang + youngYin > oldYang + oldYin)
        #expect(oldYin > 0)
    }

    @Test func fourImagesDerivedFromTheSameSixLines() {
        // 水雷屯：自下而上 阳阴阴 阴阳阴
        let lines: [BaguaYaoKind] = [.shaoYang, .shaoYin, .shaoYin, .shaoYin, .shaoYang, .shaoYin]
        let cast = BaguaCast(seed: "屯", castAt: Date(), lines: lines)

        #expect(cast.primary.fullName == "水雷屯")
        #expect(cast.reversedHexagram.fullName == "山水蒙")   // 综卦：上下颠倒
        #expect(cast.opposite.fullName == "火风鼎")           // 错卦：六爻皆反
        #expect(cast.nuclear.isValid)                          // 互卦：二三四 / 三四五
        #expect(cast.movingLines.isEmpty)

        // 乾卦六爻皆阳：错为坤，互仍为乾
        let qian = BaguaCast(seed: "乾", castAt: Date(), lines: Array(repeating: .shaoYang, count: 6))
        #expect(qian.primary.fullName == "乾为天")
        #expect(qian.opposite.fullName == "坤为地")
        #expect(qian.nuclear.fullName == "乾为天")
        #expect(qian.reversedHexagram.fullName == "乾为天")
    }

    @Test func movingLineTurnsTheRelatingHexagram() {
        // 老阳动则变阴
        var lines: [BaguaYaoKind] = [.shaoYang, .shaoYang, .shaoYang, .shaoYang, .shaoYang, .laoYang]
        let cast = BaguaCast(seed: "动", castAt: Date(), lines: lines)
        #expect(cast.movingLines == [6])
        #expect(cast.relating.upper == .dui)   // 上爻由阳变阴：乾 → 兑
        lines[5] = .shaoYang
        #expect(BaguaCast(seed: "静", castAt: Date(), lines: lines).relating == BaguaCast(seed: "静", castAt: Date(), lines: lines).primary)
    }

    @Test func zhouTianOrderIsTheOneFromShuoGua() {
        #expect(BaguaZhouTian.order == [.zhen, .xun, .li, .kun, .dui, .qian, .kan, .gen])
        #expect(BaguaZhouTian.folds.count == 8)
        #expect(BaguaZhouTian.folds.map(\.trigram) == BaguaZhouTian.order)
        #expect(BaguaZhouTian.folds.first?.messageHexagram.contains("大壮") == true)
        #expect(BaguaZhouTian.folds.first(where: { $0.trigram == .kan })?.messageHexagram.contains("复") == true)
        #expect(BaguaZhouTian.folds.last?.trigram == .gen)
        #expect(BaguaZhouTian.folds.last?.messageHexagram.contains("泰") == true)
    }

    @Test func fiveElementsFollowTheJingFangEightPalaces() {
        #expect(BaguaTrigram.qian.wuXing == .jin)
        #expect(BaguaTrigram.dui.wuXing == .jin)
        #expect(BaguaTrigram.zhen.wuXing == .mu)
        #expect(BaguaTrigram.xun.wuXing == .mu)
        #expect(BaguaTrigram.kan.wuXing == .shui)
        #expect(BaguaTrigram.li.wuXing == .huo)
        #expect(BaguaTrigram.gen.wuXing == .tu)
        #expect(BaguaTrigram.kun.wuXing == .tu)

        #expect(BaguaWuXing.jin.generates == .shui)
        #expect(BaguaWuXing.shui.generatedBy == .jin)
        #expect(BaguaWuXing.jin.overcomes == .mu)
        #expect(BaguaWuXing.mu.overcomeBy == .jin)
    }

    @Test func sixRelationsAreReadFromTheYongShen() {
        let yong = BaguaYongShen(trigram: .zhen, subject: "所问之事", fear: "所惧", support: "所恃")
        #expect(yong.relation(of: .zhen) == "比肩")
        #expect(yong.relation(of: .xun) == "比肩")
        #expect(yong.relation(of: .kan) == "原神")     // 水生木
        #expect(yong.relation(of: .qian) == "忌神")    // 金克木
        #expect(yong.relation(of: .li) == "泄神")      // 木生火
        #expect(yong.relation(of: .kun) == "仇神")     // 木克土：也是克原神者
    }

    @Test func foldParserForcesTheProgramOrder() throws {
        // 模型把两折的卦写反了，也必须按程序定死的次序落回
        let json = """
        {"folds":[
          {"index":2,"trigramRaw":"震","title":"乱序","guanMu":"A","action":"B","reversal":"C"},
          {"index":1,"trigramRaw":"巽","title":"乱序","guanMu":"D","action":"E","reversal":"F"}
        ]}
        """
        let folds = try BaguaRitualService.parseFolds(from: json)
        #expect(folds.count == 8)
        #expect(folds.map(\.trigramRaw) == BaguaZhouTian.order.map(\.rawValue))
        #expect(folds[0].guanMu == "D")
        #expect(folds[1].guanMu == "A")
    }

    @Test func oracleParserReadsTheYongShenTrigram() throws {
        let json = """
        {"image":"水在雷上","yongShenTrigram":"震","yongShen":"用神取震","jiShen":"忌神为坎",
         "yuanShen":"原神为巽","mainBrain":"一人一事","yangCore":"阳","yinCore":"阴",
         "coreTension":"相摩","shiWei":"动在二爻","verdict":"势塞而可通"}
        """
        let oracle = try BaguaRitualService.parseOracle(from: json)
        #expect(oracle.yongShenTrigramRaw == "震")
        #expect(oracle.mainBrain == "一人一事")
        #expect(oracle.verdict == "势塞而可通")
        #expect(oracle.unverifiedQuotes == nil)
    }

    /// 种子只用所问何事与五问的回答：改一句话不换卦。
    @Test func seedIsBuiltFromTheAskedMatter() {
        let answers = [
            BaguaRitualAnswer(question: "所问何事", answer: "一个人替死者讨账"),
            BaguaRitualAnswer(question: "所惧何物", answer: "失去唯一还信他的人")
        ]
        let seed = BaguaRitualService.seed(invocation: "旧账该不该递", answers: answers)
        #expect(seed.contains("旧账该不该递"))
        #expect(seed.contains("替死者讨账"))
        #expect(seed == BaguaRitualService.seed(invocation: "旧账该不该递", answers: answers))
        #expect(seed != BaguaRitualService.seed(invocation: "旧账该不该递", answers: answers, salt: 7))
        #expect(BaguaRitualService.seed(answers: []) == "未问之事")
    }

    @Test func ritualPromptsCarryTheRealDoctrine() {
        let oracle = StoryAITask.baguaOracle.instruction
        #expect(oracle.contains("帝出乎震"))
        #expect(oracle.contains("互卦"))
        #expect(oracle.contains("错卦"))
        #expect(oracle.contains("十二消息卦"))

        let arc = StoryAITask.baguaArc.instruction
        #expect(arc.contains("震（东、卯、春分"))
        #expect(arc.contains("一阳来复"))

        let inquiry = StoryAITask.baguaInquiry.instruction
        #expect(inquiry.contains("用神"))
        #expect(inquiry.contains("五问"))

        #expect(StoryAITask.baguaWorld.isBaguaRitual)
        #expect(StoryAITask.baguaWorld.instruction.contains("三才"))
        #expect(StoryAITask.baguaStaging.isBaguaRitual)
        #expect(StoryAITask.baguaEpisodes.isBaguaRitual)
        #expect(!StoryAITask.boardGlance.isBaguaRitual)
    }

    @Test func stagedPipelineRunsOfflineWithThePreviewClient() async throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = CreativePreviewClient()

        var plan = ScreenplayStoryPlan()
        plan.beats = [ScreenplayBeat(title: "旧账", body: "一页写着他自己名字的账")]

        let invocation = "一页写着我名字的旧账，该不该递上去"
        let questions = try await BaguaRitualService.inquire(
            plan: plan, frame: "民国 · 公堂戏", invocation: invocation,
            previous: [], store: store, client: client
        )
        #expect(questions.count == 5)
        #expect(questions.allSatisfy { $0.options.count == 3 })

        let answers = questions.map { BaguaRitualAnswer(question: $0.question, answer: $0.options.first ?? "") }
        let cast = BaguaDivination.cast(seed: BaguaRitualService.seed(invocation: invocation, answers: answers))
        #expect(cast.lines.count == 6)

        let oracle = try await BaguaRitualService.readOracle(
            cast: cast, plan: plan, frame: nil, answers: answers, store: store, client: client
        )
        #expect(oracle.yongShenTrigramRaw == "震")

        let world = try await BaguaRitualService.castWorld(
            cast: cast, oracle: oracle, plan: plan, frame: "时代与世界：民国，江南小城",
            answers: answers, existing: nil, store: store, client: client
        )
        #expect(!world.isEmpty)

        let personas = try await BaguaRitualService.castPersonas(
            cast: cast, oracle: oracle, world: world, plan: plan, frame: nil, answers: answers,
            existing: [], store: store, client: client
        )
        #expect(!personas.isEmpty)

        let folds = try await BaguaRitualService.castArc(
            cast: cast, oracle: oracle, personas: personas, world: world, plan: plan, frame: nil,
            existing: [], store: store, client: client
        )
        #expect(folds.count == 8)
        #expect(folds.map(\.trigramRaw) == BaguaZhouTian.order.map(\.rawValue))

        let stagings = try await BaguaRitualService.castStaging(
            folds: folds, oracle: oracle, personas: personas, world: world, episodeCount: 10,
            plan: plan, frame: nil, store: store, client: client
        )
        #expect(!stagings.isEmpty)

        let result = try await BaguaRitualService.castEpisodes(
            BaguaRitualService.EpisodeRequest(total: 3, folds: folds, stagings: stagings, oracle: oracle,
                                              personas: personas, cast: cast, world: world),
            plan: plan, frame: nil, store: store, client: client
        )
        let episodes = result.episodes
        #expect(result.missing.isEmpty)
        #expect(episodes.count == 3)
        #expect(episodes.map(\.episode) == [1, 2, 3])
        #expect(episodes[0].title.contains("惊雷"))
        #expect(episodes[1].title.contains("哑巷"))
        // 集归何折由程序定：三集切八折
        #expect(episodes.map(\.foldSpan) == [1...3, 4...6, 7...8])
    }

    /// 主脑写进一句话卡：一句话空着时主脑就是这一句；作者写了自己的，原句不动，下面加一行；
    /// 重写只换那一行；作者改过那一行，不覆盖。
    @Test func adoptingTheMainBrainKeepsTheAuthorsSentence() throws {
        let rig = try BaguaRig()
        defer { rig.cleanup() }
        let controller = rig.controller

        controller.baguaRitualSession.oracle = BaguaFixture.oracle(mainBrain: "做空自己的性命换取全盘爆仓")
        controller.baguaRitualSession.cast = BaguaCast(seed: "test", castAt: Date(), lines: Array(repeating: .shaoYang, count: 6))
        #expect(!controller.isBaguaMainBrainAdopted)

        controller.adoptBaguaRitualMainBrain()
        #expect(controller.isBaguaMainBrainAdopted)
        let premise = try #require(controller.plan.premise)
        #expect(premise.role == .premise)
        #expect(premise.body == "做空自己的性命换取全盘爆仓")

        rig.setPremise("一个交易员押上性命做空")
        controller.adoptBaguaRitualMainBrain()
        #expect(controller.plan.premise?.body == "一个交易员押上性命做空\n主脑：做空自己的性命换取全盘爆仓")
        controller.adoptBaguaRitualMainBrain()
        #expect(controller.plan.premise?.body == "一个交易员押上性命做空\n主脑：做空自己的性命换取全盘爆仓")

        controller.baguaRitualSession.oracle?.mainBrain = "他押上的是别人的命"
        controller.adoptBaguaRitualMainBrain()
        #expect(controller.plan.premise?.body == "一个交易员押上性命做空\n主脑：他押上的是别人的命")
        #expect(controller.isBaguaMainBrainAdopted)

        rig.setPremise("一个交易员押上性命做空\n主脑：我自己的说法")
        controller.baguaRitualSession.oracle?.mainBrain = "又一种主脑"
        controller.adoptBaguaRitualMainBrain()
        #expect(controller.plan.premise?.body == "一个交易员押上性命做空\n主脑：我自己的说法")
        #expect(controller.baguaRitualSession.adoptionNotes.contains { $0.contains("主脑") })
    }
}

private extension BaguaHexagram {
    var isValid: Bool { ordinal >= 1 && ordinal <= 64 }
}

@MainActor @Suite(.serialized)
struct BaguaRitualSessionTests {
    @Test func answersAreAddedReplacedAndCleared() {
        let session = BaguaRitualSession()
        let question = BaguaRitualQuestion(question: "所问何事", options: ["甲", "乙", "丙"], note: "定用神")

        #expect(session.answer(for: question).isEmpty)
        session.setAnswer("甲", for: question)
        #expect(session.answer(for: question) == "甲")

        session.setAnswer("乙", for: question)
        #expect(session.answers.count == 1)
        #expect(session.answer(for: question) == "乙")

        session.setAnswer("   ", for: question)
        #expect(session.answers.isEmpty)
    }

    @Test func castingIsStableForTheSameAskedMatter() {
        let session = BaguaRitualSession()
        session.invocation = "一页写着我名字的旧账，该不该递上去"
        session.setAnswer("甲", for: BaguaRitualQuestion(question: "所问何事", options: [], note: ""))

        session.castHexagram()
        let first = session.cast?.lines
        let unsaltedSeed = session.cast?.seed
        #expect(first?.count == 6)

        session.castHexagram()
        #expect(session.cast?.lines == first)
        #expect(session.cast?.seed == unsaltedSeed)

        session.castHexagram(salt: 99)
        #expect(session.cast?.seed != unsaltedSeed)
    }

    @Test func recastingKeepsWhatTheAuthorEdited() {
        let session = BaguaRitualSession()
        session.invocation = "旧账"
        session.castHexagram()
        var personas = BaguaFixture.personas()
        personas[0].authorEdited = true
        session.personas = personas
        var folds = BaguaFixture.folds()
        folds[3].authorEdited = true
        session.folds = folds
        session.oracle = BaguaFixture.oracle()

        session.castHexagram(salt: 5)
        #expect(session.oracle == nil)
        #expect(session.personas.map(\.name) == ["陈砚"])
        #expect(session.folds.map(\.index) == [4])
    }

    @Test func applyingARecordRestoresEveryStage() {
        let cast = BaguaDivination.cast(seed: "一页旧账")
        let record = BaguaRitualRecord(
            invocation: "一页旧账",
            seed: "一页旧账",
            cast: cast,
            answers: [BaguaRitualAnswer(question: "所问何事", answer: "替死者讨账")],
            oracle: BaguaOracleReading(
                image: "水在雷上",
                yongShenTrigramRaw: "震",
                yongShen: "用神取震",
                jiShen: "忌神为坎",
                yuanShen: "原神为巽",
                mainBrain: "一人一事",
                yangCore: "阳",
                yinCore: "阴",
                coreTension: "相摩",
                shiWei: "动在二爻",
                verdict: "势塞而可通"
            ),
            personas: [],
            folds: [],
            stagings: []
        )

        let session = BaguaRitualSession()
        session.apply(record)
        #expect(session.invocation == "一页旧账")
        #expect(session.cast?.primary.fullName == cast.primary.fullName)
        #expect(session.oracle?.yongShenTrigramRaw == "震")
        #expect(session.stage == .oracle)
        #expect(!session.isComplete(.world))
        #expect(!session.isComplete(.personas))
    }
}

// MARK: - 八卦补全：写入账本、卦定结构、立世界、正文回流

@MainActor @Suite(.serialized)
struct BaguaCompletionTests {
    // MARK: A. 写入与旧档

    @Test func aRecordSavedBeforeTheLedgerStillOpens() throws {
        let record = BaguaRitualRecord(
            invocation: "旧档", seed: "旧档", cast: BaguaDivination.cast(seed: "旧档"), answers: [],
            oracle: BaguaFixture.oracle(), personas: BaguaFixture.personas(), folds: BaguaFixture.folds(),
            stagings: [], episodeOutlines: [BaguaFixture.outline(1, total: 3)]
        )
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        // 旧档里没有这些
        for key in ["world", "adoption", "endingOverride", "invocation"] { object.removeValue(forKey: key) }
        if var oracle = object["oracle"] as? [String: Any] {
            oracle.removeValue(forKey: "unverifiedQuotes")
            object["oracle"] = oracle
        }
        for key in ["personas", "folds", "episodeOutlines"] {
            object[key] = (object[key] as? [[String: Any]])?.map { item -> [String: Any] in
                var item = item
                item.removeValue(forKey: "authorEdited")
                item.removeValue(forKey: "foldEnd")
                return item
            }
        }
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(BaguaRitualRecord.self, from: legacy)
        #expect(decoded.adoption == nil)
        #expect(decoded.world == nil)
        #expect(decoded.endingOverride == nil)
        #expect(decoded.invocation.isEmpty)
        #expect(decoded.personas.count == 3)
        #expect(decoded.personas.allSatisfy { !$0.isAuthorEdited })
        #expect(decoded.episodeOutlines.first?.foldEnd == nil)
        #expect(decoded.oracle?.unverifiedQuotes == nil)

        let session = BaguaRitualSession()
        session.apply(decoded)
        #expect(session.adoption == BaguaAdoptionLedger())
        #expect(session.stage == .episodes)
    }

    @Test func writingPersonasAndFoldsTwiceAddsNoCards() throws {
        let rig = try BaguaRig()
        defer { rig.cleanup() }
        let controller = rig.controller
        let session = controller.baguaRitualSession
        session.oracle = BaguaFixture.oracle()
        session.personas = BaguaFixture.personas()
        session.folds = BaguaFixture.folds()

        controller.adoptBaguaRitualPersonas()
        controller.adoptBaguaRitualFolds()
        #expect(controller.isBaguaPersonasAdopted)
        #expect(controller.isBaguaFoldsAdopted)
        let count = controller.plan.beats.count
        #expect(count == controller.plan.beats.filter(\.isPremise).count + 3 + 8)

        controller.adoptBaguaRitualPersonas()
        controller.adoptBaguaRitualFolds()
        #expect(controller.plan.beats.count == count)

        // 八卦改了一个人：原地更新
        session.personas[1].desire = "当众说出那一夜"
        controller.adoptBaguaRitualPersonas()
        #expect(controller.plan.beats.count == count)
        let id = try #require(session.adoption.beatIDs[BaguaAdoptionLedger.personaKey(session.personas[1].id)])
        #expect(controller.plan.beats.first { $0.id == id }?.body.contains("当众说出那一夜") == true)

        // 作者改了那张卡：再写也不覆盖，并告诉作者
        rig.setBody(of: id, "作者自己的哑婆")
        session.personas[1].cost = "再也出不了巷"
        controller.adoptBaguaRitualPersonas()
        #expect(controller.plan.beats.first { $0.id == id }?.body == "作者自己的哑婆")
        #expect(session.adoptionNotes.contains { $0.contains("哑婆") })
        #expect(controller.plan.beats.count == count)

        // 作者删了一张折卡：再写时补回来
        let foldID = try #require(session.adoption.beatIDs[BaguaAdoptionLedger.foldKey(3)])
        controller.change { plan in plan.removeBeat(foldID) }
        controller.adoptBaguaRitualFolds()
        #expect(controller.plan.beats.count == count)
        #expect(session.adoption.beatIDs[BaguaAdoptionLedger.foldKey(3)] != foldID)
    }

    @Test func episodeOutlinesTouchOnlyWhatTheBaguaWrote() throws {
        let rig = try BaguaRig(episodes: 2)
        defer { rig.cleanup() }
        let controller = rig.controller
        let session = controller.baguaRitualSession
        #expect(controller.baguaEpisodeTotal == 2)
        session.oracle = BaguaFixture.oracle()
        session.episodeOutlines = [BaguaFixture.outline(1, total: 2), BaguaFixture.outline(2, total: 2)]
        controller.change { plan in plan.beats.append(ScreenplayBeat(title: "作者的卡", body: "我自己排的第1集")) }
        let first = try #require(rig.project.episodes.first { $0.ordinal == 1 })
        let second = try #require(rig.project.episodes.first { $0.ordinal == 2 })
        first.logline = "作者自己写的梗概"

        controller.adoptBaguaRitualEpisodeOutlines()
        #expect(controller.isBaguaEpisodesAdopted)
        #expect(controller.plan.beats.contains { $0.title == "作者的卡" && $0.body == "我自己排的第1集" })
        #expect(first.logline == "作者自己写的梗概")
        #expect(second.logline.contains("戏题2"))
        #expect(session.adoptionNotes.contains { $0.contains("第1集的一句话梗概") })

        // 中间一集留扣，最后一集收煞
        let firstCard = try #require(session.adoption.beatIDs[BaguaAdoptionLedger.episodeKey(1)])
        let lastCard = try #require(session.adoption.beatIDs[BaguaAdoptionLedger.episodeKey(2)])
        #expect(controller.plan.beats.first { $0.id == firstCard }?.body.contains("【留扣】") == true)
        #expect(controller.plan.beats.first { $0.id == lastCard }?.body.contains("【收煞】") == true)

        // 再写一次：卡不多，八卦写过的梗概跟着更新
        let count = controller.plan.beats.count
        session.episodeOutlines[1].title = "新戏题"
        controller.adoptBaguaRitualEpisodeOutlines()
        #expect(controller.plan.beats.count == count)
        #expect(second.logline.contains("新戏题"))
        #expect(first.logline == "作者自己写的梗概")
    }

    @Test func theModelReadsOnlyTheAuthorsCards() {
        var plan = ScreenplayStoryPlan()
        let mine = ScreenplayBeat(title: "作者的卡", body: "雨夜")
        let bagua = ScreenplayBeat(title: "第1折 · 震卦", body: "八卦写的")
        plan.beats = [mine, bagua]
        #expect(BaguaRitualService.cards(from: plan, excluding: [bagua.id]).map(\.title) == ["作者的卡"])
        #expect(BaguaRitualService.cards(from: plan).count == 2)
    }

    @Test func theProgramSetsEachPersonasRelation() throws {
        let json = """
        {"personas":[
          {"trigramRaw":"震","relation":"用神","name":"陈砚","role":"生"},
          {"trigramRaw":"乾","relation":"原神","name":"沈律","role":"净"},
          {"trigramRaw":"坎","relation":"忌神","name":"哑婆","role":"丑"},
          {"trigramRaw":"巽","relation":"用神","name":"柳明照","role":"旦"}
        ]}
        """
        let personas = try BaguaRitualService.parsePersonas(from: json, yongShen: .zhen)
        // 金克木为忌神，水生木为原神；与用神同气、模型标作用神的主角留作用神
        #expect(personas.map(\.relation) == ["用神", "忌神", "原神", "用神"])
        let unread = try BaguaRitualService.parsePersonas(from: json)
        #expect(unread.map(\.relation) == ["用神", "原神", "忌神", "用神"])
    }

    @Test func theProgramDecidesWhichFoldEachEpisodeBelongsTo() {
        #expect(BaguaZhouTian.episodeFoldSpans(total: 1) == [1...8])
        #expect(BaguaZhouTian.episodeFoldSpans(total: 0) == [1...8])
        #expect(BaguaZhouTian.episodeFoldSpans(total: 3) == [1...3, 4...6, 7...8])
        #expect(BaguaZhouTian.episodeFoldSpans(total: 8) == (1...8).map { $0...$0 })
        let thirteen = BaguaZhouTian.episodeFoldSpans(total: 13)
        #expect(thirteen.map(\.lowerBound) == [1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 7, 8])
        #expect(thirteen.allSatisfy { $0.count == 1 })
        let forty = BaguaZhouTian.episodeFoldSpans(total: 40)
        #expect(forty.count == 40)
        #expect((1...8).allSatisfy { fold in forty.filter { $0.lowerBound == fold }.count == 5 })

        let label = BaguaFixture.outline(2, total: 3)
        #expect(label.foldLabel == "第4–6折")
        #expect(BaguaFixture.outline(5, total: 13).foldLabel == "第3折")
    }

    // MARK: B. 卦定结构

    @Test func theGoverningLineFollowsZhuXisRules() {
        let still = Self.cast(moving: [])
        #expect(still.governing.focus == .primary)
        #expect(still.governing.lines.isEmpty)

        let one = Self.cast(moving: [3]).governing
        #expect(one.focus == .primary)
        #expect(one.mainLine == 3)

        let two = Self.cast(moving: [2, 5]).governing
        #expect(two.lines == [2, 5])
        #expect(two.mainLine == 5)                        // 以上爻为主

        let three = Self.cast(moving: [1, 2, 3]).governing
        #expect(three.focus == .both)
        #expect(three.summary.contains("本卦为贞"))

        let four = Self.cast(moving: [1, 2, 3, 4]).governing
        #expect(four.focus == .relating)
        #expect(four.lines == [5, 6])                     // 之卦两静爻
        #expect(four.mainLine == 5)                       // 以下爻为主

        let five = Self.cast(moving: [1, 2, 3, 4, 5]).governing
        #expect(five.focus == .relating)
        #expect(five.lines == [6])

        let qian = Self.cast(moving: Set(1...6)).governing
        #expect(qian.summary.contains("用九"))
        let kun = Self.cast(moving: Set(1...6), base: Array(repeating: .shaoYin, count: 6)).governing
        #expect(kun.summary.contains("用六"))
        let mixed = Self.cast(moving: Set(1...6), base: [.shaoYang, .shaoYin, .shaoYang, .shaoYin, .shaoYang, .shaoYin]).governing
        #expect(mixed.focus == .relating)
    }

    @Test func movingLinesLandOnTheirFolds() {
        #expect((1...6).map { BaguaZhouTian.fold(forMovingLine: $0) } == [1, 2, 4, 5, 6, 8])
        #expect(BaguaZhouTian.fold(forMovingLine: 0) == nil)
        #expect(BaguaZhouTian.fold(forMovingLine: 7) == nil)

        let moving = Self.cast(moving: [2])
        let anchors = BaguaZhouTian.anchors(for: moving)
        #expect(anchors[2]?.contains { $0.contains("主爻在此") } == true)
        #expect(anchors[8]?.contains { $0.contains(moving.relating.fullName) } == true)
        #expect(anchors[4]?.contains { $0.contains("互卦") } == true)
        #expect(BaguaRitualService.movingFolds(moving).first?.contains("第2折（巽）") == true)
    }

    @Test func aStillCastEndsWhereItBegan() {
        let still = Self.cast(moving: [])
        let anchors = BaguaZhouTian.anchors(for: still)
        #expect(anchors[1]?.first?.contains(still.primary.fullName) == true)
        #expect(anchors[8]?.contains { $0.contains("回到原处") } == true)
    }

    @Test func bondsBetweenPeopleComeFromTheirElements() {
        // 陈砚在震（木），哑婆在坎（水），沈律在乾（金）
        let bonds = BaguaPersonaBond.web(of: BaguaFixture.personas())
        #expect(bonds.count == 3)
        #expect(bonds.contains { $0.from == "哑婆" && $0.to == "陈砚" && $0.relation == "生" })
        #expect(bonds.contains { $0.from == "沈律" && $0.to == "陈砚" && $0.relation == "克" })
        #expect(bonds.contains { $0.from == "沈律" && $0.to == "哑婆" && $0.relation == "生" })
        let peers = [BaguaFixture.personas()[2],
                     BaguaPersona(trigramRaw: "兑", relation: "忌神", name: "柳明照", role: "旦",
                                  desire: "", cost: "", tieToMain: "")]
        #expect(BaguaPersonaBond.web(of: peers).first?.relation == "比和")
    }

    @Test func theEndingFollowsTheFrameUnlessTheAuthorChangesIt() {
        #expect(BaguaEndingMode.mode(forEpisode: 1, total: 1, finalOverride: nil) == .gather)   // 电影
        #expect(BaguaEndingMode.mode(forEpisode: 3, total: 10, finalOverride: nil) == .hook)
        #expect(BaguaEndingMode.mode(forEpisode: 10, total: 10, finalOverride: nil) == .gather)
        #expect(BaguaEndingMode.mode(forEpisode: 10, total: 10, finalOverride: .hook) == .hook)
        #expect(BaguaEndingMode.mode(forEpisode: 3, total: 10, finalOverride: .gather) == .hook)
        #expect(BaguaEndingMode.gather.rule.contains("团圆之趣"))
        #expect(BaguaEndingMode.hook.rule.contains("宜紧忌宽"))
        #expect(StoryAITask.baguaEpisodes.instruction.contains("finalRule"))
    }

    @Test func theGreatImageTableIsComplete() {
        #expect(BaguaDaXiang.lines.count == 64)
        #expect(Set(BaguaDaXiang.lines).count == 64)
        #expect(BaguaDaXiang.line(for: BaguaHexagram(upper: .qian, lower: .qian)) == "天行健，君子以自强不息。")
        #expect(BaguaDaXiang.line(for: BaguaHexagram(upper: .kun, lower: .kun)) == "地势坤，君子以厚德载物。")
        #expect(BaguaDaXiang.line(ordinal: 0) == nil)
        #expect(BaguaDaXiang.line(ordinal: 65) == nil)
        // 每一卦都在表里有自己那一句，卦序与卦表一致
        for entry in BaguaHexagramTable.entries {
            #expect(BaguaDaXiang.line(ordinal: entry.ordinal)?.isEmpty == false)
        }
    }

    @Test func quotesTheTableDoesNotHaveAreMarkedUnverified() throws {
        let json = """
        {"image":"雷在天上","yongShenTrigram":"震","yongShen":"用神取震","jiShen":"忌神","yuanShen":"原神",
         "mainBrain":"一人一事","yangCore":"阳","yinCore":"阴","coreTension":"相摩",
         "shiWei":"《象》曰「雷在天上，大壮；君子以非礼弗履」","verdict":"古人云「天下没有不散的筵席」"}
        """
        let oracle = try BaguaRitualService.parseOracle(from: json)
        #expect(oracle.unverifiedQuotes == ["天下没有不散的筵席"])
        // 作者自己的话里有这一句，就算有出处
        let known = try BaguaRitualService.parseOracle(from: json, known: ["他说：天下没有不散的筵席，我偏不散。"])
        #expect(known.unverifiedQuotes == nil)
        #expect(BaguaDaXiang.quotations(in: "「雷」与“君子以经纶”").count == 1)
    }

    // MARK: C. 立世界

    @Test func theWorldWaitsForTheAuthorsEra() throws {
        let rig = try BaguaRig()
        defer { rig.cleanup() }
        let controller = rig.controller
        controller.baguaRitualSession.cast = BaguaDivination.cast(seed: "立世界")
        controller.baguaRitualSession.oracle = BaguaFixture.oracle()
        #expect(!controller.baguaHasWorldFrame)

        let settings = AISettingsStore(testConfiguration: AIConfiguration(apiKey: "test",
            baseURL: try #require(URL(string: "https://example.invalid")), model: "test", thinkingEnabled: false))
        controller.runBaguaRitualStage(.world, settings: settings)
        #expect(controller.baguaRitualSession.runningStage == nil)
        #expect(controller.baguaRitualSession.errorMessage?.contains("时代与世界") == true)

        controller.setBaguaWorldFrame("民国，江南小城")
        #expect(controller.baguaHasWorldFrame)
        #expect(controller.frame.world == "民国，江南小城")
    }

    @Test func theWorldBecomesMaterialsTheManuscriptKeepsTo() async throws {
        let rig = try BaguaRig()
        defer { rig.cleanup() }
        let controller = rig.controller
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }

        let world = try await BaguaRitualService.castWorld(
            cast: BaguaDivination.cast(seed: "立世界"), oracle: BaguaFixture.oracle(), plan: controller.plan,
            frame: "时代与世界：民国，江南小城", answers: [], existing: nil, store: store, client: CreativePreviewClient()
        )
        #expect(world.places.count == 4)
        #expect(world.factions.count == 2)
        #expect(world.timeline.map(\.foldIndex) == Array(1...8))
        #expect(world.places.first?.trigram == .qian)

        controller.baguaRitualSession.world = world
        controller.adoptBaguaWorld()
        #expect(controller.isBaguaWorldAdopted)
        let materials = StoryMaterialCatalog.materials(plan: controller.plan, workshop: nil)
        let place = try #require(materials.first { $0.title == "县衙公堂" })
        #expect(place.status == .current)
        #expect(place.kind == WorkshopArea.location.title)
        #expect(materials.contains { $0.title == "旧账本" && $0.kind == WorkshopArea.prop.title })
        #expect(materials.contains { $0.title.hasPrefix("规矩") && $0.kind == WorkshopArea.rule.title })
        #expect(materials.contains { $0.kind == WorkshopArea.timeline.title && $0.text.contains("第8折") })

        // 再写一次是原地更新
        let count = controller.plan.beats.count
        controller.adoptBaguaWorld()
        #expect(controller.plan.beats.count == count)
        // 工坊合并不碰这些卡
        let workshop = StoryWorkshop(projectID: rig.project.id, spec: SeriesPlanSpec(episodeCount: 1, ending: ""))
        #expect(controller.plan.mergingWorkshop(workshop).beats.count == count)
    }

    @Test func laterStagesReadTheWorld() async throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = BaguaRecordingClient()
        let cast = BaguaDivination.cast(seed: "世界入戏")
        var world = BaguaWorld()
        world.places = [BaguaPlace(name: "城北渡口", trigramRaw: "坎", detail: "夜里不许行船")]

        _ = try await BaguaRitualService.castPersonas(
            cast: cast, oracle: BaguaFixture.oracle(), world: world, plan: ScreenplayStoryPlan(), frame: nil,
            answers: [], existing: [], store: store, client: client
        )
        #expect(client.input(for: .baguaPersonas)?.contains("城北渡口") == true)

        _ = try await BaguaRitualService.castArc(
            cast: cast, oracle: BaguaFixture.oracle(), personas: BaguaFixture.personas(), world: world,
            plan: ScreenplayStoryPlan(), frame: nil, existing: [], store: store, client: client
        )
        let arc = try #require(client.input(for: .baguaArc))
        #expect(arc.contains("城北渡口"))
        #expect(arc.contains("哑婆"))
    }

    // MARK: D. 正文回流

    @Test func theDeskKnowsWhereThisEpisodeSitsOnTheCircle() throws {
        let rig = try BaguaRig(episodes: 3)
        defer { rig.cleanup() }
        let controller = rig.controller
        #expect(controller.baguaPlacement(for: 1) == nil)   // 还没有演算

        let session = controller.baguaRitualSession
        session.cast = BaguaDivination.cast(seed: "位置")
        session.episodeOutlines = (1...3).map { BaguaFixture.outline($0, total: 3) }
        let second = try #require(controller.baguaPlacement(for: 2))
        #expect(second.foldLabel == "第4–6折")
        #expect(second.trigram == .kun)
        #expect(second.title == "戏题2")
        #expect(second.previousHook == "结尾1")
        #expect(second.ending == .hook)
        #expect(controller.baguaPlacement(for: 3)?.ending == .gather)
        #expect(controller.baguaPlacement(for: 4) == nil)
        session.endingOverride = .hook
        #expect(controller.baguaPlacement(for: 3)?.ending == .hook)

        let bagua = try #require(controller.glanceBagua(episode: 2))
        #expect(bagua.fold == "第4–6折")
        #expect(bagua.endingMode == "留扣")
        #expect(controller.glanceBagua(episode: 9) == nil)
    }

    @Test func castingCountsOnlyExactNamesOnCueLines() {
        let one = "内景 公堂 日\n\n陈砚\n这账是我的。\n\n@沈律 (V.O.)\n收卷。\n"
        let two = "外景 哑巷 夜\n\n@哑婆\n（比划）你来晚了。\n\n陈砚的影子落在墙上。\n"
        var cache: [Int: BaguaCastingIndex.Entry] = [:]
        let found = BaguaCastingIndex.appearances(of: ["陈砚", "沈律", "哑婆", "柳明照"],
                                                  in: [(1, one), (2, two)], cache: &cache)
        #expect(found["陈砚"] == [1])
        #expect(found["沈律"] == [1])
        #expect(found["哑婆"] == [2])
        #expect(found["柳明照"] == nil)
        #expect(cache.count == 2)

        // 正文没变就沿用；已经没有的集从缓存里拿掉
        let hash = cache[1]?.hash
        _ = BaguaCastingIndex.appearances(of: ["陈砚"], in: [(1, one)], cache: &cache)
        #expect(cache[1]?.hash == hash)
        #expect(cache[2] == nil)

        #expect(BaguaCastingIndex.label(for: [1, 2, 5]) == "出场：第1、2、5集")
        #expect(BaguaCastingIndex.label(for: nil) == "还没上场")
        #expect(BaguaCastingIndex.label(for: []) == "还没上场")
    }

    @Test func progressHasThreeLevels() {
        #expect(BaguaEpisodeProgress.level(measured: 0, minimum: 1000) == .empty)
        #expect(BaguaEpisodeProgress.level(measured: 10, minimum: 1000) == .started)
        #expect(BaguaEpisodeProgress.level(measured: 1000, minimum: 1000) == .reached)
        #expect(BaguaEpisodeProgress.level(measured: 10, minimum: nil) == .started)
        #expect(BaguaFoldProgressLine.mark(.reached) == "●")
    }

    @Test func lookingFromTheBaguaComparesTheOutlineWithThePage() throws {
        let board = BoardGlanceBoard(frame: "类型与基调：公堂戏", cards: [], practice: [], connections: [], people: [])
        let text = "内景 公堂 日\n陈砚把账本拍在公案上。\n"
        let manuscript = GlanceManuscript(episode: 1, reach: .scene, text: text, location: 0,
                                          length: text.utf16.count, place: "第1集 · 第1场")
        var request = BoardGlanceRequest(board: board, scope: .manuscript(.scene), manuscript: manuscript,
                                         seat: .vantage(.bagua))
        #expect(throws: WorkbenchError.self) { try BoardGlanceService.prepare(request) }   // 本集还没有梗概

        request.bagua = GlanceBagua(episode: 1, fold: "第1折", trigram: "震卦（动也）", mainBrain: "陈砚递账",
                                    title: "惊雷破卷", situation: "封卷前一刻", conflict: "当众念出自己的名字",
                                    ending: "案卷被收走", endingMode: "留扣")
        let json = try #require(JSONSerialization.jsonObject(
            with: Data(BoardGlanceService.prepare(request).input.utf8)) as? [String: Any])
        #expect((json["bagua"] as? [String: Any])?["title"] as? String == "惊雷破卷")
        #expect((json["seat"] as? [String: Any])?["kind"] as? String == "bagua")

        // 只对着一集看
        request.scope = .board
        #expect(throws: WorkbenchError.self) { try BoardGlanceService.prepare(request) }
        #expect(!GlanceSeat.vantage(.bagua).allowed(in: .board))
        #expect(GlanceSeat.vantage(.bagua).allowed(in: .outline(2)))

        // 从别处看不带八卦
        request.scope = .manuscript(.scene)
        request.seat = .vantage(.director)
        let plain = try #require(JSONSerialization.jsonObject(
            with: Data(BoardGlanceService.prepare(request).input.utf8)) as? [String: Any])
        #expect(plain["bagua"] == nil)

        #expect(GlanceVantage.bagua.group == .knowledge)
        #expect(StoryAITask.manuscriptGlance.instruction.contains("bagua："))
    }

    @Test func rerunningFromAnEpisodeKeepsWhatCameBefore() async throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        var edited = BaguaFixture.outline(3, total: 3)
        edited.title = "作者定的第三集"
        edited.authorEdited = true
        let request = BaguaRitualService.EpisodeRequest(
            total: 3, from: 2, folds: BaguaFixture.folds(), stagings: [], oracle: BaguaFixture.oracle(),
            personas: BaguaFixture.personas(), cast: BaguaDivination.cast(seed: "重推"), world: nil,
            existing: [BaguaFixture.outline(1, total: 3), BaguaFixture.outline(2, total: 3), edited],
            finalOverride: nil, writtenEndings: [1: "陈砚合上账本。"]
        )
        let client = BaguaRecordingClient()
        let result = try await BaguaRitualService.castEpisodes(request, plan: ScreenplayStoryPlan(), frame: nil,
                                                               store: store, client: client)
        #expect(result.episodes.map(\.episode) == [1, 2, 3])
        #expect(result.episodes[0].title == "戏题1")              // 定局
        #expect(result.episodes[1].title.contains("哑巷"))         // 重推
        #expect(result.episodes[2].title == "作者定的第三集")       // 作者改过
        #expect(result.missing.isEmpty)

        let input = try #require(client.input(for: .baguaEpisodes))
        #expect(input.contains("陈砚合上账本。"))
        let sent = try #require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        #expect(sent["episodes"] as? [Int] == [2])
    }

    @Test func manyEpisodesAreCastFoldByFold() async throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = BaguaRecordingClient()
        let notes = BaguaNotes()
        let result = try await BaguaRitualService.castEpisodes(
            BaguaRitualService.EpisodeRequest(total: 16, folds: BaguaFixture.folds(), stagings: [],
                                              oracle: BaguaFixture.oracle(), personas: BaguaFixture.personas()),
            plan: ScreenplayStoryPlan(), frame: nil, store: store, client: client,
            progress: { notes.items.append($0) }
        )
        #expect(result.episodes.count == 16)
        #expect(result.missing.isEmpty)
        #expect(client.calls(of: .baguaEpisodes) == 8)
        #expect(notes.items.contains("第3折推演中"))
        #expect(result.episodes.last?.foldIndex == 8)
    }

    private static func cast(moving: Set<Int>,
                             base: [BaguaYaoKind] = Array(repeating: .shaoYang, count: 6)) -> BaguaCast {
        let lines = base.enumerated().map { offset, kind -> BaguaYaoKind in
            guard moving.contains(offset + 1) else { return kind }
            return kind.isYang ? .laoYang : .laoYin
        }
        return BaguaCast(seed: "测", castAt: Date(), lines: lines)
    }
}

// MARK: - 每道之前先问作者、作品框架、动人

@MainActor @Suite(.serialized)
struct BaguaBriefTests {
    private static func brief(note: String = "", _ answers: [(String, String)] = []) -> BaguaStageBrief {
        BaguaStageBrief(note: note, answers: answers.map { BaguaRitualAnswer(question: $0.0, answer: $0.1) })
    }

    @Test func aRecordWithoutBriefsStillOpensAndBriefsRoundTrip() throws {
        let session = BaguaRitualSession()
        session.cast = BaguaDivination.cast(seed: "问卡")
        session.setBriefAnswer("林晚，绣坊里不说话的那个", to: "主角是谁？", for: .personas)
        session.setBriefNote("想看她在雪里把针吞下去", for: .arc)
        session.addBriefQuestions([BaguaRitualQuestion(question: "她最舍不得谁？", options: ["阿娘", "师父", "那只猫"], note: "落在代价")],
                                  for: .personas)

        // 旧档：没有 briefs 一栏
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(session.record)) as? [String: Any])
        #expect(object["briefs"] != nil)
        object.removeValue(forKey: "briefs")
        let legacy = try JSONDecoder().decode(BaguaRitualRecord.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(legacy.briefs == nil)
        let reopened = BaguaRitualSession()
        reopened.apply(legacy)
        #expect(reopened.briefs.isEmpty)

        // 新档：存读一致，键是工序名
        let data = try JSONEncoder().encode(session.record)
        let decoded = try JSONDecoder().decode(BaguaRitualRecord.self, from: data)
        #expect(Set(decoded.briefs?.keys.map { $0 } ?? []) == ["personas", "arc"])
        let restored = BaguaRitualSession()
        restored.apply(decoded)
        #expect(restored.brief(for: .personas).answer(to: "主角是谁？") == "林晚，绣坊里不说话的那个")
        #expect(restored.brief(for: .personas).questions.map(\.question) == ["她最舍不得谁？"])
        #expect(restored.brief(for: .arc).note == "想看她在雪里把针吞下去")

        // 一栏读不出也不连累整份
        var broken = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        broken["briefs"] = ["personas": ["note": 3]]
        let survived = try JSONDecoder().decode(BaguaRitualRecord.self, from: JSONSerialization.data(withJSONObject: broken))
        #expect(survived.cast != nil)
    }

    @Test func blankAnswersAreNotAnswers() {
        var brief = BaguaStageBrief()
        brief.setAnswer("  ", to: "主角是谁？")
        #expect(brief.answers.isEmpty)
        #expect(brief.isEmpty)
        brief.setAnswer("林晚", to: "主角是谁？")
        brief.setAnswer("林晚 ", to: "主角是谁？")
        #expect(brief.answers.count == 1)
        brief.setAnswer("", to: "主角是谁？")
        #expect(brief.isEmpty)
        brief.questions = [BaguaRitualQuestion(question: "追问", options: [], note: "")]
        #expect(brief.isEmpty)   // 只有追问、没有回答，作者还没说话
    }

    @Test func recastingKeepsWhatTheAuthorSaid() {
        let session = BaguaRitualSession()
        session.invocation = "旧账"
        session.castHexagram()
        session.setBriefNote("主角是个女人", for: .personas)
        session.castHexagram(salt: 7)
        #expect(session.brief(for: .personas).note == "主角是个女人")
        session.reset()
        #expect(session.briefs.isEmpty)
    }

    @Test func askingAgainKeepsTheQuestionsTheAuthorAnswered() {
        let session = BaguaRitualSession()
        let first = BaguaRitualQuestion(question: "甲问", options: [], note: "")
        let second = BaguaRitualQuestion(question: "乙问", options: [], note: "")
        session.addBriefQuestions([first, second], for: .arc)
        session.setBriefAnswer("答了甲", to: "甲问", for: .arc)
        session.addBriefQuestions([BaguaRitualQuestion(question: "丙问", options: [], note: ""),
                                   BaguaRitualQuestion(question: "甲问", options: [], note: "")], for: .arc)
        #expect(session.brief(for: .arc).questions.map(\.question) == ["甲问", "丙问"])
    }

    @Test func eachStageHearsWhatWasSaidUpToIt() {
        let briefs: [BaguaRitualStage: BaguaStageBrief] = [
            .oracle: Self.brief(note: "要意难平"),
            .personas: Self.brief([("主角是谁？", "林晚")]),
            .arc: Self.brief(note: "雪里吞针"),
            .episodes: Self.brief(note: "第一集要下雪"),
            .world: BaguaStageBrief()
        ]
        let toArc = BaguaRitualService.briefsJSON(briefs, upTo: .arc)
        #expect(toArc.compactMap { $0["stage"] as? String } == ["解卦", "生旦谱", "周天折"])
        #expect(toArc.filter { $0["current"] as? Bool == true }.compactMap { $0["stage"] as? String } == ["周天折"])
        #expect(BaguaRitualService.briefsJSON(briefs, upTo: .oracle).count == 1)
        #expect(BaguaRitualService.briefsJSON([:], upTo: .episodes).isEmpty)
    }

    @Test func theAuthorsWordsReachTheModel() async throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = BaguaRecordingClient()
        let cast = BaguaDivination.cast(seed: "作者的话")
        let briefs: [BaguaRitualStage: BaguaStageBrief] = [
            .personas: Self.brief([("主角是谁？", "林晚，绣坊里不说话的那个")]),
            .arc: Self.brief(note: "雪里吞针"),
            .episodes: Self.brief(note: "第一集要下雪")
        ]

        _ = try await BaguaRitualService.readOracle(cast: cast, plan: ScreenplayStoryPlan(), frame: nil, answers: [],
                                                    briefs: briefs, store: store, client: client)
        let oracle = try #require(client.input(for: .baguaOracle))
        #expect(!oracle.contains("authorBriefs"))   // 解卦之前作者还没在问卡上说话

        _ = try await BaguaRitualService.castPersonas(cast: cast, oracle: BaguaFixture.oracle(), plan: ScreenplayStoryPlan(),
                                                      frame: nil, answers: [], existing: [], briefs: briefs,
                                                      store: store, client: client)
        let personas = try #require(client.input(for: .baguaPersonas))
        #expect(personas.contains("authorBriefs"))
        #expect(personas.contains("林晚，绣坊里不说话的那个"))
        #expect(!personas.contains("雪里吞针"))

        _ = try await BaguaRitualService.castArc(cast: cast, oracle: BaguaFixture.oracle(), personas: BaguaFixture.personas(),
                                                 plan: ScreenplayStoryPlan(), frame: nil, existing: [], briefs: briefs,
                                                 store: store, client: client)
        let arc = try #require(client.input(for: .baguaArc))
        #expect(arc.contains("雪里吞针"))
        #expect(arc.contains("林晚"))
        #expect(!arc.contains("第一集要下雪"))

        var request = BaguaRitualService.EpisodeRequest(total: 2, folds: BaguaFixture.folds(), stagings: [],
                                                        oracle: BaguaFixture.oracle(), personas: BaguaFixture.personas())
        request.briefs = briefs
        _ = try await BaguaRitualService.castEpisodes(request, plan: ScreenplayStoryPlan(), frame: nil,
                                                      store: store, client: client)
        let episodes = try #require(client.input(for: .baguaEpisodes))
        #expect(episodes.contains("第一集要下雪"))
        #expect(episodes.contains("雪里吞针"))
    }

    @Test func askingBeforeAStageRunsOfflineAndAsksAtMostThree() async throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        let client = BaguaRecordingClient()
        let questions = try await BaguaRitualService.askBeforeStage(
            .personas, cast: BaguaDivination.cast(seed: "问几句"), oracle: BaguaFixture.oracle(), world: nil,
            personas: [], folds: [], briefs: [.personas: Self.brief([("主角是谁？", "林晚")])],
            plan: ScreenplayStoryPlan(), frame: nil, invocation: "旧账", answers: [], store: store, client: client
        )
        #expect((1...3).contains(questions.count))
        #expect(questions.allSatisfy { $0.options.count == 3 })
        let input = try #require(client.input(for: .baguaStageAsk))
        #expect(input.contains("主角是谁？"))    // 固定几问与作者的回答都给了模型，不复问
        #expect(input.contains("林晚"))

        let five = """
        {"questions":[{"question":"一","options":[]},{"question":"二","options":[]},{"question":"三","options":[]},{"question":"四","options":[]},{"question":"五","options":[]}]}
        """
        #expect(try BaguaRitualService.parseQuestions(from: five, limit: 3).count == 3)
        #expect(try BaguaRitualService.parseQuestions(from: five).count == 5)
    }

    @Test func promptsAskForWhatMovesPeople() {
        let ask = StoryAITask.baguaStageAsk
        #expect(ask.isBaguaRitual)
        #expect(ask.readsBoard)
        #expect(ask.instruction.contains("【动人"))
        #expect(ask.instruction.contains("只有作者能拿主意"))
        for task in [StoryAITask.baguaOracle, .baguaWorld, .baguaPersonas, .baguaArc, .baguaStaging, .baguaEpisodes] {
            #expect(task.instruction.contains("【动人"))
            #expect(task.instruction.contains("authorBriefs"))
        }
    }

    @Test func briefsAreSavedWithTheRitual() throws {
        let rig = try BaguaRig()
        defer { rig.cleanup() }
        let controller = rig.controller
        controller.baguaRitualSession.cast = BaguaDivination.cast(seed: "存问卡")
        controller.setBaguaBriefAnswer("林晚", question: "主角是谁？", stage: .personas)
        controller.setBaguaBriefNote("她最后会开口", stage: .personas)
        controller.flushBaguaEdits()
        let record = try #require(BaguaRitualStore.read(projectID: rig.project.id))
        #expect(record.briefs?["personas"]?.answer(to: "主角是谁？") == "林晚")
        #expect(record.briefs?["personas"]?.note == "她最后会开口")
    }

    @Test func theFrameCanBeWrittenAndTheEpisodeCountFollows() throws {
        let rig = try BaguaRig(episodes: 2)
        defer {
            WorkFrameStore.shared.forget(rig.project.id)
            rig.cleanup()
        }
        let controller = rig.controller
        #expect(!controller.frame.hasGenre)
        #expect(controller.baguaEpisodeTotal == 2)   // 没写集数，按已建的集数算

        #expect(WorkFrameStore.shared.update(rig.project.id) { $0.genre = "古装权谋，大女主" })
        #expect(controller.frame.hasGenre)
        WorkFrameStore.shared.update(rig.project.id) { $0.episodeCount = 24 }
        #expect(controller.baguaEpisodeTotal == 24)

        // 存进了 frame.json，重新读也在
        WorkFrameStore.shared.forget(rig.project.id)
        #expect(controller.frame.genre == "古装权谋，大女主")
        #expect(controller.frame.episodeCount == 24)
    }

    @Test func eachAskingStageHasItsQuestions() {
        for stage in BaguaRitualStage.allCases {
            #expect(BaguaRitualStage(key: stage.key) == stage)
            if stage.asksAuthorFirst {
                #expect(!stage.briefQuestions.isEmpty)
                #expect(!stage.briefIntro.isEmpty)
                #expect(Set(stage.briefQuestions.map(\.question)).count == stage.briefQuestions.count)
            } else {
                #expect(stage.briefQuestions.isEmpty)
            }
        }
        #expect(!BaguaRitualStage.inquire.asksAuthorFirst)
        #expect(!BaguaRitualStage.cast.asksAuthorFirst)
    }
}

// MARK: - 测试用的小件

private enum BaguaFixture {
    static func oracle(mainBrain: String = "陈砚当众递上写着自己名字的旧账") -> BaguaOracleReading {
        BaguaOracleReading(
            image: "雷在水下",
            yongShenTrigramRaw: "震",
            yongShen: "用神取震：陈砚",
            jiShen: "忌神为乾",
            yuanShen: "原神为坎",
            mainBrain: mainBrain,
            yangCore: "阳",
            yinCore: "阴",
            coreTension: "相摩",
            shiWei: "动在二爻",
            verdict: "势塞而可通"
        )
    }

    static func personas() -> [BaguaPersona] {
        [
            BaguaPersona(trigramRaw: "震", relation: "用神", name: "陈砚", role: "生",
                         desire: "翻案", cost: "自己的名字", tieToMain: "本人"),
            BaguaPersona(trigramRaw: "坎", relation: "原神", name: "哑婆", role: "丑",
                         desire: "说出那一夜", cost: "她的舌头", tieToMain: "见证"),
            BaguaPersona(trigramRaw: "乾", relation: "忌神", name: "沈律", role: "净",
                         desire: "旧例不破", cost: "官声", tieToMain: "压案的人")
        ]
    }

    static func folds() -> [BaguaArcFold] {
        BaguaZhouTian.order.enumerated().map { offset, trigram in
            BaguaArcFold(index: offset + 1, trigramRaw: trigram.rawValue, title: "第\(offset + 1)折题",
                         guanMu: "关目\(offset + 1)", action: "动作\(offset + 1)", reversal: "反扣\(offset + 1)")
        }
    }

    static func outline(_ episode: Int, total: Int) -> BaguaZhouTianEpisode {
        let span = BaguaZhouTian.episodeFoldSpans(total: total)[episode - 1]
        return BaguaZhouTianEpisode(
            episode: episode,
            foldIndex: span.lowerBound,
            trigramRaw: BaguaZhouTian.order[span.lowerBound - 1].rawValue,
            title: "戏题\(episode)",
            situation: "情境\(episode)",
            conflict: "交锋\(episode)",
            cliffhanger: "结尾\(episode)",
            foldEnd: span.count > 1 ? span.upperBound : nil
        )
    }
}

/// 一个只在内存里的项目，带一个规划控制器；项目的落盘目录用完就删。
@MainActor
private final class BaguaRig {
    let container: ModelContainer
    let project: StoryProject
    let controller: ScreenplayPlanningController

    init(episodes: Int = 1) throws {
        container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        project = StoryProject(title: "八卦补全测试")
        context.insert(project)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        if episodes > 1 {
            for number in 2...episodes {
                _ = StoryEpisodeStore.createEpisode(project: project, title: "第\(number)集", in: context)
            }
        }
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context,
                                              editor: FountainEditorController())
        controller = ScreenplayPlanningController(session: session)
    }

    /// 作者亲手改一句话
    func setPremise(_ text: String) {
        controller.change { plan in
            plan.ensurePremise()
            if let index = plan.beats.firstIndex(where: \.isPremise) { plan.beats[index].body = text }
        }
    }

    /// 作者亲手改一张卡
    func setBody(of id: UUID, _ text: String) {
        controller.change { plan in
            if let index = plan.beats.firstIndex(where: { $0.id == id }) { plan.beats[index].body = text }
        }
    }

    func cleanup() {
        if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) }
    }
}

/// 分批推演时的进度话
@MainActor
private final class BaguaNotes {
    var items: [String] = []
}

/// 照预览客户端回答，同时记下每道工序收到的输入。
@MainActor
private final class BaguaRecordingClient: StoryAICompleting {
    private let preview = CreativePreviewClient()
    private var sent: [(task: StoryAITask, input: String)] = []

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        sent.append((task, input))
        return try await preview.perform(task: task, input: input, store: store, revising: revising)
    }

    /// 这道工序最后一次收到的输入
    func input(for task: StoryAITask) -> String? { sent.last { $0.task == task }?.input }

    func calls(of task: StoryAITask) -> Int { sent.filter { $0.task == task }.count }
}
