import Foundation

/// Retains project sessions while background card work is running, including
/// when the author closes its sheet or switches to another project.
@MainActor
enum WorkshopSessionRegistry {
    private static var sessions: [UUID: WorkshopSession] = [:]
    static func session(projectID: UUID, store: LockedBundleStore) throws -> WorkshopSession {
        if let session = sessions[projectID] { try session.reload(); return session }
        let session = try WorkshopSession(projectID: projectID, store: store)
        sessions[projectID] = session
        return session
    }
    static func remove(_ projectID: UUID) {
        guard let session = sessions.removeValue(forKey: projectID) else { return }
        session.cancelCardRevision()
        session.stop()
    }
}

@MainActor
enum WorkshopRevisionStore {
    static let path = "workshop/card-revision/batch.json"
    static func load(_ store: LockedBundleStore, projectID: UUID) throws -> WorkshopRevisionBatch? {
        let url = try store.url(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let batch = try JSONDecoder().decode(WorkshopRevisionBatch.self, from: Data(contentsOf: url))
        guard batch.projectID == projectID, !batch.items.isEmpty,
              Set(batch.items.map(\.id)).count == batch.items.count,
              batch.items.allSatisfy({ !$0.before.archived && $0.before.area != .manuscript }),
              (0...batch.items.count).contains(batch.checkedCount) else {
            throw WorkbenchError.message("关联优化任务结构无效，请保留任务文件。")
        }
        return batch
    }
    static func write(_ batch: WorkshopRevisionBatch, store: LockedBundleStore, expectedRevision: Int?) throws -> WorkshopRevisionBatch {
        let saved = try load(store, projectID: batch.projectID)
        guard saved?.revision == expectedRevision, saved == nil || saved?.id == batch.id else {
            throw WorkbenchError.message("关联优化任务已被另一处修改，请重新打开项目后再操作。")
        }
        var next = batch
        next.revision = (expectedRevision ?? -1) + 1
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(next), as: UTF8.self), to: path)
        return next
    }
    static func archive(_ batch: WorkshopRevisionBatch, store: LockedBundleStore) throws {
        guard let saved = try load(store, projectID: batch.projectID), saved.id == batch.id, saved.revision == batch.revision else {
            throw WorkbenchError.message("任务记录已变化，未归档。")
        }
        let data = try JSONEncoder().encode(batch)
        try store.write(String(decoding: data, as: UTF8.self), to: "workshop/card-revision/history/\(batch.id.uuidString).json")
        try FileManager.default.removeItem(at: store.url(path))
    }
}

extension WorkshopSession {
    func restoreCardRevision() throws {
        guard var batch = try WorkshopRevisionStore.load(store, projectID: document.projectID) else { return }
        let previousRevision = batch.revision
        let protectedItems = batch.items.compactMap { item -> WorkshopCard? in
            guard let current = card(item.id), WorkshopGlobalPolicy.isFinalized(current) else { return nil }
            return current
        }
        let blockedByGlobal = !protectedItems.isEmpty && document.lastAppliedCardRevisionID != batch.id
        let keptOriginal = batch.isDirectionChange && document.directionDecisions?.contains {
            $0.id == batch.id && $0.outcome == .keptOriginal
        } == true
        if blockedByGlobal {
            batch.status = .stale
            batch.error = "批次包含已经全局定案的卡片，候选不能继续或采用；原卡片保持不变。"
        } else if keptOriginal {
            batch.status = .cancelled
            batch.error = "作者已保留原方向；该批候选不可继续或采用。"
        } else if document.lastAppliedCardRevisionID == batch.id {
            batch.status = .applied
            for index in batch.items.indices { batch.items[index].status = .applied }
        } else if batch.status == .running || batch.status == .queued {
            batch.status = .interrupted
            batch.error = "上次处理已中断。已保存候选保留；继续会重新发起尚未完成的生成或检查请求。"
        }
        if batch.status != .applied && !keptOriginal {
            let oldFieldsAreAbsent = batch.perItemReviews == nil && batch.perItemReviewHashes == nil &&
                batch.legacyReviewedCount == nil
            let legacyCount = min(max(batch.checkedCount, 0), batch.items.count)
            let legacyPrefixIDs = Set(batch.items.prefix(legacyCount).map(\.id))
            let legacyPrefixIsValid = oldFieldsAreAbsent && legacyCount > 0 &&
                batch.review?.passed == true &&
                Set(batch.review?.checkedCardIDs ?? []) == legacyPrefixIDs &&
                (batch.review?.checkedCardIDs.count ?? 0) == legacyCount &&
                batch.reviewedCandidateHash == WorkshopRevisionBatch.candidateHash(Array(batch.items.prefix(legacyCount)))
            var itemReviews = batch.perItemReviews ?? [:]
            var itemHashes = batch.perItemReviewHashes ?? [:]
            for item in batch.items {
                guard let review = itemReviews[item.id], review.passed,
                      itemHashes[item.id] == WorkshopRevisionBatch.candidateHash([item]),
                      review.checkedCardIDs == [item.id] else {
                    itemReviews.removeValue(forKey: item.id)
                    itemHashes.removeValue(forKey: item.id)
                    continue
                }
            }
            batch.perItemReviews = itemReviews.isEmpty ? nil : itemReviews
            batch.perItemReviewHashes = itemHashes.isEmpty ? nil : itemHashes
            if legacyPrefixIsValid {
                batch.legacyReview = batch.review
                batch.legacyReviewedCount = legacyCount
                batch.legacyCandidateHash = batch.reviewedCandidateHash
            } else if oldFieldsAreAbsent {
                batch.legacyReview = nil
                batch.legacyReviewedCount = nil
                batch.legacyCandidateHash = nil
            }
            if batch.finalReviewHash != WorkshopRevisionBatch.candidateHash(batch.items) {
                batch.finalReviewHash = nil
            }
            let checked = contiguousCheckedCount(batch)
            let prefixHash = checked == 0 ? nil : WorkshopRevisionBatch.candidateHash(Array(batch.items.prefix(checked)))
            if batch.checkedCount != checked || batch.reviewedCandidateHash != prefixHash {
                batch.checkedCount = checked
                batch.reviewedCandidateHash = prefixHash
                if batch.status == .awaitingReview && batch.finalReviewHash == nil { batch.status = .interrupted }
                batch.error = "候选与逐卡检查记录不一致，需重新检查；现有卡片未修改。"
            }
            if !blockedByGlobal && legacyPrefixIsValid && legacyCount == batch.items.count {
                batch.finalReviewHash = WorkshopRevisionBatch.candidateHash(batch.items)
                batch.status = .awaitingReview
                batch.error = nil
            }
        }
        revisionBatch = try WorkshopRevisionStore.write(batch, store: store, expectedRevision: previousRevision)
        revisionStatus = batch.status.title
    }

    func cardRevisionFingerprint() throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let spec = String(decoding: try encoder.encode(document.spec), as: UTF8.self)
        return LockedBundleStore.hash(try store.injection().text + "|" +
            PromptAssembler.beatBoardContext(store: store).fingerprint + "|" + spec)
    }

    private func saveCardRevision(_ update: (inout WorkshopRevisionBatch) -> Void) throws {
        guard var batch = revisionBatch else { throw WorkbenchError.message("没有可处理的关联优化任务。") }
        let expected = batch.revision
        update(&batch)
        revisionBatch = try WorkshopRevisionStore.write(batch, store: store, expectedRevision: expected)
    }

    func startCardRevision(sourceIDs: Set<UUID>, targetIDs: Set<UUID>, instruction: String,
                           mode: WorkshopRevisionMode = .propagation,
                           client: any StoryAICompleting, reviewClient: any StoryAICompleting) {
        do {
            guard !busy else { throw WorkbenchError.message("请先完成或停止当前 AI 任务。") }
            guard revisionBatch == nil else { throw WorkbenchError.message("请先审核或归档上一批候选。") }
            ScreenplayEditorSync.flush(projectID: document.projectID)
            try reload()
            let activeNonText = Set(document.cards.filter { !$0.archived && $0.area != .manuscript }.map(\.id))
            let effectiveTargets = mode == .directionChange ? targetIDs.union(sourceIDs) : targetIDs
            guard !sourceIDs.isEmpty, !effectiveTargets.isEmpty,
                  sourceIDs.isSubset(of: activeNonText), effectiveTargets.isSubset(of: activeNonText),
                  !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkbenchError.message("请选择变化来源、待优化卡片，并写明本次统一要求。")
            }
            for id in effectiveTargets {
                if let target = card(id) { try WorkshopGlobalPolicy.requireRevisionMutable(target) }
            }
            let order = try WorkshopRevisionPolicy.orderedCardIDs(effectiveTargets, document: document)
            let batch = WorkshopRevisionBatch(id: UUID(), projectID: document.projectID, mode: mode, createdAt: .now,
                sourceIDs: sourceIDs.sorted { $0.uuidString < $1.uuidString },
                changes: (document.revisionChanges ?? []).filter { sourceIDs.contains($0.id) },
                instruction: instruction, contextFingerprint: try cardRevisionFingerprint(),
                items: try order.map { id in
                    guard let card = card(id) else { throw WorkbenchError.message("所选卡片已不存在。") }
                    return WorkshopRevisionItem(before: WorkshopCardSnapshot(card))
                })
            revisionBatch = try WorkshopRevisionStore.write(batch, store: store, expectedRevision: nil)
            launchCardRevision(client: client, reviewClient: reviewClient)
        } catch { revisionError = error.localizedDescription }
    }

    func resumeCardRevision(client: any StoryAICompleting, reviewClient: any StoryAICompleting) {
        do {
            guard !busy, let batch = revisionBatch,
                  [.paused, .interrupted, .blocked].contains(batch.status) else {
                throw WorkbenchError.message("此批次当前不能继续。")
            }
            try requireCurrentCardRevision()
            for item in batch.items {
                if let target = card(item.id) { try WorkshopGlobalPolicy.requireRevisionMutable(target) }
            }
            if document.directionDecisions?.contains(where: { $0.id == batch.id }) == true {
                throw WorkbenchError.message("该方向提案已有作者决定，不能继续处理。")
            }
            let generation = providerLabels(client)
            let review = providerLabels(reviewClient)
            try saveCardRevision { batch in
                let transition = WorkshopRevisionProviderTransition(date: .now,
                    generationProvider: generation.provider, generationModel: generation.model,
                    reviewProvider: review.provider, reviewModel: review.model)
                let previous = batch.providerHistory?.last
                if previous?.generationProvider != transition.generationProvider ||
                    previous?.generationModel != transition.generationModel ||
                    previous?.reviewProvider != transition.reviewProvider ||
                    previous?.reviewModel != transition.reviewModel {
                    batch.providerHistory = (batch.providerHistory ?? []) + [transition]
                }
            }
            launchCardRevision(client: client, reviewClient: reviewClient)
        } catch { revisionError = error.localizedDescription }
    }

    private func requireCurrentCardRevision() throws {
        ScreenplayEditorSync.flush(projectID: document.projectID)
        try reload()
        guard let batch = revisionBatch else { throw WorkbenchError.message("任务已不存在。") }
        guard batch.contextFingerprint == (try cardRevisionFingerprint()),
              batch.items.allSatisfy({ item in
                  card(item.id).map { WorkshopCardSnapshot($0).contentHash == item.before.contentHash } == true
              }) else {
            try saveCardRevision { $0.status = .stale; $0.error = "卡片、锁定依据或节拍板已变化。候选保留供对照，请按当前内容新建批次。" }
            throw WorkbenchError.message("本批依据已变化，候选不会覆盖当前内容。请归档本批后重新选择卡片。")
        }
        for item in batch.items {
            if let target = card(item.id) { try WorkshopGlobalPolicy.requireRevisionMutable(target) }
        }
    }

    private func launchCardRevision(client: any StoryAICompleting, reviewClient: any StoryAICompleting) {
        guard revisionWorker == nil else { return }
        optimizingCards = true
        revisionError = ""
        revisionWorker = Task { @MainActor [self] in
            defer { optimizingCards = false; revisionWorker = nil }
            do {
                try saveCardRevision { $0.status = .running; $0.error = nil }
                guard let count = revisionBatch?.items.count else { return }
                for index in 0..<count {
                    try Task.checkCancellation()
                    try requireCurrentCardRevision()
                    guard let batch = revisionBatch else { return }
                    let item = batch.items[index]
                    if item.proposal == nil {
                        revisionStatus = "正在优化 \(index + 1)/\(count)：\(item.before.title)"
                        try saveCardRevision { $0.items[index].status = .generating; $0.items[index].error = nil }
                        let reply = try await WorkshopRevisionAIService.generate(item: item, batch: revisionBatch!,
                            document: document, store: store, client: client)
                        try Task.checkCancellation()
                        try requireCurrentCardRevision()
                        guard let proposal = reply.proposal, !proposal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            throw WorkbenchError.message("AI 需要进一步确认：\(reply.reply)")
                        }
                        try saveCardRevision {
                            $0.items[index].proposal = proposal
                            $0.items[index].explanation = reply.reply
                            $0.items[index].status = .generated
                            $0.items[index].reviewed = false
                            let labels = providerLabels(client)
                            $0.items[index].generationProvider = labels.provider
                            $0.items[index].generationModel = labels.model
                        }
                    }
                    guard let latest = revisionBatch else { return }
                    let current = latest.items[index]
                    let currentHash = WorkshopRevisionBatch.candidateHash([current])
                    let hasReceipt = hasCheckedReceipt(latest, index: index)
                    if !hasReceipt {
                        revisionStatus = "正在检查第 \(index + 1)/\(count) 张候选与相关卡片的一致性"
                        let review = try await WorkshopRevisionAIService.review(items: [current],
                            batch: latest, document: document, store: store, client: reviewClient)
                        try Task.checkCancellation()
                        try requireCurrentCardRevision()
                        try saveCardRevision {
                            $0.perItemReviews = ($0.perItemReviews ?? [:]).merging([current.id: review]) { _, new in new }
                            $0.perItemReviewHashes = ($0.perItemReviewHashes ?? [:]).merging([current.id: currentHash]) { _, new in new }
                            $0.review = review
                            let labels = providerLabels(reviewClient)
                            $0.items[index].reviewProvider = labels.provider
                            $0.items[index].reviewModel = labels.model
                            if review.passed {
                                let reviews = $0.perItemReviews ?? [:]
                                let hashes = $0.perItemReviewHashes ?? [:]
                                let batchItems = $0.items
                                let legacyCount = $0.legacyReviewedCount ?? 0
                                let legacyHash = $0.legacyCandidateHash
                                let checked = batchItems.prefix(while: { item in
                                    let itemIndex = batchItems.firstIndex(where: { candidate in candidate.id == item.id }) ?? batchItems.count
                                    return (itemIndex < legacyCount &&
                                        legacyHash == WorkshopRevisionBatch.candidateHash(Array(batchItems.prefix(legacyCount)))) ||
                                        (reviews[item.id]?.passed == true &&
                                        hashes[item.id] == WorkshopRevisionBatch.candidateHash([item]) &&
                                        reviews[item.id]?.checkedCardIDs == [item.id])
                                }).count
                                $0.checkedCount = checked
                                $0.reviewedCandidateHash = checked == 0 ? nil : WorkshopRevisionBatch.candidateHash(Array($0.items.prefix(checked)))
                            }
                            else { $0.status = .blocked; $0.error = "一致性检查发现问题，请查看报告。候选和原卡片均已保留。" }
                        }
                        guard review.passed else { revisionStatus = "一致性检查需处理"; return }
                    }
                }
                guard let latest = revisionBatch,
                      latest.items.allSatisfy({ $0.proposal?.isEmpty == false }) else { return }
                let fullHash = WorkshopRevisionBatch.candidateHash(latest.items)
                if latest.finalReviewHash != fullHash || latest.review?.passed != true ||
                    Set(latest.review?.checkedCardIDs ?? []) != Set(latest.items.map(\.id)) ||
                    (latest.review?.checkedCardIDs.count ?? 0) != latest.items.count {
                    revisionStatus = "正在进行整批最终一致性检查"
                    let review = try await WorkshopRevisionAIService.review(items: latest.items,
                        batch: latest, document: document, store: store, client: reviewClient,
                        finalReview: true)
                    try Task.checkCancellation()
                    try requireCurrentCardRevision()
                    try saveCardRevision {
                        $0.review = review
                        let labels = providerLabels(reviewClient)
                        for index in $0.items.indices {
                            $0.items[index].reviewProvider = labels.provider
                            $0.items[index].reviewModel = labels.model
                        }
                        if review.passed {
                            $0.finalReviewHash = fullHash
                        } else {
                            $0.finalReviewHash = nil
                            $0.status = .blocked
                            $0.error = "整批最终一致性检查发现问题，请查看报告。候选和原卡片均已保留。"
                        }
                    }
                    guard review.passed else { revisionStatus = "一致性检查需处理"; return }
                }
                try saveCardRevision { $0.status = .awaitingReview; $0.finishedAt = .now }
                revisionStatus = "全部候选已生成并检查，等待你逐卡审核采用。"
            } catch is CancellationError {
                if revisionBatch?.status == .running {
                    do { try saveCardRevision { $0.status = .paused } }
                    catch { revisionError = error.localizedDescription }
                }
                revisionStatus = revisionBatch?.status.title ?? "已停止"
            } catch {
                revisionError = error.localizedDescription
                if revisionBatch?.status == .running {
                    do {
                        try saveCardRevision { batch in
                            batch.status = .interrupted
                            batch.error = revisionError
                            if let index = batch.items.firstIndex(where: { $0.status == .generating }) {
                                batch.items[index].status = .failed; batch.items[index].error = revisionError
                            }
                        }
                    } catch { revisionError += "\n任务状态保存失败：\(error.localizedDescription)" }
                }
                revisionStatus = revisionBatch?.status.title ?? "处理失败"
            }
        }
    }

    func pauseCardRevision() {
        guard optimizingCards else { return }
        revisionWorker?.cancel()
        do { try saveCardRevision { $0.status = .paused }; revisionStatus = "已暂停，已生成候选保留。" }
        catch { revisionError = error.localizedDescription }
    }

    func cancelCardRevision() {
        guard let batch = revisionBatch, batch.status != .applied else { return }
        revisionWorker?.cancel()
        do { try saveCardRevision { $0.status = .cancelled }; revisionStatus = "已取消，候选与原卡片保留。" }
        catch { revisionError = error.localizedDescription }
    }

    func setRevisionReviewed(cardID: UUID, reviewed: Bool) {
        do {
            guard revisionBatch?.status == .awaitingReview, !optimizingCards else { return }
            try requireCurrentCardRevision()
            try saveCardRevision { batch in
                if let index = batch.items.firstIndex(where: { $0.id == cardID && $0.proposal != nil }) {
                    batch.items[index].reviewed = reviewed
                }
            }
        } catch { revisionError = error.localizedDescription }
    }

    /// All selected candidates are applied in one atomic workspace revision.
    /// A separate, author-clicked confirmation is required to unlock any target.
    func applyCardRevision(allowUnlock: Bool = false, lockAfterApplying: Bool = false) throws {
        guard !busy, let batch = revisionBatch, batch.status == .awaitingReview,
              batch.checkedCount == batch.items.count, batch.review?.passed == true,
              batch.review?.checkedCardIDs.count == batch.items.count,
              batch.reviewedCandidateHash == WorkshopRevisionBatch.candidateHash(batch.items),
              batch.finalReviewHash == WorkshopRevisionBatch.candidateHash(batch.items),
              batch.items.enumerated().allSatisfy({ index, _ in hasCheckedReceipt(batch, index: index) }),
              Set(batch.review?.checkedCardIDs ?? []) == Set(batch.items.map(\.id)),
              batch.items.allSatisfy({ $0.reviewed && $0.proposal?.isEmpty == false }) else {
            throw WorkbenchError.message("请先等待全部一致性检查通过，并逐卡查看差异、勾选已审核。")
        }
        try requireCurrentCardRevision()
        for item in batch.items {
            if let target = card(item.id) { try WorkshopGlobalPolicy.requireRevisionMutable(target) }
        }
        if let decision = document.directionDecisions?.first(where: { $0.id == batch.id }) {
            throw WorkbenchError.message(decision.outcome == .keptOriginal
                ? "作者已保留原方向，该批候选不可采用。"
                : "该方向提案已经记录决定，不能重复采用。")
        }
        if batch.isDirectionChange && !lockAfterApplying {
            throw WorkbenchError.message("方向变更提案必须在采用后重新锁定整批卡片。")
        }
        let locked = batch.items.filter { card($0.id)?.activeLockID != nil }
        guard locked.isEmpty || allowUnlock else {
            throw WorkbenchError.message("本批含锁定卡片，必须由你明确确认解锁后才能采用：" + locked.map(\.before.title).joined(separator: "、"))
        }
        try change(recordRevisionChanges: false) { value in
            let before = value
            for item in batch.items {
                guard let index = value.cards.firstIndex(where: { $0.id == item.id && !$0.archived }),
                      WorkshopCardSnapshot(value.cards[index]).contentHash == item.before.contentHash,
                      let proposal = item.proposal else {
                    throw WorkbenchError.message("待采用卡片已变化，整批未写入。")
                }
                value.cards[index].draft = proposal
                value.cards[index].activeLockID = nil
                value.cards[index].migratedDependencyHash = nil
                value.cards[index].proposal = nil
                value.cards[index].proposalFingerprint = nil
                value.cards[index].updatedAt = .now
            }
            if batch.isDirectionChange && lockAfterApplying {
                let selected = Set(batch.items.map(\.id))
                let order = try WorkshopRevisionPolicy.orderedCardIDs(selected, document: value)
                for id in order {
                    guard let index = value.cards.firstIndex(where: { $0.id == id }),
                          !value.cards[index].title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          !value.cards[index].draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          value.cards[index].draft != value.cards[index].area.template else {
                        throw WorkbenchError.message("方向提案包含空白卡片，整批未写入。")
                    }
                    let card = value.cards[index]
                    try WorkshopPolicy.requireReady(card, in: value)
                    let dependencyHash = WorkshopPolicy.dependencyHash(for: card, in: value)
                    let version = WorkshopLockVersion(id: UUID(), number: card.versions.count + 1,
                        title: card.title, text: card.draft, episodeOrdinal: card.episodeOrdinal,
                        dependencyHash: dependencyHash,
                        contentHash: LockedBundleStore.hash(card.title + "|\(card.episodeOrdinal)|" + card.draft + dependencyHash),
                        createdAt: .now)
                    value.cards[index].versions.append(version)
                    value.cards[index].activeLockID = version.id
                    value.cards[index].migratedDependencyHash = nil
                }
            }
            value.lastAppliedCardRevisionID = batch.id
            WorkshopRevisionPolicy.recordChanges(before: before, after: &value)
            // Keep the source change pending for unselected targets. Only this
            // reviewed group is acknowledged; a later edit invalidates its hash.
            let acknowledgedIDs = Set(batch.sourceIDs + batch.items.map(\.id))
            let hashes = Dictionary(uniqueKeysWithValues: value.cards.filter {
                acknowledgedIDs.contains($0.id) && !$0.archived
            }.map { ($0.id, WorkshopCardSnapshot($0).contentHash) })
            if let indices = value.revisionChanges?.indices {
                for index in indices where acknowledgedIDs.contains(value.revisionChanges![index].id) {
                    var resolved = value.revisionChanges![index].resolvedTargetHashes ?? [:]
                    resolved.merge(hashes) { _, new in new }
                    value.revisionChanges?[index].resolvedTargetHashes = resolved
                }
            }
            if batch.isDirectionChange {
                let decision = WorkshopDirectionDecision(id: batch.id, instruction: batch.instruction,
                    sourceIDs: batch.sourceIDs, outcome: .adopted, createdAt: .now)
                var decisions = value.directionDecisions ?? []
                if !decisions.contains(where: { $0.id == decision.id }) { decisions.append(decision) }
                value.directionDecisions = decisions
            }
        }
        // The workspace receipt repairs a crash between these two atomic files.
        do {
            try saveCardRevision { value in
                value.status = .applied
                for index in value.items.indices { value.items[index].status = .applied }
            }
        } catch {
            revisionBatch?.status = .applied
            if let indices = revisionBatch?.items.indices {
                for index in indices { revisionBatch?.items[index].status = .applied }
            }
            revisionError = "卡片已经采用，但任务状态暂未保存；重新打开项目时将根据采用记录恢复。\(error.localizedDescription)"
        }
        revisionStatus = batch.isDirectionChange && lockAfterApplying
            ? "整批已采用并重新锁定；锁定历史保留。"
            : "整批已采用到卡片草案；锁定历史保留，不自动锁定新稿。"
    }

    func discardCardRevision() throws {
        guard !optimizingCards else { throw WorkbenchError.message("请先暂停后台任务。") }
        guard let batch = revisionBatch else { return }
        try WorkshopRevisionStore.archive(batch, store: store)
        revisionBatch = nil; revisionError = ""; revisionStatus = ""
    }

    func keepOriginalDirectionChange() throws {
        guard !optimizingCards, let batch = revisionBatch, batch.isDirectionChange,
              batch.status != .applied else { return }
        if document.directionDecisions?.contains(where: { $0.id == batch.id && $0.outcome == .keptOriginal }) == true {
            guard let persisted = try WorkshopRevisionStore.load(store, projectID: document.projectID), persisted.id == batch.id else {
                throw WorkbenchError.message("已记录保留原方向，但批次记录不存在。")
            }
            try WorkshopRevisionStore.archive(persisted, store: store)
            revisionBatch = nil; revisionError = ""; revisionStatus = "已保留原方向。"
            return
        }
        // A rejection is still an author decision about this exact proposal;
        // refuse it after the underlying cards or evidence became stale.
        try requireCurrentCardRevision()
        if !(document.directionDecisions?.contains(where: { $0.id == batch.id }) ?? false) {
            try change(recordRevisionChanges: false) { value in
                var decisions = value.directionDecisions ?? []
                if !decisions.contains(where: { $0.id == batch.id }) {
                    decisions.append(WorkshopDirectionDecision(id: batch.id, instruction: batch.instruction,
                        sourceIDs: batch.sourceIDs, outcome: .keptOriginal, createdAt: .now))
                    value.directionDecisions = decisions
                }
            }
        }
        try WorkshopRevisionStore.archive(batch, store: store)
        revisionBatch = nil; revisionError = ""; revisionStatus = "已保留原方向。"
    }

    private func hasCheckedReceipt(_ batch: WorkshopRevisionBatch, index: Int) -> Bool {
        guard batch.items.indices.contains(index) else { return false }
        if index < (batch.legacyReviewedCount ?? 0),
           let count = batch.legacyReviewedCount,
           count <= batch.items.count,
           batch.legacyCandidateHash == WorkshopRevisionBatch.candidateHash(Array(batch.items.prefix(count))),
           batch.legacyReview?.passed == true {
            return true
        }
        let item = batch.items[index]
        return batch.perItemReviews?[item.id]?.passed == true &&
            batch.perItemReviewHashes?[item.id] == WorkshopRevisionBatch.candidateHash([item]) &&
            batch.perItemReviews?[item.id]?.checkedCardIDs == [item.id]
    }

    private func contiguousCheckedCount(_ batch: WorkshopRevisionBatch) -> Int {
        batch.items.indices.prefix(while: { hasCheckedReceipt(batch, index: $0) }).count
    }

    private func providerLabels(_ client: any StoryAICompleting) -> (provider: String?, model: String?) {
        guard let deepSeek = client as? DeepSeekClient else { return (nil, nil) }
        return (deepSeek.configuration.provider.rawValue, deepSeek.configuration.model)
    }
}
