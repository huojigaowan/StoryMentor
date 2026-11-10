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
        controller.acceptJourney()
        #expect(journey.target == .world)

        // 他活在哪：没写时代不出
        #expect(controller.journeyBlocker?.contains("时代") == true)
        WorkFrameStore.shared.update(rig.project.id) { $0.world = "1994 年，皖南县城" }
        controller.drawJourney(settings: settings)
        try await rig.settle()
        controller.acceptJourney()

        // 身边的人：先立三个位置
        for bond in ScreenplayPlanningController.journeyCoreBonds {
            #expect(controller.journeyBond == bond)
            controller.drawJourney(settings: settings)
            try await rig.settle()
            #expect(journey.errorMessage == nil)
            controller.acceptJourney()
        }
        #expect(journey.record.people.map(\.bond) == ScreenplayPlanningController.journeyCoreBonds)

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
        #expect(journey.record.steps[0].drift == .farther && controller.journeyTurnState == .shown)
        // 再答一句，重出两版，还是那一步
        journey.wish = "我想让他当众认下来"
        controller.drawJourney(settings: settings)
        try await rig.settle()
        #expect(journey.record.steps.map(\.id) == [first] && controller.journeyRival != nil)
        #expect(journey.record.notes(for: .step(first)).map(\.kind) == [.wish])
        #expect(journey.record.avoided(for: .step(first)).count == 3)
        controller.chooseJourney(rival: false, settings: settings)
        try await rig.settle()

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

    @Test func aFilmHasNoEpisodesToSplit() throws {
        let rig = try JourneyRig(episodes: 1)
        defer { rig.cleanup() }
        var record = StoryJourneyRecord()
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
