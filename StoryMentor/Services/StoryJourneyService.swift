import Foundation

/// 故事页要模型做的三样活：出戏、盲猜、对照。
/// 盲猜的请求只装「观众在这一处之前看到的」（`StoryJourneyRecord.seen`），这一处和之后的字不进请求。
@MainActor
enum StoryJourneyService {
    /// 一次试映：猜测与判词，外加这一步之后主角离他要的东西近了还是远了。
    nonisolated struct Screened: Sendable {
        var screening: StoryJourneyScreening
        var drift: StoryJourneyDrift?
    }

    // MARK: - 输入

    private static func encode(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    private static func call(_ task: StoryAITask, _ payload: [String: Any], store: LockedBundleStore,
                             client: any StoryAICompleting) async throws -> String {
        try await client.perform(task: task, input: try encode(payload), store: store, revising: nil).content
    }

    static func notesJSON(_ notes: [StoryJourneyNote]) -> [[String: Any]] {
        notes.compactMap { note -> [String: Any]? in
            let answer = note.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !answer.isEmpty else { return nil }
            var entry: [String: Any] = ["kind": note.kind.title, "answer": answer]
            let question = note.question.trimmingCharacters(in: .whitespacesAndNewlines)
            if !question.isEmpty { entry["question"] = question }
            if let source = note.source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
                entry["source"] = source
            }
            return entry
        }
    }

    private static func stepJSON(_ step: StoryJourneyStep, number: Int) -> [String: Any] {
        ["number": number, "title": step.title, "action": step.action, "hook": step.hook]
    }

    /// 出戏各回合共用的输入：前面各关定下的、作者说的话、观众猜过的走向。
    /// steps 只带 `before` 这么多步：重出中间某一步时，后面的不给它看。
    static func basePayload(_ target: StoryJourneyTarget, record: StoryJourneyRecord, frame: String,
                            stepsBefore: Int? = nil) -> [String: Any] {
        let before = Array(record.steps.prefix(stepsBefore ?? record.steps.count))
        var payload: [String: Any] = ["frame": frame, "form": record.form == .hero ? "英雄之旅" : "自由生长"]
        if target.stage.orderIndex > StoryJourneyStage.who.orderIndex, let who = record.who, !who.isEmpty {
            payload["who"] = ["name": who.name, "identity": who.identity, "task": who.task]
        }
        if target.stage.orderIndex > StoryJourneyStage.stake.orderIndex, let stake = record.stake, !stake.isEmpty {
            payload["stake"] = ["want": stake.want, "fear": stake.fear, "block": stake.block, "price": stake.price]
        }
        if target.stage.orderIndex > StoryJourneyStage.world.orderIndex, let world = record.world, !world.isEmpty {
            payload["world"] = [
                "places": world.places.map { ["name": $0.name, "detail": $0.detail] },
                "props": world.props.map { ["name": $0.name, "detail": $0.detail] },
                "rules": world.rules.map { ["rule": $0.rule, "price": $0.price] }
            ]
        }
        var people = record.people
        // 重出排在前面的人：排在他后面的还没亮相，不给它看（和盲猜那边 seen 的规矩一样）；立新的人时前面的都在
        if case .person(let id) = target, let mine = people.firstIndex(where: { $0.id == id }) {
            people = Array(people.prefix(mine))
        }
        if target.stage.orderIndex >= StoryJourneyStage.people.orderIndex, !people.isEmpty {
            payload["people"] = people.map {
                ["name": $0.name, "identity": $0.identity, "bond": $0.bond.title,
                 "want": $0.want, "price": $0.price, "pull": $0.pull]
            }
        }
        if target.stage.orderIndex >= StoryJourneyStage.steps.orderIndex {
            payload["settled"] = before.enumerated().map { stepJSON($1, number: $0 + 1) }
            if let previous = before.last {
                payload["previous"] = ["action": previous.action, "hook": previous.hook]
            }
        }
        let notes = notesJSON(record.notes(for: target))
        if !notes.isEmpty { payload["notes"] = notes }
        let earlier = notesJSON(record.earlierNotes(before: target))
        if !earlier.isEmpty { payload["earlierNotes"] = earlier }
        // 观众猜到的走向只是摆给作者看的；作者说了要避开，才交给模型
        let guessed = record.avoidedIfAsked(for: target)
        if !guessed.isEmpty { payload["guessed"] = guessed }
        return payload
    }

    /// 出一步的输入。id 在存档里已有，就是重出那一步：只带它前面的各步。
    static func stepPayload(id: UUID, record: StoryJourneyRecord, frame: String) -> [String: Any] {
        let target = StoryJourneyTarget.step(id)
        let index = record.steps.firstIndex { $0.id == id } ?? record.steps.count
        var payload = basePayload(target, record: record, frame: frame, stepsBefore: index)
        payload["mustLose"] = record.runsTooSmooth(before: index)
        // 一站一站走的戏：这一步是哪一站、这一站做什么，照作者这条路上写的（没改过就是 Vogler 的）；
        // 后面各站只给站名，叫它别提前写
        if let station = record.station(at: index) {
            let job = station.job.isEmpty ? "作者没有另写这一站要做什么：照站名的字面意思，和作者这一回合说的话落。" : station.job
            payload["station"] = ["number": index + 1, "title": station.title, "job": job,
                                  "isLast": record.isLastStation(index)] as [String: Any]
            payload["upcoming"] = record.stations.dropFirst(index + 1).map(\.title)
        }
        // 这一步上一次写出来局面没变：把那一版带上，叫它别再原地打转
        if record.steps.indices.contains(index), record.wasStalled(target) {
            payload["stalled"] = record.steps[index].action
        }
        return payload
    }

    /// 盲猜的输入：只有观众已经看到的，和要它猜的那一问。
    static func blindPayload(_ target: StoryJourneyTarget, record: StoryJourneyRecord, frame: String) -> [String: Any] {
        ["seen": record.seen(for: target, frame: frame), "question": record.question(for: target)]
    }

    // MARK: - 出戏

    /// 把作者这一回合说的话落成一步。作者的话存在 `record.notes[step:<id>]`，
    /// 观众猜过的走向存在 `record.guessed[step:<id>]`，都由这里带上。
    static func draftStep(id: UUID, record: StoryJourneyRecord, frame: String, hints: [String: Any] = [:],
                          store: LockedBundleStore, client: any StoryAICompleting) async throws -> StoryJourneyStep {
        let payload = stepPayload(id: id, record: record, frame: frame).merging(hints) { _, hint in hint }
        let content = try await call(.journeyStep, payload, store: store, client: client)
        return try parseStep(from: content, id: id, authorWords: record.authorWords(upTo: .step(id)))
    }

    /// 把作者这一回合说的话落成这一处，写回存档。人物要给位置（bond）；收场要作者先定了拿到没有、交出了什么。
    /// 落出来的那一样还没落定：作者看过牌再判。
    static func draft(_ target: StoryJourneyTarget, bond: StoryJourneyBond? = nil, record: StoryJourneyRecord,
                      frame: String, hints: [String: Any] = [:], store: LockedBundleStore,
                      client: any StoryAICompleting) async throws -> StoryJourneyRecord {
        func base() -> [String: Any] {
            basePayload(target, record: record, frame: frame).merging(hints) { _, hint in hint }
        }
        var next = record
        let words = record.authorWords(upTo: target)
        func from(_ object: [String: Any]) -> String? { verified(string(object["from"]), in: words) }
        switch target {
        case .who:
            let object = try jsonObject(from: try await call(.journeyWho, base(), store: store, client: client))
            let who = StoryJourneyWho(name: string(object["name"]), identity: string(object["identity"]),
                                      task: string(object["task"]), from: from(object))
            guard !who.name.isEmpty, !who.task.isEmpty else { throw incomplete }
            next.who = who
        case .stake:
            let object = try jsonObject(from: try await call(.journeyStake, base(), store: store, client: client))
            let stake = StoryJourneyStake(want: string(object["want"]), fear: string(object["fear"]),
                                          block: string(object["block"]), price: string(object["price"]), from: from(object))
            guard !stake.want.isEmpty, !stake.price.isEmpty else { throw incomplete }
            next.stake = stake
        case .world:
            let object = try jsonObject(from: try await call(.journeyWorld, base(), store: store, client: client))
            func items(_ key: String) -> [[String: Any]] { (object[key] as? [[String: Any]]) ?? [] }
            let world = StoryJourneyWorld(
                places: items("places").map { StoryJourneyPlace(name: string($0["name"]), detail: string($0["detail"])) }.filter { !$0.name.isEmpty },
                props: items("props").map { StoryJourneyProp(name: string($0["name"]), detail: string($0["detail"])) }.filter { !$0.name.isEmpty },
                rules: items("rules").map { StoryJourneyRule(rule: string($0["rule"]), price: string($0["price"])) }.filter { !$0.rule.isEmpty },
                from: from(object))
            guard !world.isEmpty else { throw incomplete }
            next.world = world
        case .person(let id):
            let existing = record.people.first { $0.id == id }
            guard let bond = bond ?? existing?.bond else { throw incomplete }
            var payload = base()
            payload["bond"] = bond.title
            payload["bondJob"] = bond.job
            let object = try jsonObject(from: try await call(.journeyPerson, payload, store: store, client: client))
            let person = StoryJourneyPerson(id: id, name: string(object["name"]), identity: string(object["identity"]), bond: bond,
                                            want: string(object["want"]), price: string(object["price"]),
                                            pull: string(object["pull"]), from: from(object))
            guard !person.name.isEmpty, !person.want.isEmpty else { throw incomplete }
            if let index = next.people.firstIndex(where: { $0.id == id }) { next.people[index] = person } else { next.people.append(person) }
        case .step(let id):
            let step = try await draftStep(id: id, record: record, frame: frame, hints: hints, store: store, client: client)
            if let index = next.steps.firstIndex(where: { $0.id == id }) { next.steps[index] = step } else { next.steps.append(step) }
        case .ending:
            var ending = record.ending ?? StoryJourneyEnding()
            guard let got = ending.got else { throw WorkbenchError.message("先定下他拿到了没有：收场只由你定。") }
            var payload = base()
            payload["got"] = got.title
            payload["paid"] = ending.paid
            let object = try jsonObject(from: try await call(.journeyEnding, payload, store: store, client: client))
            ending.title = string(object["title"])
            ending.action = string(object["action"])
            ending.from = from(object)
            guard ending.isDrafted else { throw incomplete }
            next.ending = ending
        case .episode:
            throw WorkbenchError.message("分集按批出，请用 draftEpisodes。")
        }
        return next
    }

    // MARK: - 另一版

    /// 这一步的另一版：和已经落出来的那一版走不同的路，给作者二选一。不写回存档。
    static func draftRival(of id: UUID, record: StoryJourneyRecord, frame: String,
                           store: LockedBundleStore, client: any StoryAICompleting) async throws -> StoryJourneyStep {
        guard let current = record.steps.first(where: { $0.id == id }) else {
            throw WorkbenchError.message("这一步还没有出戏。")
        }
        var hints: [String: Any] = ["rival": ["action": current.action, "hook": current.hook]]
        let worn = overused(before: .step(id), in: record)
        if !worn.isEmpty { hints["overused"] = worn }
        return try await draftStep(id: id, record: record, frame: frame, hints: hints, store: store, client: client)
    }

    /// 两版有多像：共有的字串占较短那一版的几成。只是个粗的数，给实测看的。
    static func likeness(_ first: String, _ second: String) -> Double {
        let a = StoryJourneyChecks.grams(in: first), b = StoryJourneyChecks.grams(in: second)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return Double(a.intersection(b).count) / Double(min(a.count, b.count))
    }

    // MARK: - 本地检查

    /// 这一处落出来的全部的字：查照搬、查用滥的词都用它。
    static func writtenText(_ target: StoryJourneyTarget, in record: StoryJourneyRecord) -> String {
        switch target {
        case .who: return [record.who?.identity, record.who?.task].compactMap { $0 }.joined(separator: "\n")
        case .stake:
            return [record.stake?.want, record.stake?.fear, record.stake?.block, record.stake?.price].compactMap { $0 }.joined(separator: "\n")
        case .world:
            guard let world = record.world else { return "" }
            return (world.places.map(\.detail) + world.props.map(\.detail) + world.rules.map { $0.rule + $0.price }).joined(separator: "\n")
        case .person(let id):
            guard let person = record.people.first(where: { $0.id == id }) else { return "" }
            return [person.identity, person.want, person.price, person.pull].joined(separator: "\n")
        case .step(let id):
            guard let step = record.steps.first(where: { $0.id == id }) else { return "" }
            return [step.title, step.action, step.hook].joined(separator: "\n")
        case .ending: return [record.ending?.title, record.ending?.action].compactMap { $0 }.joined(separator: "\n")
        case .episode(let number):
            guard let episode = record.episodes.first(where: { $0.episode == number }) else { return "" }
            return [episode.title, episode.situation, episode.conflict, episode.close].joined(separator: "\n")
        }
    }

    /// 前面各步里用滥了的词：人名不算。只有一步一步和收场查这一项。
    static func overused(before target: StoryJourneyTarget, in record: StoryJourneyRecord) -> [String] {
        let before: [StoryJourneyStep]
        switch target {
        case .step(let id): before = Array(record.steps.prefix(record.steps.firstIndex { $0.id == id } ?? record.steps.count))
        case .ending: before = record.steps
        default: return []
        }
        // 人名不算；作者落定的世界里的地方和东西，本来就是这部戏要反复回去的，也不算
        let names = [record.who?.name ?? ""] + record.people.map(\.name)
            + (record.world?.places.map(\.name) ?? []) + (record.world?.props.map(\.name) ?? [])
        return StoryJourneyChecks.overused(in: before.map { $0.action + $0.hook }, excluding: names)
    }

    /// 本地查出来的毛病，写成给下一次出戏的提示。没毛病就是空的。
    static func faults(_ target: StoryJourneyTarget, drafted: StoryJourneyRecord, overused: [String]) -> [String: Any] {
        let text = writtenText(target, in: drafted)
        var hints: [String: Any] = [:]
        if let copied = StoryJourneyChecks.copied(from: drafted.notes(for: target) + drafted.earlierNotes(before: target), in: text) {
            hints["copied"] = copied
        }
        // 用滥的词已经叫它别用了，还用上两个以上才算没听
        let reused = StoryJourneyChecks.reused(overused, in: text)
        if reused.count >= 2 { hints["reused"] = reused }
        // 英雄之旅最后一站不留悬念：钩子写成了一个问句，就叫它重写
        if case .step(let id) = target, let index = drafted.steps.firstIndex(where: { $0.id == id }),
           drafted.isLastStation(index),
           drafted.steps[index].hook.contains("？") || drafted.steps[index].hook.contains("?") {
            hints["closing"] = "上一次你把最后一站的 hook 写成了一个问句。全剧到这里收住：hook 改成观众离开时心里留下的一个画面或一句话，不许是问句，不许留悬念。"
        }
        return hints
    }

    /// 出戏，本地查一遍；照搬了作者的原话，或又用上了用滥的东西，带着缘故重出一次。只重出一次。
    static func draftChecked(_ target: StoryJourneyTarget, bond: StoryJourneyBond? = nil, record: StoryJourneyRecord,
                             frame: String, store: LockedBundleStore,
                             client: any StoryAICompleting) async throws -> StoryJourneyRecord {
        let worn = overused(before: target, in: record)
        var hints: [String: Any] = worn.isEmpty ? [:] : ["overused": worn]
        let first: StoryJourneyRecord
        do {
            first = try await draft(target, bond: bond, record: record, frame: frame, hints: hints, store: store, client: client)
        } catch let error as WorkbenchError {
            // 模型偶尔漏掉一栏：再出一次，还不成才报给作者
            guard case .message = error else { throw error }
            first = try await draft(target, bond: bond, record: record, frame: frame, hints: hints, store: store, client: client)
        }
        let found = faults(target, drafted: first, overused: worn)
        guard !found.isEmpty else { return first }
        hints.merge(found) { _, fault in fault }
        // 重出不成就用头一次的：有毛病的一步也比没有强，作者还可以自己换
        return (try? await draft(target, bond: bond, record: record, frame: frame, hints: hints, store: store, client: client)) ?? first
    }

    /// 出一批几集的梗概，写回存档。total 是全剧集数。作者的话记在这一批头一集名下。
    /// 分集一批的输入。后面还没演到的各步不给它看，作者在那些步上说过的话、回头看写下的也不给：看得到，它就提前把戏演掉。
    static func episodePayload(_ batch: StoryJourneyAllocation.Batch, total: Int, record: StoryJourneyRecord,
                               frame: String) -> [String: Any] {
        let units = record.units
        func unitJSON(_ index: Int) -> [String: Any] {
            ["number": index, "title": units[index - 1].title, "action": units[index - 1].action, "hook": units[index - 1].hook]
        }
        var payload = basePayload(.episode(batch.episodes.lowerBound), record: record, frame: frame)
        payload.removeValue(forKey: "settled")
        payload.removeValue(forKey: "previous")
        payload.removeValue(forKey: "earlierNotes")
        let earlier = notesJSON(record.earlierNotes(forEpisodes: batch))
        if !earlier.isEmpty { payload["earlierNotes"] = earlier }
        payload["played"] = (1..<batch.steps.lowerBound).filter { $0 <= units.count }.map(unitJSON)
        payload["isLastBatch"] = batch.episodes.upperBound >= total
        payload["lastEpisode"] = batch.episodes.upperBound
        payload["covering"] = batch.steps.filter { $0 <= units.count }.map(unitJSON)
        payload["episodes"] = Array(batch.episodes)
        payload["total"] = total
        payload["closing"] = batch.episodes.map { ["episode": $0, "close": $0 >= total ? "收场" : "留扣"] as [String: Any] }
        let before = record.episodes.filter { $0.episode < batch.episodes.lowerBound }.sorted { $0.episode < $1.episode }
        if let previous = before.last { payload["previous"] = ["episode": previous.episode, "close": previous.close] as [String: Any] }
        if !before.isEmpty {
            payload["earlier"] = before.map { ["episode": $0.episode, "title": $0.title, "close": $0.close] as [String: Any] }
        }
        return payload
    }

    static func draftEpisodes(_ batch: StoryJourneyAllocation.Batch, total: Int, record: StoryJourneyRecord, frame: String,
                              store: LockedBundleStore, client: any StoryAICompleting) async throws -> StoryJourneyRecord {
        let target = StoryJourneyTarget.episode(batch.episodes.lowerBound)
        let units = record.units
        let payload = episodePayload(batch, total: total, record: record, frame: frame)
        let object = try jsonObject(from: try await call(.journeyEpisodes, payload, store: store, client: client))
        let words = record.authorWords(upTo: target)
        var fresh: [StoryJourneyEpisode] = []
        for item in (object["episodes"] as? [[String: Any]]) ?? [] {
            let number = (item["episode"] as? Int) ?? Int(string(item["episode"])) ?? 0
            let episode = StoryJourneyEpisode(episode: number, title: string(item["title"]), situation: string(item["situation"]),
                                              conflict: string(item["conflict"]), close: string(item["close"]),
                                              from: verified(string(item["from"]), in: words))
            guard batch.episodes.contains(number), !(episode.conflict + episode.situation).isEmpty, !fresh.contains(where: { $0.episode == number }) else { continue }
            fresh.append(episode)
        }
        // 少一集都不算出成：不能让作者以为这一批齐了
        guard fresh.count == batch.episodes.count else {
            throw WorkbenchError.message("这一批该出 \(batch.episodes.count) 集，模型只出了 \(fresh.count) 集，可以再试一次。")
        }
        // 作者落定的那一步，原文由程序放进这一批最后一集：模型只写怎么走到那儿，事实它改不了。
        let covered = batch.steps.filter { $0 <= units.count }.map { units[$0 - 1] }
        if let last = fresh.firstIndex(where: { $0.episode == batch.episodes.upperBound }), !covered.isEmpty {
            fresh[last].conflict = covered.map(\.action).joined(separator: "\n")
            if let hook = covered.last?.hook, !hook.isEmpty { fresh[last].close = hook }
        }
        var next = record
        next.episodes.removeAll { batch.episodes.contains($0.episode) }
        next.episodes = (next.episodes + fresh).sorted { $0.episode < $1.episode }
        return next
    }

    private static var incomplete: WorkbenchError { .message("模型这次没有落出完整的内容，可以再试一次。") }

    // MARK: - 问作者

    /// 回合开头问作者两句：贴着眼下的局面，问他亲眼见过、亲身经过的事。
    /// bond 是这一回合要立的人站在哪一边。问不出来就抛错，界面退回本地题库。
    static func ask(_ target: StoryJourneyTarget, bond: StoryJourneyBond? = nil, record: StoryJourneyRecord,
                    frame: String, store: LockedBundleStore, client: any StoryAICompleting) async throws -> [String] {
        let stepsBefore: Int? = { if case .step(let id) = target { return record.steps.firstIndex { $0.id == id } } else { return nil } }()
        var payload = basePayload(target, record: record, frame: frame, stepsBefore: stepsBefore)
        payload.removeValue(forKey: "notes")
        payload.removeValue(forKey: "guessed")
        let hook = (payload["previous"] as? [String: String])?["hook"]
        payload.removeValue(forKey: "previous")
        if let hook { payload["hook"] = hook }
        var next = target.stage.title(in: record.form) + "：" + target.stage.goal(in: record.form)
        if case .step(let id) = target, let station = record.station(for: id) {
            let number = (record.steps.firstIndex { $0.id == id } ?? record.steps.count) + 1
            next = "第 \(number) 站「\(station.title)」：\(station.plain)"
        }
        if let bond { next += "这一回合立的是「" + bond.title + "」。" }
        payload["next"] = next
        payload["asked"] = record.askedQuestions
        let object = try jsonObject(from: try await call(.journeyAsk, payload, store: store, client: client))
        let questions = ((object["questions"] as? [Any]) ?? []).compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !record.askedQuestions.contains($0) }
        guard !questions.isEmpty else { throw WorkbenchError.message("这次没有问出可用的问题。") }
        return Array(questions.prefix(2))
    }

    // MARK: - 试映

    /// 盲猜，再对照。这一处要先有实际写下的内容。
    static func screen(_ target: StoryJourneyTarget, record: StoryJourneyRecord, frame: String,
                       store: LockedBundleStore, client: any StoryAICompleting) async throws -> Screened {
        guard let actual = record.actual(for: target) else {
            throw WorkbenchError.message("这一处还没有内容，没有可猜的。")
        }
        let seenText = record.seenText(for: target, frame: frame)
        let blind = try await call(.journeyBlindGuess, blindPayload(target, record: record, frame: frame),
                                   store: store, client: client)
        let guesses = try parseGuesses(from: blind, seenText: seenText)
        return try await check(target, guesses: guesses, actual: actual, record: record, frame: frame,
                               store: store, client: client)
    }

    /// 只做对照：同一批猜测对着同一段内容再判一遍，也用它。
    static func check(_ target: StoryJourneyTarget, guesses: [Draft], actual: [String: String],
                      record: StoryJourneyRecord, frame: String,
                      store: LockedBundleStore, client: any StoryAICompleting) async throws -> Screened {
        let payload: [String: Any] = [
            "seen": record.seen(for: target, frame: frame),
            "question": record.question(for: target),
            "guesses": guesses.enumerated().map { ["index": $0 + 1, "text": $1.text] as [String: Any] },
            "actual": actual,
            "want": record.stake?.want ?? ""
        ]
        let content = try await call(.journeyGuessCheck, payload, store: store, client: client)
        return try parseCheck(from: content, guesses: guesses,
                              actualText: record.actualText(for: target),
                              seenText: record.seenText(for: target, frame: frame),
                              checksGround: StoryJourneyRecord.checksGround(target),
                              tested: record.fingerprint(for: target))
    }

    // MARK: - 解析

    /// 还没对照过的一个猜测。
    nonisolated struct Draft: Equatable, Sendable {
        var text: String
        var basis: String?
    }

    private static func jsonObject(from content: String) throws -> [String: Any] {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.firstIndex(of: "{"), let last = trimmed.lastIndex(of: "}"),
              let data = String(trimmed[first...last]).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WorkbenchError.message("模型这次没有返回可用的内容，可以再试一次。")
        }
        return object
    }

    private static func string(_ value: Any?) -> String {
        ((value as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 引号里的字在原文里找得到才留。标点差一点、中间用省略号跳过的也认；改写过的不认。
    static func verified(_ quote: String, in text: String) -> String? {
        let trimmed = quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.filter({ $0.isLetter || $0.isNumber }).count >= 2 else { return nil }
        if !BoardGlanceService.exactSpans(of: trimmed, in: text, limit: 1).isEmpty { return trimmed }
        return BoardGlanceService.looseSpan(of: trimmed, in: text) == nil ? nil : trimmed
    }

    static func parseStep(from content: String, id: UUID, authorWords: String) throws -> StoryJourneyStep {
        let object = try jsonObject(from: content)
        let action = string(object["action"]), hook = string(object["hook"])
        guard !action.isEmpty, !hook.isEmpty else {
            throw WorkbenchError.message("模型这次没有落出完整的一步，可以再试一次。")
        }
        return StoryJourneyStep(id: id, title: string(object["title"]), action: action, hook: hook,
                                from: verified(string(object["from"]), in: authorWords))
    }

    static func parseGuesses(from content: String, seenText: String) throws -> [Draft] {
        let object = try jsonObject(from: content)
        let guesses = ((object["guesses"] as? [[String: Any]]) ?? []).compactMap { item -> Draft? in
            let text = string(item["text"])
            guard !text.isEmpty else { return nil }
            return Draft(text: text, basis: verified(string(item["basis"]), in: seenText))
        }
        guard !guesses.isEmpty else {
            throw WorkbenchError.message("盲猜观众这次没有猜出东西，可以再试映一次。")
        }
        return Array(guesses.prefix(5))
    }

    /// 每个猜测都要有判词，缺一个就算这次对照没成：不能把没判的当成没猜中。
    static func parseCheck(from content: String, guesses: [Draft], actualText: String, seenText: String,
                           checksGround: Bool, tested: String) throws -> Screened {
        let object = try jsonObject(from: content)
        var verdicts: [Int: (StoryJourneyGuess.Verdict, String)] = [:]
        for item in (object["verdicts"] as? [[String: Any]]) ?? [] {
            let index = (item["index"] as? Int) ?? Int(string(item["index"])) ?? 0
            guard let verdict = StoryJourneyGuess.Verdict(label: string(item["verdict"])) else { continue }
            verdicts[index] = (verdict, string(item["overlap"]))
        }
        var judged: [StoryJourneyGuess] = []
        for (offset, guess) in guesses.enumerated() {
            guard let (verdict, overlap) = verdicts[offset + 1] else {
                throw WorkbenchError.message("这次对照没有判全，可以再试映一次。")
            }
            judged.append(StoryJourneyGuess(
                text: guess.text, basis: guess.basis, verdict: verdict,
                overlap: verdict == .miss ? nil : verified(overlap, in: actualText)
            ))
        }
        var screening = StoryJourneyScreening(guesses: judged, tested: tested)
        if checksGround, let shift = object["shift"] as? [String: Any] {
            let changed = (shift["changed"] as? Bool) ?? (string(shift["changed"]) == "true")
            if !changed {
                screening.shifted = false
            } else if verified(string(shift["quote"]), in: actualText) != nil {
                // 说变了，要指得出实际写下的哪一句
                screening.shifted = true
                screening.shift = string(shift["what"])
            }
        }
        if checksGround {
            let claimed = (object["grounded"] as? Bool) ?? (string(object["grounded"]) == "true")
            let hasGroundField = object["grounded"] != nil
            let ground = verified(string(object["ground"]), in: seenText)
            if !hasGroundField {
                screening.grounded = nil
            } else if !claimed {
                screening.grounded = false
            } else if ground != nil || !seenHasStory(seenText) {
                // 开场没有前文，无从引用；其余的要有一句核对得上的来路才算数
                screening.grounded = true
                screening.ground = ground
            } else {
                // 说有来路却引不出原话：不当作有，也不当作没有
                screening.grounded = nil
            }
        }
        return Screened(screening: screening, drift: StoryJourneyDrift(label: string(object["drift"])))
    }

    /// 观众看到的里面有没有已经演过的戏：开场那一步之前没有。
    private static func seenHasStory(_ seenText: String) -> Bool {
        seenText.contains("发生的事：") || seenText.contains("交锋：")
    }
}

/// 故事随项目落盘：关掉页面、重开应用，走过的各回合都还在。
nonisolated enum StoryJourneyStore {
    static let path = "planning/story-journey.json"

    static func read(projectID: UUID) -> StoryJourneyRecord? {
        guard let store = try? LockedBundleStore.project(projectID) else { return nil }
        return try? read(store: store)
    }

    static func read(store: LockedBundleStore) throws -> StoryJourneyRecord? {
        let url = try store.url(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(StoryJourneyRecord.self, from: Data(contentsOf: url))
    }

    static func write(_ record: StoryJourneyRecord, projectID: UUID) {
        guard let store = try? LockedBundleStore.project(projectID) else { return }
        write(record, store: store)
    }

    static func write(_ record: StoryJourneyRecord, store: LockedBundleStore) {
        var stamped = record
        stamped.updatedAt = Date()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(stamped) else { return }
        try? store.write(String(decoding: data, as: UTF8.self), to: path)
    }
}
