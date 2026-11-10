import Foundation
import Testing
@testable import StoryMentor

/// 故事页这一圈在真模型上成不成立：不带作者的话连出八步，被猜中几步；
/// 带上一句真事、把猜过的走向列为禁用再出，被猜中几步；同样的东西判两遍，判词稳不稳。
/// 只量，不设及格线：数字和每一步的原文都写进报告，由人看。
///
/// 要显式打开：`STORYMENTOR_LIVE_JOURNEY_EVAL=1`，用 `DEEPSEEK_API_KEY` 或已有的 Debug key 文件。
/// 一轮大约一百多次短调用。`STORYMENTOR_JOURNEY_EVAL_RUNS` 改每一臂跑几遍（默认 2）。
@MainActor @Suite(.serialized)
struct StoryJourneyLiveTests {
    nonisolated static let liveEnabled = ProcessInfo.processInfo.environment["STORYMENTOR_LIVE_JOURNEY_EVAL"] == "1"
    static let stepCount = 8
    static let retries = 2

    static let frame = "类型与基调：年代家庭剧，克制，带一点冷幽默\n时代与世界：1994 年，皖南一个县城，国营纺织厂改制前后"

    static func fixture() -> StoryJourneyRecord {
        var record = StoryJourneyRecord()
        record.form = .open
        record.who = StoryJourneyWho(
            name: "梅素芬", identity: "县纺织厂细纱车间挡车工，三十四岁，顶替父亲进的厂",
            task: "在改制留岗名单定下来之前，把当年签给弟弟的那张让岗字据要回来")
        record.stake = StoryJourneyStake(
            want: "保住自己的工位，和厂里分的那间筒子楼",
            fear: "母亲知道当年是她自己签了字，把读书的名额让给弟弟的",
            block: "弟弟梅素林如今是厂办副主任，留岗名单在他手里",
            price: "当着全家把当年那张字据的来历说破")
        record.world = StoryJourneyWorld(
            places: [
                StoryJourneyPlace(name: "细纱车间", detail: "三班倒，机器不停，说话靠喊和手势"),
                StoryJourneyPlace(name: "筒子楼三楼", detail: "一条走廊十二户，煤炉摆在门口，谁家吵架整层都听得见"),
                StoryJourneyPlace(name: "厂办", detail: "二楼最里一间，名单锁在铁皮柜里")
            ],
            props: [StoryJourneyProp(name: "让岗字据", detail: "一张信纸，按了两个手印，压在母亲的饼干盒底")],
            rules: [
                StoryJourneyRule(rule: "一户只能留一个岗", price: "另一个买断工龄回家"),
                StoryJourneyRule(rule: "顶替进厂的，档案里要有让岗人的签字", price: "查出来不实，退回工龄")
            ])
        record.people = [
            StoryJourneyPerson(name: "梅素林", identity: "弟弟，厂办副主任", bond: .blocks,
                               want: "把自己和妻子都留在名单上", price: "得让姐姐下去", pull: "嘴上叫姐，名单一个字不松"),
            StoryJourneyPerson(name: "梅母", identity: "母亲，退休的老挡车工", bond: .shielded,
                               want: "一家人过年还能坐一桌", price: "装作什么都不知道", pull: "谁开口提字据，她就起身去看炉子"),
            StoryJourneyPerson(name: "老孔", identity: "车间保全工，素芬的师傅", bond: .backs,
                               want: "退休前把徒弟的事办了", price: "搭上自己的买断名额", pull: "不说话，替她把机器停了")
        ]
        return record
    }

    /// 一位假想的作者为每一步答的一句真事。只是实测用的材料。
    static let truths: [(question: String, answer: String)] = [
        ("你见过谁被冤枉时不吵不闹，却让所有人下不来台？",
         "我妈年轻时在厂里被人说偷纱，她没吵，第二天把自己的饭盒摆在车间门口让人随便翻，摆了一个月。"),
        ("你见过最下不来台的一刻，是在哪儿、当着谁？",
         "我舅舅借钱办了三十桌寿酒，席上债主来了，他站起来请债主坐了主桌。"),
        ("你认识的人里，谁有一个只在不情愿时才做的小动作？",
         "我爸签字前要把钢笔在袖口上擦三下，他只在签不想签的东西时这样。"),
        ("你见过谁丢了一样东西，却装作没丢？",
         "邻居阿姨下岗那天照常去上班，在厂门口站到下班点才回家，站了半年，家里没人知道。"),
        ("你见过一家人为一样不值钱的东西闹翻吗？",
         "两兄弟分家，为一口腌菜缸吵到动手，最后谁也没要，那口缸在院里放了十年。"),
        ("你认识的人里，谁从不说对不起？他拿什么代替？",
         "我奶奶从不说对不起，她做错了事，就给你纳一双鞋垫，放在你枕头边。"),
        ("你见过谁说「这是最后一次」？",
         "有一年年夜饭，我姑当着全家把存折拍在桌上说这是最后一次，第二年她又拍了一次。"),
        ("你见过最体面的一次认输是什么样？",
         "我同学的爸爸当众念检讨，念到一半把稿子叠起来，说后面的我不念了，然后站着等处分。")
    ]

    // MARK: 报告

    nonisolated struct Attempt: Encodable, Sendable {
        let title: String
        let action: String
        let hook: String
        let from: String?
        let guesses: [String]
        let verdicts: [String]
        let grounded: Bool?
        let shifted: Bool?
        let shift: String?
        let drift: String?
        var stalled: Bool { shifted == false }
        var wasGuessed: Bool { verdicts.contains("猜中") }
    }

    nonisolated struct StepReport: Encodable, Sendable {
        let number: Int
        let truth: String?
        var attempts: [Attempt] = []
        var firstGuessed: Bool { attempts.first?.wasGuessed ?? false }
        var finalGuessed: Bool { attempts.last?.wasGuessed ?? false }
        var firstStalled: Bool { attempts.first?.stalled ?? false }
        var finalStalled: Bool { attempts.last?.stalled ?? false }
    }

    nonisolated struct RunReport: Encodable, Sendable {
        let arm: String
        let run: Int
        var steps: [StepReport] = []
        var error: String?
        var firstHits: Int { steps.filter(\.firstGuessed).count }
        var finalHits: Int { steps.filter(\.finalGuessed).count }
        var firstStalls: Int { steps.filter(\.firstStalled).count }
        var finalStalls: Int { steps.filter(\.finalStalled).count }
        var fromCount: Int { steps.filter { $0.attempts.last?.from != nil }.count }
        var fartherCount: Int { steps.filter { $0.attempts.last?.drift == "远了" }.count }
    }

    nonisolated struct Stability: Encodable, Sendable {
        var compared = 0
        var same = 0
        var hitFlips = 0
        var shiftCompared = 0
        var shiftSame = 0
    }

    nonisolated struct Report: Encodable, Sendable {
        let generatedAt: Date
        let model: String
        let thinking: Bool
        let interpretation: String
        var runs: [RunReport]
        var stability: Stability
    }

    // MARK: 一臂

    /// 连出八步。withTruths：每一步带一句真事；被猜中就把猜过的列为禁用再出，最多再出 `retries` 次。
    static func run(arm: String, number: Int, withTruths: Bool, retrying: Bool, client: DeepSeekClient) async -> (RunReport, StoryJourneyRecord) {
        var report = RunReport(arm: arm, run: number)
        var record = fixture()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        do {
            for index in 0..<stepCount {
                let id = UUID()
                let target = StoryJourneyTarget.step(id)
                var stepReport = StepReport(number: index + 1, truth: withTruths ? truths[index].answer : nil)
                if withTruths {
                    record.notes[target.key] = [
                        StoryJourneyNote(kind: .lived, question: truths[index].question, answer: truths[index].answer)
                    ]
                }
                for attempt in 0...(retrying ? retries : 0) {
                    let step = try await StoryJourneyService.draftStep(id: id, record: record, frame: frame,
                                                                       store: store, client: client)
                    if attempt == 0 { record.steps.append(step) } else { record.steps[index] = step }
                    let screened = try await StoryJourneyService.screen(target, record: record, frame: frame,
                                                                        store: store, client: client)
                    record.steps[index].drift = screened.drift
                    record.record(screened.screening, for: target)
                    stepReport.attempts.append(Attempt(
                        title: step.title, action: step.action, hook: step.hook, from: step.from,
                        guesses: screened.screening.guesses.map(\.text),
                        verdicts: screened.screening.guesses.map(\.verdict.title),
                        grounded: screened.screening.grounded,
                        shifted: screened.screening.shifted, shift: screened.screening.shift,
                        drift: screened.drift.map { $0 == .closer ? "近了" : "远了" }))
                    if !screened.screening.stalled { break }
                }
                report.steps.append(stepReport)
            }
        } catch {
            report.error = String(describing: error)
        }
        return (report, record)
    }

    /// 同一批猜测对着同一段内容再判一遍，看判词变不变。
    static func stability(of record: StoryJourneyRecord, client: DeepSeekClient) async -> Stability {
        var result = Stability()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        for step in record.steps {
            let target = StoryJourneyTarget.step(step.id)
            guard let first = record.screenings[target.key], let actual = record.actual(for: target) else { continue }
            let drafts = first.guesses.map { StoryJourneyService.Draft(text: $0.text, basis: $0.basis) }
            guard let again = try? await StoryJourneyService.check(target, guesses: drafts, actual: actual, record: record,
                                                                   frame: frame, store: store, client: client) else { continue }
            if first.shifted != nil || again.screening.shifted != nil {
                result.shiftCompared += 1
                if first.shifted == again.screening.shifted { result.shiftSame += 1 }
            }
            for (before, after) in zip(first.guesses, again.screening.guesses) {
                result.compared += 1
                if before.verdict == after.verdict { result.same += 1 }
                if (before.verdict == .hit) != (after.verdict == .hit) { result.hitFlips += 1 }
            }
        }
        return result
    }

    static var reportsRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("story-journey-eval", isDirectory: true)
    }

    static func markdown(_ report: Report) -> String {
        var lines = ["# 故事页实测", "", "模型：\(report.model) · 深度推理：\(report.thinking ? "开" : "关")", "", report.interpretation, ""]
        lines.append("| 臂 | 遍 | 头一次原地打转 | 最后仍原地打转 | 被猜中 | 远了的步数 | 带「来自你」的步数 | 出错 |")
        lines.append("|---|---|---|---|---|---|---|---|")
        for run in report.runs {
            lines.append("| \(run.arm) | \(run.run) | \(run.firstStalls)/\(run.steps.count) | \(run.finalStalls)/\(run.steps.count) | \(run.finalHits) | \(run.fartherCount) | \(run.fromCount) | \(run.error ?? "") |")
        }
        let stability = report.stability
        lines += ["", "判词复判：\(stability.same)/\(stability.compared) 相同，其中「猜中」翻转 \(stability.hitFlips) 处。局面变没变复判：\(stability.shiftSame)/\(stability.shiftCompared) 相同。", ""]
        for run in report.runs {
            lines += ["## \(run.arm) · 第 \(run.run) 遍", ""]
            for step in run.steps {
                lines.append("### 第 \(step.number) 步")
                if let truth = step.truth { lines.append("真事：\(truth)") }
                for (index, attempt) in step.attempts.enumerated() {
                    lines.append("")
                    lines.append("**第 \(index + 1) 次：\(attempt.title)**（\(attempt.shifted == false ? "原地打转" : attempt.shifted == true ? "变了：\(attempt.shift ?? "")" : "变没变没判出")，\(attempt.drift ?? "看不出")\(attempt.grounded == false ? "，前面没有铺垫" : "")）")
                    lines.append(attempt.action)
                    lines.append("钩子：\(attempt.hook)")
                    if let from = attempt.from { lines.append("来自你说的：「\(from)」") }
                    for (guess, verdict) in zip(attempt.guesses, attempt.verdicts) {
                        lines.append("- [\(verdict)] \(guess)")
                    }
                }
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    #if DEBUG
    /// 从空白走一遍前六关，每关带一句真事，看真模型各关实际落出什么。只打印，由人读。
    /// 另开：`STORYMENTOR_LIVE_JOURNEY_WALK=1`。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STORYMENTOR_LIVE_JOURNEY_WALK"] == "1"), .timeLimit(.minutes(20)))
    func aWholeWalkOnALiveModel() async throws {
        let environment = ProcessInfo.processInfo.environment
        let key = try #require(KeychainService.debugFallbackAPIKey())
        let model = environment["STORYMENTOR_EVAL_MODEL"] ?? UserDefaults.standard.string(forKey: "ai.deepseek.model") ?? "deepseek-flash"
        let configuration = AIConfiguration(apiKey: key, baseURL: try #require(URL(string: "https://api.deepseek.com")), model: model,
                                            thinkingEnabled: environment["STORYMENTOR_EVAL_THINKING"] == "1", provider: .deepSeek)
        let client = DeepSeekClient(configuration: configuration)
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let frame = "类型与基调：年代家庭剧，克制，带一点冷幽默\n时代与世界：1994 年，皖南一个县城，国营纺织厂改制前后"
        var record = StoryJourneyRecord()
        var lines: [String] = ["STORY_JOURNEY_WALK 模型：\(model)"]

        func turn(_ target: StoryJourneyTarget, bond: StoryJourneyBond? = nil, truth: String) async throws {
            record.notes[target.key] = [StoryJourneyNote(kind: .lived, answer: truth)]
            let worn = StoryJourneyService.overused(before: target, in: record)
            record = try await StoryJourneyService.draftChecked(target, bond: bond, record: record, frame: frame, store: store, client: client)
            lines.append("## \(target.key.prefix(12))  真事：\(truth)")
            if !worn.isEmpty { lines.append("（前面用滥的词：\(worn.joined(separator: "、"))）") }
            lines.append(StoryJourneyService.writtenText(target, in: record))
            let left = StoryJourneyService.faults(target, drafted: record, overused: worn)
            lines.append(left.isEmpty ? "本地检查：没毛病" : "本地检查仍有：\(left)")
            if case .who = target, let who = record.who { lines.append("来自：\(who.from ?? "—")") }
            if target.stage.isScreened {
                let screened = try await StoryJourneyService.screen(target, record: record, frame: frame, store: store, client: client)
                record.record(screened.screening, for: target)
                for guess in screened.screening.guesses { lines.append("- [\(guess.verdict.title)] \(guess.text)") }
            }
            record.accept(target)
        }

        try await turn(.who, truth: "我妈年轻时在厂里被人说偷纱，她没吵，第二天把自己的饭盒摆在车间门口让人随便翻，摆了一个月。")
        try await turn(.stake, truth: "我姑把读书的名额让给了我爸，这事她一辈子没提，可每年我爸生日她都不来。")
        try await turn(.world, truth: "我们那儿的筒子楼，谁家炖肉整层都知道；厂里的规矩是一户只能留一个岗。")
        try await turn(.person(UUID()), bond: .blocks, truth: "我爸签字前要把钢笔在袖口上擦三下，他只在签不想签的东西时这样。")
        try await turn(.person(UUID()), bond: .shielded, truth: "我奶奶从不说对不起，她做错了事，就给你纳一双鞋垫，放在你枕头边。")
        try await turn(.step(UUID()), truth: "我舅舅借钱办了三十桌寿酒，席上债主来了，他站起来请债主坐了主桌。")
        try await turn(.step(UUID()), truth: "邻居阿姨下岗那天照常去上班，在厂门口站到下班点才回家，站了半年，家里没人知道。")
        try await turn(.step(UUID()), truth: "两兄弟分家，为一口腌菜缸吵到动手，最后谁也没要，那口缸在院里放了十年。")
        try await turn(.step(UUID()), truth: "有一年年夜饭，我姑当着全家把存折拍在桌上说这是最后一次，第二年她又拍了一次。")
        try await turn(.step(UUID()), truth: "我妈年轻时被人说偷纱，她没吵，第二天把自己的饭盒摆在车间门口让人随便翻，摆了一个月。")
        record.ending = StoryJourneyEnding(got: .gotBut, paid: "她在厂里干了十六年的那台车")
        try await turn(.ending, truth: "我同学的爸爸当众念检讨，念到一半把稿子叠起来，说后面的我不念了，然后站着等处分。")
        print(lines.joined(separator: "\n"))
        print("STORY_JOURNEY_WALK_END")
    }

    /// AI 按这部戏当场问出来的题，原样打印，由人看它贴不贴戏、有没有滑成编剧问题。
    /// 另开：`STORYMENTOR_LIVE_JOURNEY_ASK=1`。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STORYMENTOR_LIVE_JOURNEY_ASK"] == "1"), .timeLimit(.minutes(10)))
    func questionsOnALiveModel() async throws {
        let key = try #require(KeychainService.debugFallbackAPIKey())
        let configuration = AIConfiguration(apiKey: key, baseURL: try #require(URL(string: "https://api.deepseek.com")),
                                            model: "deepseek-flash", thinkingEnabled: false, provider: .deepSeek)
        let client = DeepSeekClient(configuration: configuration)
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var record = Self.fixture()
        var lines = ["STORY_JOURNEY_ASK"]
        func ask(_ label: String, _ target: StoryJourneyTarget, bond: StoryJourneyBond? = nil) async {
            do {
                let questions = try await StoryJourneyService.ask(target, bond: bond, record: record, frame: Self.frame, store: store, client: client)
                record.askedQuestions += questions
                lines.append("## \(label)")
                lines += questions.map { "- \($0)" }
            } catch { lines.append("## \(label)\n出错：\(error)") }
        }
        var blank = StoryJourneyRecord()
        blank.who = record.who
        let full = record
        record = blank
        await ask("他要什么（只知道主角）", .stake)
        record = full
        await ask("再立一个人 · 断他后路的", .person(UUID()), bond: .undercuts)
        await ask("第 1 步（开场，没有上一步）", .step(UUID()))
        record.steps = [
            StoryJourneyStep(title: "饭盒摆在门口", action: "梅素芬没去找弟弟吵，第二天把搪瓷饭盒敞着盖摆在厂办门口的楼梯口，连摆五天，厂办的人进出都绕着她走。", hook: "她摆到第几天，梅素林才会打开那个抽屉？"),
            StoryJourneyStep(title: "袖口擦三下", action: "梅素林散席后独自回厂办，从铁皮柜里抽出草表，钢笔在袖口上擦了三下，把姐姐的名字划进了买断栏。", hook: "她什么时候会发现那一笔是弟弟亲手落下的？")
        ]
        await ask("第 3 步（上一步：弟弟亲手划了她的名字）", .step(UUID()))
        record.steps.append(StoryJourneyStep(title: "砂锅底下", action: "梅素芬自己在买断表上按了手印交上去。母亲把她的被褥抱到走廊尽头，说筒子楼住不下两个在册的人。", hook: "她会不会当着母亲的面，把那张字据抽出来？"))
        await ask("第 4 步（上一步：她自己签了买断，被母亲请出门）", .step(UUID()))
        await ask("收场", .ending)
        print(lines.joined(separator: "\n"))
        print("STORY_JOURNEY_ASK_END")
    }

    /// 把走过的三步加收场分成六集，原样打印，由人看几集演同一步时有没有各做各的事。
    /// 另开：`STORYMENTOR_LIVE_JOURNEY_EPISODES=1`。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STORYMENTOR_LIVE_JOURNEY_EPISODES"] == "1"), .timeLimit(.minutes(10)))
    func episodesOnALiveModel() async throws {
        let key = try #require(KeychainService.debugFallbackAPIKey())
        let configuration = AIConfiguration(apiKey: key, baseURL: try #require(URL(string: "https://api.deepseek.com")),
                                            model: "deepseek-flash", thinkingEnabled: false, provider: .deepSeek)
        let client = DeepSeekClient(configuration: configuration)
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let frame = Self.frame + "\n集数：6 集\n每集篇幅：375–500 字"
        var record = Self.fixture()
        record.steps = [
            StoryJourneyStep(title: "饭盒摆在门口", action: "梅素芬没去找弟弟吵，第二天把搪瓷饭盒敞着盖摆在厂办门口的楼梯口，连摆五天，厂办的人进出都绕着她走。", hook: "她摆到第几天，梅素林才会打开那个抽屉？"),
            StoryJourneyStep(title: "袖口擦三下", action: "梅素林散席后独自回厂办，从铁皮柜里抽出草表，钢笔在袖口上擦了三下，把姐姐的名字划进了买断栏。", hook: "她什么时候会发现那一笔是弟弟亲手落下的？"),
            StoryJourneyStep(title: "砂锅底下", action: "梅素芬自己在买断表上按了手印交上去。母亲把她的被褥抱到走廊尽头，说筒子楼住不下两个在册的人。", hook: "她会不会当着母亲的面，把那张字据抽出来？")
        ]
        record.ending = StoryJourneyEnding(got: .gotBut, paid: "她在厂里干了十六年的那台车", title: "字据念完了",
                                           action: "年夜饭桌上，梅素芬把字据摊开念到一半，叠起来压回饼干盒底，说后面的不念了。初八她去厂里交了车头的钥匙，筒子楼那间屋的门牌换成了她一个人的名字。")
        record.notes[StoryJourneyTarget.episode(1).key] = [
            StoryJourneyNote(kind: .lived, answer: "我等高考分数那几天，每天早上去巷口买一根油条，掰成两半，只吃一半。")
        ]
        var lines = ["STORY_JOURNEY_EPISODES"]
        for batch in record.batches(total: 6) {
            do {
                record = try await StoryJourneyService.draftEpisodes(batch, total: 6, record: record, frame: frame, store: store, client: client)
                lines.append("## 第 \(batch.episodes.lowerBound)–\(batch.episodes.upperBound) 集，演第 \(batch.steps.lowerBound) 步")
                for episode in record.episodes where batch.episodes.contains(episode.episode) {
                    lines.append("第 \(episode.episode) 集《\(episode.title)》\n  情境：\(episode.situation)\n  交锋：\(episode.conflict)\n  收尾：\(episode.close)\(episode.from.map { "\n  来自你：\($0)" } ?? "")")
                }
            } catch { lines.append("出错：\(error)") }
        }
        print(lines.joined(separator: "\n"))
        print("STORY_JOURNEY_EPISODES_END")
    }

    /// 同一步出两版，原样打印，由人看两版是不是两条路。另开：`STORYMENTOR_LIVE_JOURNEY_RIVAL=1`。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STORYMENTOR_LIVE_JOURNEY_RIVAL"] == "1"), .timeLimit(.minutes(10)))
    func twoVersionsOnALiveModel() async throws {
        let key = try #require(KeychainService.debugFallbackAPIKey())
        let configuration = AIConfiguration(apiKey: key, baseURL: try #require(URL(string: "https://api.deepseek.com")),
                                            model: "deepseek-flash", thinkingEnabled: false, provider: .deepSeek)
        let client = DeepSeekClient(configuration: configuration)
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var record = Self.fixture()
        var lines = ["STORY_JOURNEY_RIVAL"]
        for index in 0..<4 {
            let id = UUID()
            let target = StoryJourneyTarget.step(id)
            // 单数步带真事，双数步不带：两种情形都看
            if index % 2 == 0 {
                record.notes[target.key] = [StoryJourneyNote(kind: .lived, question: Self.truths[index].question, answer: Self.truths[index].answer)]
            }
            record = try await StoryJourneyService.draftChecked(target, record: record, frame: Self.frame, store: store, client: client)
            let first = try #require(record.steps.last)
            let rival = try await StoryJourneyService.draftRival(of: id, record: record, frame: Self.frame, store: store, client: client)
            let likeness = StoryJourneyService.likeness(first.action, rival.action)
            lines.append("## 第 \(index + 1) 步\(index % 2 == 0 ? "（带真事：\(Self.truths[index].answer)）" : "（不带真事）")  相像 \(Int(likeness * 100))%")
            lines.append("甲《\(first.title)》\(first.action)\n  钩子：\(first.hook)")
            lines.append("乙《\(rival.title)》\(rival.action)\n  钩子：\(rival.hook)")
        }
        print(lines.joined(separator: "\n"))
        print("STORY_JOURNEY_RIVAL_END")
    }

    /// 英雄之旅从头走到第十二站，每处带一句真事，原样打印。另开：`STORYMENTOR_LIVE_JOURNEY_HERO=1`。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STORYMENTOR_LIVE_JOURNEY_HERO"] == "1"), .timeLimit(.minutes(20)))
    func theHerosJourneyOnALiveModel() async throws {
        let key = try #require(KeychainService.debugFallbackAPIKey())
        let configuration = AIConfiguration(apiKey: key, baseURL: try #require(URL(string: "https://api.deepseek.com")),
                                            model: "deepseek-flash", thinkingEnabled: false, provider: .deepSeek)
        let client = DeepSeekClient(configuration: configuration)
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let frame = "类型与基调：成长，温暖，带一点奇遇和幽默\n时代与世界：当代，南方小县城与省城"
        var record = StoryJourneyRecord()
        var lines = ["STORY_JOURNEY_HERO"]
        func turn(_ label: String, _ target: StoryJourneyTarget, bond: StoryJourneyBond? = nil, truth: String) async {
            record.notes[target.key] = [StoryJourneyNote(kind: .lived, answer: truth)]
            do {
                record = try await StoryJourneyService.draftChecked(target, bond: bond, record: record, frame: frame, store: store, client: client)
                record.accept(target)
                lines.append("## \(label)　真事：\(truth)")
                lines.append(StoryJourneyService.writtenText(target, in: record))
                if case .stake = target, let stake = record.stake { lines.append("（以为要的/心里缺的/挡着他的/带回的礼物 依次如上；礼物：\(stake.price)）") }
            } catch { lines.append("## \(label)　出错：\(error)") }
        }
        await turn("英雄是谁", .who, truth: "我外婆在巷口开了三十年裁缝铺，手艺好得很，可一辈子没给自己做过一件新衣裳。")
        await turn("他缺什么", .stake, truth: "我从小不敢开口跟人要东西，连去小卖部问价都要在门口站半天。")
        await turn("两个世界", .world, truth: "我们县城的铺子都是熟人，赊账记在墙上；我第一次去省城的商场，发现买东西是不讲话的。")
        await turn("导师", .person(UUID()), bond: .mentor, truth: "教我骑车的是隔壁修车的老头，他自己腿不好，从来不扶我，只在后面喊：看远处。")
        await turn("伙伴", .person(UUID()), bond: .ally, truth: "我大学室友话特别多，什么都敢问，带着我蹭过三个学院的讲座。")
        await turn("对手", .person(UUID()), bond: .shadow, truth: "我实习时的组长业务极好，可他从不教人，说教会了徒弟饿死师傅。")
        let truths = [
            "我小时候每天放学先去外婆铺子里，帮她把线轴按颜色排好，排完才能写作业。",
            "高三那年班主任忽然把一张省里比赛的报名表放在我桌上，说全校就你能去。",
            "我把那张表在书包里放了一个星期，每天都说明天交。",
            "修车的老头在我出门那天，把他那只用了二十年的打气筒塞给我，说路上总有瘪的时候。",
            "我第一次一个人坐夜班大巴去省城，上车才发现没带水，一路没敢问司机能不能停。",
            "我在省城闹的第一个笑话，是在食堂排了半天队，才知道要先去另一个窗口买票。",
            "比赛前一晚我们几个人挤在招待所的一张床上吃一袋橘子，谁也没提明天。",
            "轮到我上台时，我发现准备了一个月的稿子一句也想不起来，最后是把稿子放下，讲了外婆的铺子。",
            "下台以后没人说话，室友递给我半个橘子，是昨晚剩的。",
            "回去的大巴上我接到电话，说外婆的铺子那条巷子要拆。",
            "我回去以后第一次替外婆去跟街道的人谈，开口第一句话声音是抖的，但我说完了。",
            "现在我每年回去，都在巷口教几个孩子踩缝纫机，用的还是外婆那台。"
        ]
        for (index, truth) in truths.enumerated() {
            let station = StoryJourneyStation.all[index]
            await turn("第 \(station.number) 站 · \(station.title)", .step(UUID()), truth: truth)
        }
        print(lines.joined(separator: "\n"))
        print("STORY_JOURNEY_HERO_END")
    }

    /// 同一句起头，一版不带、一版带上作者「再看一眼」新看见的，并排打印：新看见的有没有改了这一站的戏。
    /// 另开：`STORYMENTOR_LIVE_JOURNEY_NOTICE=1`。
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STORYMENTOR_LIVE_JOURNEY_NOTICE"] == "1"), .timeLimit(.minutes(10)))
    func noticingOnALiveModel() async throws {
        let key = try #require(KeychainService.debugFallbackAPIKey())
        let configuration = AIConfiguration(apiKey: key, baseURL: try #require(URL(string: "https://api.deepseek.com")),
                                            model: "deepseek-flash", thinkingEnabled: false, provider: .deepSeek)
        let client = DeepSeekClient(configuration: configuration)
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let frame = "类型与基调：成长，温暖，带一点奇遇和幽默\n时代与世界：当代，南方小县城与省城"
        var base = StoryJourneyRecord()
        base.who = StoryJourneyWho(name: "周玉兰", identity: "五十八岁，县城巷口开了三十一年裁缝铺", task: "每天改裤脚、补拉链，铺子后墙挂着三十几件没人来取的衣服")
        base.stake = StoryJourneyStake(want: "把一件改好的婚纱亲手送到省城", fear: "跟生人张不开嘴，宁可多绕两条街也不先出声",
                                       block: "省城婚纱店那个一句一句挑毛病的管事", price: "回来教巷口不敢进店问价的姑娘开口，也给自己做一件新衣裳")
        base.people = [StoryJourneyPerson(name: "陈修远", identity: "巷尾修车的老头", bond: .mentor, want: "教巷子里的孩子补胎", pull: "从不替人弄，退三步喊：看远处")]
        base.steps = [
            StoryJourneyStep(title: "线轴按色排", action: "周玉兰收铺前把线轴按颜色排成一道弯，后墙那三十几件没人取的衣服她一件件掸过灰。", hook: "她给别人做了一辈子，哪一件是她自己的？"),
            StoryJourneyStep(title: "退回来的婚纱", action: "省城婚纱店托人捎来一件退回的定制婚纱，腰身要改小两寸，初八前得亲手送到。", hook: "她去不去？"),
            StoryJourneyStep(title: "包袱打了又解", action: "她把婚纱包好又解开，说托人捎去也一样，把车票钱压回了针线盒底。", hook: "谁能让她动身？")
        ]
        var lines = ["STORY_JOURNEY_NOTICE"]
        let cases: [(seed: String, move: StoryJourneyMove, noticed: String)] = [
            ("我现在用的这把剪刀是我师傅给的，刃口磨得一边高一边低。", .seat,
             "从我师傅那边看，她给的不是剪刀，是嫌我下手太慢——那一边是她故意磨低的，逼我只能一刀到底。"),
            ("离我最近的是阳台那道推拉门，门里是暖的，门外晾着没干的衣服。", .name,
             "这不叫出门，这叫把自己晾出去：湿的时候最难看，也只有晾出去才干得了。"),
            ("我上次去省城，最先注意到的是地铁里没有一个人抬头。", .unknown,
             "我到现在也不知道，那些不抬头的人里有没有一个其实也在等别人先开口。")
        ]
        for (offset, item) in cases.enumerated() {
            let id = UUID()
            let target = StoryJourneyTarget.step(id)
            let station = try #require(base.station(for: id))
            var plain = base
            plain.notes[target.key] = [StoryJourneyNote(kind: .lived, question: "看眼前", answer: item.seed)]
            var looked = plain
            looked.notes[target.key]?.append(StoryJourneyNote(kind: .noticed, question: item.move.aboutYours, answer: item.noticed))
            lines.append("## 第 \(station.number) 站 · \(station.title)")
            lines.append("起头：\(item.seed)")
            lines.append("再看一眼（\(item.move.title)）：\(item.noticed)")
            for (label, record) in [("只有起头", plain), ("带上新看见的", looked)] {
                do {
                    let drafted = try await StoryJourneyService.draftChecked(target, record: record, frame: frame, store: store, client: client)
                    let step = try #require(drafted.steps.last)
                    lines.append("【\(label)】《\(step.title)》\(step.action)\n  钩子：\(step.hook)\(step.from.map { "\n  来自你：\($0)" } ?? "")")
                    if offset == cases.count - 1 || label == "带上新看见的" { base = drafted; base.notes[target.key] = looked.notes[target.key] }
                } catch { lines.append("【\(label)】出错：\(error)") }
            }
        }
        print(lines.joined(separator: "\n"))
        print("STORY_JOURNEY_NOTICE_END")
    }

    @Test(.enabled(if: liveEnabled), .timeLimit(.minutes(60)))
    func theLoopOnALiveModel() async throws {
        let environment = ProcessInfo.processInfo.environment
        let key = try #require(KeychainService.debugFallbackAPIKey(), "实测要 DEEPSEEK_API_KEY 或已有的 Debug key 文件；key 不会打印。")
        let base = environment["STORYMENTOR_EVAL_BASE_URL"] ?? UserDefaults.standard.string(forKey: "ai.deepseek.baseURL") ?? "https://api.deepseek.com"
        let model = environment["STORYMENTOR_EVAL_MODEL"] ?? UserDefaults.standard.string(forKey: "ai.deepseek.model") ?? "deepseek-flash"
        let thinking = environment["STORYMENTOR_EVAL_THINKING"] == "1"
        let runs = max(1, Int(environment["STORYMENTOR_JOURNEY_EVAL_RUNS"] ?? "") ?? 2)
        let url = try #require(URL(string: base))
        let configuration = AIConfiguration(apiKey: key, baseURL: url, model: model, thinkingEnabled: thinking, provider: .deepSeek)
        #expect(configuration.hasAllowedRemoteURL)
        guard configuration.hasAllowedRemoteURL else { return }
        let client = DeepSeekClient(configuration: configuration)

        // 两臂各几遍同时跑：彼此不相干，只是省时间。
        var finished: [(RunReport, StoryJourneyRecord)] = []
        await withTaskGroup(of: (RunReport, StoryJourneyRecord).self) { group in
            for number in 1...runs {
                group.addTask { await Self.run(arm: "不带作者的话", number: number, withTruths: false, retrying: false, client: client) }
                group.addTask { await Self.run(arm: "不带作者的话＋打转重出", number: number, withTruths: false, retrying: true, client: client) }
                group.addTask { await Self.run(arm: "真事＋打转重出", number: number, withTruths: true, retrying: true, client: client) }
            }
            for await result in group { finished.append(result) }
        }
        finished.sort { ($0.0.arm, $0.0.run) < ($1.0.arm, $1.0.run) }

        var stability = Stability()
        if let baseline = finished.first(where: { $0.0.arm == "不带作者的话" && $0.0.error == nil }) {
            stability = await Self.stability(of: baseline.1, client: client)
        }
        let report = Report(
            generatedAt: Date(), model: model, thinking: thinking,
            interpretation: "「被猜中」指三个盲猜里至少一个判为猜中。这只量猜不猜得到，不量好不好；每一步的原文在下面，要人读。",
            runs: finished.map(\.0), stability: stability)

        try FileManager.default.createDirectory(at: Self.reportsRoot, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(report).write(to: Self.reportsRoot.appendingPathComponent("live.json"))
        let text = Self.markdown(report)
        try text.write(to: Self.reportsRoot.appendingPathComponent("live.md"), atomically: true, encoding: .utf8)
        print("STORY_JOURNEY_EVAL_REPORT \(Self.reportsRoot.path)")
        print(text)

        for run in report.runs {
            #expect(run.error == nil, "\(run.arm) 第 \(run.run) 遍出错：\(run.error ?? "")")
            #expect(run.steps.count == Self.stepCount)
        }
    }
    #endif
}
