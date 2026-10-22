import Foundation
import Observation

/// A resumable read-only job. Each paid request is checkpointed separately.
/// Relaunch never sends a request; explicit resume verifies every source again.
@MainActor @Observable
final class ProjectReviewSession: StrokeRequestOwner {
    let projectID: UUID
    let store: LockedBundleStore
    var instruction = "检查人物声音、时间线、设定矛盾与未回收伏笔；区分原文事实、推测和待核实问题。"
    var form = WritingForm.novel
    var requestBudget = 20
    private(set) var job: ProjectReviewJob?
    private(set) var isSending = false
    private(set) var progress = ""
    private(set) var error = ""
    private(set) var pauseRequested = false
    @ObservationIgnored private var task: Task<Void, Never>?
    private var manifestPath: String { "project-review/current.json" }

    init(projectID: UUID, store: LockedBundleStore) {
        self.projectID = projectID; self.store = store
        do {
            if FileManager.default.fileExists(atPath: try store.url(manifestPath).path) {
                var saved = try JSONDecoder().decode(ProjectReviewJob.self, from: Data(store.read(manifestPath).utf8))
                guard saved.schemaVersion == 1, saved.projectID == projectID else {
                    throw WorkbenchError.message("全书审阅记录的版本或项目不符，原记录已保留。")
                }
                try validateStructure(saved)
                for index in saved.steps.indices where saved.steps[index].finished {
                    let step = saved.steps[index]
                    let checkpoint = try? result(step.id)
                    if checkpoint?.sourceHash != step.sourceHash {
                        saved.steps[index].finished = false
                        saved.phase = .paused
                        saved.synthesis = ""
                    }
                }
                if saved.phase == .running { saved.phase = .paused }
                job = saved; instruction = saved.instruction; form = saved.form
            }
        } catch { self.error = error.localizedDescription }
    }

    func prepare(documents: [UnifiedDocumentSnapshot]) throws {
        guard !isSending else { throw WorkbenchError.message("请先暂停当前全书审阅。") }
        let requirement = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requirement.isEmpty, requirement.utf16.count <= 4_000 else {
            throw WorkbenchError.message("请填写 4,000 字符以内的审阅要求。")
        }
        let sources = documents.filter { $0.projectID == projectID && $0.kind != .screenplayScene }
        guard !sources.isEmpty else { throw WorkbenchError.message("当前项目还没有可审阅的正文或资料。") }
        var steps: [ProjectReviewJob.Step] = []
        for document in sources.sorted(by: { $0.ordinal == $1.ordinal ? $0.id < $1.id : $0.ordinal < $1.ordinal }) {
            for chunk in ProjectWritingContextIndex.chunks(document.text, limit: 8_000) {
                guard chunk.range.length <= LibraryAIService.maximumSelectionUTF16 else {
                    throw WorkbenchError.message("“\(document.title)”含有超过单次容量的组合字符，无法安全分段。请先整理该段，未丢弃任何后续正文。")
                }
                let id = LockedBundleStore.hash(document.id + document.sourceHash + "\(chunk.range.location)" + requirement
                                                + form.rawValue + StoryAITask.libraryWriting.instruction)
                let result = try? result(id)
                steps.append(.init(id: id, documentID: document.id, title: document.title,
                                   sourceHash: document.sourceHash, range: chunk.range,
                                   finished: result?.sourceHash == document.sourceHash && result?.sourceText == chunk.text))
            }
        }
        guard !steps.isEmpty else { throw WorkbenchError.message("项目中的文稿都是空白，尚无可审阅内容。") }
        let now = Date.now
        let next = ProjectReviewJob(id: UUID(), projectID: projectID, instruction: requirement, form: form,
                                   createdAt: now, updatedAt: now, steps: steps)
        if let job { try write(job, to: "project-review/history/\(job.id.uuidString).json") }
        try save(next)
        error = ""
        progress = "已分为 \(steps.count) 段，其中 \(next.completedCount) 段可复用。开始后会调用当前模型。"
    }

    func start(documents: [UnifiedDocumentSnapshot], settings: AISettingsStore,
               client injected: (any StoryAICompleting)? = nil) {
        guard !isSending, var current = job, current.phase != .complete else { return }
        do {
            guard current.instruction == instruction.trimmingCharacters(in: .whitespacesAndNewlines),
                  current.form == form else {
                throw WorkbenchError.message("审阅要求或文体已改变，请先按当前正文更新任务。尚未发送模型请求。")
            }
            let scoped = documents.filter { $0.projectID == projectID && $0.kind != .screenplayScene && !$0.text.isEmpty }
            let sources = Dictionary(scoped.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            try validateSources(current, sources: sources)
            // The receipt is not the result. Missing or damaged result files are retried
            // only after explicit resume; no paid request is sent during restoration.
            for index in current.steps.indices where current.steps[index].finished {
                let step = current.steps[index]
                guard let document = sources[step.documentID] else { continue }
                let expected = (document.text as NSString).substring(with: step.range.nsRange)
                let checkpoint = try? result(step.id)
                if checkpoint?.sourceHash != step.sourceHash || checkpoint?.sourceText.isSameText(as: expected) != true {
                    current.steps[index].finished = false
                    current.synthesis = ""
                }
            }
            current.phase = .running; current.error = ""
            try save(current)
            isSending = true; pauseRequested = false; error = ""
            let budget = max(1, min(requestBudget, 500))
            StoryDigestCoordinator.shared.strokeStarted(self)
            task = Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.isSending = false; self.task = nil; StoryDigestCoordinator.shared.strokeFinished() }
                do {
                    let client: any StoryAICompleting
                    if let injected { client = injected }
                    else { client = DeepSeekClient(configuration: try await settings.readyConfiguration(for: .review)) }
                    var requests = 0
                    for index in current.steps.indices where !current.steps[index].finished {
                        if self.pauseRequested || requests >= budget { break }
                        try Task.checkCancellation()
                        let step = current.steps[index]
                        guard let document = sources[step.documentID] else { throw WorkbenchError.message("审阅来源已缺失。") }
                        let text = (document.text as NSString).substring(with: step.range.nsRange)
                        self.progress = "审阅 \(current.completedCount + 1)/\(current.steps.count)：\(step.title)"
                        let request = try Self.readOnlyRequest(
                            documentID: document.reference.documentID, title: document.title, text: text,
                            instruction: current.instruction + "\n这里只提供原文的一段；不要声称读过全书。给出最多五项具体观察，每项引用原句。请用 evidence 提供 sourceID=selection 的原文依据。", form: current.form)
                        let reply = try await LibraryAIService.respond(request: request, store: self.store, client: client, requestID: UUID())
                        try Task.checkCancellation()
                        let result = ProjectReviewResult(stepID: step.id, title: step.title,
                            referenceURL: document.reference.stableURL, sourceHash: step.sourceHash, sourceText: text,
                            reply: reply.reply, evidence: reply.evidence ?? [], createdAt: .now, reviewProjectID: self.projectID)
                        try self.write(result.sealed(), to: self.resultPath(step.id))
                        current.steps[index].finished = true
                        try self.save(current)
                        requests += 1
                    }
                    if current.completedCount == current.steps.count && !self.pauseRequested && requests < budget {
                        let result = try await self.synthesize(current, client: client, remaining: budget - requests)
                        if let result { current.synthesis = result; current.phase = .complete }
                        else { current.phase = .paused }
                    } else { current.phase = .paused }
                    try self.save(current)
                    self.progress = current.phase == .complete ? "审阅完成，结果仅供审阅，正文未改动。"
                        : "已保存进度。继续时从尚未完成的步骤开始；本轮请求上限 \(budget) 次。"
                } catch {
                    current.phase = .paused; current.error = error.localizedDescription
                    self.error = error.localizedDescription
                    do { try self.save(current) } catch { self.error += "\n保存进度失败：\(error.localizedDescription)" }
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    /// Let the current transport finish; web providers cannot safely abandon
    /// a live browser request. Its result is checkpointed before pausing.
    func pause() { pauseRequested = true; progress = "当前请求完成并保存后暂停…" }

    func result(_ id: String) throws -> ProjectReviewResult {
        guard Self.validStepID(id) else { throw WorkbenchError.message("审阅步骤身份无效。") }
        let result = try JSONDecoder().decode(ProjectReviewResult.self, from: Data(store.read(resultPath(id)).utf8))
        guard result.stepID == id, result.isIntact,
              result.reviewProjectID == nil || result.reviewProjectID == projectID else {
            throw WorkbenchError.message("审阅结果身份或校验不符，原文件已保留；请更新任务或继续以重新审阅此段。")
        }
        return result
    }

    private static func validStepID(_ id: String) -> Bool {
        id.utf8.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private func validateStructure(_ value: ProjectReviewJob) throws {
        guard value.schemaVersion == 1, value.projectID == projectID, !value.steps.isEmpty,
              Set(value.steps.map(\.id)).count == value.steps.count,
              value.steps.allSatisfy({ Self.validStepID($0.id) && $0.range.location >= 0 && $0.range.length > 0
                  && $0.range.length <= LibraryAIService.maximumSelectionUTF16 }) else {
            throw WorkbenchError.message("审阅进度记录结构不完整，请按当前正文重新准备任务。原记录已保留。")
        }
    }

    private func validateSources(_ value: ProjectReviewJob, sources: [String: UnifiedDocumentSnapshot]) throws {
        try validateStructure(value)
        let grouped = Dictionary(grouping: value.steps, by: \.documentID)
        guard Set(grouped.keys) == Set(sources.keys) else {
            throw WorkbenchError.message("项目中的文稿已新增、删除或移动，请点“按当前正文更新任务”。")
        }
        for (id, steps) in grouped {
            guard let document = sources[id] else { continue }
            let text = document.text as NSString
            var end = 0
            for step in steps.sorted(by: { $0.range.location < $1.range.location }) {
                let expectedID = LockedBundleStore.hash(document.id + document.sourceHash + "\(step.range.location)"
                    + value.instruction + value.form.rawValue + StoryAITask.libraryWriting.instruction)
                guard step.sourceHash == document.sourceHash, step.range.location == end,
                      step.id == expectedID,
                      step.range.location <= text.length, step.range.length <= text.length - step.range.location else {
                    throw WorkbenchError.message("“\(document.title)”的来源或分块范围已变化，请按当前正文更新任务。")
                }
                try LibraryAIObjectPolicy.validateRange(step.range.nsRange, in: text)
                end += step.range.length
            }
            guard end == text.length else {
                throw WorkbenchError.message("“\(document.title)”的审阅范围没有覆盖完整正文，请按当前正文更新任务。")
            }
        }
    }

    /// Read-only review accepts code, tables and incomplete object boundaries. There
    /// is no replacement proposal, so editable-selection masking rules do not apply.
    private static func readOnlyRequest(documentID: UUID, title: String, text: String,
                                        instruction: String, form: WritingForm) throws -> LibraryAIRequest {
        let length = text.utf16.count
        guard length > 0, length <= LibraryAIService.maximumSelectionUTF16 else {
            throw WorkbenchError.message("审阅片段超出单次容量，原文和已有结果保留。")
        }
        return LibraryAIRequest(id: UUID(), sheetID: documentID, title: title,
            sourceHash: LockedBundleStore.hash(text), sourceUTF16Count: length,
            range: .init(location: 0, length: length), action: .feedback, instruction: instruction, style: "",
            selectedText: text, before: "", after: "", beforeRange: .init(location: 0, length: 0),
            afterRange: .init(location: length, length: 0), protectedObjects: [], maskedSelection: text, form: form)
    }

    private func synthesize(_ current: ProjectReviewJob, client: any StoryAICompleting, remaining: Int) async throws -> String? {
        var items = try current.steps.map { step -> String in
            let report = try result(step.id)
            let quotes = report.evidence.filter { report.sourceText.range(of: $0.quote, options: .literal) != nil }
                .map { "原句：\($0.quote)；\($0.note)" }.joined(separator: "\n")
            return "【\(step.title)｜\(step.documentID)｜位置 \(step.range.location)】\n模型观察（须核对）："
                + Self.prefix(report.reply, utf16: 1_200) + "\n" + Self.prefix(quotes, utf16: 1_000)
        }
        var calls = 0
        var level = 0
        while !items.isEmpty {
            var groups: [String] = []
            var group = ""
            for item in items {
                if !group.isEmpty, group.utf16.count + item.utf16.count > 9_000 { groups.append(group); group = "" }
                group += item + "\n\n"
            }
            if !group.isEmpty { groups.append(group) }
            var next: [String] = []
            for (index, text) in groups.enumerated() {
                if pauseRequested { return nil }
                try Task.checkCancellation()
                let key = LockedBundleStore.hash(current.instruction + current.form.rawValue + text
                    + "synthesis-v2" + StoryAITask.libraryWriting.instruction)
                let path = "project-review/synthesis/\(key).json"
                if let saved = try? store.read(path),
                   let checkpoint = try? JSONDecoder().decode(ProjectReviewSynthesisCheckpoint.self, from: Data(saved.utf8)),
                   checkpoint.key == key, checkpoint.isIntact {
                    next.append(checkpoint.reply); continue
                }
                guard calls < remaining else { return nil }
                progress = "综合第 \(level + 1) 层：\(index + 1)/\(groups.count)"
                let request = try Self.readOnlyRequest(documentID: projectID,
                    title: "全书审阅综合", text: text,
                    instruction: current.instruction + "\n以下是分块观察和已核对的引文，不是完整原稿。跨章节比较、合并重复问题，保留章节名及关键引文，指出推测与缺证，不保证全书一致。综合建议控制在 1,200 字符内。", form: current.form)
                let response = try await LibraryAIService.respond(request: request, store: store, client: client, requestID: UUID())
                let summary = Self.prefix(response.reply, utf16: 1_800)
                try write(ProjectReviewSynthesisCheckpoint(key: key, reply: summary), to: path)
                next.append(summary); calls += 1
            }
            if next.count == 1 { return next[0] }
            guard next.count < items.count || level == 0 else { throw WorkbenchError.message("综合结果未能收敛，分块结果已保留。") }
            items = next; level += 1
        }
        return "没有可综合的内容。"
    }

    private static func prefix(_ value: String, utf16 limit: Int) -> String {
        let text = value as NSString
        guard text.length > limit else { return value }
        let end = text.rangeOfComposedCharacterSequence(at: limit).location
        return text.substring(to: end)
    }

    private func resultPath(_ id: String) -> String { "project-review/results/\(id).json" }
    private func save(_ value: ProjectReviewJob) throws {
        var next = value; next.updatedAt = .now
        try write(next, to: manifestPath); job = next
    }
    private func write(_ value: some Encodable, to path: String) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try store.write(String(decoding: encoder.encode(value), as: UTF8.self), to: path)
    }
}
