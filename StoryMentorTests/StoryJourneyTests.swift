import Foundation
import Testing
@testable import StoryMentor

/// 故事页的存档、盲猜裁剪与解析。不调模型。
@MainActor @Suite(.serialized)
struct StoryJourneyTests {
    private static let frame = "类型与基调：年代家庭剧\n时代与世界：1994 年，皖南县城"

    /// 每一项都带一个认得出的记号，好查它进没进请求。
    private func sample(steps: Int = 4) -> StoryJourneyRecord {
        var record = StoryJourneyRecord()
        record.form = .open
        record.who = StoryJourneyWho(name: "梅素芬", identity: "挡车工", task: "要回让岗字据")
        record.stake = StoryJourneyStake(want: "WANT保住工位", fear: "FEAR母亲知道", block: "BLOCK弟弟管名单", price: "PRICE当众说破")
        record.world = StoryJourneyWorld(
            places: [StoryJourneyPlace(name: "细纱车间", detail: "PLACE三班倒")],
            props: [StoryJourneyProp(name: "让岗字据", detail: "PROP压在饼干盒底")],
            rules: [StoryJourneyRule(rule: "RULE顶替只许一人", price: "退回工龄")]
        )
        record.people = (1...3).map {
            StoryJourneyPerson(name: "人\($0)", identity: "身份\($0)", bond: .blocks,
                               want: "PWANT\($0)", price: "PPRICE\($0)", pull: "PPULL\($0)")
        }
        record.steps = (1...max(1, steps)).map {
            StoryJourneyStep(title: "步\($0)", action: "ACTION\($0)发生的事", hook: "HOOK\($0)的钩子")
        }
        return record
    }

    private func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    // MARK: 盲

    @Test func aStepsAudienceSeesOnlyWhatCameBeforeIt() throws {
        let record = sample()
        let seen = try json(record.seen(for: .step(record.steps[2].id), frame: Self.frame))
        #expect(seen.contains("ACTION1") && seen.contains("HOOK2"))
        #expect(!seen.contains("ACTION3") && !seen.contains("HOOK3"))
        #expect(!seen.contains("ACTION4") && !seen.contains("HOOK4"))
        // 「得交出的」是全剧的底，谁也不提前看到
        #expect(!seen.contains("PRICE当众说破"))
        #expect(seen.contains("WANT保住工位") && seen.contains("BLOCK弟弟管名单"))
    }

    @Test func theOpeningStepHasNoStoryBehindIt() throws {
        let record = sample()
        let seen = try json(record.seen(for: .step(record.steps[0].id), frame: Self.frame))
        #expect(!seen.contains("ACTION"))
        #expect(seen.contains("梅素芬"))
    }

    @Test func aStepNotYetInTheRecordSeesEveryStepSoFar() throws {
        let record = sample(steps: 2)
        let seen = try json(record.seen(for: .step(UUID()), frame: Self.frame))
        #expect(seen.contains("ACTION1") && seen.contains("ACTION2"))
    }

    @Test func theStakeAudienceKnowsOnlyTheFrameAndThePerson() throws {
        let seen = try json(sample().seen(for: .stake, frame: Self.frame))
        #expect(seen.contains("梅素芬") && seen.contains("年代家庭剧"))
        for hidden in ["WANT", "FEAR", "BLOCK", "PRICE", "RULE", "PWANT", "ACTION"] {
            #expect(!seen.contains(hidden), "\(hidden) 不该让猜「他要什么」的观众看到")
        }
    }

    @Test func theWorldAudienceHasNotMetTheWorldOrWhatBlocksHim() throws {
        let seen = try json(sample().seen(for: .world, frame: Self.frame))
        #expect(seen.contains("WANT保住工位") && seen.contains("FEAR母亲知道"))
        for hidden in ["BLOCK", "PRICE", "RULE", "PROP", "PLACE", "PWANT", "ACTION"] {
            #expect(!seen.contains(hidden))
        }
    }

    @Test func aPersonsAudienceKnowsEarlierPeopleAndOnlyThisOnesFace() throws {
        let record = sample()
        let seen = try json(record.seen(for: .person(record.people[1].id), frame: Self.frame))
        #expect(seen.contains("PWANT1"))
        #expect(seen.contains("人2") && seen.contains("身份2"))
        #expect(!seen.contains("PWANT2") && !seen.contains("PPULL2"))
        #expect(!seen.contains("人3") && !seen.contains("PWANT3"))
        #expect(!seen.contains("ACTION"))
    }

    @Test func anEpisodesAudienceSeesOnlyEarlierEpisodes() throws {
        var record = sample()
        record.episodes = (1...3).map {
            StoryJourneyEpisode(episode: $0, title: "集\($0)", situation: "SIT\($0)", conflict: "CON\($0)", close: "CLOSE\($0)")
        }
        let seen = try json(record.seen(for: .episode(2), frame: Self.frame))
        #expect(seen.contains("CON1") && seen.contains("CLOSE1"))
        #expect(!seen.contains("CON2") && !seen.contains("CLOSE2") && !seen.contains("CON3"))
        // 分集的观众一集一集看，不看后面各步的梗概
        #expect(!seen.contains("ACTION"))
    }

    @Test func theEndingAudienceHasSeenEveryStepButNotThePrice() throws {
        var record = sample()
        record.ending = StoryJourneyEnding(got: .gotBut, paid: "PAID她的工龄", title: "收场", action: "ENDACTION")
        let seen = try json(record.seen(for: .ending, frame: Self.frame))
        #expect(seen.contains("ACTION4"))
        #expect(!seen.contains("ENDACTION") && !seen.contains("PAID") && !seen.contains("PRICE当众说破"))
    }

    // MARK: 试映的状态

    @Test func theAuthorSettlesALineAndAnEditUnsettlesIt() {
        var record = sample()
        let target = StoryJourneyTarget.step(record.steps[1].id)
        #expect(record.state(of: target) == .drafted)
        // 牌摊开了：猜中也好、说局面没变也好，都只是给作者看的，不替作者判
        record.record(StoryJourneyScreening(
            guesses: [StoryJourneyGuess(text: "猜一", verdict: .hit)], grounded: false, shifted: false,
            tested: record.fingerprint(for: target)), for: target)
        #expect(record.state(of: target) == .shown)
        #expect(record.wasStalled(target))
        #expect(StoryJourneyService.stepPayload(id: record.steps[1].id, record: record, frame: Self.frame)["stalled"] as? String
                == record.steps[1].action)
        record.accept(target)
        #expect(record.state(of: target) == .settled)
        record.steps[1].action = "作者改过的一句"
        #expect(record.state(of: target) == .drafted)
        #expect(!record.wasStalled(target))
    }

    @Test func aShiftNeedsALineThatWasReallyWritten() throws {
        let guesses = [StoryJourneyService.Draft(text: "甲")]
        func check(_ shift: String) throws -> StoryJourneyScreening {
            try StoryJourneyService.parseCheck(
                from: #"{"verdicts":[{"index":1,"verdict":"没猜中","overlap":""}],"shift":\#(shift),"drift":"远了","grounded":true,"ground":""}"#,
                guesses: guesses, actualText: "发生的事：她当着全家按了手印。", seenText: "", checksGround: true, tested: "x").screening
        }
        let changed = try check(#"{"changed":true,"what":"她签了买断","quote":"当着全家按了手印"}"#)
        #expect(changed.shifted == true && changed.shift == "她签了买断" && !changed.stalled)
        #expect(try check(#"{"changed":false,"what":"","quote":""}"#).stalled)
        #expect(try check(#"{"changed":true,"what":"她走了","quote":"她离开了县城"}"#).shifted == nil)
    }

    @Test func guessesPileUpAcrossRetriesSoNoneComesBack() {
        var record = sample()
        let target = StoryJourneyTarget.step(record.steps[0].id)
        let tested = record.fingerprint(for: target)
        record.record(StoryJourneyScreening(guesses: [StoryJourneyGuess(text: "甲", verdict: .hit)], tested: tested), for: target)
        record.record(StoryJourneyScreening(guesses: [StoryJourneyGuess(text: "乙", verdict: .miss),
                                                      StoryJourneyGuess(text: "甲", verdict: .miss)], tested: tested), for: target)
        #expect(record.avoided(for: target) == ["甲", "乙"])
    }

    @Test func threeStepsCloserInARowIsTooSmooth() {
        var record = sample(steps: 4)
        #expect(!record.runsTooSmooth)
        for index in 1...3 { record.steps[index].drift = .closer }
        #expect(record.runsTooSmooth)
        #expect(!record.runsTooSmooth(before: 3))
        record.steps[2].drift = .farther
        #expect(!record.runsTooSmooth)
    }

    @Test func whoIsNotScreenedAndWaitsOnlyForTheAuthor() {
        var record = StoryJourneyRecord()
        #expect(record.state(of: .who) == .empty && record.state(of: .stake) == .empty)
        record.who = StoryJourneyWho(name: "梅素芬", task: "要回字据")
        #expect(record.state(of: .who) == .shown)
        record.accept(.who)
        #expect(record.state(of: .who) == .settled)
        #expect(!StoryJourneyStage.who.isScreened && StoryJourneyStage.steps.isScreened)
    }

    @Test func everyStageDraftsFromTheAuthorsWordsAndWhatCameBefore() async throws {
        let client = JourneyRecordingClient()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var record = StoryJourneyRecord()
        record.form = .open
        record.notes[StoryJourneyTarget.who.key] = [StoryJourneyNote(kind: .lived, answer: "WHONOTE我舅舅")]
        record = try await StoryJourneyService.draft(.who, record: record, frame: Self.frame, store: store, client: client)
        #expect(record.who?.name == "阿梅")
        #expect(client.input(for: .journeyWho)?.contains("WHONOTE我舅舅") == true)
        record = try await StoryJourneyService.draft(.stake, record: record, frame: Self.frame, store: store, client: client)
        #expect(record.stake?.price.isEmpty == false)
        // 前面说过的话仍然带着；后面的关看得到前面定下的
        let stakeInput = try #require(client.input(for: .journeyStake))
        #expect(stakeInput.contains("WHONOTE我舅舅") && stakeInput.contains("阿梅"))
        record = try await StoryJourneyService.draft(.world, record: record, frame: Self.frame, store: store, client: client)
        #expect(record.world?.rules.count == 1)
        let id = UUID()
        record = try await StoryJourneyService.draft(.person(id), bond: .blocks, record: record, frame: Self.frame, store: store, client: client)
        #expect(record.people.map(\.id) == [id] && record.people[0].bond == .blocks)
        #expect(client.input(for: .journeyPerson)?.contains("拦他的") == true)
        // 重出同一个人：还是那个位置，不多出一个人
        record = try await StoryJourneyService.draft(.person(id), record: record, frame: Self.frame, store: store, client: client)
        #expect(record.people.count == 1)
        let step = UUID()
        record = try await StoryJourneyService.draft(.step(step), record: record, frame: Self.frame, store: store, client: client)
        #expect(record.steps.map(\.id) == [step])
        // 收场要作者先定
        await #expect(throws: (any Error).self) {
            try await StoryJourneyService.draft(.ending, record: record, frame: Self.frame, store: store, client: client)
        }
        record.ending = StoryJourneyEnding(got: .lost, paid: "PAID她的工位")
        record = try await StoryJourneyService.draft(.ending, record: record, frame: Self.frame, store: store, client: client)
        #expect(record.ending?.isDrafted == true && record.ending?.got == .lost)
        #expect(client.input(for: .journeyEnding)?.contains("PAID她的工位") == true)
    }

    // MARK: 存档

    @Test func anEmptyOrOlderFileStillOpens() throws {
        let empty = try JSONDecoder().decode(StoryJourneyRecord.self, from: Data("{}".utf8))
        #expect(empty.steps.isEmpty && empty.notes.isEmpty)
        let partial = try JSONDecoder().decode(
            StoryJourneyRecord.self,
            from: Data(#"{"steps":[{"id":"\#(UUID().uuidString)","title":"t","action":"a","hook":"h"}]}"#.utf8))
        #expect(partial.steps.count == 1 && partial.steps[0].drift == nil)
    }

    @Test func theRecordSurvivesTheDisk() throws {
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var record = sample()
        record.notes[StoryJourneyTarget.step(record.steps[0].id).key] = [
            StoryJourneyNote(kind: .lived, question: "问", answer: "我舅舅借钱办了三十桌酒")
        ]
        StoryJourneyStore.write(record, store: store)
        let read = try #require(try StoryJourneyStore.read(store: store))
        #expect(read.steps == record.steps && read.notes == record.notes && read.people == record.people)
    }

    @Test func targetKeysRoundTrip() {
        let id = UUID()
        for target in [StoryJourneyTarget.who, .stake, .world, .person(id), .step(id), .ending, .episode(12)] {
            #expect(StoryJourneyTarget(key: target.key) == target)
        }
        #expect(StoryJourneyTarget(key: "step:not-a-uuid") == nil && StoryJourneyTarget(key: "fold:3") == nil)
    }

    // MARK: 各步分给各集

    @Test func stepsAreSharedOutAcrossEpisodes() {
        let many = StoryJourneyAllocation.episodeSpans(steps: 5, episodes: 12)
        #expect(many.count == 12)
        #expect((1...5).map { step in many.filter { $0 == step...step }.count } == [3, 3, 2, 2, 2])
        let few = StoryJourneyAllocation.episodeSpans(steps: 9, episodes: 4)
        #expect(few == [1...3, 4...5, 6...7, 8...9])
        #expect(StoryJourneyAllocation.episodeSpans(steps: 7, episodes: 1) == [1...7])
        #expect(StoryJourneyAllocation.episodeSpans(steps: 0, episodes: 0) == [1...1])
    }

    @Test func episodesThatPlayTheSameStepAreDrawnTogether() {
        let many = StoryJourneyAllocation.batches(steps: 3, episodes: 8)
        #expect(many.map(\.episodes) == [1...3, 4...6, 7...8] && many.map(\.steps) == [1...1, 2...2, 3...3])
        let few = StoryJourneyAllocation.batches(steps: 5, episodes: 2)
        #expect(few.map(\.episodes) == [1...1, 2...2] && few.map(\.steps) == [1...3, 4...5])
        // 收场那一步排在最后，也分得到集
        var record = sample(steps: 2)
        #expect(record.batches(total: 6).count == 2)
        record.ending = StoryJourneyEnding(got: .got, title: "收", action: "ENDACTION")
        #expect(record.units.count == 3 && record.batches(total: 6).map(\.episodes) == [1...2, 3...4, 5...6])
        #expect(StoryJourneyRecord().batches(total: 6).isEmpty)
    }

    @Test func aBatchOfEpisodesIsDrawnWholeOrNotAtAll() async throws {
        let client = JourneyRecordingClient()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var record = sample(steps: 2)
        record.ending = StoryJourneyEnding(got: .got, title: "收", action: "ENDACTION")
        let batches = record.batches(total: 6)
        record.notes[StoryJourneyTarget.episode(1).key] = [StoryJourneyNote(kind: .lived, answer: "EPNOTE等消息那几天")]
        record = try await StoryJourneyService.draftEpisodes(batches[0], total: 6, record: record, frame: Self.frame, store: store, client: client)
        #expect(record.episodes.map(\.episode) == [1, 2])
        let first = try #require(client.input(for: .journeyEpisodes))
        #expect(first.contains("EPNOTE等消息那几天") && first.contains("ACTION1") && first.contains("留扣"))
        // 后面还没演到的各步不给它看
        #expect(!first.contains("ACTION2") && !first.contains("ENDACTION"))
        record = try await StoryJourneyService.draftEpisodes(batches[2], total: 6, record: record, frame: Self.frame, store: store, client: client)
        #expect(record.episodes.map(\.episode) == [1, 2, 5, 6])
        // 最后一集收场；前面各集的收尾带着，不叫它重复
        let last = try #require(client.input(for: .journeyEpisodes))
        #expect(last.contains("收场") && last.contains("ENDACTION") && last.contains("earlier"))
        #expect(last.contains("ACTION1") && last.contains("ACTION2"))
        // 重出一批：只换这一批，别的不动
        record.episodes[0].title = "作者看过的"
        record = try await StoryJourneyService.draftEpisodes(batches[2], total: 6, record: record, frame: Self.frame, store: store, client: client)
        #expect(record.episodes.count == 4 && record.episodes[0].title == "作者看过的")
        #expect(record.state(of: .episode(1)) == .shown && !StoryJourneyStage.episodes.isScreened)
    }

    // MARK: 英雄之旅

    @Test func aNewStoryWalksTheHerosJourneyAndOldOnesKeepTheirOwnWay() throws {
        #expect(StoryJourneyRecord().form == .hero)
        // 旧存档没有这一栏：已经走出自由各步的照旧，空的算英雄之旅
        let old = try JSONDecoder().decode(
            StoryJourneyRecord.self,
            from: Data(#"{"steps":[{"id":"\#(UUID().uuidString)","title":"t","action":"a","hook":"h"}]}"#.utf8))
        #expect(old.form == .open)
        #expect(try JSONDecoder().decode(StoryJourneyRecord.self, from: Data("{}".utf8)).form == .hero)
        var hero = StoryJourneyRecord()
        hero.steps = [StoryJourneyStep(title: "t", action: "a", hook: "h")]
        let saved = try JSONDecoder().decode(StoryJourneyRecord.self, from: JSONEncoder().encode(hero))
        #expect(saved.form == .hero)
    }

    @Test func theJourneyHasTwelveStationsInOrderAndNoSeparateEnding() {
        let stations = StoryJourneyStation.all
        #expect(stations.map(\.number) == Array(1...12))
        #expect(stations.first?.title == "平凡世界" && stations.last?.title == "带着礼物回来")
        #expect(stations.allSatisfy { !$0.job.isEmpty && !$0.plain.isEmpty })
        #expect(StoryJourneyStage.stages(in: .hero) == [.who, .stake, .world, .people, .steps, .episodes])
        #expect(StoryJourneyStage.stages(in: .open).contains(.ending))
        #expect(StoryJourneyStage.steps.title(in: .hero) == "一站一站" && StoryJourneyStage.steps.title(in: .open) == "一步一步")
        #expect(StoryJourneyBond.core(in: .hero) == [.mentor, .ally, .shadow])
        #expect(!StoryJourneyBond.choices(in: .hero).contains(.blocks) && !StoryJourneyBond.choices(in: .open).contains(.mentor))

        var record = StoryJourneyRecord()
        record.steps = (1...11).map { StoryJourneyStep(title: "站\($0)", action: "ACTION\($0)", hook: "HOOK\($0)") }
        #expect(record.station(at: 7)?.title == "最大的考验" && record.station(for: UUID())?.number == 12)
        #expect(!record.isJourneyComplete)
        record.steps.append(StoryJourneyStep(title: "站12", action: "ACTION12", hook: "HOOK12"))
        #expect(record.isJourneyComplete && record.station(for: UUID()) == nil)
        record.form = .open
        #expect(record.station(at: 0) == nil && !record.isJourneyComplete)
    }

    @Test func theRoadIsTheAuthorsToRenameSkipAndExtend() throws {
        var record = StoryJourneyRecord()
        record.who = StoryJourneyWho(name: "阿梅", identity: "裁缝学徒", task: "每天给人锁扣眼")
        record.stake = StoryJourneyStake(want: "一台缝纫机", fear: "不敢替自己开口", block: "大铺子", price: "教巷子里的人做衣裳")
        #expect(record.path == nil && record.stations == StoryJourneyStation.all)
        record.steps = (1...2).map { StoryJourneyStep(title: "站\($0)", action: "ACTION\($0)", hook: "HOOK\($0)") }
        // 走过的站不能跳，只能改叫法
        record.skipStation(at: 0)
        #expect(record.path == nil)
        record.editStation(at: 0, title: "巷口")
        #expect(record.station(at: 0)?.title == "巷口" && record.station(at: 0)?.edited == true && record.stations.count == 12)
        // 空名字不算改
        record.editStation(at: 1, title: "   ")
        #expect(record.station(at: 1)?.title == "冒险的召唤")
        // 没走到的可以跳、可以加
        record.skipStation(at: 2)
        record.insertStation(at: 2)
        record.editStation(at: 2, title: "借剪刀", job: "")
        #expect(record.stations.count == 12 && record.station(at: 2)?.isOwn == true && record.skippedStations.map(\.title) == ["拒绝召唤"])
        let payload = StoryJourneyService.stepPayload(id: UUID(), record: record, frame: Self.frame)
        let station = try #require(payload["station"] as? [String: Any])
        // 发给模型的是作者这条路上的这一站：排第几、叫什么、是不是最后一站
        #expect(station["number"] as? Int == 3 && station["title"] as? String == "借剪刀" && station["isLast"] as? Bool == false)
        #expect((station["job"] as? String)?.contains("照站名") == true)
        #expect((payload["upcoming"] as? [String])?.first == "遇见导师" && (payload["upcoming"] as? [String])?.count == 9)
        // 自己加的站也有看眼前的一问和想起一件事的题
        let asked = StoryJourneyQuestions.pick(for: .step(UUID()), in: record)
        #expect(asked.count == 2 && StoryJourneyPresent.seeds(forStation: 0).contains(asked[0]))
        // 只剩最后一站时不能再跳
        var short = StoryJourneyRecord()
        for _ in 0..<11 { short.skipStation(at: 0) }
        #expect(short.stations.count == 1 && short.isLastStation(0))
        short.skipStation(at: 0)
        #expect(short.stations.count == 1)
        short.restoreStations()
        #expect(short.stations.map(\.number) == Array(1...12))
        // 存下再读，这条路还在；旧存档没有这几栏也读得出
        let saved = try JSONDecoder().decode(StoryJourneyRecord.self, from: JSONEncoder().encode(record))
        #expect(saved.stations == record.stations)
        let old = try JSONDecoder().decode(StoryJourneyRecord.self, from: Data(#"{"form":"hero"}"#.utf8))
        #expect(old.path == nil && old.owns.isEmpty && old.avoiding.isEmpty && old.turns == 0 && old.trace.isEmpty)
    }

    @Test func lookingAtThePresentRotatesAndBeingGuessedIsOnlyInformation() {
        var record = StoryJourneyRecord()
        for number in 0...12 {
            let seeds = StoryJourneyPresent.seeds(forStation: number)
            #expect(seeds.count >= 3 && Set(seeds).count == seeds.count)
        }
        for stage in [StoryJourneyStage.who, .stake, .world, .people] {
            #expect(StoryJourneyPresent.seeds(for: stage).count >= 3)
        }
        // 同一站第二回来，头一问换了：先给没问过的
        let first = StoryJourneyQuestions.pick(for: .step(UUID()), in: record)
        record.askedQuestions = first
        let second = StoryJourneyQuestions.pick(for: .step(UUID()), in: record)
        #expect(second[0] != first[0] && StoryJourneyPresent.seeds(forStation: 1).contains(second[0]))

        // 观众猜到的走向留着给作者看；不说要避开，就不进给模型的输入
        var played = sample()
        let target = StoryJourneyTarget.step(played.steps[0].id)
        played.record(StoryJourneyScreening(guesses: [StoryJourneyGuess(text: "甲", verdict: .hit)],
                                            tested: played.fingerprint(for: target)), for: target)
        #expect(played.avoided(for: target) == ["甲"] && played.avoidedIfAsked(for: target).isEmpty)
        #expect(StoryJourneyService.basePayload(target, record: played, frame: Self.frame)["guessed"] == nil)
        played.avoiding[target.key] = true
        #expect(StoryJourneyService.basePayload(target, record: played, frame: Self.frame)["guessed"] as? [String] == ["甲"])
        // 作者亲手写的、正文里长出来的，各是一类话，都带给模型
        played.notes[target.key] = [StoryJourneyNote(kind: .own, answer: "他把稿子叠起来"),
                                    StoryJourneyNote(kind: .grown, answer: "正文里他没叠，撕了")]
        let notes = StoryJourneyService.basePayload(target, record: played, frame: Self.frame)["notes"] as? [[String: Any]]
        #expect(notes?.compactMap { $0["kind"] as? String } == ["作者写的", "正文里长出来的"])
        #expect(played.ownLine(for: target) == "他把稿子叠起来" && played.grown(for: target) == ["正文里他没叠，撕了"])
        #expect(StoryAITask.journeyStep.instruction.contains("作者写的") && StoryAITask.journeyStep.instruction.contains("正文里长出来的"))
    }

    @Test func aStationIsDrawnFromItsJobAndTheHeroIsNotMadeToSuffer() throws {
        var record = StoryJourneyRecord()
        record.who = StoryJourneyWho(name: "阿梅", identity: "裁缝学徒", task: "每天给人锁扣眼")
        record.stake = StoryJourneyStake(want: "一台自己的缝纫机", fear: "不敢替自己开口", block: "城里的大铺子", price: "教巷子里的人做衣裳")
        record.steps = (1...4).map { StoryJourneyStep(title: "站\($0)", action: "ACTION\($0)", hook: "HOOK\($0)", drift: .closer) }
        let payload = StoryJourneyService.stepPayload(id: UUID(), record: record, frame: Self.frame)
        let station = try #require(payload["station"] as? [String: Any])
        #expect(station["number"] as? Int == 5 && station["title"] as? String == "跨过门槛")
        #expect((station["job"] as? String)?.contains("收不回的决定") == true)
        #expect(payload["upcoming"] as? [String] == StoryJourneyStation.all.dropFirst(5).map(\.title))
        #expect(payload["form"] as? String == "英雄之旅")
        // 连着四步都顺，也不另加「让他丢点什么」：起落由站本身定
        #expect(payload["mustLose"] as? Bool == false && !record.runsTooSmooth)
        // 自由生长的戏没有站
        record.form = .open
        let open = StoryJourneyService.stepPayload(id: UUID(), record: record, frame: Self.frame)
        #expect(open["station"] == nil && open["mustLose"] as? Bool == true && open["form"] as? String == "自由生长")
        #expect(StoryAITask.journeyStep.instruction.contains("station") && StoryAITask.journeyStake.instruction.contains("英雄之旅"))
    }

    @Test func eachStationFirstAsksTheAuthorToLookAtWhatIsInFrontOfHim() {
        var record = StoryJourneyRecord()
        record.steps = (1...3).map { StoryJourneyStep(title: "站\($0)", action: "a", hook: "h") }
        // 下一站是「遇见导师」：头一问看眼前，第二问才是想起一件事
        let asked = StoryJourneyQuestions.pick(for: .step(UUID()), in: record)
        #expect(asked.count == 2 && asked[0] == StoryJourneyPresent.seed(forStation: 4))
        #expect(StoryJourneyQuestions.bank(forStation: 4).contains(asked[1]))
        // 换一问：不再给刚问过的
        record.askedQuestions = asked
        let next = StoryJourneyQuestions.pick(for: .step(UUID()), in: record, skipping: asked)
        #expect(!next.isEmpty && Set(next).isDisjoint(with: asked))
        for number in 1...12 {
            #expect(StoryJourneyQuestions.bank(forStation: number).count >= 3)
            #expect(StoryJourneyPresent.seed(forStation: number) != nil)
        }
        #expect(StoryJourneyQuestions.pick(for: .who, in: record).first == StoryJourneyPresent.seed(for: .who))
        // 自由生长的旧戏照旧用原来的题库
        record.form = .open
        #expect(StoryJourneyQuestions.pick(for: .who, in: record).allSatisfy { StoryJourneyQuestions.bank(for: .who).contains($0) })
    }

    // MARK: 再看一眼

    @Test func lookingAgainTakesTheMoveLeftUnusedLongest() {
        #expect(StoryJourneyMove.next(after: []) == .notice)
        #expect(StoryJourneyMove.next(after: ["notice"]) == .seat)
        // 六种都用过一轮，回到最久没用的那一种
        let all = StoryJourneyMove.allCases.map(\.rawValue)
        #expect(StoryJourneyMove.next(after: all) == .notice)
        #expect(StoryJourneyMove.next(after: all + ["notice"]) == .seat)
        // 换一种看法：不给眼前这一种
        #expect(StoryJourneyMove.next(after: [], skipping: .notice) == .seat)
        for move in StoryJourneyMove.allCases {
            #expect(!move.aboutYours.isEmpty && !move.aboutDraft(station: nil).isEmpty && !move.title.isEmpty)
        }
        #expect(StoryJourneyMove.name.aboutDraft(station: "跨过门槛").contains("跨过门槛"))
    }

    @Test func sayingTheSameThingAgainIsNotNoticingSomethingNew() {
        let original = "我舅舅借钱办了三十桌寿酒，席上债主来了，他站起来请债主坐了主桌。"
        #expect(StoryJourneyNoticing.echoes("舅舅请债主坐了主桌", of: original))
        #expect(!StoryJourneyNoticing.echoes("债主坐下以后一口菜没动，一直在看我舅妈", of: original))
        // 太短的不判
        #expect(!StoryJourneyNoticing.echoes("嗯", of: original))
    }

    @Test func whatTheAuthorNoticedGoesToTheModelAsItsOwnKindAndStaysOnTheLine() throws {
        var record = StoryJourneyRecord()
        let id = UUID()
        let target = StoryJourneyTarget.step(id)
        record.notes[target.key] = [
            StoryJourneyNote(kind: .lived, question: "看眼前", answer: "门口有一级磨圆了的台阶"),
            StoryJourneyNote(kind: .noticed, question: StoryJourneyMove.seat.aboutYours, answer: "NOTICED从送奶的人那边看，这是他每天最后一户")
        ]
        let text = try json(StoryJourneyService.stepPayload(id: id, record: record, frame: Self.frame))
        #expect(text.contains("NOTICED从送奶的人那边看") && text.contains("新看见的"))
        #expect(record.noticed(for: target)?.hasPrefix("NOTICED") == true && record.noticed(for: .who) == nil)
        #expect(StoryAITask.journeyStep.instruction.contains("新看见的"))
        // 旧存档没有这两栏
        let old = try JSONDecoder().decode(StoryJourneyRecord.self, from: Data("{}".utf8))
        #expect(old.usedMoves.isEmpty && old.quietTurns == 0)
    }

    // MARK: 先猜后翻、回头看

    @Test func onlyNewCardsComeFaceDownAndTheAuthorsGuessIsKeptBesideThem() throws {
        // 旧存档里的牌没有这两栏：读出来就是翻开的
        let old = try JSONDecoder().decode(StoryJourneyScreening.self, from: Data(#"{"guesses":[],"tested":"abc","at":0}"#.utf8))
        #expect(old.faceDown == nil && old.foreseen == nil && old.drift == nil)
        let screening = StoryJourneyScreening(tested: "x", faceDown: true, foreseen: "他会护着姐姐", drift: .farther)
        let saved = try JSONDecoder().decode(StoryJourneyScreening.self, from: JSONEncoder().encode(screening))
        #expect(saved.faceDown == true && saved.foreseen == "他会护着姐姐" && saved.drift == .farther)
        // 旧存档没有这两样记数
        let record = try JSONDecoder().decode(StoryJourneyRecord.self, from: Data("{}".utf8))
        #expect(record.foresaw == 0 && record.lookBacks.isEmpty && record.trace.foresaw == 0 && record.trace.lookedBack == 0)
        var counted = sample()
        counted.foresaw = 2
        counted.lookBacks = ["step:x": 3]
        let reread = try JSONDecoder().decode(StoryJourneyRecord.self, from: JSONEncoder().encode(counted))
        #expect(reread.foresaw == 2 && reread.lookBacks == ["step:x": 3])
    }

    @Test func beforeTheCardsTurnTheAuthorGuessesFromTheAudiencesSeat() {
        var record = sample()
        #expect(StoryJourneyForesight.prompt(for: .step(UUID()), in: record).contains("这一步"))
        #expect(StoryJourneyForesight.prompt(for: .person(record.people[0].id), in: record).contains("人1"))
        record.form = .hero
        #expect(StoryJourneyForesight.prompt(for: .step(UUID()), in: record).contains("这一站"))
        for target in [StoryJourneyTarget.stake, .world, .ending, .step(UUID())] {
            #expect(StoryJourneyForesight.prompt(for: target, in: record).hasPrefix("翻牌之前，坐到观众席上猜一句"))
        }
    }

    @Test func lookingBackComesEveryFewStepsAndPicksTheEarliestNotYetShown() {
        var record = sample(steps: 2)
        for step in record.steps { record.accept(.step(step.id)) }
        // 才走两步：还不到回头看
        #expect(StoryJourneyLookBack.pick(in: record) == nil)
        // 第三步出了戏还没落定也算走过；回头看的是后面已经又走了两步、先这样了的那一处
        record.steps.append(StoryJourneyStep(title: "步3", action: "ACTION3", hook: "HOOK3"))
        #expect(StoryJourneyLookBack.pick(in: record) == 0)
        // 第一步改过、没再落定：不拿它回头看
        record.steps[0].action = "改过"
        #expect(StoryJourneyLookBack.pick(in: record) == nil)
        record.accept(.step(record.steps[0].id))
        // 摆出来过一回：再走三步才问
        record.lookBacks[StoryJourneyTarget.step(record.steps[0].id).key] = 3
        #expect(StoryJourneyLookBack.pick(in: record) == nil)
        record.steps += (4...5).map { StoryJourneyStep(title: "步\($0)", action: "ACTION\($0)", hook: "HOOK\($0)") }
        for step in record.steps { record.accept(.step(step.id)) }
        #expect(StoryJourneyLookBack.pick(in: record) == nil)
        record.steps.append(StoryJourneyStep(title: "步6", action: "ACTION6", hook: "HOOK6"))
        // 先给没摆出来过的、最靠前的那一步；问法轮着换
        #expect(StoryJourneyLookBack.pick(in: record) == 1)
        #expect(StoryJourneyLookBack.prompt(in: record) == StoryJourneyLookBack.prompts[1])
        #expect(Set(StoryJourneyLookBack.prompts).count == StoryJourneyLookBack.prompts.count)
        // 回头看写下的仍是「新看见的」，带给模型
        let target = StoryJourneyTarget.step(record.steps[0].id)
        record.notes[target.key] = [StoryJourneyNote(kind: .noticed, question: StoryJourneyLookBack.prompts[0],
                                                     answer: "LOOKBACK那天的饭盒是给全厂看的", lookBack: true)]
        let notes = StoryJourneyService.basePayload(.step(UUID()), record: record, frame: Self.frame)["earlierNotes"] as? [[String: Any]]
        #expect(notes?.contains { ($0["answer"] as? String)?.hasPrefix("LOOKBACK") == true && $0["kind"] as? String == "新看见的" } == true)
        #expect(record.trace.lookedBack == 1 && record.trace.looked == 1)
        // 重出中间已有的一步：前面各步上回头看写下的不给，它知道后面的事
        func heard(_ id: UUID, _ key: String) -> Bool {
            let entries = StoryJourneyService.stepPayload(id: id, record: record, frame: Self.frame)[key] as? [[String: Any]]
            return entries?.contains { ($0["answer"] as? String)?.hasPrefix("LOOKBACK") == true } == true
        }
        #expect(!heard(record.steps[1].id, "earlierNotes"))
        // 回到那一处、照新看见的再出：它就是那一处这一回合的话，照给
        #expect(heard(record.steps[0].id, "notes"))
    }

    @Test func nearerOrFartherStaysFaceDownWithTheCardsButTheProgramStillCountsIt() {
        var record = sample(steps: 3)
        record.steps[0].drift = .closer
        record.steps[1].drift = .closer
        let third = StoryJourneyTarget.step(record.steps[2].id)
        // 作者看的形状：扣着的那一张不算。扣着的是「远了」，算进去这条线就会是 [1, 0, 1]
        record.record(StoryJourneyScreening(tested: record.fingerprint(for: third), faceDown: true, drift: .farther), for: third)
        #expect(record.distances == [1, 0, 0] && record.drift(of: record.steps[2]) == .farther)
        #expect(!record.runsTooSmooth)
        // 程序盯「一路太顺」照样算扣着的那张：前两步近了，扣着的也是近了，下一步该让他丢点什么
        record.record(StoryJourneyScreening(tested: record.fingerprint(for: third), faceDown: true, drift: .closer), for: third)
        #expect(record.runsTooSmooth && record.distances == [1, 0, 0])
        // 第三步改过、那一轮牌作废了：不再算
        record.steps[2].action = "改过"
        #expect(!record.runsTooSmooth && record.drift(of: record.steps[2]) == nil)
    }

    @Test func aDraftComingBackOnlyReplacesWhatWasDrawn() {
        let before = sample(steps: 2)
        var live = before
        // 等出戏的这几分钟里，作者在别处记下、改了
        live.notes[StoryJourneyTarget.who.key] = [StoryJourneyNote(kind: .grown, question: "第 1 集的正文里", answer: "GROWN正文里长出来的")]
        live.steps[0].distance = 0
        // 重出的这一步，形状上作者点的那一格（等的时候点的也算）照样留着；模型出回来的那一步不带它
        live.steps[1].distance = 4
        live.avoiding["step:x"] = true
        var drafted = before
        drafted.steps[1] = StoryJourneyStep(id: before.steps[1].id, title: "新", action: "NEW新出的", hook: "新钩子")
        live.take(.step(before.steps[1].id), from: drafted)
        #expect(live.steps[1].action == "NEW新出的" && live.steps[0].distance == 0 && live.avoiding["step:x"] == true)
        #expect(live.steps[1].distance == 4)
        #expect(live.holds(.step(before.steps[1].id)) && !live.holds(.step(UUID())) && !live.holds(.person(UUID())) && live.holds(.ending))
        #expect(live.notes(for: .who).first?.answer == "GROWN正文里长出来的")
        // 新的一步接在后面
        var longer = before
        let added = StoryJourneyStep(title: "三", action: "ACTION3", hook: "HOOK3")
        longer.steps.append(added)
        live.take(.step(added.id), from: longer)
        #expect(live.steps.map(\.id) == before.steps.map(\.id) + [added.id])
        // 新立的人接在后面，重出的人换在原处
        var cast = before
        cast.people[1].want = "NEWWANT"
        let newcomer = StoryJourneyPerson(name: "新人", identity: "报信的", bond: .blocks, want: "PWANT4")
        cast.people.append(newcomer)
        live.take(.person(before.people[1].id), from: cast)
        live.take(.person(newcomer.id), from: cast)
        #expect(live.people.map(\.want) == ["PWANT1", "NEWWANT", "PWANT3", "PWANT4"])
        // 收场只取模型写的那几栏：拿到没有、交出了什么照作者的
        live.ending = StoryJourneyEnding(got: .gotBut, paid: "工位")
        var ended = before
        ended.ending = StoryJourneyEnding(got: .got, paid: "旧的", title: "收场", action: "ENDING最后一步")
        live.take(.ending, from: ended)
        #expect(live.ending?.got == .gotBut && live.ending?.paid == "工位" && live.ending?.action == "ENDING最后一步")
        // 分集只换这一批
        live.episodes = [StoryJourneyEpisode(episode: 1, title: "一", situation: "", conflict: "旧1", close: ""),
                         StoryJourneyEpisode(episode: 2, title: "二", situation: "", conflict: "旧2", close: "")]
        var batch = live
        batch.episodes = [StoryJourneyEpisode(episode: 1, title: "一", situation: "", conflict: "别批的", close: ""),
                          StoryJourneyEpisode(episode: 2, title: "二", situation: "", conflict: "新2", close: "")]
        live.take(episodes: 2...2, from: batch)
        #expect(live.episodes.map(\.conflict) == ["旧1", "新2"])
    }

    @Test func redrawingAnEarlierPersonDoesNotSeeTheOnesWhoComeLater() {
        let record = sample()
        func wants(_ target: StoryJourneyTarget) -> [String] {
            let people = StoryJourneyService.basePayload(target, record: record, frame: Self.frame)["people"] as? [[String: Any]]
            return people?.compactMap { $0["want"] as? String } ?? []
        }
        // 和盲猜那边一样：排在他后面的还没亮相
        #expect(wants(.person(record.people[1].id)) == ["PWANT1"])
        #expect(wants(.person(record.people[0].id)).isEmpty)
        // 立新的人、走一步：前面的人都在
        #expect(wants(.person(UUID())) == ["PWANT1", "PWANT2", "PWANT3"])
        #expect(wants(.step(UUID())) == ["PWANT1", "PWANT2", "PWANT3"])
    }

    @Test func anEpisodeBatchHearsNothingSaidAboutLaterStepsNorLookingBack() throws {
        var record = sample(steps: 3)
        record.ending = StoryJourneyEnding(got: .got, title: "收场", action: "ACTION收场")
        let steps = record.steps.map { StoryJourneyTarget.step($0.id) }
        record.notes[StoryJourneyTarget.who.key] = [StoryJourneyNote(kind: .lived, answer: "WHO舅舅办了三十桌酒")]
        record.notes[steps[0].key] = [
            StoryJourneyNote(kind: .lived, answer: "STEP1饭盒敞着盖"),
            StoryJourneyNote(kind: .noticed, question: StoryJourneyLookBack.prompts[0], answer: "LOOKBACK后来她把饭盒还了", lookBack: true)
        ]
        record.notes[steps[2].key] = [StoryJourneyNote(kind: .own, answer: "STEP3名单贴在食堂")]
        record.notes[StoryJourneyTarget.ending.key] = [StoryJourneyNote(kind: .own, answer: "ENDING她把工位让了")]
        func heard(_ batch: StoryJourneyAllocation.Batch) throws -> String {
            let payload = StoryJourneyService.episodePayload(batch, total: 4, record: record, frame: Self.frame)
            return String(decoding: try JSONSerialization.data(withJSONObject: payload["earlierNotes"] ?? [Any]()), as: UTF8.self)
        }
        // 演第一步的那一集：前面各关和第一步说的听得到；第三步、收场说的，和回头看写下的，都听不到
        let first = try heard(StoryJourneyAllocation.Batch(episodes: 1...1, steps: 1...1))
        #expect(first.contains("WHO") && first.contains("STEP1"))
        #expect(!first.contains("STEP3") && !first.contains("ENDING") && !first.contains("LOOKBACK"))
        // 演到收场的那一集：前面各步、收场说的都听得到；回头看写下的仍不给
        let last = try heard(StoryJourneyAllocation.Batch(episodes: 4...4, steps: 4...4))
        #expect(last.contains("STEP3") && last.contains("ENDING") && !last.contains("LOOKBACK"))
    }

    // MARK: 本地检查

    @Test func aCopiedTruthIsCaughtButANameIsNot() {
        let truth = StoryJourneyNote(kind: .lived, answer: "念检讨念到一半，把稿子叠起来，说后面的我不念了，然后站着等处分。")
        let wish = StoryJourneyNote(kind: .wish, answer: "我想让他把稿子叠起来说后面的我不念了然后站着等处分")
        let copiedText = "赵德贵念到一半停住，把稿子叠起来，说后面的我不念了，站着等。"
        #expect(StoryJourneyChecks.copied(from: [truth], in: copiedText) == "把稿子叠起来说后面的我不念了")
        // 换成这部戏里的人和东西来做，不算照搬
        #expect(StoryJourneyChecks.copied(from: [truth], in: "他把名单对折两次塞回抽屉，说今天就到这儿。") == nil)
        // 作者直接要的走向，照办不算照搬
        #expect(StoryJourneyChecks.copied(from: [wish], in: copiedText) == nil)
        #expect(StoryJourneyChecks.longestShared("搪瓷饭盒", "她把搪瓷、饭盒 摆在门口") == "搪瓷饭盒")
        #expect(StoryJourneyChecks.longestShared("", "abc").isEmpty)
    }

    @Test func aThingUsedInThreeStepsIsWornOutButNamesAreNot() {
        let steps = [
            "梅素芬把搪瓷饭盒摆在厂办门口。", "梅素芬收回搪瓷饭盒，在地上磕了磕灰。",
            "梅素芬把饭盒扣在赵德贵脚边。", "梅素芬去了车间。"
        ]
        let worn = StoryJourneyChecks.overused(in: steps, excluding: ["梅素芬", "赵德贵"])
        #expect(worn.contains("饭盒"))
        #expect(!worn.contains { $0.contains("梅素") || $0.contains("素芬") })
        #expect(StoryJourneyChecks.overused(in: Array(steps.prefix(2)), excluding: []).isEmpty)
        #expect(StoryJourneyChecks.reused(["饭盒", "交接本"], in: "她把饭盒放下") == ["饭盒"])
    }

    @Test func aStepThatCopiesTheAuthorIsRedrawnOnceWithTheReason() async throws {
        let truth = "我同学的爸爸念检讨念到一半，把稿子叠起来，说后面的我不念了，然后站着等处分。"
        let client = JourneyScriptedClient(steps: [
            #"{"title":"一","action":"他念到一半，把稿子叠起来，说后面的我不念了，然后站着等处分。","hook":"他认不认？","from":""}"#,
            #"{"title":"二","action":"他把名单对折两次塞回抽屉，说今天就到这儿。","hook":"他认不认？","from":""}"#
        ])
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var record = sample(steps: 1)
        let id = UUID()
        record.notes[StoryJourneyTarget.step(id).key] = [StoryJourneyNote(kind: .lived, answer: truth)]
        let drafted = try await StoryJourneyService.draftChecked(.step(id), record: record, frame: Self.frame, store: store, client: client)
        #expect(client.inputs.count == 2)
        #expect(!client.inputs[0].contains("copied") && client.inputs[1].contains("copied"))
        #expect(client.inputs[1].contains("把稿子叠起来说后面的我不念了"))
        #expect(drafted.steps.last?.title == "二")

        // 没毛病就只出一次
        let clean = JourneyScriptedClient(steps: [#"{"title":"三","action":"她把钥匙放回工具箱。","hook":"他认不认？","from":""}"#])
        _ = try await StoryJourneyService.draftChecked(.step(id), record: record, frame: Self.frame, store: store, client: clean)
        #expect(clean.inputs.count == 1)
    }

    @Test func wornOutThingsAreNamedUpFrontAndReusingThemMeansARedraw() async throws {
        var record = sample(steps: 1)
        record.who = StoryJourneyWho(name: "梅素芬", task: "要回字据")
        record.people = []
        record.steps = ["她把搪瓷饭盒和交接本摆在门口。", "她收回搪瓷饭盒，把交接本摊开。", "她把饭盒扣在交接本上。"]
            .map { StoryJourneyStep(title: "t", action: $0, hook: "然后呢") }
        let worn = StoryJourneyService.overused(before: .step(UUID()), in: record)
        #expect(worn.contains("饭盒") && worn.contains("交接本"))
        // 作者落定的世界里的东西本来就该反复回去，不算用滥
        var withWorld = record
        withWorld.world = StoryJourneyWorld(props: [StoryJourneyProp(name: "交接本", detail: "卷了角")])
        let allowed = StoryJourneyService.overused(before: .step(UUID()), in: withWorld)
        #expect(allowed.contains("饭盒") && !allowed.contains("交接本"))
        // 重出中间一步时，只数它前面的各步
        #expect(StoryJourneyService.overused(before: .step(record.steps[2].id), in: record).isEmpty)

        let client = JourneyScriptedClient(steps: [
            #"{"title":"一","action":"她又把饭盒压在交接本上。","hook":"？","from":""}"#,
            #"{"title":"二","action":"她直接走到他面前，把话说破。","hook":"？","from":""}"#
        ])
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let drafted = try await StoryJourneyService.draftChecked(.step(UUID()), record: record, frame: Self.frame, store: store, client: client)
        #expect(client.inputs[0].contains("overused") && !client.inputs[0].contains("reused"))
        #expect(client.inputs.count == 2 && client.inputs[1].contains("reused"))
        #expect(drafted.steps.last?.title == "二")
    }

    @Test func theSettledStepGoesIntoTheLastEpisodeOfItsBatchWordForWord() async throws {
        let client = JourneyRecordingClient()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var record = sample(steps: 2)
        record.ending = StoryJourneyEnding(got: .got, title: "收", action: "ENDACTION")
        let batches = record.batches(total: 6)
        record = try await StoryJourneyService.draftEpisodes(batches[0], total: 6, record: record, frame: Self.frame, store: store, client: client)
        // 前一集是模型写的铺垫，最后一集的交锋与收尾是作者落定的原文
        #expect(record.episodes[0].conflict != record.steps[0].action)
        #expect(record.episodes[1].conflict == record.steps[0].action && record.episodes[1].close == record.steps[0].hook)
        record = try await StoryJourneyService.draftEpisodes(batches[2], total: 6, record: record, frame: Self.frame, store: store, client: client)
        // 全剧最后一集：收场的原文；它没有钩子，收尾留模型写的
        let last = try #require(record.episodes.last)
        #expect(last.episode == 6 && last.conflict == "ENDACTION" && !last.close.isEmpty)
    }

    // MARK: 解析

    @Test func verdictLabelsReadTheNegativeFirst() {
        #expect(StoryJourneyGuess.Verdict(label: "没猜中") == .miss)
        #expect(StoryJourneyGuess.Verdict(label: "未猜中") == .miss)
        #expect(StoryJourneyGuess.Verdict(label: "猜中") == .hit)
        #expect(StoryJourneyGuess.Verdict(label: " 沾边 ") == .near)
        #expect(StoryJourneyGuess.Verdict(label: "也许") == nil)
        #expect(StoryJourneyDrift(label: "近了") == .closer && StoryJourneyDrift(label: "远了") == .farther)
        #expect(StoryJourneyDrift(label: "看不出") == nil)
    }

    @Test func aStepKeepsOnlyAQuoteTheAuthorReallySaid() throws {
        let words = "我舅舅借钱办了三十桌酒，席上债主来了，他让债主坐主桌。"
        let id = UUID()
        let kept = try StoryJourneyService.parseStep(
            from: #"{"title":"寿宴","action":"她把借据压在杯底。","hook":"他认不认？","from":"他让债主坐主桌"}"#,
            id: id, authorWords: words)
        #expect(kept.id == id && kept.from == "他让债主坐主桌")
        let invented = try StoryJourneyService.parseStep(
            from: #"{"title":"寿宴","action":"她把借据压在杯底。","hook":"他认不认？","from":"舅舅请债主上座喝酒"}"#,
            id: id, authorWords: words)
        #expect(invented.from == nil)
        #expect(throws: (any Error).self) {
            try StoryJourneyService.parseStep(from: #"{"title":"寿宴","action":"","hook":"?"}"#, id: id, authorWords: words)
        }
    }

    @Test func guessesKeepABasisOnlyWhenItIsInWhatWasSeen() throws {
        let guesses = try StoryJourneyService.parseGuesses(
            from: #"{"guesses":[{"text":"弟弟把她的名字划掉","basis":"弟弟管名单"},{"text":"母亲病倒","basis":"母亲早就知道了"},{"text":""},{"text":"三"},{"text":"四"},{"text":"五"},{"text":"六"}]}"#,
            seenText: "拦住他的：弟弟管名单")
        #expect(guesses.count == 5)
        #expect(guesses[0].basis == "弟弟管名单" && guesses[1].basis == nil)
        #expect(throws: (any Error).self) {
            try StoryJourneyService.parseGuesses(from: #"{"guesses":[]}"#, seenText: "")
        }
    }

    @Test func aCheckMustJudgeEveryGuess() throws {
        let guesses = [StoryJourneyService.Draft(text: "甲"), StoryJourneyService.Draft(text: "乙")]
        #expect(throws: (any Error).self) {
            try StoryJourneyService.parseCheck(
                from: #"{"verdicts":[{"index":1,"verdict":"没猜中","overlap":""}],"drift":"近了","grounded":true,"ground":""}"#,
                guesses: guesses, actualText: "", seenText: "", checksGround: true, tested: "x")
        }
    }

    @Test func aCheckKeepsVerdictsAndDropsQuotesItCannotFind() throws {
        let guesses = [StoryJourneyService.Draft(text: "甲"), StoryJourneyService.Draft(text: "乙"), StoryJourneyService.Draft(text: "丙")]
        let actual = "发生的事：她把借据压在舅舅的酒杯底下。"
        let seen = "发生的事：舅舅借钱办了三十桌酒。"
        let checked = try StoryJourneyService.parseCheck(
            from: #"{"verdicts":[{"index":1,"verdict":"猜中","overlap":"借据压在舅舅的酒杯底下"},{"index":"2","verdict":"沾边","overlap":"她撕了借据"},{"index":3,"verdict":"没猜中","overlap":"酒杯"}],"drift":"远了","grounded":true,"ground":"借钱办了三十桌酒"}"#,
            guesses: guesses, actualText: actual, seenText: seen, checksGround: true, tested: "fp")
        let screening = checked.screening
        #expect(screening.guesses.map(\.verdict) == [.hit, .near, .miss])
        #expect(screening.guesses[0].overlap == "借据压在舅舅的酒杯底下")
        #expect(screening.guesses[1].overlap == nil, "实际内容里没有的字不当引用")
        #expect(screening.guesses[2].overlap == nil, "没猜中不带引用")
        #expect(screening.grounded == true && screening.ground == "借钱办了三十桌酒")
        #expect(screening.wasGuessed && screening.tested == "fp")
        #expect(checked.drift == .farther)
    }

    @Test func groundingNeedsAQuoteOnceThereIsAStoryBehind() throws {
        let guesses = [StoryJourneyService.Draft(text: "甲")]
        func check(_ body: String, seen: String, checksGround: Bool = true) throws -> StoryJourneyScreening {
            try StoryJourneyService.parseCheck(
                from: #"{"verdicts":[{"index":1,"verdict":"没猜中","overlap":""}],"drift":"看不出",\#(body)}"#,
                guesses: guesses, actualText: "", seenText: seen, checksGround: checksGround, tested: "x").screening
        }
        let story = "发生的事：舅舅借钱办了三十桌酒。"
        // 说有来路却引不出原话：不当作有，也不当作没有
        #expect(try check(#""grounded":true,"ground":"他早年欠过一笔债""#, seen: story).grounded == nil)
        #expect(try check(#""grounded":false,"ground":"""#, seen: story).grounded == false)
        // 开场没有前文，无从引用
        #expect(try check(#""grounded":true,"ground":"""#, seen: "主角：梅素芬").grounded == true)
        // 不查来路的关，说什么都不记
        #expect(try check(#""grounded":false,"ground":"""#, seen: story, checksGround: false).grounded == nil)
    }

    // MARK: 请求

    @Test func theBlindRequestCarriesNothingOfTheStepItGuesses() async throws {
        var record = sample()
        let target = StoryJourneyTarget.step(record.steps[2].id)
        record.notes[target.key] = [StoryJourneyNote(kind: .lived, answer: "NOTE作者的真事")]
        let client = JourneyRecordingClient()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let screened = try await StoryJourneyService.screen(target, record: record, frame: Self.frame, store: store, client: client)

        let blind = try #require(client.input(for: .journeyBlindGuess))
        #expect(blind.contains("ACTION2"))
        for hidden in ["ACTION3", "HOOK3", "ACTION4", "PRICE当众说破", "NOTE作者的真事"] {
            #expect(!blind.contains(hidden), "\(hidden) 进了盲猜的请求")
        }
        // 对照的人要看实际内容，但也不看后面的
        let check = try #require(client.input(for: .journeyGuessCheck))
        #expect(check.contains("ACTION3") && !check.contains("ACTION4"))
        #expect(screened.screening.guesses.count == 3)
        #expect(screened.screening.tested == record.fingerprint(for: target))
    }

    @Test func aRedrawnStepCarriesTheAuthorsWordsAndEveryGuessSoFar() throws {
        var record = sample()
        let id = record.steps[2].id
        let target = StoryJourneyTarget.step(id)
        record.notes[StoryJourneyTarget.stake.key] = [StoryJourneyNote(kind: .lived, answer: "EARLIER前面说的")]
        record.notes[target.key] = [
            StoryJourneyNote(kind: .lived, question: "你见过最下不来台的一刻？", answer: "NOTE这一步说的"),
            StoryJourneyNote(kind: .material, answer: "MATERIAL素材", source: "县志"),
            StoryJourneyNote(kind: .wish, answer: "   ")
        ]
        record.record(StoryJourneyScreening(guesses: [StoryJourneyGuess(text: "GUESSED猜过的", verdict: .hit)],
                                            tested: record.fingerprint(for: target)), for: target)
        for index in 0...1 { record.steps[index].drift = .closer }
        // 猜过的走向只在作者说了要避开时才带上
        #expect(!(try json(StoryJourneyService.stepPayload(id: id, record: record, frame: Self.frame))).contains("GUESSED猜过的"))
        record.avoiding[target.key] = true

        let payload = StoryJourneyService.stepPayload(id: id, record: record, frame: Self.frame)
        let text = try json(payload)
        #expect(text.contains("NOTE这一步说的") && text.contains("MATERIAL素材") && text.contains("县志"))
        #expect(text.contains("EARLIER前面说的") && text.contains("GUESSED猜过的"))
        #expect(text.contains("真事") && text.contains("素材"))
        // 重出第三步，只带它前面的两步
        #expect(text.contains("ACTION2") && !text.contains("ACTION3") && !text.contains("ACTION4"))
        #expect((payload["notes"] as? [[String: Any]])?.count == 2, "空的那句不带")
        #expect(payload["mustLose"] as? Bool == false)
        #expect((payload["previous"] as? [String: String])?["hook"] == "HOOK2的钩子")

        // 第四步之前三步都近了：这一步该让他丢点什么
        record.steps[2].drift = .closer
        let next = StoryJourneyService.stepPayload(id: record.steps[3].id, record: record, frame: Self.frame)
        #expect(next["mustLose"] as? Bool == true)
    }

    @Test func theThreeRequestsAreStoryJourneyTasks() {
        for task in [StoryAITask.journeyStep, .journeyWho, .journeyStake, .journeyWorld, .journeyPerson, .journeyEnding, .journeyEpisodes, .journeyAsk, .journeyBlindGuess, .journeyGuessCheck] {
            #expect(task.isStoryJourney && task.readsBoard && !task.isBaguaRitual)
            #expect(!task.instruction.isEmpty)
        }
        // 盲猜要最常见的答案，对照要稳；出戏放开一些；别的任务照旧
        #expect(StoryAITask.journeyBlindGuess.temperature == 0.2 && StoryAITask.journeyGuessCheck.temperature == 0.2)
        #expect(StoryAITask.journeyStep.temperature == 1.0)
        #expect(StoryAITask.baguaArc.temperature == 0.35 && StoryAITask.boardGlance.temperature == 0.35)
        #expect(StoryAITask.journeyStep.instruction.contains("guessed"))
        #expect(!StoryAITask.journeyBlindGuess.instruction.contains("【这部戏的写法"))
    }
}

/// 照预览客户端回答，同时记下每样请求收到的输入。
@MainActor
private final class JourneyRecordingClient: StoryAICompleting {
    private let preview = CreativePreviewClient()
    private var sent: [(task: StoryAITask, input: String)] = []

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        sent.append((task, input))
        return try await preview.perform(task: task, input: input, store: store, revising: revising)
    }

    func input(for task: StoryAITask) -> String? { sent.last { $0.task == task }?.input }
}

/// 照写好的顺序回答出戏的请求，记下每次收到的输入。
@MainActor
private final class JourneyScriptedClient: StoryAICompleting {
    private var steps: [String]
    private(set) var inputs: [String] = []

    init(steps: [String]) { self.steps = steps }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        inputs.append(input)
        return StoryAICompletion(content: steps.isEmpty ? "{}" : steps.removeFirst(), usage: .zero, task: task)
    }
}
