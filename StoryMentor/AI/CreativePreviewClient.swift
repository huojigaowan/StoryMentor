#if DEBUG
import Foundation

/// UI preview only (`--ui-preview-data --ui-preview-fake-ai`): a canned stroke,
/// so the paper flow can be exercised without a model connection or quota.
/// Never compiled into Release; it never reaches a real project store.
@MainActor
final class CreativePreviewClient: StoryAICompleting {
    /// Each test owns its registration. Finishing one overlapping test must
    /// not send another test's next stroke through the real AI connection.
    private static var testingSessions: Set<UUID> = []

    static func beginTesting() -> UUID {
        let token = UUID()
        testingSessions.insert(token)
        return token
    }

    static func endTesting(_ token: UUID) {
        testingSessions.remove(token)
    }

    /// A flow test can choose what the canned 起稿 writes (for example the
    /// scene-heading forms a real model uses). nil: the usual sample.
    static var beginningForTesting: String?

    /// A flow test can make the 故事页 calls for one project fail, to check
    /// what the author gets back when a draw does not come through. Keyed by
    /// that project's store root, so suites running alongside (which use
    /// their own stores) still get answers. Absent: answer as usual.
    static var storyJourneyFailuresForTesting: [String: String] = [:]

    /// A flow test can make the 故事页 calls for one project answer late and
    /// ignore cancellation, the way a slow model can, to check that a trip the
    /// author already cancelled does not land. Keyed like the failures above.
    static var storyJourneyLateAnswersForTesting: [String: Duration] = [:]

    static var isEnabled: Bool {
        AppRuntime.usesIsolatedData
            && (!testingSessions.isEmpty || CommandLine.arguments.contains("--ui-preview-fake-ai"))
    }

    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        if task.isStoryJourney, let delay = Self.storyJourneyLateAnswersForTesting[store.root.path] {
            // Waits in a task that does not inherit cancellation: the answer comes back late even after a cancel
            await Task.detached { try? await Task.sleep(for: delay) }.value
            return Self.storyJourney(input: input, task: task)
        }
        try await Task.sleep(for: .milliseconds(1_200))
        if task == .storyDigest { return Self.digest(input: input, task: task) }
        if task == .translateScreenplay { return Self.translation(input: input, task: task) }
        if task == .designCharacterNames { return Self.names(input: input, task: task) }
        if task == .materialWriting { return Self.material(input: input, task: task) }
        if task == .boardPushback || task == .boardLens { return Self.pushback(input: input, task: task) }
        if task == .boardGlance || task == .manuscriptGlance { return Self.glance(input: input, task: task) }
        if task == .boardRegroup { return Self.regroup(input: input, task: task) }
        if task == .sceneLedger { return Self.ledger(input: input, task: task) }
        if task == .boardIdeas || task == .boardBeats { return Self.ideas(input: input, task: task) }
        if task == .themeDesign { return Self.themeDesign(input: input, task: task) }
        if task.isBaguaRitual { return Self.baguaRitual(input: input, task: task) }
        if task.isStoryJourney {
            if let failure = Self.storyJourneyFailuresForTesting[store.root.path] { throw WorkbenchError.message(failure) }
            return Self.storyJourney(input: input, task: task)
        }
        if task == .lineCraft { return Self.lineCraft(input: input, task: task) }
        if task == .sceneDirections || task == .sceneContinue || task == .sceneCheck {
            return Self.desk(input: input, task: task)
        }
        let request = (try? JSONDecoder().decode(Request.self, from: Data(input.utf8)))
        let proposal: String
        switch request?.writingGoal?.kind {
        case "beginning":
            proposal = Self.beginningForTesting
                ?? "INT. 车站 - 夜\n\n雨很大。林乔把伞递给一个陌生人。\n\n陌生人\n你不认识我。\n\n林乔\n所以才给你。\n"
        case "continuation":
            proposal = "林乔把伞柄塞进他手里，自己走进雨里。\n"
        case "insertion":
            proposal = "林乔\n（不看他）\n我不走。\n"
        default:
            proposal = Self.revised(request?.selectedText ?? "")
        }
        let body: [String: Any] = ["reply": "预览模式的示例试稿：没有调用任何模型。", "proposal": proposal, "evidence": []]
        let data = try JSONSerialization.data(withJSONObject: body)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// Canned 共创: five marked options, or five beats; never sent to a model.
    /// Canned 主题设计：3 个经典编剧理论方案
    private static func themeDesign(input: String, task: StoryAITask) -> StoryAICompletion {
        let proposals: [[String: Any]] = [
            [
                "genre": "叙事型前提 · 商业Logline",
                "theoryBasis": "约翰·特鲁比三要素 ＋ 布莱克·斯奈德《救猫咪》",
                "premise": "当一名失业落魄的底层父亲为了重病待产的妻子被迫从事危险地下运输时，他意外卷入跨国人体实验阴谋，必须在屈从保命与揭发真相之间做出关乎全人类命运的抉择。",
                "breakdown": "【开启事件】妻子即将临产与失业窘迫 + 【主角界定】干啥都失败但爱家的底层男人 + 【结局走向暗示】为家人铤而走险，最终反抗庞大神秘势力",
                "analysis": "救猫咪反讽张力：最渺小软弱的失业者对抗最庞大冷血的科技阴谋；锁定了最后男主带着证据在官方与组织交火中牺牲自我的高潮必写场景。"
            ],
            [
                "genre": "论证型前提 · 主控思想",
                "theoryBasis": "拉约什·埃格里「人物-冲突-结论」三段式命题法",
                "premise": "对家庭本能的爱与责任（人物特质），迫使一个唯唯诺诺的底层失败者对抗不可战胜的资本强权（冲突对抗），最终以个体生命的毁灭换取了人性的神圣救赎（宿命结论）。",
                "breakdown": "【人物性格】爱家与懦弱的本能纠缠 导致 【冲突】被迫参与犯罪对抗组织 导致 【结论】生命陨落但精神胜利",
                "analysis": "遵循“X 导致 Y”论证模型，单一性严密，直接呼应了节拍板卡片上关于底层小人物在极端绝境下被激发出的本能光芒。"
            ],
            [
                "genre": "高概念困境 · 核心设计原则",
                "theoryBasis": "迈克尔·克莱顿设计原则 ＋ 两难抉择",
                "premise": "在AI与资本全面接管生存资源的残酷世界，一个为赚取生育费用而沦为活体实验小白鼠的底层司机，必须决定是独善其身拿到救命报酬，还是摧毁实验网络与掠夺者玉石俱焚。",
                "breakdown": "【设计原则】阶层折叠与AI生物奴役的高概念舞台 + 【核心两难】独善其身的生 vs 兼济天下的死",
                "analysis": "极具推演必然性，将节拍板上的主题卡片有机串联，高潮必定爆发在实验室总控室的终极两难抉择时刻。"
            ]
        ]
        let body: [String: Any] = ["proposals": proposals, "summary": "依据节拍板所有卡片提炼出的 3 组一句话前提方案"]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    private static func ideas(input: String, task: StoryAITask) -> StoryAICompletion {
        let object = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any]
        let kind = object?["kind"] as? String ?? "direction"
        let list: [[String: Any]] = (1...5).map { index in
            var option: [String: Any] = ["title": "示例\(index)", "text": "预览模式的示例方案 \(index)：没有调用任何模型。",
                                         "cost": "示例代价 \(index)"]
            if kind == "frame" {
                option.merge(["genre": "都市悬疑短剧", "world": "当代", "episodes": 60, "lengthMin": 300,
                              "lengthMax": 500, "unit": "characters"]) { _, new in new }
            } else {
                option["mechanism"] = ["误会", "物证", "摊牌", "替身", "偷听"][index - 1]
            }
            if kind == "doctor" {
                let cards = (object?["cards"] as? [[String: Any]]) ?? []
                option["card"] = (cards.first?["title"] as? String) ?? ""
                option["fix"] = "预览模式的示例改法 \(index)"
            }
            return option
        }
        let body: [String: Any] = task == .boardBeats ? ["beats": list] : ["options": list]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// A canned ledger update: the scene's first line as where its first person is.
    private static func ledger(input: String, task: StoryAITask) -> StoryAICompletion {
        let object = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any]
        let text = ((object?["scene"] as? [String: Any])?["text"] as? String) ?? ""
        let line = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        let who = (object?["people"] as? [String])?.first ?? "主角"
        let changes: [[String: Any]] = line.isEmpty ? [] : [
            ["kind": "whereabouts", "who": who, "value": String(line.prefix(12)), "quote": String(line.prefix(20))],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: ["changes": changes])) ?? Data("{}".utf8)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// Canned 接着写 and 核对: three 走向, a few lines under the first cast
    /// name, or no findings. Never sent to a model.
    private static func desk(input: String, task: StoryAITask) -> StoryAICompletion {
        let object = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any]
        let who = (object?["people"] as? [String])?.first ?? "林乔"
        let body: [String: Any]
        switch task {
        case .sceneDirections:
            body = ["directions": ["压住不说", "当场摊牌", "物证说话"].enumerated().map { index, title in
                ["title": title, "pacing": "示例节奏 \(index + 1)", "emotion": "示例情绪 \(index + 1)",
                 "blocking": "示例走位 \(index + 1)", "disclosure": "示例信息 \(index + 1)",
                 "mechanism": ["沉默", "摊牌", "物证"][index], "cost": "预览模式的示例走向：没有调用任何模型。"]
            }]
        case .sceneContinue:
            body = ["lines": [
                ["element": "action", "text": "\(who)把伞柄塞进对方手里。"],
                ["element": "character", "text": who],
                ["element": "dialogue", "text": "拿着。"],
                ["element": "action", "text": "\(who)转身走进雨里。"],
            ]]
        default:
            body = ["findings": []]
        }
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// Canned capsules: two lines of action, or one for an insert.
    private static func lineCraft(input: String, task: StoryAITask) -> StoryAICompletion {
        let object = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any]
        let options: [[String: String]] = object?["job"] as? String == "insert"
            ? [["label": "走位", "text": "他往前一步，鞋尖抵住她的裙摆。"]]
            : [["label": "手上的动作", "text": "她把杯子放回桌上，指节发白。"],
               ["label": "反常生理反应", "text": "她的肩膀忽然松下来，往前迈了半步。"]]
        let data = (try? JSONSerialization.data(withJSONObject: ["options": options])) ?? Data("{}".utf8)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// A canned translation: each line comes back marked, never sent to a model.
    private static func translation(input: String, task: StoryAITask) -> StoryAICompletion {
        struct Request: Decodable {
            struct Line: Decodable { let id: String; let text: String }
            let lines: [Line]
        }
        let lines = (try? JSONDecoder().decode(Request.self, from: Data(input.utf8)))?.lines ?? []
        let body: [String: Any] = ["lines": lines.map { ["id": $0.id, "text": "[EN] " + $0.text] }]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// Canned names: each character gets a marked placeholder, never sent to a model.
    private static func names(input: String, task: StoryAITask) -> StoryAICompletion {
        struct Request: Decodable {
            struct Character: Decodable { let name: String }
            let characters: [Character]
        }
        let characters = (try? JSONDecoder().decode(Request.self, from: Data(input.utf8)))?.characters ?? []
        let body: [String: Any] = ["names": characters.enumerated().map { index, character in
            ["source": character.name, "name": "Preview Name \(index + 1)", "note": "预览模式的示例译名"]
        }]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// A canned 资料 trial: an empty entry gets a first paragraph, empty
    /// headings of an older entry get a line, anything else one line more.
    /// Quotes the first card's first words, so the canned answer passes the quote check.
    private static func pushback(input: String, task: StoryAITask) -> StoryAICompletion {
        struct PushbackRequest: Decodable {
            struct Card: Decodable { let title: String; let text: String? }
            struct Link: Decodable { let from: Card }
            struct Lane: Decodable { let cards: [Card] }
            struct Outline: Decodable { let lanes: [Lane] }
            let card: Card?
            let link: Link?
            let outline: Outline?
        }
        let request = try? JSONDecoder().decode(PushbackRequest.self, from: Data(input.utf8))
        let card = request?.card ?? request?.link?.from ?? request?.outline?.lanes.first?.cards.first
        let source = card.map { $0.title.isEmpty ? ($0.text ?? "") : $0.title } ?? ""
        let quote = String(source.prefix(8))
        let body: [String: Any] = task == .boardLens
            ? ["readings": [["lens": "（预览）对手的眼睛", "quote": quote, "reading": "从对手看，这可以读成一次示弱。"],
                            ["lens": "（预览）当成威胁", "quote": quote, "reading": "当成威胁读，这是在提醒对方还欠着什么。"]],
               "question": "（预览示例）这两种读法里，哪一种是你要的？"]
            : ["quote": quote,
               "guesses": ["（预览示例）观众可能猜到最后会回头。", "（预览示例）也可能猜到会有人拦住。"],
               "assumption": ["quote": quote, "note": "（预览示例）默认这一步只有一个人做决定。"],
               "question": "（预览示例）回头的那一刻，谁在看着？"]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// A canned 看一眼: an angle, a kind of its own naming and a question on
    /// the first words looked at (the first card's title on the whole board,
    /// the first words of the 正文), and a link to a second place when there
    /// is one, so the canned answer passes the quote check. Asked to find a
    /// place, it names one; asked for a kind again, every item is of it.
    private static func glance(input: String, task: StoryAITask) -> StoryAICompletion {
        struct GlanceRequest: Decodable {
            struct Card: Decodable { let title: String; let text: String? }
            struct Subject: Decodable { let cards: [Card]?; let text: String? }
            struct Seat: Decodable { let kind: String }
            let cards: [Card]
            let subject: Subject?
            let seat: Seat?
            let kindFocus: String?
        }
        let request = try? JSONDecoder().decode(GlanceRequest.self, from: Data(input.utf8))
        func words(_ card: GlanceRequest.Card) -> String {
            String((card.title.isEmpty ? (card.text ?? "") : card.title).prefix(8))
        }
        let others = request?.cards.map(words) ?? []
        let looked: [String]
        if let text = request?.subject?.text {
            looked = [String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(8))]
        } else if let cards = request?.subject?.cards {
            looked = cards.map(words)
        } else {
            looked = others
        }
        var items: [[String: Any]] = []
        if let focus = request?.kindFocus, let first = looked.first {
            for index in 1...3 {
                items.append(["kind": "new", "name": focus, "quotes": [first],
                              "text": "（预览示例）\(focus)在这里的第\(index)件事。"])
            }
        } else if let first = looked.first {
            items.append(["kind": "angle", "seat": "（预览）旁观者", "quotes": [first],
                          "text": "（预览示例）从旁观者看，这一处可能只是一件小事。"])
            items.append(["kind": "new", "name": "（预览）钱的流向", "quotes": [first],
                          "text": "（预览示例）这一处没有人提到钱，但每个人都在付出代价。"])
            items.append(["kind": "question", "step": "desire", "quotes": [first],
                          "text": "（预览示例）这件事里，她最怕失去的是什么？"])
            if let second = looked.dropFirst().first ?? (request?.subject == nil ? nil : others.first) {
                items.append(["kind": "link", "quotes": [first, second],
                              "text": "（预览示例）这两处可能是同一件事的两面。"])
            }
        }
        var body: [String: Any] = ["items": items]
        if request?.seat?.kind == "coined" {
            body["seat"] = ["name": "（预览）\(Int.random(in: 1...999))号窗口", "why": "（预览示例）一直在场、从没开口的位置。"]
        }
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// A canned 换个分法: the cards split into two halves, or along the author's axis.
    private static func regroup(input: String, task: StoryAITask) -> StoryAICompletion {
        struct RegroupRequest: Decodable {
            struct Card: Decodable { let id: String }
            let cards: [Card]
            let axis: String?
        }
        let request = try? JSONDecoder().decode(RegroupRequest.self, from: Data(input.utf8))
        let ids = request?.cards.map(\.id) ?? []
        let half = (ids.count + 1) / 2
        let way: [String: Any] = ["name": request?.axis ?? "（预览）先后", "note": "（预览示例）这样分开，可能看得出谁一直没出场。",
                                  "groups": [["label": "（预览）前", "cards": Array(ids.prefix(half))],
                                             ["label": "（预览）后", "cards": Array(ids.dropFirst(half))]]]
        let data = (try? JSONSerialization.data(withJSONObject: ["ways": [way]])) ?? Data()
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    private static func material(input: String, task: StoryAITask) -> StoryAICompletion {
        struct MaterialRequest: Decodable {
            struct Entry: Decodable { let text: String }
            let entry: Entry
            let currentProposal: String?
        }
        let request = try? JSONDecoder().decode(MaterialRequest.self, from: Data(input.utf8))
        let base = request?.currentProposal ?? request?.entry.text ?? ""
        var lines = base.components(separatedBy: "\n")
        var filled = false
        for index in lines.indices {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.hasSuffix("：") || line.hasSuffix(":") {
                lines[index] += "（预览示例）一处具体的细节。"
                filled = true
            }
        }
        if base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines = ["（预览示例）第一版：一段具体、能变成戏的设定。"]
        } else if !filled {
            lines.append("预览示例：补充的一句。")
        }
        let body: [String: Any] = ["reply": "预览模式的示例试稿：没有调用任何模型。", "proposal": lines.joined(separator: "\n")]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// Two separate changes, so "keep only this one" has something to choose.
    private static func revised(_ text: String) -> String {
        var lines = ProposalDiff.lines(text)
        let filled = lines.indices.filter { !lines[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let first = filled.first else { return "林乔把钥匙放在桌上。\n" }
        let firstBreak = lines[first].hasSuffix("\n") ? "\n" : ""
        lines[first] = lines[first].trimmingCharacters(in: .newlines) + "（停顿）" + firstBreak
        if let last = filled.last, last != first {
            let lastBreak = lines[last].hasSuffix("\n") ? "\n" : ""
            lines[last] = "她转身离开，门没有关。" + lastBreak
        }
        return lines.joined()
    }

    /// A canned 正文整理: the episode's first line as its summary's evidence.
    private static func digest(input: String, task: StoryAITask) -> StoryAICompletion {
        struct DigestRequest: Decodable {
            struct Episode: Decodable { let title: String; let text: String }
            let episode: Episode
        }
        let request = try? JSONDecoder().decode(DigestRequest.self, from: Data(input.utf8))
        let firstLine = request?.episode.text.components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let body: [String: Any] = [
            "items": [["group": "plot", "title": "情节", "materialID": "",
                       "fields": [["label": "主动机线", "value": "预览模式的示例整理：没有调用任何模型。",
                                   "reason": "预览：来自" + (request?.episode.title ?? "本集") + "的开头", "quote": firstLine]]]],
            "conflicts": [],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    private struct Request: Decodable {
        struct Goal: Decodable { let kind: String }
        let writingGoal: Goal?
        let selectedText: String?
    }

    /// The episodes the request asks for, the first three canned, the rest
    /// numbered by their 折.
    private static func baguaEpisodes(input: String) -> [[String: Any]] {
        let object = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any]
        let count = max(1, object?["episodeCount"] as? Int ?? 3)
        let asked = (object?["episodes"] as? [Int]) ?? Array(1...count)
        var folds: [Int: Int] = [:]
        for entry in (object?["allocation"] as? [[String: Any]]) ?? [] {
            if let episode = entry["episode"] as? Int, let fold = entry["foldIndex"] as? Int { folds[episode] = fold }
        }
        let canned: [Int: [String: Any]] = [
            1: ["title": "惊雷破卷", "situation": "封卷前一刻，陈砚抱着旧账本闯进公堂。",
                "conflict": "沈律按旧例收卷，陈砚当众翻开第一页，念出的是自己的名字。",
                "cliffhanger": "案卷被收走，收卷的人是他父亲的旧部。"],
            2: ["title": "风过哑巷", "situation": "当夜，陈砚追着收卷人的去向进了哑巷。",
                "conflict": "哑婆用手势比出当年的时辰，柳明照一笔一笔画下来。",
                "cliffhanger": "画到最后一笔，哑婆把纸吞了。"],
            3: ["title": "火照公堂", "situation": "次日午堂，柳明照的邸报被人送上了公案。",
                "conflict": "满堂的人都听见了自己的名字，沈律要当堂收报。",
                "cliffhanger": "邸报上的字被人当场改了一个。"]
        ]
        let foldTitles = ["惊雷破卷", "风过哑巷", "火照公堂", "土掩旧账", "笑里递刀", "天威压顶", "一阳来复", "成终成始"]
        return asked.map { episode in
            let fold = folds[episode] ?? min(8, episode)
            var entry = canned[episode] ?? [
                "title": "\(foldTitles[max(0, min(7, fold - 1))])之\(episode)",
                "situation": "第\(episode)集从上一集留下的那件事接起。",
                "conflict": "陈砚在第\(fold)折里再往前递一页，沈律再压一层。",
                "cliffhanger": episode == count ? "各条线归到公堂上，账本合上。" : "第\(episode)集收在一页还没念完的纸上。"
            ]
            entry["episode"] = episode
            return entry
        }
    }

    /// Canned 八卦周天演算：各道工序各有示例，预览模式不调用模型。
    private static func baguaRitual(input: String, task: StoryAITask) -> StoryAICompletion {
        let body: Any
        switch task {
        case .baguaInquiry:
            body = [
                "questions": [
                    ["question": "这部戏里，你最想让观众盯住的是哪一个人、哪一件事？", "options": ["一个替死者讨账的人", "一个替活人圆谎的人", "一个替自己赎罪的人"], "note": "定用神：全卦由此为主"],
                    ["question": "他最后想拿到什么，拿到就算完？", "options": ["一纸能翻案的凭据", "一个肯当众认错的人", "一次把自己的名字换回来的机会"], "note": "定所求：用神所向"],
                    ["question": "他最怕失去什么？", "options": ["唯一还信他的那个人", "他父亲留下的名分", "他还能睡觉的夜晚"], "note": "定忌神：克用神者"],
                    ["question": "他凭什么撑到最后？", "options": ["一本账，谁看了都睡不着", "一个从不出面的老友", "一条没人肯走的旧路"], "note": "定原神：生用神者"],
                    ["question": "这件事被什么时限逼着走？", "options": ["三天后开庭", "入冬前封河", "母亲咽气之前"], "note": "定时位：动爻落在哪一步"]
                ]
            ]
        case .baguaStageAsk:
            body = [
                "questions": [
                    ["question": "陈砚递上账本那一刻，你最想让谁站在堂下？", "options": ["他母亲", "沈律的儿子", "一个谁都不认识的孩子"], "note": "落在第一折那一声雷"],
                    ["question": "他最后舍得交出的，是哪一样？", "options": ["父亲的名分", "母亲的安稳", "自己的名字"], "note": "落在主脑的代价"],
                    ["question": "哪一刻你想让观众替他捏一把汗？", "options": ["冰下找纸", "当堂念名", "米缸前跪着"], "note": "落在换气重镇那一折"]
                ]
            ]
        case .baguaOracle:
            body = [
                "image": "上坎下震，水在雷上：雨未落，云先压城。动在险中，事在闷里长。",
                "yongShenTrigram": "震",
                "yongShen": "用神取震：下卦为内持，是他心里那一声没喊出来的雷。",
                "jiShen": "忌神为坎：上卦为外势，水压着雷，压他的是规矩与旧账。",
                "yuanShen": "原神为巽：风入于雷下，肯替他递话的人还没露面。",
                "mainBrain": "一个人要在三天内把一纸旧账递到公堂，而递上去的第一页写着他自己的名字。",
                "yangCore": "他要翻案，动作都是明面上的：找人、递纸、当众开口。",
                "yinCore": "他越往前递，越把自己递进那份旧账里。",
                "coreTension": "翻案的手和护住自己的手是同一只手；每递一页，先割自己一刀。",
                "shiWei": "动在二爻与五爻：二爻得中而失位，五爻得中居尊。一个在下求人，一个在上不肯认。",
                "verdict": "势塞而可通：水压雷，雷未发；发在惊蛰，一发即动。"
            ]
        case .baguaPersonas:
            body = [
                "personas": [
                    ["trigramRaw": "震", "relation": "用神", "name": "陈砚", "role": "生", "desire": "三天内把账递进公堂", "cost": "每递一页，先曝出自己的名字", "tieToMain": "全剧的主脑就是他这一双手"],
                    ["trigramRaw": "坎", "relation": "忌神", "name": "主簿沈律", "role": "净", "desire": "让这桩案子按旧例沉下去", "cost": "保住了案卷，保不住儿子", "tieToMain": "水压雷：他不必作恶，只要照章办事就够压死人"],
                    ["trigramRaw": "巽", "relation": "原神", "name": "哑婆", "role": "末", "desire": "把当年那句话递到该听的人耳朵里", "cost": "一开口就要失去栖身之处", "tieToMain": "风入雷下：唯一肯替他递话的人，偏偏不能说话"],
                    ["trigramRaw": "离", "relation": "比肩", "name": "柳明照", "role": "旦", "desire": "把这件事写进邸报", "cost": "写了就再不能署自己的名", "tieToMain": "同是火：她要照亮，他要翻案，火光也会烧到他"],
                    ["trigramRaw": "坤", "relation": "泄神", "name": "陈母", "role": "老旦", "desire": "儿子别再惹事", "cost": "她的安稳正是他的枷", "tieToMain": "他要护住的人，也是拖住他的人"],
                    ["trigramRaw": "兑", "relation": "仇神", "name": "茶博士", "role": "丑", "desire": "两头卖好，谁也不得罪", "cost": "最后两头都不认他", "tieToMain": "断原神后援的那张嘴"]
                ]
            ]
        case .baguaArc:
            body = [
                "folds": [
                    ["index": 1, "trigramRaw": "震", "title": "第一折 · 惊雷破卷", "guanMu": "陈砚在封卷前一刻把账本拍上公案", "action": "他当众翻到第一页，念出自己的名字", "reversal": "案卷被收走，收卷的人是他父亲的旧部"],
                    ["index": 2, "trigramRaw": "巽", "title": "第二折 · 风过哑巷", "guanMu": "哑婆用手势递出当年的时辰", "action": "柳明照把她的手势一笔一笔画下来", "reversal": "画到最后一笔，哑婆把纸吞了"],
                    ["index": 3, "trigramRaw": "离", "title": "第三折 · 火照公堂", "guanMu": "柳明照的邸报被当堂读出", "action": "满堂的人都听见了自己的名字", "reversal": "邸报上的字被人当场改了一个"],
                    ["index": 4, "trigramRaw": "坤", "title": "第四折 · 土掩旧账", "guanMu": "陈母把最后一页账藏进米缸", "action": "陈砚在米缸前跪了一夜", "reversal": "天亮时米缸空了，母亲也不见了"],
                    ["index": 5, "trigramRaw": "兑", "title": "第五折 · 笑里递刀", "guanMu": "茶博士摆一桌和事酒", "action": "三个人笑着把同一壶茶喝完", "reversal": "壶底沉着半页没烧尽的纸"],
                    ["index": 6, "trigramRaw": "乾", "title": "第六折 · 天威压顶", "guanMu": "沈律以旧例封了整条街", "action": "陈砚在封条下把账本举过头顶", "reversal": "封条上盖的印，是他父亲的名字"],
                    ["index": 7, "trigramRaw": "坎", "title": "第七折 · 一阳来复", "guanMu": "河开之前，陈砚在冰下找到最后一页", "action": "他脱了鞋走进水里", "reversal": "水里那页纸是空的，字在他自己手上"],
                    ["index": 8, "trigramRaw": "艮", "title": "第八折 · 成终成始", "guanMu": "他在公堂上把空纸念完", "action": "念完，把纸折好放回案上", "reversal": "退堂鼓响，柳明照在门外等他，手里拿着新的一页"]
                ]
            ]
        case .baguaEpisodes:
            body = ["episodes": baguaEpisodes(input: input)]
        case .baguaWorld:
            body = [
                "currents": "旧例当道，新法未行：衙门只要照章办事，就足以把一桩旧案压进河底。",
                "deadline": "三天后开庭；入冬封河之前，账要递上去。",
                "timeline": [
                    ["foldIndex": 1, "moment": "惊蛰后一日，封卷前一刻"],
                    ["foldIndex": 2, "moment": "当夜三更，哑巷"],
                    ["foldIndex": 3, "moment": "次日午堂"],
                    ["foldIndex": 4, "moment": "次日黄昏，米铺打烊"],
                    ["foldIndex": 5, "moment": "第三日早茶"],
                    ["foldIndex": 6, "moment": "第三日正午，封街"],
                    ["foldIndex": 7, "moment": "第三日夜，河将封冻"],
                    ["foldIndex": 8, "moment": "第四日开庭"]
                ],
                "places": [
                    ["name": "县衙公堂", "trigramRaw": "乾", "detail": "案卷与印都在这里；谁站在堂上，谁的话就算数。"],
                    ["name": "哑巷", "trigramRaw": "巽", "detail": "绳铺与小作坊挤在一条窄巷里，哑婆在巷尾替人缝补。"],
                    ["name": "城北渡口", "trigramRaw": "坎", "detail": "封河前最后几天还有船，夜里不许行船。"],
                    ["name": "陈家米铺", "trigramRaw": "坤", "detail": "陈母守着的铺子，米缸底下藏得住东西。"]
                ],
                "props": [
                    ["name": "旧账本", "place": "陈家米铺", "detail": "第一页写着陈砚的名字；谁拿到它，谁就拿住了陈家。"],
                    ["name": "父亲的印", "place": "县衙公堂", "detail": "盖在封条上的那方印，沈律保管。"]
                ],
                "rules": [
                    ["rule": "凡已结之案，非有新凭据不得重审", "price": "擅递者以诬告论"],
                    ["rule": "封河之后，渡口不许夜行", "price": "违者船没入官"]
                ],
                "factions": [
                    ["name": "守旧例的一方", "trigramRaw": "坎", "stance": "案子照旧例沉下去，谁也不必担责。"],
                    ["name": "要翻案的一方", "trigramRaw": "离", "stance": "把旧账摊到明处，哪怕烧到自己。"]
                ]
            ]
        case .baguaStaging:
            body = [
                "scenes": [
                    ["foldIndex": 1, "episodeRange": "第1出", "title": "封卷", "hook": "账本拍上公案", "cliffhanger": "收卷的人叫出他父亲的名字"],
                    ["foldIndex": 2, "episodeRange": "第2出", "title": "哑巷", "hook": "哑婆的手势", "cliffhanger": "她把画吞了"],
                    ["foldIndex": 3, "episodeRange": "第3-4出", "title": "邸报", "hook": "当堂读报", "cliffhanger": "报上的字被改了一个"],
                    ["foldIndex": 4, "episodeRange": "第5出", "title": "米缸", "hook": "最后一页藏进米缸", "cliffhanger": "缸空人不见"],
                    ["foldIndex": 5, "episodeRange": "第6出", "title": "和事酒", "hook": "三个人喝一壶茶", "cliffhanger": "壶底半页纸"],
                    ["foldIndex": 6, "episodeRange": "第7-8出", "title": "封街", "hook": "封条下的账本", "cliffhanger": "印上是父亲的名字"],
                    ["foldIndex": 7, "episodeRange": "第9出", "title": "冰下", "hook": "脱鞋下水", "cliffhanger": "纸是空的"],
                    ["foldIndex": 8, "episodeRange": "第10出", "title": "退堂", "hook": "念完空纸", "cliffhanger": "门外新的一页"]
                ]
            ]
        default:
            body = ["questions": []]
        }
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

    /// Canned 故事页：出一步、盲猜、对照各有示例，预览模式不调用模型。
    private static func storyJourney(input: String, task: StoryAITask) -> StoryAICompletion {
        let body: Any
        switch task {
        case .journeyStep:
            body = [
                "title": "寿宴上的借据",
                "action": "阿梅端着寿面进堂屋，当着三十桌客人把借据压在舅舅的酒杯底下。舅舅没看借据，把那碗面推给了邻座的债主。",
                "hook": "舅舅是早就知道这张借据，还是根本不打算认？",
                "from": ""
            ]
        case .journeyWho:
            body = ["name": "阿梅", "identity": "县城裁缝铺的学徒，二十六岁", "task": "年底前把母亲当掉的那台缝纫机赎回来", "from": ""]
        case .journeyStake:
            body = ["want": "赎回那台缝纫机", "fear": "母亲知道当票是她自己签的", "block": "当铺掌柜是她舅舅", "price": "当着全家认下那张当票", "from": ""]
        case .journeyWorld:
            body = ["places": [["name": "当铺后堂", "detail": "柜台高过人头，递东西要踮脚。"]],
                    "props": [["name": "当票", "detail": "压在舅舅的算盘底下。"]],
                    "rules": [["rule": "死当不赎", "price": "过期一天，东西归铺子"]], "from": ""]
        case .journeyPerson:
            body = ["name": "舅舅", "identity": "当铺掌柜", "want": "把铺子传给自己儿子", "price": "得让外甥女死心", "pull": "说话前先拨一下算盘", "from": ""]
        case .journeyEnding:
            body = ["title": "算盘底下", "action": "阿梅把当票压回舅舅的算盘底下，空着手走出当铺。缝纫机还在柜台后面，没盖布。", "from": ""]
        case .journeyEpisodes:
            struct Asked: Decodable { let episodes: [Int] }
            let numbers = (try? JSONDecoder().decode(Asked.self, from: Data(input.utf8)))?.episodes ?? [1]
            body = ["episodes": numbers.map { number -> [String: Any] in
                ["episode": number, "title": "第\(number)回账", "situation": "阿梅端着寿面进堂屋。",
                 "conflict": "她把借据压在舅舅杯底，舅舅把面推给债主。", "close": "舅舅认不认这张纸？", "from": ""]
            }]
        case .journeyAsk:
            body = ["questions": ["你见过谁替别人扛过一件事？被扛的那个人当时在做什么？", "你记得哪样东西，是一家人谁都不肯先开口提的？"]]
        case .journeyBlindGuess:
            body = [
                "guesses": [
                    ["text": "舅舅当众翻脸，把阿梅赶出寿宴。", "basis": ""],
                    ["text": "债主趁机逼阿梅当场还钱。", "basis": ""],
                    ["text": "有个亲戚站出来替阿梅垫了这笔钱。", "basis": ""]
                ]
            ]
        case .journeyGuessCheck:
            body = [
                "verdicts": [
                    ["index": 1, "verdict": "没猜中", "overlap": ""],
                    ["index": 2, "verdict": "沾边", "overlap": ""],
                    ["index": 3, "verdict": "没猜中", "overlap": ""]
                ],
                "drift": "远了",
                "grounded": true,
                "ground": ""
            ]
        default:
            body = [String: Any]()
        }
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        return StoryAICompletion(content: String(decoding: data, as: UTF8.self), usage: .zero, task: task)
    }

}
#endif
