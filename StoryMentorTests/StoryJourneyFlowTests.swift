import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// 故事页从头走到尾：控制器、回合、分集、写入各集大纲。用预览客户端，不调模型。
@MainActor @Suite(.serialized)
struct StoryJourneyFlowTests {
    @Test func aWholeStoryIsPlayedTurnByTurnAndLandsInTheOutline() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let rig = try JourneyRig(episodes: 4)
        defer { rig.cleanup() }
        let controller = rig.controller
        let journey = controller.storyJourney
        let settings = AISettingsStore()
        controller.loadStoryJourneyIfNeeded()
        // 这一条走的是自由生长：步数不定，作者定收场
        journey.record.form = .open
        controller.openJourneyFrontier()
        #expect(journey.target == .who && journey.questions.count == 2)

        // 没写类型，出不了戏：AI 不替作者猜这是什么戏
        #expect(controller.journeyBlocker?.contains("类型") == true)
        controller.drawJourney(settings: settings)
        #expect(!journey.isRunning && journey.record.who == nil)
        #expect(WorkFrameStore.shared.update(rig.project.id) { $0.genre = "年代家庭剧"; $0.episodeCount = 4 })
        #expect(controller.journeyBlocker == nil)

        // 讲谁：答一句真事，出戏；不试映，等作者判
        let question = try #require(journey.chosenQuestion)
        journey.answer = "我舅舅借钱办了三十桌酒"
        controller.drawJourney(settings: settings)
        try await rig.settle()
        #expect(journey.errorMessage == nil)
        #expect(journey.record.who?.name == "阿梅" && controller.journeyTurnState == .shown)
        #expect(journey.record.notes(for: .who).map(\.answer) == ["我舅舅借钱办了三十桌酒"])
        #expect(journey.record.askedQuestions.contains(question) && journey.answer.isEmpty)
        controller.acceptJourney()
        #expect(journey.record.state(of: .who) == .settled && journey.target == .stake)

        // 他要什么：出戏之后牌自己摊开
        controller.drawJourney(settings: settings)
        try await rig.settle()
        #expect(journey.record.screenings[StoryJourneyTarget.stake.key]?.guesses.count == 3)
        #expect(controller.journeyTurnState == .shown)
        // 牌先扣着；作者先坐到观众席上猜一句再翻。猜的那一句跟牌摆在一起，只记一个数，不给模型
        #expect(controller.journeyScreening?.faceDown == true)
        journey.foreseen = "我猜观众会以为他要的是钱"
        controller.flipJourneyCards()
        #expect(controller.journeyScreening?.faceDown == nil && controller.journeyScreening?.foreseen == "我猜观众会以为他要的是钱")
        #expect(journey.record.foresaw == 1 && journey.foreseen.isEmpty && journey.record.trace.foresaw == 1)
        // 发给模型的：这一处和下一处的盲猜、下一处的出戏，都不带作者猜的那一句
        for payload in [StoryJourneyService.blindPayload(.stake, record: journey.record, frame: "年代家庭剧"),
                        StoryJourneyService.blindPayload(.world, record: journey.record, frame: "年代家庭剧"),
                        StoryJourneyService.basePayload(.world, record: journey.record, frame: "年代家庭剧")] {
            let sent = try JSONSerialization.data(withJSONObject: payload)
            #expect(!String(decoding: sent, as: UTF8.self).contains("他要的是钱"))
        }
        // 翻过的不再翻，记数不涨
        controller.flipJourneyCards()
        #expect(journey.record.foresaw == 1)
        controller.acceptJourney()
        #expect(journey.target == .world)

        // 他活在哪：没写时代不出
        #expect(controller.journeyBlocker?.contains("时代") == true)
        WorkFrameStore.shared.update(rig.project.id) { $0.world = "1994 年，皖南县城" }
        controller.drawJourney(settings: settings)
        try await rig.settle()
        controller.acceptJourney()

        // 身边的人：先立三个位置
        for bond in controller.journeyCoreBonds {
            #expect(controller.journeyBond == bond)
            controller.drawJourney(settings: settings)
            try await rig.settle()
            #expect(journey.errorMessage == nil)
            controller.acceptJourney()
        }
        #expect(journey.record.people.map(\.bond) == controller.journeyCoreBonds)

        // 一步一步：走两步；再答一句换一个，还是那一步
        guard case .step(let first) = journey.target else { Issue.record("该走第一步了"); return }
        #expect(controller.journeyStepNumber(first) == 1)
        controller.drawJourney(settings: settings)
        try await rig.settle()
        // 一步戏出两版，先挑；挑之前不摊牌
        #expect(journey.record.steps.count == 1 && controller.journeyRival != nil)
        #expect(journey.record.screenings[StoryJourneyTarget.step(first).key] == nil)
        controller.chooseJourney(rival: true, settings: settings)
        try await rig.settle()
        #expect(controller.journeyRival == nil && journey.record.steps.map(\.id) == [first])
        #expect(controller.journeyTurnState == .shown)
        // 挑定了才摊牌，牌照样扣着；近了远了也是一张牌，扣着时还没落到这一步上
        #expect(controller.journeyScreening?.faceDown == true && controller.journeyScreening?.drift == .farther)
        #expect(journey.record.steps[0].drift == nil && journey.record.distances == [2])
        // 不猜直接翻，不记数；翻开了，远了才落到这一步上
        controller.flipJourneyCards()
        #expect(controller.journeyScreening?.faceDown == nil && controller.journeyScreening?.foreseen == nil)
        #expect(journey.record.foresaw == 1 && journey.record.steps[0].drift == .farther)
        // 再答一句，重出两版，还是那一步
        journey.own = "他当众认下来"
        controller.drawJourney(settings: settings)
        try await rig.settle()
        #expect(journey.record.steps.map(\.id) == [first] && controller.journeyRival != nil)
        #expect(journey.record.notes(for: .step(first)).map(\.kind) == [.own])
        #expect(journey.record.avoided(for: .step(first)).count == 3)
        controller.chooseJourney(rival: false, settings: settings)
        try await rig.settle()
        // 新的一轮牌扣着时，上一轮翻出来的远了先拿掉；翻开再落上
        #expect(journey.record.steps[0].drift == nil)
        controller.flipJourneyCards()
        #expect(journey.record.steps[0].drift == .farther)

        // 直接改字：标作者改过，摊过的牌作废，仍可落定
        controller.editJourneyLine("action", to: "作者亲手改的一步")
        #expect(journey.record.steps[0].action == "作者亲手改的一步" && journey.record.steps[0].authorEdited == true)
        #expect(controller.journeyTurnState == .drafted)
        // 形状：照 AI 说的远了是第 3 格；作者点一格就照作者的，再点交还
        #expect(journey.record.distances == [3])
        controller.setJourneyDistance(0, step: first)
        #expect(journey.record.distances == [0] && journey.record.steps[0].distance == 0)
        controller.setJourneyDistance(0, step: first)
        #expect(journey.record.steps[0].distance == nil)
        controller.acceptJourney()
        guard case .step(let second) = journey.target else { Issue.record("该走第二步了"); return }
        #expect(second != first && controller.journeyStepNumber(second) == 2)
        controller.drawJourney(settings: settings)
        try await rig.settle()
        controller.chooseJourney(rival: false, settings: settings)
        try await rig.settle()
        controller.acceptJourney()

        // 收场只由作者定
        controller.openJourneyEnding()
        #expect(controller.journeyBlocker?.contains("只由你定") == true)
        controller.setJourneyEnding(got: .gotBut)
        controller.setJourneyEnding(paid: "她的工位")
        controller.drawJourney(settings: settings)
        try await rig.settle()
        #expect(journey.record.ending?.isDrafted == true && journey.record.ending?.paid == "她的工位")
        controller.acceptJourney()

        // 一集一集：三步（含收场）分四集，头一步占两集，一批一回合
        #expect(controller.journeyBatches.map(\.episodes) == [1...2, 3...3, 4...4])
        #expect(journey.target == .episode(1))
        for batch in controller.journeyBatches {
            #expect(controller.journeyBatch == batch && controller.journeyBatchState(batch) == .empty)
            controller.drawJourney(settings: settings)
            try await rig.settle()
            #expect(journey.errorMessage == nil && controller.journeyTurnState == .shown)
            controller.acceptJourney()
            #expect(controller.journeyBatchState(batch) == .settled)
        }
        #expect(journey.record.episodes.map(\.episode) == [1, 2, 3, 4])
        #expect(controller.journeySheet.contains("【一集一集】") && controller.journeySheet.contains("【收场】"))

        // 存了盘，重开还在
        let saved = try #require(StoryJourneyStore.read(projectID: rig.project.id))
        #expect(saved.episodes.count == 4 && saved.accepted[StoryJourneyTarget.episode(4).key] != nil)

        // 写入各集大纲：作者的卡与作者写的梗概不碰
        controller.change { plan in plan.beats.append(ScreenplayBeat(title: "作者的卡", body: "我自己排的")) }
        let firstEpisode = try #require(rig.project.episodes.first { $0.ordinal == 1 })
        let lastEpisode = try #require(rig.project.episodes.first { $0.ordinal == 4 })
        firstEpisode.logline = "作者自己写的梗概"
        controller.adoptJourneyEpisodes()
        let ledger = try #require(journey.record.adoption)
        #expect(controller.plan.beats.contains { $0.title == "作者的卡" && $0.body == "我自己排的" })
        #expect(firstEpisode.logline == "作者自己写的梗概" && lastEpisode.logline.contains("第4回账"))
        #expect(journey.adoptionNotes.contains { $0.contains("写进了 4 集") })
        #expect(journey.adoptionNotes.contains { $0.contains("第1集的一句话梗概") })
        for number in 1...4 {
            let card = try #require(ledger.beatIDs[BaguaAdoptionLedger.episodeKey(number)])
            let beat = try #require(controller.plan.beats.first { $0.id == card })
            #expect(beat.title.hasPrefix("第\(number)集") && beat.body.contains(number == 4 ? "【收场】" : "【留扣】"))
            // 排在那一集的大纲上，正文页的节拍条才看得到
            #expect(controller.plan.timeline.contains { $0.beatID == card && $0.episode == number })
        }

        // 再写一次：卡不多；作者改过的那张跳过并告诉作者；别的跟着更新
        let count = controller.plan.beats.count
        let second2 = try #require(ledger.beatIDs[BaguaAdoptionLedger.episodeKey(2)])
        controller.change { plan in
            if let index = plan.beats.firstIndex(where: { $0.id == second2 }) { plan.beats[index].body = "作者改过" }
        }
        journey.record.episodes[2].title = "新题"
        controller.adoptJourneyEpisodes()
        #expect(controller.plan.beats.count == count)
        #expect(controller.plan.beats.first { $0.id == second2 }?.body == "作者改过")
        #expect(journey.adoptionNotes.contains { $0.contains("第2集的大纲卡你改过") })
        #expect(controller.plan.beats.contains { $0.title == "第3集 · 新题" })
    }

    @Test func aCallThatNeverAnswersIsCutOffAndSaysSo() async throws {
        // 到点就掐掉，说明白是哪一样没等到
        await #expect(throws: (any Error).self) {
            try await ScreenplayPlanningController.journeyTimed(1, "盲猜") {
                try await Task.sleep(for: .seconds(30))
                return 1
            }
        }
        do {
            _ = try await ScreenplayPlanningController.journeyTimed(1, "盲猜") {
                try await Task.sleep(for: .seconds(30))
                return 1
            }
        } catch {
            #expect(error.localizedDescription.contains("盲猜等了 1 秒"))
        }
        #expect(try await ScreenplayPlanningController.journeyTimed(5, "出戏") { 7 } == 7)
    }

    @Test func theAuthorCanSettleOrCancelWhileTheGuessIsStillOut() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        let controller = rig.controller
        let journey = controller.storyJourney
        WorkFrameStore.shared.update(rig.project.id) { $0.genre = "年代家庭剧" }
        journey.record.who = StoryJourneyWho(name: "阿梅", task: "赎回缝纫机")
        journey.record.accept(.who)
        controller.loadStoryJourneyIfNeeded()
        #expect(journey.target == .stake)
        controller.drawJourney(settings: AISettingsStore())
        // 等到戏出了、观众还在猜
        for _ in 0..<200 where journey.running != "盲猜观众在猜" { try await Task.sleep(for: .milliseconds(50)) }
        #expect(journey.running == "盲猜观众在猜" && journey.record.stake != nil)
        // 牌只是参考：不等它，直接落定
        controller.acceptJourney()
        #expect(journey.record.state(of: .stake) == .settled && !journey.isRunning && journey.errorMessage == nil)

        // 出戏途中取消：不卡着，界面收回来
        WorkFrameStore.shared.update(rig.project.id) { $0.world = "1994 年" }
        #expect(journey.target == .world)
        controller.drawJourney(settings: AISettingsStore())
        #expect(journey.isRunning)
        controller.cancelJourney()
        #expect(!journey.isRunning && journey.errorMessage?.contains("已取消") == true)
        try await Task.sleep(for: .seconds(2))
        #expect(!journey.isRunning)
    }

    @Test func theAuthorWritesFirstReshapesTheRoadAndDecidesWhatToAvoid() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let rig = try JourneyRig(episodes: 4)
        defer { rig.cleanup() }
        let controller = rig.controller
        let journey = controller.storyJourney
        let settings = AISettingsStore()
        WorkFrameStore.shared.update(rig.project.id) { $0.genre = "寓言"; $0.world = "当代，南方小城"; $0.episodeCount = 4 }
        controller.loadStoryJourneyIfNeeded()

        // 还什么都没落：走法可以换，两种都只是走法
        #expect(controller.journeyCanChooseForm && journey.record.form == .hero)
        controller.setJourneyForm(.open)
        #expect(journey.record.form == .open && controller.journeyStationIndex == nil)
        controller.setJourneyForm(.hero)
        journey.record.who = StoryJourneyWho(name: "阿梅", identity: "裁缝学徒", task: "每天给人锁扣眼")
        journey.record.stake = StoryJourneyStake(want: "一台缝纫机", fear: "不敢替自己开口", block: "大铺子", price: "教巷子里的人做衣裳")
        #expect(!controller.journeyCanChooseForm)
        controller.setJourneyForm(.open)
        #expect(journey.record.form == .hero)

        // 这条路由作者定：改站名、改这一站做什么、跳过、加一站、摆回来
        controller.openJourney(.step(UUID()))
        #expect(controller.journeyStationIndex == 0 && controller.journeyStationIsAhead)
        controller.editJourneyStation(title: "巷口的一天", job: "只演她锁扣眼的手。")
        #expect(journey.record.station(at: 0)?.title == "巷口的一天" && journey.record.station(at: 0)?.edited == true)
        controller.insertJourneyStation()
        #expect(journey.record.stations.count == 13 && journey.record.station(at: 0)?.isOwn == true)
        controller.skipJourneyStation()
        #expect(journey.record.stations.count == 12 && journey.record.station(at: 0)?.title == "巷口的一天")
        controller.skipJourneyStation()
        #expect(journey.record.stations.count == 11 && journey.record.station(at: 0)?.number == 2)
        #expect(journey.record.skippedStations.map(\.number) == [1])
        controller.restoreJourneyStations()
        #expect(journey.record.stations.map(\.number) == Array(1...12) && journey.record.skippedStations.isEmpty)
        // 摆回来的是 Vogler 原来的那一站；作者再改一次名
        #expect(journey.record.station(at: 0)?.title == "平凡世界")
        controller.editJourneyStation(title: "巷口的一天")
        // 换了站，头一问也跟着换成那一站的
        #expect(journey.questions.first == StoryJourneyPresent.seed(forStation: 1))

        // 作者自己问自己一句，再亲手写这一站；AI 落的两版摆在他那一句旁边
        guard case .step(let first) = journey.target else { Issue.record("该走第一站了"); return }
        journey.ownQuestion = "我今天为什么绕开了那家店？"
        journey.answer = "橱窗里那台机器还在"
        journey.own = "阿梅把剪刀借给了隔壁的孩子，自己用牙咬断了线"
        controller.drawJourney(settings: settings)
        try await rig.settle()
        #expect(journey.errorMessage == nil && controller.journeyChoicePending && controller.journeyRival != nil)
        #expect(controller.journeyOwnVersion == "阿梅把剪刀借给了隔壁的孩子，自己用牙咬断了线")
        let kept = journey.record.notes(for: .step(first))
        #expect(kept.map(\.kind) == [.lived, .own] && kept[0].ownQuestion == true)
        #expect(kept[0].question == "我今天为什么绕开了那家店？" && !journey.record.askedQuestions.contains(kept[0].question))
        // 挑之前不摊牌
        #expect(journey.record.screenings[StoryJourneyTarget.step(first).key] == nil)
        // 留下自己那一句：这一步就是他写的
        controller.chooseJourneyOwn(settings: settings)
        try await rig.settle()
        #expect(!controller.journeyChoicePending && journey.record.steps.count == 1)
        #expect(journey.record.steps[0].action.hasPrefix("阿梅把剪刀借给了") && journey.record.steps[0].authorEdited == true)

        // 观众猜到的只是摆出来；作者说了要避开，才交给模型
        #expect(controller.journeyHasGuessed && !controller.journeyAvoidsGuessed)
        #expect(StoryJourneyService.stepPayload(id: first, record: journey.record, frame: "寓言")["guessed"] == nil)
        controller.journeyAvoidsGuessed = true
        #expect((StoryJourneyService.stepPayload(id: first, record: journey.record, frame: "寓言")["guessed"] as? [String])?.isEmpty == false)

        // 写正文时长出来的，记回这一集演的那一处：以正文为准
        #expect(controller.noteJourneyGrowth(episode: 1, text: "写着写着，她没借剪刀，是孩子自己拿的"))
        #expect(!controller.noteJourneyGrowth(episode: 1, text: "   "))
        #expect(journey.record.grown(for: .step(first)) == ["写着写着，她没借剪刀，是孩子自己拿的"])

        // 只给作者自己看的记数
        let trace = journey.record.trace
        #expect(trace.turns == 1 && trace.written == 1 && trace.ownQuestions == 1 && trace.keptOwn == 1 && trace.keptDrafted == 0)
        #expect(trace.grown == 1 && trace.edited == 1 && trace.reshaped == 1 && trace.looked == 0)
        // 存下再读，这条路和这些话都还在
        let saved = try #require(StoryJourneyStore.read(projectID: rig.project.id))
        #expect(saved.station(at: 0)?.title == "巷口的一天" && saved.avoiding[StoryJourneyTarget.step(first).key] == true)
    }

    @Test func theHerosJourneyRunsStationByStationToTheTwelfthThenIntoEpisodes() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let rig = try JourneyRig(episodes: 4)
        defer { rig.cleanup() }
        let controller = rig.controller
        let journey = controller.storyJourney
        let settings = AISettingsStore()
        WorkFrameStore.shared.update(rig.project.id) { $0.genre = "成长，温暖"; $0.world = "当代，南方小城"; $0.episodeCount = 4 }
        controller.loadStoryJourneyIfNeeded()
        #expect(journey.record.form == .hero && journey.target == .who)
        // 头一问看眼前，第二问才是想起一件事
        #expect(journey.questions.first == StoryJourneyPresent.seed(for: .who))
        #expect(StoryJourneyQuestions.heroBank(for: .who).contains(journey.questions[1]))

        journey.record.who = StoryJourneyWho(name: "阿梅", identity: "裁缝学徒", task: "每天给人锁扣眼")
        journey.record.stake = StoryJourneyStake(want: "一台缝纫机", fear: "不敢替自己开口", block: "大铺子", price: "教巷子里的人做衣裳")
        journey.record.world = StoryJourneyWorld(places: [StoryJourneyPlace(name: "巷口裁缝铺（平凡世界）", detail: "一张案板")],
                                                 rules: [StoryJourneyRule(rule: "大铺子里量体不许问价", price: "当场请出去")])
        for target in [StoryJourneyTarget.who, .stake, .world] { journey.record.accept(target) }
        // 同行的人：先立导师、伙伴、对手
        controller.openJourneyFrontier()
        #expect(controller.journeyBond == .mentor)
        controller.drawJourney(settings: settings)
        try await rig.settle()
        #expect(journey.record.people.first?.bond == .mentor)
        journey.record.people += [StoryJourneyPerson(name: "小满", identity: "同乡", bond: .ally, want: "开店"),
                                  StoryJourneyPerson(name: "周老板", identity: "大铺子东家", bond: .shadow, want: "收徒")]
        for person in journey.record.people { journey.record.accept(.person(person.id)) }

        // 十一站已经落定，下一处就是第十二站
        journey.record.steps = (1...11).map { StoryJourneyStep(title: "站\($0)", action: "第\($0)站发生的事", hook: "钩子\($0)") }
        for step in journey.record.steps { journey.record.accept(.step(step.id)) }
        // 十二站没走完不分集：没有收场一关，也不靠它
        #expect(controller.journeyBatches.isEmpty)
        controller.openJourneyFrontier()
        guard case .step(let last) = journey.target else { Issue.record("该走第十二站了"); return }
        #expect(journey.record.station(for: last)?.title == "带着礼物回来")
        #expect(journey.questions.first == StoryJourneyPresent.seed(forStation: 12))

        // 再看一眼：还没出戏，对着自己刚写的话
        #expect(journey.move == .notice && controller.journeyMovePrompt == StoryJourneyMove.notice.aboutYours)
        journey.answer = "我上个月教邻居家孩子修车链条"
        journey.noticed = "我上个月教邻居家孩子修车链条"
        #expect(controller.journeyNoticeEchoes)
        // 写了字就不换看法：那一句是对着这一种看法写的，换了就记错了
        controller.swapJourneyMove()
        #expect(journey.move == .notice)
        // 清掉，换一种看法，再对着它写
        journey.noticed = ""
        controller.swapJourneyMove()
        #expect(journey.move == .seat)
        journey.noticed = "他学会以后先去把他妹妹那辆也修了，没告诉我"
        #expect(!controller.journeyNoticeEchoes)
        controller.drawJourney(settings: settings)
        try await rig.settle()
        // 新看见的记成它自己的一类，连同那一种看法；用过的看法记下，下一回换一种
        let kept = journey.record.notes(for: .step(last))
        #expect(kept.map(\.kind) == [.lived, .noticed] && kept[1].question == StoryJourneyMove.seat.aboutYours)
        #expect(journey.record.usedMoves == ["seat"] && journey.record.quietTurns == 0 && journey.move != .seat)
        #expect(journey.record.noticed(for: .step(last))?.contains("妹妹") == true)
        controller.chooseJourney(rival: false, settings: settings)
        try await rig.settle()
        // 出了戏，再看一眼对着的是那版戏，带着这一站的名字
        journey.move = .name
        #expect(controller.journeyMovePrompt.contains("带着礼物回来"))
        controller.acceptJourney()
        #expect(journey.record.isJourneyComplete && journey.errorMessage == nil)

        // 连着三回没再看一眼，收着的那一行也淡下去；想看时照样点得开
        #expect(!controller.journeyIsQuiet)
        journey.record.quietTurns = StoryJourneyNoticing.quietAfter
        #expect(controller.journeyIsQuiet)
        journey.asksAgain = true
        #expect(!controller.journeyIsQuiet)
        // 走完了不再加站
        controller.addJourneyStep()
        #expect(journey.record.steps.count == 12)

        // 十二站分四集，每三站一集；接着就是分集
        #expect(controller.journeyBatches.map(\.steps) == [1...3, 4...6, 7...9, 10...12])
        #expect(journey.target == .episode(1))
        controller.drawJourney(settings: settings)
        try await rig.settle()
        // 这一集的交锋是作者落定的那三站原文
        #expect(journey.record.episodes.first?.conflict.contains("第3站发生的事") == true)
        #expect(controller.journeyPlacement(for: 4)?.stepLabel == "第10–12站")
        #expect(controller.journeySheet.contains("【一站一站】") && controller.journeySheet.contains("带着礼物回来"))
    }

    @Test func aRoundOpensOneBoxAndEveryThreeStationsLooksBack() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        let controller = rig.controller
        let journey = controller.storyJourney
        let settings = AISettingsStore()
        WorkFrameStore.shared.update(rig.project.id) { $0.genre = "成长，温暖"; $0.world = "当代，南方小城" }
        controller.loadStoryJourneyIfNeeded()
        journey.record.who = StoryJourneyWho(name: "阿梅", identity: "裁缝学徒", task: "每天给人锁扣眼")
        journey.record.stake = StoryJourneyStake(want: "一台缝纫机", fear: "不敢替自己开口", block: "大铺子", price: "教巷子里的人做衣裳")
        // 只写地方不算立了世界（要有规矩或东西），那样落定不了
        journey.record.world = StoryJourneyWorld(places: [StoryJourneyPlace(name: "巷口裁缝铺", detail: "一张案板")],
                                                 rules: [StoryJourneyRule(rule: "大铺子里量体不许问价", price: "当场请出去")])
        journey.record.people = [StoryJourneyPerson(name: "周师傅", identity: "老裁缝", bond: .mentor, want: "收个徒弟"),
                                 StoryJourneyPerson(name: "小满", identity: "同乡", bond: .ally, want: "开店"),
                                 StoryJourneyPerson(name: "周老板", identity: "大铺子东家", bond: .shadow, want: "收徒")]
        for target in [StoryJourneyTarget.who, .stake, .world] + journey.record.people.map({ StoryJourneyTarget.person($0.id) }) {
            journey.record.accept(target)
            #expect(journey.record.state(of: target) == .settled)
        }
        func walk(_ numbers: ClosedRange<Int>) {
            journey.record.steps += numbers.map { StoryJourneyStep(title: "站\($0)", action: "第\($0)站发生的事", hook: "钩子\($0)") }
            for step in journey.record.steps { journey.record.accept(.step(step.id)) }
            controller.openJourneyFrontier()
        }
        // 才走两站：还不到回头看
        walk(1...2)
        #expect(controller.journeyLookBack == nil)

        // 一回合默认只摊开「看眼前」那一个框；别的收成一行，点了才展开
        #expect(!controller.journeyLooksAgainOpen && !controller.journeyWritesOwnOpen && !controller.journeyAsksOwnOpen)
        journey.asksAgain = true
        journey.asksOwn = true
        #expect(controller.journeyLooksAgainOpen && controller.journeyAsksOwnOpen)
        // 写了字的那一栏不会自己收起来
        journey.own = "阿梅把剪刀借给了隔壁的孩子"
        #expect(controller.journeyWritesOwnOpen)
        controller.drawJourney(settings: settings)
        try await rig.settle()
        // 出了戏，又都收着
        #expect(!controller.journeyLooksAgainOpen && !controller.journeyWritesOwnOpen && !controller.journeyAsksOwnOpen)
        controller.chooseJourneyOwn(settings: settings)
        try await rig.settle()
        // 牌扣着，不猜直接翻：不记数
        #expect(controller.journeyScreening?.faceDown == true)
        controller.flipJourneyCards()
        #expect(controller.journeyScreening?.faceDown == nil && journey.record.foresaw == 0)
        controller.acceptJourney()

        // 走过三站，到了第四站：回头看第一站
        guard case .step(let fourth) = journey.target else { Issue.record("该走第四站了"); return }
        let first = try #require(controller.journeyLookBack)
        #expect(first.step.id == journey.record.steps[0].id && first.label == "第 1 站「平凡世界」")
        #expect(first.prompt == StoryJourneyLookBack.prompts[0])
        journey.lookBack = "知道她后来教了整条巷子，她那天锁的扣眼原来是练给别人看的"
        controller.noteJourneyLookBack()
        // 记在第一站，算它新看见的；第一站仍是先这样了的；这一张收起来，过几站再问
        let firstTarget = StoryJourneyTarget.step(first.step.id)
        let note = try #require(journey.record.notes(for: firstTarget).last)
        #expect(note.kind == .noticed && note.lookBack == true && note.question == first.prompt)
        #expect(journey.record.noticed(for: firstTarget)?.contains("整条巷子") == true)
        #expect(journey.record.state(of: firstTarget) == .settled && controller.journeyLookBack == nil)
        #expect(journey.record.lookBacks[firstTarget.key] == 3 && journey.target == .step(fourth))
        // 回头看到的，下一站出戏时作为前面说过的话带给模型
        let payload = StoryJourneyService.stepPayload(id: fourth, record: journey.record, frame: "成长")
        let earlier = try JSONSerialization.data(withJSONObject: try #require(payload["earlierNotes"] as? [[String: Any]]))
        #expect(String(decoding: earlier, as: UTF8.self).contains("整条巷子"))

        // 再走三站：先给没看过的第二站，问法换了一句。回到那一处：写了的先记下
        walk(4...6)
        let second = try #require(controller.journeyLookBack)
        #expect(second.number == 2 && second.prompt == StoryJourneyLookBack.prompts[1])
        journey.lookBack = "那天她推掉的，在周师傅眼里是她头一回替自己开口"
        controller.openJourneyLookBack()
        #expect(journey.target == .step(second.step.id))
        #expect(journey.record.notes(for: .step(second.step.id)).last?.lookBack == true)
        controller.openJourneyFrontier()
        #expect(controller.journeyLookBack == nil)

        // 再走三站：那一张摆着就出戏，写了的照样记下
        walk(7...9)
        let third = try #require(controller.journeyLookBack)
        #expect(third.number == 3)
        journey.lookBack = "原来那天她已经在等人来叫她"
        controller.drawJourney(settings: settings)
        try await rig.settle()
        #expect(journey.record.notes(for: .step(third.step.id)).last?.answer == "原来那天她已经在等人来叫她")
        #expect(journey.record.trace.lookedBack == 3 && journey.lookBack.isEmpty)
        let saved = try #require(StoryJourneyStore.read(projectID: rig.project.id))
        #expect(saved.lookBacks.count == 3)
    }

    @Test func notLookingBackThisTimeIsRememberedAndNotAskedAgainSoon() throws {
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        let controller = rig.controller
        let journey = controller.storyJourney
        controller.loadStoryJourneyIfNeeded()
        journey.record.form = .open
        journey.record.steps = (1...3).map { StoryJourneyStep(title: "步\($0)", action: "第\($0)步发生的事", hook: "钩子\($0)") }
        for step in journey.record.steps { journey.record.accept(.step(step.id)) }
        controller.openJourney(.step(UUID()))
        let look = try #require(controller.journeyLookBack)
        #expect(look.label == "第 1 步「步1」")
        // 写了一半，这次不看：不记，过几步再问
        journey.lookBack = "写了一半"
        controller.skipJourneyLookBack()
        #expect(controller.journeyLookBack == nil && journey.record.notes(for: .step(look.step.id)).isEmpty)
        #expect(journey.record.lookBacks == [StoryJourneyTarget.step(look.step.id).key: 3] && journey.lookBack.isEmpty)
        #expect(journey.record.trace.lookedBack == 0)
    }

    @Test func lookingBackStaysFoldedAndWhatWasWrittenIsKeptWhenTheAuthorWalksAway() throws {
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        let controller = rig.controller
        let journey = controller.storyJourney
        controller.loadStoryJourneyIfNeeded()
        journey.record.form = .open
        journey.record.steps = (1...3).map { StoryJourneyStep(title: "步\($0)", action: "第\($0)步发生的事", hook: "钩子\($0)") }
        for step in journey.record.steps { journey.record.accept(.step(step.id)) }
        let next = StoryJourneyTarget.step(UUID())
        controller.openJourney(next)
        let look = try #require(controller.journeyLookBack)
        let looked = StoryJourneyTarget.step(look.step.id)
        // 那一问默认收成一行：这一回合摊开的仍只有「看眼前」那一个框
        #expect(!controller.journeyLooksBackOpen)
        journey.looksBack = true
        #expect(controller.journeyLooksBackOpen)
        // 没写字就走开去看那一步：不算看过，回来还问，又收成一行
        controller.openJourney(looked)
        #expect(journey.record.lookBacks.isEmpty)
        controller.openJourney(next)
        #expect(controller.journeyLookBack?.step.id == look.step.id && !controller.journeyLooksBackOpen)
        // 同一处重开（比如跳过一站）：写了一半的不清，那一栏也不收
        journey.lookBack = "原来第一步就埋着"
        controller.openJourney(next)
        #expect(journey.lookBack == "原来第一步就埋着" && controller.journeyLooksBackOpen)
        // 写了字再走开：记下，不白丢
        controller.openJourney(looked)
        #expect(journey.record.notes(for: looked).last?.answer == "原来第一步就埋着")
        #expect(journey.record.notes(for: looked).last?.lookBack == true)
        #expect(journey.record.lookBacks[looked.key] == 3 && journey.lookBack.isEmpty)
    }

    @Test func halfWrittenWordsWaitWhereTheyWereWritten() throws {
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        let controller = rig.controller
        let journey = controller.storyJourney
        controller.loadStoryJourneyIfNeeded()
        journey.record.form = .open
        journey.record.steps = (1...2).map { StoryJourneyStep(title: "步\($0)", action: "第\($0)步发生的事", hook: "钩子\($0)") }
        let first = StoryJourneyTarget.step(journey.record.steps[0].id)
        for step in journey.record.steps { journey.record.accept(.step(step.id)) }

        // 新的一步写了一半，去左栏看第一步，再回来：都还在，连同当时对着的那一问、那一种看法
        controller.openJourney(.step(UUID()))
        let asked = journey.chosenQuestion
        journey.answer = "我舅舅借钱办了三十桌酒"
        journey.own = "他当众认下来"
        journey.noticed = "从门卫那边看"
        let move = journey.move
        controller.openJourney(first)
        #expect(journey.answer.isEmpty && journey.own.isEmpty && journey.noticed.isEmpty)
        controller.openJourney(.step(UUID()))
        #expect(journey.answer == "我舅舅借钱办了三十桌酒" && journey.own == "他当众认下来" && journey.noticed == "从门卫那边看")
        #expect(journey.chosenQuestion == asked && journey.move == move)
        #expect(controller.journeyWritesOwnOpen && controller.journeyLooksAgainOpen)

        // 「先这样，往下走」：「再看一眼」写下的记在那一处；你先写了一半的按那一处存着，回去还在
        controller.openJourney(first)
        #expect(journey.own.isEmpty)
        journey.noticed = "饭盒其实是给门卫看的"
        journey.own = "她把饭盒收回去了"
        let looked = journey.move
        controller.acceptJourney()
        let kept = try #require(journey.record.notes(for: first).last)
        #expect(kept.kind == .noticed && kept.answer == "饭盒其实是给门卫看的" && kept.question == looked.aboutDraft(station: nil))
        #expect(journey.record.usedMoves == [looked.rawValue] && journey.target != first && journey.noticed.isEmpty)
        // 回到新的一步：刚才那一半还在；回到第一步：你先写了一半的还在，记下了的不再摆着
        controller.openJourney(.step(UUID()))
        #expect(journey.answer == "我舅舅借钱办了三十桌酒" && journey.noticed == "从门卫那边看")
        controller.openJourney(first)
        #expect(journey.own == "她把饭盒收回去了" && journey.noticed.isEmpty)
    }

    @Test func reopeningTheSameTurnOrAMovedStationKeepsWhatWasWritten() throws {
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        let controller = rig.controller
        let journey = controller.storyJourney
        controller.loadStoryJourneyIfNeeded()
        #expect(journey.target == .who && journey.record.form == .hero)

        // 还什么都没落时换走法：讲谁那一栏答了的还在，连同它答的那一问
        let asked = journey.chosenQuestion
        journey.answer = "我舅舅借钱办了三十桌酒"
        controller.setJourneyForm(.open)
        #expect(journey.record.form == .open && journey.target == .who)
        #expect(journey.answer == "我舅舅借钱办了三十桌酒" && journey.chosenQuestion == asked)
        controller.setJourneyForm(.hero)
        journey.answer = ""

        // 新的一步：没答题，只写了自己那一句和新看见的，跳过这一站——字留着，问题换成顶上来那一站的
        controller.openJourney(.step(UUID()))
        #expect(controller.journeyStationIndex == 0 && journey.questions.first == StoryJourneyPresent.seed(forStation: 1))
        journey.own = "阿梅把剪刀借给了隔壁的孩子"
        journey.noticed = "从门卫那边看"
        let move = journey.move
        controller.skipJourneyStation()
        #expect(journey.record.station(at: 0)?.number == 2)
        #expect(journey.own == "阿梅把剪刀借给了隔壁的孩子" && journey.noticed == "从门卫那边看" && journey.move == move)
        #expect(journey.questions.first == StoryJourneyPresent.seed(forStation: 2))
        #expect(controller.journeyWritesOwnOpen && controller.journeyLooksAgainOpen)

        // 照着一问答了，再在前面加一站、把跳过的摆回来：答的那一句和它答的那一问一起留着
        let answered = journey.questions
        let chosen = journey.chosenQuestion
        journey.answer = "橱窗里那台机器还在"
        controller.insertJourneyStation()
        #expect(journey.record.station(at: 0)?.isOwn == true)
        #expect(journey.answer == "橱窗里那台机器还在" && journey.questions == answered && journey.chosenQuestion == chosen)
        controller.restoreJourneyStations()
        #expect(journey.record.skippedStations.isEmpty)
        #expect(journey.answer == "橱窗里那台机器还在" && journey.own == "阿梅把剪刀借给了隔壁的孩子" && journey.noticed == "从门卫那边看")
        // 点左栏正对着的这一处：什么都不丢
        controller.openJourney(journey.target)
        #expect(journey.answer == "橱窗里那台机器还在" && journey.questions == answered && journey.own == "阿梅把剪刀借给了隔壁的孩子")

        // 走开以后这一站换掉了：答了的连同那一问回来；没答的，问题按现在这一站重抽，写下的照样回来
        controller.openJourney(.who)
        let station = try #require(journey.record.station(at: 0))
        journey.record.skipStation(at: 0)
        #expect(journey.record.station(at: 0)?.id != station.id)
        controller.openJourney(.step(UUID()))
        #expect(journey.answer == "橱窗里那台机器还在" && journey.questions == answered && journey.chosenQuestion == chosen)
        // 这时路是 [1, 2, …]（自己加的那站刚跳过）；连跳两站到第 3 站，和答题时对着的第 2 站不同
        journey.answer = ""
        controller.openJourney(.who)
        #expect(journey.record.station(at: 0)?.number == 1)
        journey.record.skipStation(at: 0)
        journey.record.skipStation(at: 0)
        #expect(journey.record.station(at: 0)?.number == 3)
        controller.openJourney(.step(UUID()))
        #expect(journey.own == "阿梅把剪刀借给了隔壁的孩子" && journey.noticed == "从门卫那边看" && journey.move == move)
        #expect(journey.questions.first == StoryJourneyPresent.seed(forStation: 3))
        #expect(journey.questions == StoryJourneyQuestions.pick(for: journey.target, in: journey.record) && journey.questions != answered)

        // 什么都没写时，同一处重开照旧按眼下重抽
        journey.own = ""
        journey.noticed = ""
        controller.openJourney(journey.target)
        #expect(journey.questions == StoryJourneyQuestions.pick(for: journey.target, in: journey.record))
        #expect(journey.move == StoryJourneyMove.next(after: journey.record.usedMoves))
    }

    @Test func aDrawThatDoesNotComeThroughGivesANewStepItsWordsBack() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        // 只让这个项目的出戏失败：别的测试同时在跑，用的是各自的存储
        let storeRoot = try LockedBundleStore.project(rig.project.id).root.path
        defer { CreativePreviewClient.storyJourneyFailuresForTesting[storeRoot] = nil }
        let controller = rig.controller
        let journey = controller.storyJourney
        let settings = AISettingsStore()
        WorkFrameStore.shared.update(rig.project.id) { $0.genre = "寓言"; $0.world = "当代，南方小城" }
        controller.loadStoryJourneyIfNeeded()
        journey.record.who = StoryJourneyWho(name: "阿梅", identity: "裁缝学徒", task: "每天给人锁扣眼")
        journey.record.stake = StoryJourneyStake(want: "一台缝纫机", fear: "不敢替自己开口", block: "大铺子", price: "教巷子里的人做衣裳")
        controller.openJourney(.step(UUID()))
        let target = journey.target
        guard case .step(let id) = target else { Issue.record("该走新的一步了"); return }
        let asked = try #require(journey.chosenQuestion)
        journey.answer = "橱窗里那台机器还在"
        journey.own = "阿梅把剪刀借给了隔壁的孩子"
        journey.noticed = "从门卫那边看"
        let move = journey.move
        // 前面已经连着两回没写新看见的：出戏会把它清零，没出成要退回 2
        journey.record.quietTurns = 2
        let before = journey.record

        // 出戏失败：这一步还没落进存档，写下的放回输入框，不挂在一个再也打不开的编号下
        CreativePreviewClient.storyJourneyFailuresForTesting[storeRoot] = "模型没回来"
        controller.drawJourney(settings: settings)
        #expect(journey.isRunning && journey.isDrafting && journey.answer.isEmpty && journey.record.notes[target.key]?.count == 3)
        // 等的时候存档里不写这一趟记在它名下的：这时关了 app，不留一个再也打不开的编号，记数也不多算
        let waiting = try #require(StoryJourneyStore.read(projectID: rig.project.id))
        #expect(waiting.notes[target.key] == nil && waiting.turns == before.turns && waiting.usedMoves == before.usedMoves)
        // 等的时候这一回合的几栏是锁着的：换问、换看法都不动
        let shown = journey.questions
        let drafting = journey.move
        controller.swapJourneyQuestions()
        controller.swapJourneyMove()
        #expect(journey.questions == shown && journey.record.askedQuestions == before.askedQuestions + [asked])
        #expect(journey.move == drafting && journey.record.quietTurns == 0)
        try await rig.settle()
        #expect(journey.errorMessage?.contains("模型没回来") == true && journey.errorMessage?.contains("放回原处") == true)
        #expect(journey.target == target && journey.answer == "橱窗里那台机器还在" && journey.chosenQuestion == asked)
        #expect(journey.own == "阿梅把剪刀借给了隔壁的孩子" && journey.noticed == "从门卫那边看" && journey.move == move)
        #expect(journey.record.notes[target.key] == nil && journey.record.owns[target.key] == nil && !controller.journeyChoicePending)
        #expect(journey.record.turns == before.turns && journey.record.usedMoves == before.usedMoves)
        #expect(journey.record.askedQuestions == before.askedQuestions && journey.record.quietTurns == before.quietTurns)
        #expect(journey.record.trace == before.trace)
        #expect(try #require(StoryJourneyStore.read(projectID: rig.project.id)).notes[target.key] == nil)

        // 出戏途中取消：此刻就放回去；被取消的那一趟醒过来也不再动它
        CreativePreviewClient.storyJourneyFailuresForTesting[storeRoot] = nil
        controller.drawJourney(settings: settings)
        #expect(journey.isRunning && journey.own.isEmpty)
        controller.cancelJourney()
        #expect(!journey.isRunning && journey.errorMessage?.contains("放回原处") == true)
        #expect(journey.answer == "橱窗里那台机器还在" && journey.own == "阿梅把剪刀借给了隔壁的孩子" && journey.noticed == "从门卫那边看")
        #expect(journey.move == move && journey.chosenQuestion == asked)
        #expect(journey.record.notes[target.key] == nil && journey.record.turns == before.turns && journey.record.trace == before.trace)
        try await Task.sleep(for: .seconds(3))
        #expect(!journey.isRunning && !journey.record.holds(target) && journey.answer == "橱窗里那台机器还在")

        // 出成了：这一步落进存档，字记在它名下；作者那一版这时才摆上
        controller.drawJourney(settings: settings)
        try await rig.settle()
        #expect(journey.errorMessage == nil && journey.record.holds(target) && journey.drawUndo == nil)
        #expect(journey.record.notes(for: target).map(\.kind) == [.lived, .own, .noticed])
        #expect(journey.record.owns[target.key] == "阿梅把剪刀借给了隔壁的孩子" && journey.record.turns == before.turns + 1)
        #expect(journey.record.usedMoves == before.usedMoves + [move.rawValue])

        // 形状上点一格，再写一句、重出这一步：没出成，已经在存档里的这一步也一样——这一句放回输入框，
        // 不悄悄记在那一处（作者看不见，再写一遍就发两回）；上一回留着等他挑的那一版还在，点的那一格也在
        controller.setJourneyDistance(4, step: id)
        journey.own = "她把剪刀收回来了"
        let quiet = journey.record.quietTurns
        CreativePreviewClient.storyJourneyFailuresForTesting[storeRoot] = "模型没回来"
        controller.drawJourney(settings: settings)
        // 已经落进存档的一处也一样：这一趟记下的出成了才写进存档；等的时候点的那一格照写
        let saving = try #require(StoryJourneyStore.read(projectID: rig.project.id))
        #expect(saving.notes[target.key]?.count == 3 && saving.steps.first?.distance == 4 && journey.record.quietTurns == quiet + 1)
        try await rig.settle()
        #expect(journey.errorMessage?.contains("放回原处") == true && journey.own == "她把剪刀收回来了")
        #expect(journey.record.notes(for: target).map(\.kind) == [.lived, .own, .noticed] && journey.record.turns == before.turns + 1)
        #expect(journey.record.quietTurns == quiet)
        #expect(try #require(StoryJourneyStore.read(projectID: rig.project.id)).notes[target.key]?.count == 3)
        #expect(journey.record.owns[target.key] == "阿梅把剪刀借给了隔壁的孩子" && controller.journeyOwnVersion != nil)
        journey.own = ""
        // 留下自己那一版：这一步换成他写的，形状上那一格照样留着
        controller.chooseJourneyOwn(settings: settings)
        try await rig.settle()
        #expect(journey.record.steps.first?.action == "阿梅把剪刀借给了隔壁的孩子" && journey.record.steps.first?.distance == 4)

        // 重出成了，再挑另一版：两回都不冲掉作者点的那一格
        CreativePreviewClient.storyJourneyFailuresForTesting[storeRoot] = nil
        controller.drawJourney(settings: settings)
        try await rig.settle()
        #expect(journey.errorMessage == nil && journey.record.steps.first?.distance == 4 && controller.journeyRival != nil)
        controller.chooseJourney(rival: true, settings: settings)
        try await rig.settle()
        #expect(journey.record.steps.first?.distance == 4 && journey.record.steps.count == 1)
    }

    @Test func aTripTheAuthorCancelledDoesNotLandWhenTheModelAnswersLate() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        // 这个项目的模型回话慢，也不理会取消：取消以后它照样回来
        let storeRoot = try LockedBundleStore.project(rig.project.id).root.path
        CreativePreviewClient.storyJourneyLateAnswersForTesting[storeRoot] = .milliseconds(600)
        defer { CreativePreviewClient.storyJourneyLateAnswersForTesting[storeRoot] = nil }
        let controller = rig.controller
        let journey = controller.storyJourney
        let settings = AISettingsStore()
        WorkFrameStore.shared.update(rig.project.id) { $0.genre = "寓言"; $0.world = "当代，南方小城" }
        controller.loadStoryJourneyIfNeeded()
        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(25)) }
        }

        // 第一次出讲谁、等的时候：存档里没有这一趟的字（关了 app 不留作者看不见、却会跟着下一回发出去的那一条）
        #expect(journey.target == .who)
        journey.answer = "我舅舅借钱办了三十桌酒"
        controller.drawJourney(settings: settings)
        let waiting = try #require(StoryJourneyStore.read(projectID: rig.project.id))
        #expect(waiting.notes[StoryJourneyTarget.who.key] == nil && waiting.turns == 0 && waiting.askedQuestions.isEmpty)
        // 取消了，模型才回话：晚到的那一版不放进存档；放回的字、取消以后作者又写的，都不动
        controller.cancelJourney()
        #expect(journey.answer == "我舅舅借钱办了三十桌酒" && journey.errorMessage?.contains("放回原处") == true)
        journey.own = "取消以后又写的一句"
        try await Task.sleep(for: .seconds(3))
        #expect(journey.record.who == nil && journey.record.notes[StoryJourneyTarget.who.key] == nil && !journey.isRunning)
        #expect(journey.answer == "我舅舅借钱办了三十桌酒" && journey.own == "取消以后又写的一句" && journey.drawUndo == nil)
        #expect(journey.errorMessage?.contains("已取消") == true)

        // 出成了、观众还在猜时先这样往下走：晚到的牌不再摆上来
        journey.own = ""
        controller.drawJourney(settings: settings)
        try await rig.settle()
        #expect(journey.record.who != nil)
        controller.acceptJourney()
        #expect(journey.target == .stake)
        controller.drawJourney(settings: settings)
        try await waitFor { journey.running == "盲猜观众在猜" }
        #expect(journey.running == "盲猜观众在猜" && journey.record.stake != nil)
        controller.acceptJourney()
        #expect(!journey.isRunning && journey.record.state(of: .stake) == .settled)
        try await Task.sleep(for: .seconds(3))
        #expect(journey.record.screenings[StoryJourneyTarget.stake.key] == nil && !journey.isRunning)

        // 一步戏出好了、另一版还在出时取消：出好的这一版留着，晚到的另一版不摆，也不摊牌
        controller.openJourney(.step(UUID()))
        let step = journey.target
        journey.answer = "橱窗里那台机器还在"
        controller.drawJourney(settings: settings)
        try await waitFor { journey.running == "再出另一版" }
        #expect(journey.running == "再出另一版" && journey.record.holds(step) && journey.drawUndo == nil)
        controller.cancelJourney()
        #expect(journey.errorMessage == "已取消。已经出好的戏留着。" && journey.answer.isEmpty)
        try await Task.sleep(for: .seconds(3))
        #expect(journey.record.holds(step) && journey.record.rivals[step.key] == nil && journey.record.screenings[step.key] == nil)
        #expect(!journey.isRunning && journey.record.notes(for: step).map(\.answer) == ["橱窗里那台机器还在"])
        // 出好的这一版出成时就存下了
        #expect(try #require(StoryJourneyStore.read(projectID: rig.project.id)).holds(step))
    }

    @Test func anEditSavedOnLeavingLandsWhereItWasWritten() throws {
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        let controller = rig.controller
        let journey = controller.storyJourney
        controller.loadStoryJourneyIfNeeded()
        journey.record.form = .open
        journey.record.steps = (1...2).map { StoryJourneyStep(title: "步\($0)", action: "第\($0)步发生的事", hook: "钩子\($0)") }
        let first = StoryJourneyTarget.step(journey.record.steps[0].id)
        let second = StoryJourneyTarget.step(journey.record.steps[1].id)
        // 在第一步改了一栏，没离开那一栏就点了第二步：那一下离开时才存，存进第一步，第二步不动
        controller.openJourney(first)
        controller.openJourney(second)
        controller.editJourneyLine("action", to: "第1步作者改过", in: first, from: "第1步发生的事")
        #expect(journey.record.steps[0].action == "第1步作者改过" && journey.record.steps[0].authorEdited == true)
        #expect(journey.record.steps[1].action == "第2步发生的事" && journey.record.steps[1].authorEdited == nil)
        // 那一栏底下已经换了（重出了）：这一下不存，不把新出的盖掉
        journey.record.steps[1].action = "第2步重出的"
        controller.editJourneyLine("action", to: "旧的改动", in: second, from: "第2步发生的事")
        #expect(journey.record.steps[1].action == "第2步重出的" && journey.record.steps[1].authorEdited == nil)
    }

    @Test func aGuessWrittenBeforeTheFlipIsNeverLost() async throws {
        let previewToken = CreativePreviewClient.beginTesting()
        defer { CreativePreviewClient.endTesting(previewToken) }
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        let controller = rig.controller
        let journey = controller.storyJourney
        let settings = AISettingsStore()
        WorkFrameStore.shared.update(rig.project.id) { $0.genre = "年代家庭剧"; $0.world = "1994 年，皖南县城" }
        controller.loadStoryJourneyIfNeeded()
        journey.record.form = .open
        journey.record.who = StoryJourneyWho(name: "阿梅", identity: "挡车工", task: "要回让岗字据")
        journey.record.stake = StoryJourneyStake(want: "保住工位", fear: "母亲知道", block: "弟弟管名单", price: "当众说破")
        journey.record.steps = (1...2).map { StoryJourneyStep(title: "步\($0)", action: "第\($0)步发生的事", hook: "钩子\($0)") }
        let first = StoryJourneyTarget.step(journey.record.steps[0].id)
        let second = StoryJourneyTarget.step(journey.record.steps[1].id)
        journey.record.accept(first)
        // 第二步上一轮翻开过，是近了；新的一轮牌扣着时，这一张先拿掉
        journey.record.steps[1].drift = .closer
        controller.openJourney(second)
        controller.screenJourney(settings: settings)
        try await rig.settle()
        #expect(controller.journeyScreening?.faceDown == true && journey.record.steps[1].drift == nil)

        // 正在出戏时不翻：出完了这一轮牌就换掉
        journey.foreseen = "她会先去找弟弟"
        journey.running = "出戏中"
        controller.flipJourneyCards()
        #expect(controller.journeyScreening?.faceDown == true && journey.foreseen == "她会先去找弟弟")
        journey.running = nil

        // 写了一半走开：跟着扣着的牌存下，回来还在；还没翻，不记数
        controller.openJourney(first)
        #expect(journey.foreseen.isEmpty && journey.record.screenings[second.key]?.foreseen == "她会先去找弟弟")
        controller.openJourney(second)
        #expect(journey.foreseen == "她会先去找弟弟" && journey.record.foresaw == 0)

        // 改了字，牌作废、那一栏收起来；再让观众猜一次，写的那一句还在
        controller.editJourneyLine("action", to: "第2步作者改过")
        #expect(controller.journeyScreening == nil && journey.foreseen == "她会先去找弟弟")
        controller.screenJourney(settings: settings)
        try await rig.settle()
        #expect(controller.journeyScreening?.faceDown == true && journey.foreseen == "她会先去找弟弟")
        #expect(journey.record.steps[1].drift == nil)

        // 没翻就先这样往下走：先翻开，猜的那一句跟牌摆在一起，近了远了也落到这一步上
        controller.acceptJourney()
        let screening = try #require(journey.record.screenings[second.key])
        #expect(screening.faceDown == nil && screening.foreseen == "她会先去找弟弟")
        #expect(journey.record.foresaw == 1 && screening.drift == .farther && journey.record.steps[1].drift == .farther)
        #expect(journey.record.state(of: second) == .settled && journey.target != second && journey.foreseen.isEmpty)
        let saved = try #require(StoryJourneyStore.read(projectID: rig.project.id))
        #expect(saved.screenings[second.key]?.foreseen == "她会先去找弟弟" && saved.foresaw == 1)
    }

    @Test func aFilmHasNoEpisodesToSplit() throws {
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        var record = StoryJourneyRecord()
        record.form = .open
        record.steps = [StoryJourneyStep(title: "一", action: "发生的事", hook: "钩子")]
        rig.controller.storyJourney.record = record
        #expect(rig.controller.journeyEpisodeTotal == 1 && rig.controller.journeyBatches.isEmpty)
    }
}

@MainActor
private final class JourneyRig {
    let container: ModelContainer
    let project: StoryProject
    let controller: ScreenplayPlanningController

    init(episodes: Int) throws {
        container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        project = StoryProject(title: "故事页走查")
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

    /// 等这一回合的出戏与摊牌做完
    func settle() async throws {
        for _ in 0..<400 where controller.storyJourney.isRunning {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!controller.storyJourney.isRunning)
    }

    func cleanup() {
        WorkFrameStore.shared.forget(project.id)
        if let root = try? LockedBundleStore.project(project.id).root { try? FileManager.default.removeItem(at: root) }
    }
}

/// 故事页的设计回到正文页：写正文的请求、节拍条上的位置、看一眼的参照。
@MainActor @Suite(.serialized)
struct StoryJourneyScriptTests {
    private func record() -> StoryJourneyRecord {
        var record = StoryJourneyRecord()
        record.form = .open
        record.who = StoryJourneyWho(name: "梅素芬", identity: "挡车工", task: "要回让岗字据")
        record.stake = StoryJourneyStake(want: "保住工位", fear: "母亲知道", block: "弟弟管名单", price: "当众说破")
        record.people = [StoryJourneyPerson(name: "梅素林", identity: "弟弟", bond: .blocks, want: "留下妻子", pull: "嘴上叫姐"),
                         StoryJourneyPerson(name: "没落定的人", identity: "路人", bond: .alongside, want: "看热闹")]
        record.steps = [StoryJourneyStep(title: "饭盒摆门口", action: "她把饭盒摆在厂办门口。", hook: "他开不开抽屉？"),
                        StoryJourneyStep(title: "袖口擦三下", action: "他把姐姐的名字划进买断栏。", hook: "她何时发现？")]
        record.ending = StoryJourneyEnding(got: .gotBut, paid: "那台车", title: "字据念完了", action: "她交了车头的钥匙。")
        record.episodes = (1...4).map {
            StoryJourneyEpisode(episode: $0, title: "集\($0)", situation: "情境\($0)", conflict: "交锋\($0)", close: "收尾\($0)")
        }
        for target in [StoryJourneyTarget.who, .stake, .person(record.people[0].id), .step(record.steps[0].id), .ending,
                       .episode(1), .episode(2), .episode(4)] {
            record.accept(target)
        }
        return record
    }

    @Test func writingAnEpisodeCarriesOnlyWhatTheAuthorSettled() throws {
        let payload = try #require(CreativeWritingContextBuilder.buildJourneyPayload(
            record(), currentEpisode: 2, episodeTotal: 4, previousEpisodeEndingText: "上一集的最后一行"))
        #expect(payload.lead?.contains("梅素芬") == true && payload.price == "当众说破")
        // 没落定的人和没落定的那一步不带
        #expect(payload.people.map(\.name) == ["梅素林"] && payload.people[0].toLead == "拦他的")
        #expect(payload.steps.map(\.number) == [1])
        #expect(payload.currentEpisodeOutline?.conflict == "交锋2" && payload.previousEpisodeOutline?.close == "收尾1")
        #expect(payload.endingMode == "留扣" && payload.previousEpisodeEndingText == "上一集的最后一行")
        #expect(payload.ending?.contains("交出：那台车") == true)

        // 第 3 集没落定：没有本集梗概；最后一集收场
        let third = try #require(CreativeWritingContextBuilder.buildJourneyPayload(record(), currentEpisode: 3, episodeTotal: 4, previousEpisodeEndingText: nil))
        #expect(third.currentEpisodeOutline == nil && third.previousEpisodeOutline?.episode == 2)
        let last = try #require(CreativeWritingContextBuilder.buildJourneyPayload(record(), currentEpisode: 4, episodeTotal: 4, previousEpisodeEndingText: nil))
        #expect(last.endingMode == "收场")
        // 什么都没落定就不带
        #expect(CreativeWritingContextBuilder.buildJourneyPayload(StoryJourneyRecord(), currentEpisode: 1, episodeTotal: 4, previousEpisodeEndingText: nil) == nil)
        #expect(CreativeWritingContextBuilder.buildJourneyPayload(nil, currentEpisode: 1, episodeTotal: 4, previousEpisodeEndingText: nil) == nil)
        #expect(StoryAITask.creativeWriting.instruction.contains("storyJourney"))
    }

    @Test func theScriptPageKnowsWhichStepAnEpisodePlays() throws {
        let rig = try JourneyRig(episodes: 4)
        defer { rig.cleanup() }
        let controller = rig.controller
        WorkFrameStore.shared.update(rig.project.id) { $0.genre = "年代家庭剧"; $0.episodeCount = 4 }
        // 故事页还没走出一步：没有位置，也没有参照
        controller.loadStoryJourneyIfNeeded()
        #expect(controller.journeyPlacement(for: 1) == nil && controller.glanceJourney(episode: 1) == nil)

        controller.storyJourney.record = record()
        // 三步（含收场）分四集：头一步两集
        let first = try #require(controller.journeyPlacement(for: 2))
        #expect(first.stepLabel == "第1步" && first.stepTitle == "饭盒摆门口" && first.title == "集2")
        #expect(first.previousClose == "收尾1" && !first.isLast)
        let last = try #require(controller.journeyPlacement(for: 4))
        #expect(last.stepLabel == "收场" && last.isLast)
        #expect(controller.journeyPlacement(for: 5) == nil)

        let glance = try #require(controller.glanceJourney(episode: 4))
        #expect(glance.endingMode == "收场" && glance.conflict == "交锋4" && glance.mainBrain?.contains("梅素芬") == true)

        // 从正文页回来，落在这一集所在的那一批
        controller.openJourney(episode: 2)
        #expect(controller.storyJourney.target == .episode(1))
        #expect(GlanceVantage.bagua.title == "大纲")
    }
}
