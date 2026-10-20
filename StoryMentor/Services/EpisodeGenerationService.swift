import Foundation
import SwiftData

struct EpisodeCandidate: Codable {
    let id: UUID
    let episodeID: UUID
    let ordinal: Int
    let baselineHash: String
    let lockHash: String
    let text: String
    let createdAt: Date
    func withText(_ text: String) -> EpisodeCandidate {
        EpisodeCandidate(id: id, episodeID: episodeID, ordinal: ordinal, baselineHash: baselineHash, lockHash: lockHash, text: text, createdAt: createdAt)
    }
}

@MainActor
enum EpisodeGenerationService {
    /// Candidate adoption must observe planning changes as well as lock-file changes.
    /// A board edit therefore makes an in-flight or saved candidate stale.
    private static func contextHash(store: LockedBundleStore) throws -> String {
        let injection = try store.injection()
        let board = try PromptAssembler.beatBoardContext(store: store)
        return LockedBundleStore.hash(injection.text + "\n" + board.fingerprint)
    }

    static func input(project: StoryProject, request: String, task: StoryAITask, selection: EpisodeTextSelection? = nil, store explicitStore: LockedBundleStore? = nil) throws -> String {
        let store = try explicitStore ?? LockedBundleStore.project(project.id)
        if task == .planSeries {
            let spec = try SeriesPlanPolicy.spec(store)
            let ending = spec.ending.trimmingCharacters(in: .whitespacesAndNewlines)
            let endingLine = ending.isEmpty
                ? "结局尚未指定。不要替作者决定具体结局。"
                : "结局：\(ending)。"
            return "全剧共\(spec.episodeCount)集，每集约90秒。\(endingLine)\n作者要求及提纲资料：\n" + request
        }
        if task == .planOutline { return "规划前五集，每集90秒。作者要求及已知提纲资料：\n" + request }
        guard let episode = project.currentEpisode else { throw WorkbenchError.message("请先选择一集。") }
        let count = try SeriesPlanPolicy.spec(store).episodeCount
        guard (1...count).contains(episode.ordinal) else { throw WorkbenchError.message("当前集号超出全剧规格。") }
        let section = try SeriesPlanPolicy.episodeSection(try store.read(LockKind.outline.path), ordinal: episode.ordinal)
        let note = request.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = note.isEmpty
            ? (task == .reviseSelection ? "无补充。按本集大纲，只替换选中范围。" : "无补充。严格按本集大纲写这一集正文。")
            : note
        if task == .reviseSelection {
            guard let selection, selection.episodeID == episode.id else { throw WorkbenchError.message("请在正文中选择要修改的部分。") }
            _ = try selection.replacing(in: project.screenplayText, with: selection.text)
            let board = SeriesStoryPlanStore.generationBrief(projectID: project.id, episode: episode.ordinal)
            return """
            仅替换第\(episode.ordinal)集的选中片段。
            \(board.isEmpty ? "" : board + "\n")
            本集大纲切片（推进顺序参考时间线；与已锁人物事实、因果或规则冲突时先指出并等待作者决定）：
            \(section)
            作者补充：\(author)
            本集完整上下文：
            \(project.screenplayText)
            全剧现有正文（锁定设定优先）：
            \(ConsistencyReviewService.context(project, omittingEpisode: episode.id, whenBodyEquals: project.screenplayText))
            选中片段（只输出这部分的替换内容）：
            <selection>
            \(selection.text)
            </selection>
            """
        }
        let board = SeriesStoryPlanStore.generationBrief(projectID: project.id, episode: episode.ordinal)
        return """
        任务：\(task.title)，仅限第\(episode.ordinal)集。第一行必须为第\(episode.ordinal)集。
        \(board.isEmpty ? "" : board + "\n")
        本集大纲切片（推进顺序参考时间线；与已锁人物事实、因果或规则冲突时先指出并等待作者决定）：
        \(section)
        作者补充：\(author)

        本集原稿：
        \(project.screenplayText)

        全剧现有正文（仅作连续性资料，锁定设定优先）：
        \(ConsistencyReviewService.context(project, omittingEpisode: episode.id, whenBodyEquals: project.screenplayText))
        """
    }

    static func validateOutput(_ text: String, ordinal: Int) throws {
        let pattern = "^第\\s*\(ordinal)\\s*集(?:[\\s：:]|$)"
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).range(of: pattern, options: .regularExpression) != nil,
              EpisodeMarkerSplitter.split(text) == nil else {
            throw WorkbenchError.message("模型输出不是指定单集，已保留原稿；请重试并要求只输出目标集。")
        }
    }
    static func generate(project: StoryProject, request: String, task: StoryAITask,
                         store: LockedBundleStore, client: any StoryAICompleting, selection: EpisodeTextSelection? = nil) async throws -> EpisodeCandidate {
        guard task.writesEpisode, let episode = project.currentEpisode else { throw WorkbenchError.message("写集任务无效。") }
        ScreenplayEditorSync.flush(projectID: project.id)
        let baseline = LockedBundleStore.hash(project.screenplayText)
        let lockHash = try contextHash(store: store)
        let input = try input(project: project, request: request, task: task, selection: selection, store: store)
        let response = try await client.perform(task: task, input: input, store: store, revising: nil).content
        try Task.checkCancellation()
        let result: String
        if task == .reviseSelection, let selection { result = try selection.replacing(in: project.screenplayText, with: response) }
        else { result = response }
        try validateOutput(result, ordinal: episode.ordinal)
        let candidate = EpisodeCandidate(id: UUID(), episodeID: episode.id, ordinal: episode.ordinal,
            baselineHash: baseline, lockHash: lockHash, text: result, createdAt: .now)
        try save(candidate, store: store)
        return candidate
    }

    /// Revise the existing candidate. The previous candidate file stays on disk.
    static func tune(project: StoryProject, request: String, candidate: EpisodeCandidate, review: ConsistencyReview?, store: LockedBundleStore, client: any StoryAICompleting) async throws -> EpisodeCandidate {
        guard let episode = project.currentEpisode else { throw WorkbenchError.message("请先选择一集。") }
        ScreenplayEditorSync.flush(projectID: project.id)
        let baseline = LockedBundleStore.hash(project.screenplayText)
        let lockHash = try contextHash(store: store)
        let input = try tuneInput(project: project, request: request, candidate: candidate, review: review, store: store)
        let response = try await client.perform(task: .reviseEpisode, input: input, store: store, revising: nil).content
        try Task.checkCancellation()
        try validateOutput(response, ordinal: episode.ordinal)
        let tuned = EpisodeCandidate(id: UUID(), episodeID: episode.id, ordinal: episode.ordinal,
            baselineHash: baseline, lockHash: lockHash, text: response, createdAt: .now)
        try save(tuned, store: store)
        return tuned
    }

    static func tuneInput(project: StoryProject, request: String, candidate: EpisodeCandidate, review: ConsistencyReview?, store: LockedBundleStore) throws -> String {
        guard let episode = project.currentEpisode, episode.id == candidate.episodeID, episode.ordinal == candidate.ordinal else {
            throw WorkbenchError.message("微调目标不是当前集。")
        }
        return try tuneInput(episode: episode, adoptedText: project.screenplayText, project: project, request: request, candidate: candidate, review: review, store: store)
    }

    /// Revises one saved episode without switching the author's current episode or adopting the result.
    static func tuneEpisode(
        episode: StoryEpisode,
        adoptedText: String,
        project: StoryProject,
        request: String = "",
        candidate: EpisodeCandidate,
        review: ConsistencyReview?,
        store: LockedBundleStore,
        client: any StoryAICompleting
    ) async throws -> EpisodeCandidate {
        let baseline = LockedBundleStore.hash(adoptedText)
        let lockHash = try contextHash(store: store)
        let input = try tuneInput(episode: episode, adoptedText: adoptedText, project: project, request: request, candidate: candidate, review: review, store: store)
        let response = try await client.perform(task: .reviseEpisode, input: input, store: store, revising: nil).content
        try Task.checkCancellation()
        try validateOutput(response, ordinal: episode.ordinal)
        let tuned = EpisodeCandidate(id: UUID(), episodeID: episode.id, ordinal: episode.ordinal,
            baselineHash: baseline, lockHash: lockHash, text: response, createdAt: .now)
        try save(tuned, store: store)
        return tuned
    }

    static func tuneInput(
        episode: StoryEpisode,
        adoptedText: String,
        project: StoryProject,
        request: String,
        candidate: EpisodeCandidate,
        review: ConsistencyReview?,
        store: LockedBundleStore
    ) throws -> String {
        guard episode.id == candidate.episodeID, episode.ordinal == candidate.ordinal else {
            throw WorkbenchError.message("微调目标不是这一集。")
        }
        let outline = try store.read(LockKind.outline.path)
        let section = try SeriesPlanPolicy.episodeSection(outline, ordinal: episode.ordinal)
        let note = request.trimmingCharacters(in: .whitespacesAndNewlines)
        let author = note.isEmpty ? "无补充。只执行下面的修改。" : note
        let brief: String
        if let review, !review.passed {
            brief = repairBrief(review: review, candidate: candidate.text)
        } else if !note.isEmpty {
            brief = "作者要求微调：\n" + note
        } else {
            throw WorkbenchError.message("没有审核意见或补充要求，不必微调。")
        }
        return """
        任务：修订本集，仅限第\(episode.ordinal)集。第一行必须为第\(episode.ordinal)集。只输出这一集的 Fountain 正文，不要解释。
        候选里被点名的原句必须改写或删去，改完后那句原样不得再出现。为了把戏接上，可以改相邻的动作和对白。没被点名、又不妨碍这些修改的句子保持。
        不要另起一集，也不要用采用前的旧稿覆盖候选。别集旧稿里的问题不要在本集补演、声明或清算。
        本集大纲是准绳。大纲留给后集的悬念，本集只能让人看见异常，不能当众说破或定案。
        本集大纲切片（故事梗概、人物小传和全部分集大纲在上下文中，必须同时遵守。尚未锁定的草稿不能覆盖已锁大纲）：
        \(section)
        作者补充：\(author)
        必须执行的修改：
        \(brief)

        待修改的候选（从这里改）：
        \(candidate.text)

        采用前的旧稿（只供对照，不能覆盖候选）：
        \(adoptedText)

        全剧现有正文（只供本集衔接。别集旧稿与锁定冲突时，不要写进本集）：
        \(ConsistencyReviewService.context(project, omittingEpisode: episode.id, whenBodyEquals: adoptedText, omissionNote: "（与采用前的旧稿相同）"))
        """
    }

    /// Turns a failed review into edits this episode can actually perform.
    static func repairBrief(review: ConsistencyReview, candidate: String) -> String {
        var lines: [String] = []
        var index = 1
        for finding in review.findings {
            let quote = finding.candidateQuote.trimmingCharacters(in: .whitespacesAndNewlines)
            let canon = finding.canonQuote.trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = finding.reason.trimmingCharacters(in: .whitespacesAndNewlines)
            if quote.isEmpty || !candidate.contains(quote) {
                lines.append("\(index). 引用「\(quote)」不在本集候选中，不要为本集补写别集情节。意见仅作背景：\(reason)")
            } else {
                lines.append("\(index). 必须改写或删去这句，改完后候选里不得再出现这句原样：「\(quote)」\n它违反的锁定约束：「\(canon)」\n原因：\(reason)\n改法：让这场戏符合该约束。若约束把结论或悬念留给后集，本集只能展示异常，不能当众定案或说破。")
            }
            index += 1
        }
        for check in review.checks where check.status != "pass" {
            lines.append("\(index). 维度 \(check.dimension) 为 \(check.status)：\(check.reason)。本集必须改到这项不再成立。")
            index += 1
        }
        if lines.isEmpty {
            return "审核未通过，但没有逐条引用。请按本集大纲改掉所有与大纲、人设冲突的句子。"
        }
        return lines.joined(separator: "\n")
    }

    /// Writes a candidate for an episode that has no adopted body. Does not adopt or create a new episode.
    static func writeMissingEpisode(
        episode: StoryEpisode,
        project: StoryProject,
        store: LockedBundleStore,
        client: any StoryAICompleting
    ) async throws -> EpisodeCandidate {
        let adopted = episode.bodyText
        guard adopted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("这一集已有采用稿，不能当作缺集重写。")
        }
        let input = try missingEpisodeInput(episode: episode, project: project, store: store)
        let response = try await client.perform(task: .writeEpisode, input: input, store: store, revising: nil).content
        try Task.checkCancellation()
        try validateOutput(response, ordinal: episode.ordinal)
        let candidate = EpisodeCandidate(
            id: UUID(), episodeID: episode.id, ordinal: episode.ordinal,
            baselineHash: LockedBundleStore.hash(adopted),
            lockHash: try contextHash(store: store),
            text: response, createdAt: .now
        )
        try save(candidate, store: store)
        return candidate
    }

    static func missingEpisodeInput(episode: StoryEpisode, project: StoryProject, store: LockedBundleStore) throws -> String {
        let outline = try store.read(LockKind.outline.path)
        let section = try SeriesPlanPolicy.episodeSection(outline, ordinal: episode.ordinal)
        return """
        任务：写本集，仅限第\(episode.ordinal)集。第一行必须为第\(episode.ordinal)集。只输出这一集的 Fountain 正文，不要解释，不要写其他集，不要写成已经采用。
        按已锁大纲写这一集。已采用的旧正文若和已锁大纲冲突，以已锁大纲为准。尚未锁定的草稿不作为这一次的依据。
        本集大纲切片（故事梗概、人物小传和全部分集大纲在上下文中，必须同时遵守）：
        \(section)

        全剧现有正文（只供衔接。旧稿与已锁大纲冲突时，不要照抄旧稿）：
        \(ConsistencyReviewService.context(project))
        """
    }

    static func save(_ candidate: EpisodeCandidate, store: LockedBundleStore) throws {
        try store.write(String(decoding: JSONEncoder().encode(candidate), as: UTF8.self), to: "episodes/candidates/\(candidate.id.uuidString).json")
    }

    static func candidates(episodeID: UUID, store: LockedBundleStore) -> [EpisodeCandidate] {
        guard let folder = try? store.url("episodes/candidates"),
              let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return urls.compactMap { url -> EpisodeCandidate? in
            guard url.pathExtension == "json",
                  let data = try? Data(contentsOf: url),
                  let candidate = try? JSONDecoder().decode(EpisodeCandidate.self, from: data),
                  candidate.episodeID == episodeID else { return nil }
            return candidate
        }
    }

    static func latestCandidate(episodeID: UUID, store: LockedBundleStore) -> EpisodeCandidate? {
        candidates(episodeID: episodeID, store: store).max { $0.createdAt < $1.createdAt }
    }

    static func storedApproval(for candidate: EpisodeCandidate, store: LockedBundleStore) -> ConsistencyApproval? {
        guard let url = try? store.url("research/reviews/\(candidate.id.uuidString).json"),
              let data = try? Data(contentsOf: url),
              let approval = try? JSONDecoder().decode(ConsistencyApproval.self, from: data),
              approval.candidateID == candidate.id,
              approval.candidateHash == LockedBundleStore.hash(candidate.text) else { return nil }
        return approval
    }
    static func adopt(_ candidate: EpisodeCandidate, project: StoryProject, context: ModelContext, store: LockedBundleStore) async throws {
        ScreenplayEditorSync.flush(projectID: project.id)
        guard project.currentEpisode?.id == candidate.episodeID,
              LockedBundleStore.hash(project.screenplayText) == candidate.baselineHash,
            try contextHash(store: store) == candidate.lockHash else {
            throw WorkbenchError.message("本集或锁定内容已变化，旧候选不能覆盖当前稿。")
        }
        try validateOutput(candidate.text, ordinal: candidate.ordinal)
        let violations = try TextSpanLockStore.violations(in: candidate.text, store: store)
        if !violations.isEmpty {
            throw WorkbenchError.message("这一稿少了已锁定的原文，本地不会写入。请保持锁定，或先由作者解锁。")
        }
        try ConsistencyReviewService.requireApproval(id: candidate.id, candidate: candidate.text, project: project, store: store)
        try ProjectHistoryService.checkpoint(title: "采用 AI 候选前", project: project, context: context, store: store)
        let state = try ProjectPersistenceStore.screenplayState(for: project, in: context)
        try ProjectPersistenceStore.transaction(in: context) {
            project.screenplayText = candidate.text
            project.currentEpisode?.bodyText = candidate.text
            state.documentElementAssignments = []
            _ = state.reconcileScenes(FountainParser.scenes(in: candidate.text))
            project.touch()
        }
        ScreenplayEditorSync.noteEpisodeSplit(projectID: project.id, text: candidate.text)
        try ProjectHistoryService.checkpoint(title: "采用第\(candidate.ordinal)集 AI 候选", project: project, context: context, store: store)
    }
    /// 对照用的中文差异。只列出前 80 处，避免一整集的增删把写作页撑开。
    static func diff(before: String, after: String) -> String {
        let old = before.components(separatedBy: .newlines), new = after.components(separatedBy: .newlines)
        let changes = new.difference(from: old)
        if changes.isEmpty { return "这一稿和当前正文相同。" }
        let limit = 80
        var added = 0, removed = 0, lines: [String] = []
        for change in changes {
            switch change {
            case .insert(let offset, let element, _):
                added += 1
                if lines.count < limit { lines.append("新增 第\(offset + 1)行  \(element)") }
            case .remove(let offset, let element, _):
                removed += 1
                if lines.count < limit { lines.append("删去 第\(offset + 1)行  \(element)") }
            }
        }
        var header = "新增 \(added) 处，删去 \(removed) 处。"
        if changes.count > limit { header += "下面只列出前 \(limit) 处。" }
        return ([header] + lines).joined(separator: "\n")
    }
}
