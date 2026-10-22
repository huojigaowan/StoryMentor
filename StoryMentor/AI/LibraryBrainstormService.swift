import Foundation

/// Exploration has its own output contract and never returns a prose proposal.
nonisolated enum LibraryBrainstormService {
    static let maximumInputUTF16 = 48_000

    static func prepare(topic: LibraryBrainstormTopic, seed: String,
                        context: LibraryAIRequest? = nil, keptIdeas: [LibraryBrainstormIdea] = [],
                        rejectedDirections: [String] = [],
                        focusIdea: LibraryBrainstormIdea? = nil) throws -> LibraryBrainstormRequest {
        let seed = seed.trimmingCharacters(in: .whitespacesAndNewlines)
        let request = LibraryBrainstormRequest(topic: topic, seed: seed.isEmpty ? topic.defaultSeed : seed,
            context: context, keptIdeas: keptIdeas, rejectedDirections: rejectedDirections, focusIdea: focusIdea)
        _ = try encodedInput(request: request)
        return request
    }

    @MainActor
    static func respond(request: LibraryBrainstormRequest, store: LockedBundleStore,
                        client: any StoryAICompleting, requestID: UUID) async throws -> LibraryBrainstormReply {
        try Task.checkCancellation()
        let input = try encodedInput(request: request)
        let completion = try await client.perform(task: .libraryBrainstorm, input: input, store: store,
            revising: nil, context: nil, requestID: requestID)
        try Task.checkCancellation()
        return try decode(content: completion.content, request: request)
    }

    static func encodedInput(request: LibraryBrainstormRequest) throws -> String {
        guard request.schemaVersion == 1, request.seed.utf16.count <= 6_000,
              request.keptIdeas.count <= 20, request.rejectedDirections.count <= 30,
              request.rejectedDirections.allSatisfy({ $0.utf16.count <= 1_800 }),
              request.context?.schemaVersion == nil || request.context?.schemaVersion == 1 else {
            throw WorkbenchError.message("这次构思想法或保留方向过多，请缩小本轮参考范围后再试。")
        }
        for idea in request.keptIdeas + (request.focusIdea.map { [$0] } ?? []) { try validate(idea) }
        let input = Input(topic: request.topic.rawValue, seed: request.seed,
            context: request.context.map(Context.init), keptIdeas: request.keptIdeas.map(IdeaInput.init),
            rejectedDirections: request.rejectedDirections, focusIdea: request.focusIdea.map(IdeaInput.init))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let text = String(decoding: try encoder.encode(input), as: UTF8.self)
        guard text.utf16.count <= maximumInputUTF16 else {
            throw WorkbenchError.message("本轮构思参考超过篇幅预算。请减少保留的方向或局部原文，不会悄悄省略后发送。")
        }
        return text
    }

    static func decode(content: String, request: LibraryBrainstormRequest) throws -> LibraryBrainstormReply {
        let excluded = request.rejectedDirections + request.keptIdeas.map(\.direction)
            + (request.focusIdea.map { [$0.direction] } ?? [])
        return LibraryBrainstormReply(request: request, ideas: try ideas(from: content, excluding: excluded))
    }

    /// The ideas in a model reply: three to five complete options, each its
    /// own direction, none repeating one already kept, excluded or followed.
    static func ideas(from content: String, excluding directions: [String]) throws -> [LibraryBrainstormIdea] {
        let normalized = try GeminiWebBridge.normalizedJSON(content)
        let response: Response
        do { response = try JSONDecoder().decode(Response.self, from: Data(normalized.utf8)) }
        catch { throw WorkbenchError.message("模型没有返回完整的构思选项；已有保留和排除记录没有改变，请再试一次。") }
        guard (3...5).contains(response.ideas.count) else {
            throw WorkbenchError.message("本轮需要三到五个可比较的方向；模型返回数量不符，已有想法保留。")
        }
        let ideas = response.ideas.map { item in
            LibraryBrainstormIdea(title: item.title, direction: item.direction, conflict: item.conflict,
                consequence: item.consequence, tradeoff: item.tradeoff, openQuestion: item.openQuestion)
        }
        for idea in ideas { try validate(idea) }
        guard Set(ideas.map { comparisonKey($0.direction) }).count == ideas.count else {
            throw WorkbenchError.message("模型重复给出了同一个方向，没有形成可比较的选项；请再试一次。")
        }
        let excluded = directions.map(comparisonKey)
        guard ideas.allSatisfy({ idea in
            let direction = comparisonKey(idea.direction)
            return !excluded.contains(direction)
        }) else {
            throw WorkbenchError.message("模型原样重复了已保留、排除或正在发散的方向，这批结果没有覆盖原有想法，请再试一次。")
        }
        return ideas
    }

    static func validate(_ idea: LibraryBrainstormIdea) throws {
        let fields = [idea.title, idea.direction, idea.conflict, idea.consequence, idea.tradeoff, idea.openQuestion]
        guard fields.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              idea.title.utf16.count <= 120, idea.direction.utf16.count <= 1_800,
              fields.dropFirst(2).allSatisfy({ $0.utf16.count <= 1_200 }) else {
            throw WorkbenchError.message("一个构思选项缺少方向、冲突、后果或取舍，或内容过长；没有把它当作完整方案保存。")
        }
    }

    private static func comparisonKey(_ value: String) -> String {
        value.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
    }

    private struct Input: Encodable {
        let topic: String
        let seed: String
        let context: Context?
        let keptIdeas: [IdeaInput]
        let rejectedDirections: [String]
        let focusIdea: IdeaInput?
    }

    private struct Context: Encodable {
        let documentTitle: String
        let before: String
        let selectedText: String
        let after: String
        let coverage: String
        init(_ request: LibraryAIRequest) {
            documentTitle = request.title; before = request.before
            selectedText = request.maskedSelection; after = request.after
            coverage = request.contextSummary
        }
    }

    private struct IdeaInput: Codable {
        let title: String
        let direction: String
        let conflict: String
        let consequence: String
        let tradeoff: String
        let openQuestion: String
        init(_ idea: LibraryBrainstormIdea) {
            title = idea.title; direction = idea.direction; conflict = idea.conflict
            consequence = idea.consequence; tradeoff = idea.tradeoff; openQuestion = idea.openQuestion
        }
    }

    private struct Response: Decodable {
        let ideas: [IdeaInput]
        private enum CodingKeys: CodingKey { case ideas, proposal }
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            guard !values.contains(.proposal) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                    debugDescription: "Brainstorming cannot return a manuscript proposal."))
            }
            ideas = try values.decode([IdeaInput].self, forKey: .ideas)
        }
    }
}

#if DEBUG
@MainActor
struct LibraryBrainstormPreviewClient: StoryAICompleting {
    func perform(task: StoryAITask, input: String, store: LockedBundleStore,
                 revising: LockKind?) async throws -> StoryAICompletion {
        guard task == .libraryBrainstorm, AppRuntime.usesIsolatedData else {
            throw WorkbenchError.message("构思示例仅用于隔离预览。")
        }
        try await Task.sleep(for: .milliseconds(500))
        return StoryAICompletion(content: try Self.previewContent(input: input), usage: .zero,
                                 task: task, usageReported: false)
    }

    static func previewContent(input: String) throws -> String {
        let prefix = "预览示例："
        let startingIdeas = [
            ["title": prefix + "交换位置", "direction": "让主人公主动把自己的位置交给对手，观察对方如何承担同一种压力。", "conflict": "对手需要主角才知道的信息，却不愿承认依赖。", "consequence": "两人的合作改变了原来的权力关系。", "tradeoff": "主角暂时失去控制，需要承受对手可能失败的后果。", "openQuestion": "主角究竟想证明对方不行，还是希望事情做成？"],
            ["title": prefix + "代价提前", "direction": "把原本会在结尾出现的代价提前兑现，让人物带着损失继续做选择。", "conflict": "人物不能再把希望寄托在最后的侥幸上。", "consequence": "后续行动变成承担后果，而非躲开后果。", "tradeoff": "悬念从能否逃脱转向愿意付出多少。", "openQuestion": "这个损失是否已在前文得到足够铺垫？"],
            ["title": prefix + "误解也有用", "direction": "让一个未被澄清的误解暂时帮助人物达成目标，但修正它会失去刚获得的信任。", "conflict": "解释真相与维持关系无法同时完成。", "consequence": "人物必须选择何时承担说出真相的责任。", "tradeoff": "若缺少人物自身动机，误解容易显得刻意拖延。", "openQuestion": "谁最有资格先知道真相？"],
            ["title": prefix + "有限合作", "direction": "让双方只同意完成一件很小的共同任务，完成后仍各有各的目的。", "conflict": "每一步合作都可能暴露弱点。", "consequence": "一个小行动验证彼此能否暂时信任。", "tradeoff": "需要让共同任务与主线有具体因果联系。", "openQuestion": "哪一步让双方第一次愿意冒险？"],
            ["title": prefix + "换一个代价", "direction": "让人物得到想要的结果，却不得不用另一件同样珍惜的东西交换。", "conflict": "胜利没有免除人物承担责任。", "consequence": "人物开始重新判断自己的目标。", "tradeoff": "不能把交换写成突然出现的惩罚。", "openQuestion": "这份代价为何只有这个人物会在乎？"],
            ["title": prefix + "证据改变问题", "direction": "让人物发现的证据不直接给答案，而是证明他一直问错了问题。", "conflict": "继续原来的调查会保护错误的人。", "consequence": "人物必须主动承认自己此前的判断。", "tradeoff": "需要保留足够线索，让改变方向有迹可循。", "openQuestion": "原来的错误判断满足了人物什么愿望？"]
        ]
        struct Input: Decodable {
            struct Idea: Decodable { let title: String; let direction: String }
            let keptIdeas: [Idea]
            let rejectedDirections: [String]
            let focusIdea: Idea?
        }
        // These change the action and cost of a chosen idea. Repeating the
        // starting suggestions with a focus prefix would not be a new branch.
        let focusedIdeas = [
            ["title": prefix + "交出信息，留下签字权", "direction": "让主人公交出行动必需的信息，但保留最后签字权；对手必须先提出可审查的方案，才能真正行动。", "conflict": "对手得到知识却仍受制于主角，怀疑合作只是另一种控制。", "consequence": "双方必须把隐含的权限谈清楚，第一次共同决定谁承担风险。", "tradeoff": "主角保住底线，却延缓了决策并暴露自己不肯放手。", "openQuestion": "主角会在哪一种具体情况下真的拒绝签字？"],
            ["title": prefix + "公开限期合作", "direction": "让双方公开约定合作只持续三天，到期由受影响的人决定是否继续，而非由其中一方单独反悔。", "conflict": "两人都想赢得第三方支持，公开承诺却限制了暗中交易。", "consequence": "私下的争执变成可以被旁人见证和追问的行动。", "tradeoff": "公开规则能约束欺骗，也会让善意的临时变通变得困难。", "openQuestion": "谁会利用这个期限迫使双方提前表态？"],
            ["title": prefix + "替失败承担责任", "direction": "让主人公答应承担对手第一次尝试失败的责任，条件是对手事先公开最可能出错的一步。", "conflict": "对手害怕承认弱点，主角又必须判断对方是否隐瞒风险。", "consequence": "试探不再只靠承诺，第一次失败会检验双方是否守约。", "tradeoff": "主角可能为并非自己造成的损失负责，关系也可能因此失衡。", "openQuestion": "失败真正发生时，谁会先站出来说明经过？"],
            ["title": prefix + "把决定交给受影响的人", "direction": "让双方把最有争议的决定交给一个会直接承担后果的人，并各自接受一项不利条件。", "conflict": "两人都不能再把自己的判断等同于所有人的利益。", "consequence": "原本被忽略的人获得决定权，双方的争执必须回应具体后果。", "tradeoff": "主角失去掌控节奏的便利，也可能听到自己不愿接受的答案。", "openQuestion": "这个决定者会要求双方先证明什么？"],
            ["title": prefix + "分开完成，相互验证", "direction": "让双方各自完成计划的一半，只在检查点交换结果；任何一方越过约定边界，整个计划就必须重新协商。", "conflict": "缺少即时解释会放大猜疑，主角需要判断异常究竟是失误还是背叛。", "consequence": "一次无法按时交付的结果迫使双方重新谈论信任。", "tradeoff": "保留自主权能减少正面冲突，也使双方更难及时救场。", "openQuestion": "谁会为了救对方而先违反边界？"],
            ["title": prefix + "先偿还一笔小债", "direction": "让主角先完成一项此前答应却没做到的小事，再提出新的合作要求，让对手用行动而非说辞判断诚意。", "conflict": "旧债与当前目标争夺有限时间，主角必须决定哪一个承诺优先。", "consequence": "对手的态度出现可追溯的变化，关系转折有了具体依据。", "tradeoff": "推进主线会暂时变慢，偿还也不能自动消除更深的分歧。", "openQuestion": "这件小事为什么比主角的大承诺更可信？"],
            ["title": prefix + "允许有条件退出", "direction": "让合作附带一个双方都能使用的退出条件，但退出者必须亲自完成对受影响者的交接。", "conflict": "逃离压力与承担交接责任同时出现，轻易反悔不再没有后果。", "consequence": "一方提出退出时，另一方第一次看清他真正无法接受的底线。", "tradeoff": "关系更诚实，却不能保证计划按原定时间完成。", "openQuestion": "什么事情会让原本想退出的人选择留下？"],
            ["title": prefix + "让旁观者保管约定", "direction": "让一位双方都不完全信任的旁观者记录合作约定，并在争议发生时逐条核对行动。", "conflict": "主角无法独自解释自己的动机，旁观者也带着自己的利益。", "consequence": "争执从互相猜心转向具体承诺，但记录本身成为新的压力。", "tradeoff": "可核对的规则减少推诿，也把私密弱点暴露给第三人。", "openQuestion": "哪一条约定会在实际执行时显出漏洞？"],
            ["title": prefix + "把胜利拆成两个阶段", "direction": "让双方先完成一项能单独验证的小目标，再决定是否共同承担下一阶段的风险。", "conflict": "一方想立刻扩大战果，另一方只愿意兑现最初的有限承诺。", "consequence": "短暂成功没有结束分歧，而是给下一次选择提供了真实证据。", "tradeoff": "减少一次押上全部的风险，却可能错过稍纵即逝的机会。", "openQuestion": "哪一条新证据足以让谨慎的一方继续？"]
        ]
        let request = try JSONDecoder().decode(Input.self, from: Data(input.utf8))
        func key(_ value: String) -> String {
            value.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
        }
        let excluded = (request.rejectedDirections + request.keptIdeas.map(\.direction)
            + (request.focusIdea.map { [$0.direction] } ?? [])).map(key).filter { !$0.isEmpty }
        func isBlocked(_ direction: String) -> Bool {
            let candidate = key(direction)
            return excluded.contains { $0.contains(candidate) || candidate.contains($0) }
        }
        let ideas = request.focusIdea == nil ? startingIdeas : focusedIdeas
        let chosen = ideas.compactMap { idea -> [String: String]? in
            guard let direction = idea["direction"], !isBlocked(direction) else { return nil }
            var branch = idea
            if let focus = request.focusIdea {
                let focusTitle = String(focus.title.prefix(30))
                branch["title"] = focusTitle + " · " + (idea["title"] ?? "分支")
                branch["direction"] = "围绕「\(focusTitle)」：" + direction
            }
            guard let finalDirection = branch["direction"], !isBlocked(finalDirection) else { return nil }
            return branch
        }
        guard chosen.count >= 3 else {
            throw WorkbenchError.message("这组离线预览示例已筛完；保留与排除仍在，没有把排除方向重新包装回来。")
        }
        let data = try JSONSerialization.data(withJSONObject: ["ideas": Array(chosen.prefix(3))])
        return String(decoding: data, as: UTF8.self)
    }
}
#endif
