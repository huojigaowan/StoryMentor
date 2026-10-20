import Foundation
import Observation

nonisolated enum WorkshopStore {
    static let path = "workshop/workspace.json"
    static func existing(_ store: LockedBundleStore) throws -> StoryWorkshop? {
        guard FileManager.default.fileExists(atPath: try store.url(path).path) else { return nil }
        var document = try JSONDecoder().decode(StoryWorkshop.self, from: Data(contentsOf: store.url(path)))
        document.legacyFingerprint = try LockedBundleStore.hash(store.injection().text)
        try validate(document)
        let upgraded = WorkshopMigration.upgrade(document)
        try validate(upgraded)
        return upgraded
    }
    static func validate(_ document: StoryWorkshop) throws {
        guard (1...2).contains(document.schemaVersion), document.revision >= 0,
              (1...120).contains(document.spec.episodeCount),
              (30...600).contains(document.spec.targetDurationSeconds),
              (100...8000).contains(document.spec.targetBodyCharacters),
              Set(document.cards.map(\.id)).count == document.cards.count else {
            throw WorkbenchError.message("共创工作区结构无效，请保留文件并从备份恢复。")
        }
        try WorkshopPolicy.validateLinks(document)
        if let changes = document.revisionChanges {
            guard Set(changes.map(\.id)).count == changes.count,
                  changes.allSatisfy({ $0.before.cardID == $0.after.cardID && $0.after.area != .manuscript }) else {
                throw WorkbenchError.message("卡片变更记录无效，请保留项目文件。")
            }
        }
        if let refinement = document.refinement {
            guard !refinement.cardIDs.isEmpty, Set(refinement.cardIDs).count == refinement.cardIDs.count,
                  !refinement.sourceHash.isEmpty,
                  refinement.cardIDs.allSatisfy({ id in document.cards.contains { $0.id == id && $0.area != .manuscript } }) else {
                throw WorkbenchError.message("导入稿审核清单损坏，请保留文件并从备份恢复。")
            }
        }
        for card in document.cards {
            guard (1...120).contains(card.episodeOrdinal),
                  Set(card.versions.map(\.id)).count == card.versions.count,
                  card.versions.map(\.number) == Array(1..<(card.versions.count + 1)),
                  card.activeLockID == nil || card.lock != nil,
                  card.lock == nil || (card.lock?.text == card.draft && card.lock?.title == card.title && card.lock?.episodeOrdinal == card.episodeOrdinal) else {
                throw WorkbenchError.message("元素锁定版本损坏，已停止读取。")
            }
            for version in card.versions {
                guard version.contentHash == LockedBundleStore.hash(version.title + "|\(version.episodeOrdinal)|" + version.text + version.dependencyHash) else {
                    throw WorkbenchError.message("历史锁定原文被外部改动，已停止读取。")
                }
            }
        }
    }
    static func save(_ document: StoryWorkshop, store: LockedBundleStore, expectedRevision: Int?) throws {
        try validate(document)
        let existing = try existing(store)
        guard existing?.revision == expectedRevision else {
            throw WorkbenchError.message("另一处修改了共创资料，请重新载入后继续。")
        }
        try WorkshopGlobalPolicy.validateTransition(from: existing, to: document)
        if let raw = try? store.read(path),
           let old = try? JSONDecoder().decode(StoryWorkshop.self, from: Data(raw.utf8)), old.schemaVersion == 1 {
            let backup = "workshop/workspace-v1-backup.json"
            if !FileManager.default.fileExists(atPath: try store.url(backup).path) { try store.write(raw, to: backup) }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(document), as: UTF8.self), to: path)
    }
}

@Observable @MainActor
final class WorkshopSession {
    private(set) var document: StoryWorkshop
    let store: LockedBundleStore
    private(set) var busyCardID: UUID?
    private(set) var generatingEpisodes = false
    private(set) var analyzingScript = false
    private(set) var analysisProgress = ""
    private(set) var analysisSummary = ""
    private(set) var completedEpisodeOrdinals: [Int] = []
    private(set) var requestedEpisodeOrdinals: [Int] = []
    private(set) var reviewSourceTexts: [Int: String] = [:]
    private(set) var reviewRevision = 0
    var error = ""
    var status = ""
    private(set) var statusCardID: UUID?
    var revisionBatch: WorkshopRevisionBatch?
    var optimizingCards = false
    var revisionStatus = ""
    var revisionError = ""
    @ObservationIgnored var revisionWorker: Task<Void, Never>?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var analysisClient: (any StoryAICompleting)?
    @ObservationIgnored private var cancellingAnalysis = false

    init(projectID: UUID, store: LockedBundleStore) throws {
        self.store = store
        if let saved = try WorkshopStore.existing(store) {
            guard saved.projectID == projectID else { throw WorkbenchError.message("共创资料不属于当前项目。") }
            document = saved
        } else {
            document = StoryWorkshop(projectID: projectID, spec: try SeriesPlanPolicy.spec(store))
            document.legacyFingerprint = try LockedBundleStore.hash(store.injection().text)
        }
        do { try restoreCardRevision() }
        catch { revisionError = "关联优化任务无法读取，原卡片保留：\(error.localizedDescription)" }
    }
    func card(_ id: UUID?) -> WorkshopCard? { document.cards.first { $0.id == id } }
    var busy: Bool { busyCardID != nil || generatingEpisodes || analyzingScript || optimizingCards }

    var refinementPendingCards: [WorkshopCard] {
        let ids = Set(document.refinement?.cardIDs ?? [])
        return document.cards.filter { ids.contains($0.id) && ($0.archived || WorkshopPolicy.state(of: $0, in: document) != .locked) }
    }

    var analysisIncomplete: Bool { document.refinement?.isComplete == false }
    var analysisSavedCardCount: Int { document.refinement?.cardIDs.count ?? 0 }

    func analysisCoverageSummary(episodeOrdinals: [Int]) -> String {
        let ids = Set(document.refinement?.cardIDs ?? [])
        return WorkshopScriptAnalysis.coverageSummary(
            cards: document.cards.filter { ids.contains($0.id) && !$0.archived },
            episodeOrdinals: episodeOrdinals)
    }

    func analyzeImportedScript(client: any StoryAICompleting, newConversation: Bool = false) {
        guard !busy else { return }
        let source: String
        let fileName: String
        do {
            try reload()
            source = try store.read("research/source.md")
            fileName = try store.read("research/source-name.txt")
            guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkbenchError.message("请先导入需要打磨的剧本。")
            }
            let oldIDs = Set(document.refinement?.cardIDs ?? [])
            let sourceHash = LockedBundleStore.hash(source)
            let resumableJob = (try? GeminiImportJobClient.load(store))?.sourceHash == sourceHash
            if resumableJob, !newConversation, let transport = client as? DeepSeekClient,
               transport.configuration.provider != .geminiWeb {
                throw WorkbenchError.message("原拆解任务由 Gemini 执行。已保存的卡片与回复保留；请切回 Gemini 继续读取原会话，或选择新一轮分析后使用当前服务。卡片修订批次可直接切换服务续跑。")
            }
            let sameUnfinishedSource = document.refinement?.isComplete == false &&
                document.refinement?.sourceHash == sourceHash && resumableJob
            guard newConversation
                ? !document.cards.contains(where: { oldIDs.contains($0.id) && $0.lock != nil })
                : (sameUnfinishedSource || !document.cards.contains(where: { oldIDs.contains($0.id) && $0.lock != nil })) else {
                throw WorkbenchError.message("上次拆解已有锁定卡片。请先完成本轮打磨；若要重新拆解，请手动解锁上次拆解卡片，已有内容会归档保留。")
            }
            if newConversation { try GeminiImportJobClient.archiveForNewAnalysis(store: store) }
        } catch { self.error = error.localizedDescription; return }
        let sourceHash = LockedBundleStore.hash(source)
        let resumableJob = (try? GeminiImportJobClient.load(store))?.sourceHash == sourceHash
        let analysisID = !newConversation && document.refinement?.isComplete == false && document.refinement?.sourceHash == sourceHash && resumableJob
            ? (document.refinement?.analysisID ?? UUID()) : UUID()
        analysisClient = client
        cancellingAnalysis = false
        analyzingScript = true; error = ""; analysisSummary = ""; analysisProgress = "准备分析完整导入稿…"
        job = Task { @MainActor [self] in
            defer { analyzingScript = false; job = nil; analysisClient = nil }
            do {
                let imported = ScriptIntake.analyze(fileName: fileName, text: source)
                let cards = try await WorkshopScriptAnalysis.analyze(document: imported, store: store,
                    client: client,
                    onCards: { [weak self] partial, warnings in
                        guard let self else { return }
                        try self.applyImportedAnalysisIncrement(partial,
                            sourceHash: LockedBundleStore.hash(imported.text), fileName: fileName,
                            episodeCount: imported.parts.map(\.ordinal).max() ?? 1,
                            analysisID: analysisID, isComplete: false)
                        self.analysisProgress = "已落盘 \(self.analysisSavedCardCount) 张卡片，继续分析…"
                        if !warnings.isEmpty { self.analysisProgress += "（\(warnings.count) 条待确认）" }
                    }, progress: { [weak self] progress in
                        self?.analysisProgress = progress.phase
                    })
                try Task.checkCancellation()
                guard (try store.read("research/source.md")) == source else {
                    throw WorkbenchError.message("分析期间原稿已变化；已保存的部分卡片保留，本批未完成。")
                }
                try applyImportedAnalysis(cards, sourceHash: LockedBundleStore.hash(imported.text), fileName: fileName,
                    episodeCount: imported.parts.map(\.ordinal).max() ?? 1, analysisID: analysisID)
                analysisSummary = "已拆解为 \(cards.count) 条资料，覆盖全部 \(WorkshopArea.legacyAnalysisAreas.count) 类。可以在资料页逐条修改。"
                analysisProgress = "拆解完成"
            } catch is CancellationError {
                analysisProgress = "已停止分析，已保存的部分卡片仍保留；本批尚未完成。"
            } catch {
                self.error = error.localizedDescription
                analysisProgress = refinementPendingCards.isEmpty ? "拆解未完成" : "拆解未完成，已保存部分卡片；本批尚未完成。"
            }
        }
    }

    /// Restores a provider response already saved by the transport journal.
    /// This never starts a new model request. A complete saved response must pass
    /// the same whole-source validator before the batch can be marked complete.
    func restoreSavedAnalysis(client: any StoryAICompleting) {
        guard !busy else { return }
        let source: String
        let fileName: String
        do {
            try reload()
            source = try store.read("research/source.md")
            fileName = try store.read("research/source-name.txt")
            guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WorkbenchError.message("请先导入需要打磨的剧本。")
            }
        } catch { self.error = error.localizedDescription; return }
        let sourceHash = LockedBundleStore.hash(source)
        let analysisID = document.refinement?.sourceHash == sourceHash
            ? (document.refinement?.analysisID ?? UUID()) : UUID()
        analyzingScript = true; error = ""; analysisSummary = ""; analysisProgress = "读取已保存分析…"
        job = Task { @MainActor [self] in
            defer { analyzingScript = false; job = nil }
            do {
                guard let deepSeek = client as? DeepSeekClient else {
                    throw WorkbenchError.message("当前 AI 客户端不支持读取已保存分析。")
                }
                let raw = try await deepSeek.savedImportedAnalysis(store: store)
                guard (try store.read("research/source.md")) == source else {
                    throw WorkbenchError.message("读取期间原稿已变化，请重新导入后再恢复。")
                }
                try restoreImportedAnalysis(raw: raw, source: source, fileName: fileName, analysisID: analysisID)
            } catch is CancellationError {
                analysisProgress = "已停止读取，已保存的部分卡片仍保留。"
            } catch {
                self.error = error.localizedDescription
                analysisProgress = "读取已保存分析失败"
            }
        }
    }

    func restoreImportedAnalysis(raw: String, source: String, fileName: String, analysisID: UUID) throws {
        let imported = ScriptIntake.analyze(fileName: fileName, text: source)
        let sourceHash = LockedBundleStore.hash(imported.text)
        let episodeCount = imported.parts.map(\.ordinal).max() ?? 1
        let completeCards: [WorkshopCard]?
        let validationError: String
        do {
            completeCards = try WorkshopScriptAnalysis.validatedCards(raw: raw, document: imported)
            validationError = ""
        } catch {
            completeCards = nil
            validationError = error.localizedDescription
        }
        if let completeCards {
            try applyImportedAnalysis(completeCards, sourceHash: sourceHash, fileName: fileName,
                episodeCount: episodeCount, analysisID: analysisID)
            analysisSummary = "已恢复 \(completeCards.count) 张卡片，全部模板和 \(episodeCount) 集的分集方案、场景卡片均通过校验。请逐项审核后锁定。"
            analysisProgress = "已保存分析校验完成"
            error = ""
            return
        }
        // Reading an older partial must never downgrade an already verified
        // batch or replace the author's edits and locks with stale content.
        guard !(document.refinement?.sourceHash == sourceHash && document.refinement?.isComplete != false) else {
            throw WorkbenchError.message("此次保存的回复不完整，已保留当前完成批次。\(validationError)")
        }
        let snapshot = try WorkshopScriptAnalysis.partialCards(raw: raw, document: imported)
        guard !snapshot.cards.isEmpty else {
            throw WorkbenchError.message("已保存响应中没有可恢复的完整卡片。\(validationError)")
        }
        try applyImportedAnalysisIncrement(snapshot.cards, sourceHash: sourceHash, fileName: fileName,
            episodeCount: episodeCount, analysisID: analysisID, isComplete: false)
        let coverage = analysisCoverageSummary(episodeOrdinals: imported.parts.map(\.ordinal))
        analysisSummary = ""
        analysisProgress = "已恢复 \(analysisSavedCardCount) 张卡片；本批尚未完成。\n\(coverage)"
        let diagnostic = ([validationError, coverage] + snapshot.warnings).joined(separator: "\n")
        try store.write(diagnostic, to: "research/import-analysis-last-error.txt")
        error = validationError
    }

    func applyImportedAnalysis(_ cards: [WorkshopCard], sourceHash: String, fileName: String, episodeCount: Int,
                                analysisID: UUID? = nil) throws {
        guard (1...120).contains(episodeCount), !cards.isEmpty,
              Set(WorkshopArea.legacyAnalysisAreas).isSubset(of: Set(cards.map(\.area))),
              !cards.contains(where: { $0.area == .manuscript }),
              cards.allSatisfy({ $0.activeLockID == nil && !$0.archived && $0.sourceTextHash == sourceHash && !$0.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              [WorkshopArea.outline, .scenes].allSatisfy({ area in
                  let episodes = cards.filter { $0.area == area }.map(\.episodeOrdinal)
                  return episodes.count == episodeCount && Set(episodes) == Set(1...episodeCount)
              }) else {
            throw WorkbenchError.message("拆解结果不完整，未写入节拍板。")
        }
        try applyImportedAnalysisIncrement(cards, sourceHash: sourceHash, fileName: fileName,
            episodeCount: episodeCount, analysisID: analysisID ?? UUID(), isComplete: true)
    }

    func applyImportedAnalysisIncrement(_ cards: [WorkshopCard], sourceHash: String, fileName: String,
                                        episodeCount: Int, analysisID: UUID, isComplete: Bool) throws {
        guard (1...120).contains(episodeCount), !cards.isEmpty,
              cards.allSatisfy({ $0.activeLockID == nil && !$0.archived && $0.sourceTextHash == sourceHash && !$0.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw WorkbenchError.message("拆解结果不完整，未写入节拍板。")
        }
        try change(recordRevisionChanges: false) { value in
            let oldIDs = Set(value.refinement?.cardIDs ?? [])
            let sameBatch = value.refinement?.sourceHash == sourceHash && value.refinement?.analysisID == analysisID
            guard sameBatch || !value.cards.contains(where: { oldIDs.contains($0.id) && $0.lock != nil }) else {
                throw WorkbenchError.message("已有拆解卡片被锁定，请先手动解锁后再重新拆解。")
            }
            if !sameBatch {
                for index in value.cards.indices where oldIDs.contains(value.cards[index].id) { value.cards[index].archived = true }
            }
            var batchIDs = sameBatch ? oldIDs : []
            var baselineHashes = sameBatch ? (value.refinement?.baselineHashes ?? [:]) : [:]
            if sameBatch, value.refinement?.baselineHashes != nil {
                // Older versions accidentally added archived IDs from a prior
                // batch on the second cumulative snapshot. They have no baseline
                // in this batch and must not count as recovered current cards.
                batchIDs = Set(batchIDs.filter { id in
                    baselineHashes[id] != nil || value.cards.contains { $0.id == id && !$0.archived }
                })
            }
            func canReuse(_ existing: WorkshopCard) -> Bool {
                !existing.archived || (sameBatch && oldIDs.contains(existing.id) &&
                    (baselineHashes[existing.id] != nil || value.refinement?.baselineHashes == nil))
            }
            for card in cards {
                let existingByID = value.cards.first { $0.id == card.id && canReuse($0) }
                let semanticMatch = existingByID ?? value.cards.first { existing in
                    canReuse(existing) && existing.sourceTextHash == sourceHash && existing.area == card.area &&
                    existing.episodeOrdinal == card.episodeOrdinal && existing.title.simplifiedChinese == card.title.simplifiedChinese
                }
                if let semanticMatch {
                    if sameBatch, !semanticMatch.archived, semanticMatch.activeLockID == nil,
                       baselineHashes[semanticMatch.id] == cardBaseline(semanticMatch) {
                        var replacement = card
                        replacement.id = semanticMatch.id
                        replacement.messages = semanticMatch.messages
                        replacement.links = semanticMatch.links
                        replacement.proposal = semanticMatch.proposal
                        replacement.proposalFingerprint = semanticMatch.proposalFingerprint
                        if let index = value.cards.firstIndex(where: { $0.id == semanticMatch.id }) { value.cards[index] = replacement }
                        baselineHashes[semanticMatch.id] = cardBaseline(replacement)
                    }
                    batchIDs.insert(semanticMatch.id)
                } else {
                    var inserted = card
                    if value.cards.contains(where: { $0.id == card.id }) { inserted.id = UUID() }
                    value.cards.append(inserted)
                    batchIDs.insert(inserted.id)
                    baselineHashes[inserted.id] = cardBaseline(inserted)
                }
            }
            let existingEpisode = value.cards.filter { !$0.archived && $0.area.usesEpisode }.map(\.episodeOrdinal).max() ?? 1
            value.spec.episodeCount = max(existingEpisode, episodeCount)
            value.refinement = WorkshopRefinement(cardIDs: Array(batchIDs), sourceHash: sourceHash,
                fileName: fileName, createdAt: sameBatch ? (value.refinement?.createdAt ?? .now) : .now,
                isComplete: isComplete, analysisID: analysisID, baselineHashes: baselineHashes)
        }
    }

    private func cardBaseline(_ card: WorkshopCard) -> String {
        LockedBundleStore.hash(card.title + "|" + String(card.episodeOrdinal) + "|" + card.draft)
    }

    func reload() throws {
        if let saved = try WorkshopStore.existing(store) {
            guard saved.projectID == document.projectID else { throw WorkbenchError.message("共创资料不属于当前项目。") }
            document = saved
        }
        error = ""
    }
    func change(recordRevisionChanges: Bool = true, _ update: (inout StoryWorkshop) throws -> Void) throws {
        let legacyHash = try LockedBundleStore.hash(store.injection().text)
        guard legacyHash == document.legacyFingerprint else {
            document.legacyFingerprint = legacyHash
            throw WorkbenchError.message("历史锁定设定已变化，请复核受影响的共创元素。")
        }
        var next = document
        try update(&next)
        if recordRevisionChanges { WorkshopRevisionPolicy.recordChanges(before: document, after: &next) }
        next.revision += 1
        let hasFile = FileManager.default.fileExists(atPath: try store.url(WorkshopStore.path).path)
        try WorkshopStore.save(next, store: store, expectedRevision: hasFile ? document.revision : nil)
        document = next
    }
    @discardableResult
    func add(_ area: WorkshopArea, ordinal: Int = 1, sourceText: String = "") throws -> UUID {
        if area.usesEpisode {
            guard (1...document.spec.episodeCount).contains(ordinal) else { throw WorkbenchError.message("集号超出项目规格。") }
        }
        if area == .manuscript {
            guard !document.cards(in: area).contains(where: { $0.episodeOrdinal == ordinal }) else { throw WorkbenchError.message("这一集已有元素，请选择已有项继续。") }
        }
        let number = document.cards(in: area).count + 1
        let title = area == .manuscript ? "第\(ordinal)集" : (area.usesEpisode ? "第\(ordinal)集 · \(area.itemName) \(number)" : "\(area.itemName) \(number)")
        var card = WorkshopCard(area: area, title: title, episodeOrdinal: ordinal)
        if area == .manuscript { card.sourceTextHash = LockedBundleStore.hash(sourceText) }
        try change { $0.cards.append(card) }
        return card.id
    }
    func edit(_ id: UUID, title: String? = nil, text: String? = nil, ordinal: Int? = nil, sourceText: String? = nil) throws {
        try change { document in
            guard let index = document.cards.firstIndex(where: { $0.id == id }), document.cards[index].activeLockID == nil else {
                throw WorkbenchError.message("这个元素已锁定，请先手动解锁。")
            }
            if let ordinal {
                guard (1...document.spec.episodeCount).contains(ordinal) else { throw WorkbenchError.message("集号超出项目规格。") }
                if document.cards[index].area == .manuscript {
                    guard !document.cards(in: document.cards[index].area).contains(where: { $0.id != id && $0.episodeOrdinal == ordinal }) else {
                        throw WorkbenchError.message("这一集已有元素，不能使用重复集号。")
                    }
                }
                document.cards[index].episodeOrdinal = ordinal
                if let sourceText { document.cards[index].sourceTextHash = LockedBundleStore.hash(sourceText) }
            }
            if let title { document.cards[index].title = title }
            if let text { document.cards[index].draft = text }
            document.cards[index].updatedAt = .now
        }
    }
    func setLinks(_ id: UUID, links: [WorkshopLink]) throws {
        try change { document in
            guard let index = document.cards.firstIndex(where: { $0.id == id }), document.cards[index].activeLockID == nil else {
                throw WorkbenchError.message("请先手动解锁，再修改关联依据。")
            }
            document.cards[index].links = links
            document.cards[index].proposal = nil
            document.cards[index].proposalFingerprint = nil
            document.cards[index].updatedAt = .now
            try WorkshopPolicy.validateLinks(document)
        }
    }
    func lock(_ id: UUID) throws {
        guard let current = card(id) else { throw WorkbenchError.message("元素不存在。") }
        if WorkshopGlobalPolicy.isFinalized(current) {
            guard WorkshopPolicy.state(of: current, in: document) == .locked else {
                throw WorkbenchError.message("全局前提“\(current.title)”的依据已变化，请先修复或重新确认依据；根卡内容不会自动改写。")
            }
            statusCardID = id
            status = "这一项已经全局定案，当前锁定版本未改变。"
            return
        }
        try change { document in
            guard let index = document.cards.firstIndex(where: { $0.id == id }) else { throw WorkbenchError.message("元素不存在。") }
            let card = document.cards[index]
            try WorkshopPolicy.requireReady(card, in: document)
            if WorkshopGlobalPolicy.isGlobal(area: card.area) {
                try WorkshopGlobalPolicy.validateBasisForNewLock(card, in: document)
            }
            guard !card.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !card.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  card.draft != card.area.template else { throw WorkbenchError.message("请先写出并审阅实际草案，空白表格不能锁定。") }
            if card.area == .manuscript { try WorkshopAIService.validateManuscript(card.draft, card: card, spec: document.spec) }
            let dependencyHash = WorkshopPolicy.dependencyHash(for: card, in: document)
            let version = WorkshopLockVersion(id: UUID(), number: card.versions.count + 1, title: card.title,
                text: card.draft, episodeOrdinal: card.episodeOrdinal,
                dependencyHash: dependencyHash,
                contentHash: LockedBundleStore.hash(card.title + "|\(card.episodeOrdinal)|" + card.draft + dependencyHash), createdAt: .now)
            document.cards[index].versions.append(version)
            document.cards[index].activeLockID = version.id
            document.cards[index].migratedDependencyHash = nil
            document.cards[index].proposal = nil
            document.cards[index].proposalFingerprint = nil
        }
        statusCardID = id
        status = "已确认并锁定。AI 后续会遵守这一版。"
    }
    func unlock(_ id: UUID) throws {
        try change { document in
            guard let index = document.cards.firstIndex(where: { $0.id == id }) else { return }
            try WorkshopGlobalPolicy.requireMutable(document.cards[index])
            document.cards[index].activeLockID = nil
            document.cards[index].proposal = nil
            document.cards[index].proposalFingerprint = nil
        }
        statusCardID = id
        status = "已手动解锁，历史版本仍保留。引用它作为依据的元素需要复核。"
    }
    /// 资料 has no locks any more: an entry is simply its current version.
    /// Cards locked before become ordinary entries holding the text they were
    /// locked with, and their lock versions stay as history. The file as it
    /// was is copied aside once. Episode manuscripts are not 资料 and keep
    /// their own rules. Returns whether anything changed.
    @discardableResult func retireMaterialLocks() throws -> Bool {
        guard document.cards.contains(where: { $0.area != .manuscript && $0.activeLockID != nil }) else { return false }
        let backup = "workshop/workspace-before-retiring-locks.json"
        if !FileManager.default.fileExists(atPath: try store.url(backup).path), let saved = try? store.read(WorkshopStore.path) {
            try store.write(saved, to: backup)
        }
        func retire(_ document: inout StoryWorkshop) {
            for index in document.cards.indices where document.cards[index].area != .manuscript {
                let card = document.cards[index]
                guard card.activeLockID != nil else { continue }
                document.cards[index].draft = card.lock?.text ?? card.draft
                document.cards[index].activeLockID = nil
                document.cards[index].migratedDependencyHash = nil
                document.cards[index].proposal = nil
                document.cards[index].proposalFingerprint = nil
            }
        }
        do {
            try change(recordRevisionChanges: false, retire)
        } catch let error as WorkbenchError where error.errorDescription?.contains("历史锁定设定已变化") == true {
            // change() adopts the new fingerprint before refusing, so a second try goes through.
            try change(recordRevisionChanges: false, retire)
        }
        return true
    }
    func replaceDraft(_ id: UUID, text: String, sourceText: String) throws {
        try change { document in
            guard let index = document.cards.firstIndex(where: { $0.id == id }), document.cards[index].activeLockID == nil else {
                throw WorkbenchError.message("这一集已锁定，请先手动解锁。")
            }
            document.cards[index].draft = text
            document.cards[index].proposal = nil
            document.cards[index].proposalFingerprint = nil
            document.cards[index].sourceTextHash = LockedBundleStore.hash(sourceText)
            document.cards[index].updatedAt = .now
        }
    }

    func applyProposal(_ id: UUID) throws {
        try change { document in
            guard let index = document.cards.firstIndex(where: { $0.id == id }) else { return }
            let card = document.cards[index]
            let currentFingerprint = WorkshopPolicy.fingerprint(card, in: document)
                + "|board:" + (try PromptAssembler.beatBoardContext(store: store).fingerprint)
            guard card.activeLockID == nil, let proposal = card.proposal,
                  card.proposalFingerprint == currentFingerprint else {
                throw WorkbenchError.message("草案或已锁设定已变化，请重新整理 AI 提案。")
            }
            document.cards[index].draft = proposal
            document.cards[index].proposal = nil
            document.cards[index].proposalFingerprint = nil
        }
        statusCardID = id
        status = "已放入草案。请审阅，再决定是否锁定。"
    }
    func saveSpec(_ spec: SeriesPlanSpec) throws {
        try change { document in
            guard (1...120).contains(spec.episodeCount), (30...600).contains(spec.targetDurationSeconds),
                  (100...8000).contains(spec.targetBodyCharacters),
                  spec.budgetUSDText.isEmpty || (spec.budgetUSD != nil && (spec.budgetUSD ?? 0) >= 0),
                  document.cards.filter({ $0.area.usesEpisode && !$0.archived }).allSatisfy({ $0.episodeOrdinal <= spec.episodeCount }) else {
                throw WorkbenchError.message("规格无效，或集数小于已有分集。")
            }
            document.spec = spec
        }
    }
    @discardableResult
    func prepareEpisode(_ ordinal: Int, sourceText: String = "") throws -> UUID {
        if let card = document.cards(in: .manuscript).first(where: { $0.episodeOrdinal == ordinal }) { return card.id }
        let id = try add(.manuscript, ordinal: ordinal, sourceText: sourceText)
        if !sourceText.isEmpty { try edit(id, text: sourceText) }
        return id
    }

    func start(_ id: UUID, message: String, drafting: Bool, sourceText: String, client: any StoryAICompleting,
               sourceTexts: [Int: String]? = nil, reviewClient: (any StoryAICompleting)? = nil) {
        guard !busy else { return }
        if card(id)?.area == .manuscript, drafting {
            do { try WorkshopEpisodePolicy.requireRefinementReviewed(document) }
            catch { self.error = error.localizedDescription; return }
        }
        if let sourceTexts { reviewSourceTexts = sourceTexts }
        busyCardID = id; statusCardID = id; error = ""
        status = drafting ? "正在写草案…" : "正在处理本次讨论…"
        job = Task { @MainActor in
            defer { busyCardID = nil; job = nil }
            do {
                let hasNewProposal = try await performRequest(id, message: message, drafting: drafting, sourceText: sourceText, client: client)
                if hasNewProposal, let card = card(id), card.area == .manuscript, let proposal = card.proposal {
                    status = "正在检查修订稿剧情…"
                    try await reviewEpisode(id, text: proposal, sourceTexts: reviewSourceTexts, client: reviewClient ?? client)
                }
            }
            catch is CancellationError { status = "已停止，已有内容已保存。" }
            catch { self.error = error.localizedDescription; status = "" }
        }
    }

    /// Generates only the chosen ordinals. Each episode is saved before calling
    /// the API for the next; failure/cancellation keeps all completed drafts.
    func generateEpisodes(_ ordinals: [Int], sourceTexts: [Int: String], client: any StoryAICompleting, reviewClient: (any StoryAICompleting)? = nil) {
        guard !busy else { return }
        let selected = Array(Set(ordinals)).sorted()
        guard !selected.isEmpty else { error = "请先选择要生成的集数。"; return }
        do {
            try reload()
            for ordinal in selected {
                _ = try WorkshopEpisodePolicy.basis(for: ordinal, document: document, store: store)
                if let card = document.cards(in: .manuscript).first(where: { $0.episodeOrdinal == ordinal }) {
                    guard card.activeLockID == nil else { throw WorkbenchError.message("第\(ordinal)集已锁定，请先由你手动解锁。") }
                    try WorkshopPolicy.requireReady(card, in: document)
                }
            }
        } catch { self.error = error.localizedDescription; return }
        let boardFingerprint: String
        do { boardFingerprint = try PromptAssembler.beatBoardContext(store: store).fingerprint }
        catch { self.error = error.localizedDescription; return }
        guard WorkshopEpisodePolicy.begin(document.projectID) else { error = "此项目已有分集生成任务正在运行。"; return }
        reviewSourceTexts = sourceTexts
        let snapshot = WorkshopEpisodePolicy.snapshot(document)
        generatingEpisodes = true; completedEpisodeOrdinals = []; requestedEpisodeOrdinals = selected; error = ""
        job = Task { @MainActor in
            defer {
                WorkshopEpisodePolicy.finish(document.projectID)
                generatingEpisodes = false; busyCardID = nil; job = nil
            }
            do {
                for ordinal in selected {
                    try Task.checkCancellation()
                    try reload()
                    guard WorkshopEpisodePolicy.snapshot(document) == snapshot else {
                        throw WorkbenchError.message("锁定资料或篇幅要求已变化，任务已停下。已完成的分集仍保留。")
                    }
                    guard try PromptAssembler.beatBoardContext(store: store).fingerprint == boardFingerprint else {
                        throw WorkbenchError.message("节拍板在生成期间发生变化，任务已停下。已完成的分集仍保留。")
                    }
                    let basis = try WorkshopEpisodePolicy.basis(for: ordinal, document: document, store: store)
                    let id = try prepareEpisode(ordinal, sourceText: sourceTexts[ordinal] ?? "")
                    guard let current = card(id), current.activeLockID == nil else { throw WorkbenchError.message("请先手动解锁第\(ordinal)集。") }
                    var links = current.links
                    for sourceID in basis.sourceIDs {
                        links.removeAll { $0.sourceID == sourceID }
                        links.append(.init(sourceID: sourceID, role: .basis))
                    }
                    if let previous = document.cards(in: .manuscript).first(where: { $0.episodeOrdinal == ordinal - 1 }),
                       !links.contains(where: { $0.sourceID == previous.id }) {
                        links.append(.init(sourceID: previous.id, role: .related))
                    }
                    if links != current.links { try setLinks(id, links: links) }
                    try change { value in
                        if let index = value.cards.firstIndex(where: { $0.id == id }) { value.cards[index].usesLegacyContext = true }
                    }
                    busyCardID = id; statusCardID = id; status = "正在生成第\(ordinal)集（\(completedEpisodeOrdinals.count + 1)/\(selected.count)）…"
                    let before = self.card(id)?.draft ?? ""
                    try await performRequest(id, message: "根据已锁故事前提、大纲和关键设定，直接写第\(ordinal)集完整剧本。展开场景、动作和对白，不要求先逐场锁定。已有本集稿时生成新候选，不覆盖原稿。",
                        drafting: true, sourceText: sourceTexts[ordinal] ?? "", client: client,
                        extraInput: "旧锁定大纲切片（用于补充事实；与节拍板或已锁定事实冲突时先指出冲突，不自行裁决）：\n" + basis.outline + "\n前集编辑器正文（仅作衔接参考）：\n" + (sourceTexts[ordinal - 1] ?? "无"))
                    guard let result = card(id), !result.draft.isEmpty && (before.isEmpty || result.proposal != nil) else {
                        throw WorkbenchError.message("第\(ordinal)集尚需补充决定，请查看该集讨论。已完成内容已保留。")
                    }
                    completedEpisodeOrdinals.append(ordinal)
                }
                for ordinal in selected {
                    guard let card = document.cards(in: .manuscript).first(where: { $0.episodeOrdinal == ordinal }) else { continue }
                    statusCardID = card.id; busyCardID = card.id
                    status = "正在检查第\(ordinal)集剧情…"
                    try await reviewEpisode(card.id, text: card.proposal ?? card.draft, sourceTexts: sourceTexts, client: reviewClient ?? client)
                }
                status = "已生成所选 \(selected.count) 集并检查剧情；请逐集审阅检查结果。"
            } catch is CancellationError { status = "已停止，已完成 \(completedEpisodeOrdinals.count) 集并保存。" }
            catch { self.error = error.localizedDescription; status = "已完成 \(completedEpisodeOrdinals.count) 集，后续已暂停。" }
        }
    }

    @discardableResult
    private func performRequest(_ id: UUID, message: String, drafting: Bool, sourceText: String,
                                client: any StoryAICompleting, extraInput: String = "") async throws -> Bool {
        guard let initial = card(id) else { throw WorkbenchError.message("元素不存在。") }
        if drafting {
            guard initial.activeLockID == nil else { throw WorkbenchError.message("请先手动解锁，再整理新的草案。") }
            try WorkshopPolicy.requireReady(initial, in: document)
        }
        if initial.area == .manuscript, initial.activeLockID == nil {
            try change { value in
                if let index = value.cards.firstIndex(where: { $0.id == id }) { value.cards[index].sourceTextHash = LockedBundleStore.hash(sourceText) }
            }
        }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let userText = text.isEmpty && drafting ? "请根据我们已讨论的选择，整理这个元素的草案。" : text
        guard !userText.isEmpty else { return false }
        try change { value in
            if let index = value.cards.firstIndex(where: { $0.id == id }) { value.cards[index].messages.append(.init(role: "user", text: userText)) }
        }
        guard let sent = card(id) else { return false }
        let fingerprint = WorkshopPolicy.fingerprint(sent, in: document)
        let boardFingerprint = try PromptAssembler.beatBoardContext(store: store).fingerprint
        let requestFingerprint = fingerprint + "|board:" + boardFingerprint
        let legacyHash = try LockedBundleStore.hash(store.injection().text)
        let feedback = sent.area == .manuscript ? plotReceipt(sent, text: sent.proposal ?? sent.draft)?.report : nil
        let reviewInput = feedback.map { "\n本稿已有剧情检查结果（诊断供修稿参考，设定仍以已锁原文为准）：\n" + $0 } ?? ""
        let result = try await WorkshopAIService.respond(card: sent, document: document, drafting: drafting,
            store: store, client: client, extraInput: extraInput + reviewInput)
        try Task.checkCancellation()
        try reload()
        guard let current = card(id), WorkshopPolicy.fingerprint(current, in: document) == fingerprint else {
            throw WorkbenchError.message("请求期间草案或已锁设定发生变化，这次回复未写入。")
        }
        guard try LockedBundleStore.hash(store.injection().text) == legacyHash else {
            throw WorkbenchError.message("请求期间已锁设定发生变化，这次回复未写入。")
        }
        guard try PromptAssembler.beatBoardContext(store: store).fingerprint == boardFingerprint else {
            throw WorkbenchError.message("请求期间节拍板发生变化，这次回复未写入。")
        }
        let hasProposal = (drafting || current.area == .manuscript) && current.activeLockID == nil && !(result.proposal ?? "").isEmpty
        if hasProposal { try WorkshopPolicy.requireReady(current, in: document) }
        try change { value in
            guard let index = value.cards.firstIndex(where: { $0.id == id }) else { return }
            value.cards[index].messages.append(.init(role: "assistant", text: result.reply))
            if hasProposal, let proposal = result.proposal {
                if current.area == .manuscript && current.draft.isEmpty && drafting {
                    value.cards[index].draft = proposal
                    value.cards[index].proposal = nil
                    value.cards[index].proposalFingerprint = nil
                } else {
                    value.cards[index].proposal = proposal
                    value.cards[index].proposalFingerprint = requestFingerprint
                }
            }
        }
        status = hasProposal ? "本集草案或修订候选已保存，由你审阅。" : "讨论已保存。"
        return hasProposal
    }
    func plotReceipt(_ card: WorkshopCard, text: String) -> WorkshopPlotReceipt? {
        _ = reviewRevision
        return WorkshopPlotReviewService.receipt(card, text: text, document: document, store: store, sourceTexts: reviewSourceTexts)
    }
    func checkPlot(_ id: UUID, text: String, sourceTexts: [Int: String], client: any StoryAICompleting) {
        guard !busy else { return }
        busyCardID = id; statusCardID = id; error = ""; status = "正在检查本集剧情…"
        job = Task { @MainActor in
            defer { busyCardID = nil; job = nil }
            do { try await reviewEpisode(id, text: text, sourceTexts: sourceTexts, client: client) }
            catch is CancellationError { status = "检查已停止，当前稿保留。" }
            catch { self.error = error.localizedDescription; status = "检查未完成，不能视作通过。" }
        }
    }
    private func reviewEpisode(_ id: UUID, text: String, sourceTexts: [Int: String], client: any StoryAICompleting) async throws {
        try reload()
        guard let initial = card(id), initial.draft == text || initial.proposal == text else { throw WorkbenchError.message("待检查稿已变化，请重试。") }
        reviewSourceTexts = sourceTexts
        let result = try await WorkshopPlotReviewService.review(initial, text: text, document: document, store: store, sourceTexts: sourceTexts, client: client)
        try reload()
        reviewRevision += 1
        guard let current = card(id), current.draft == text || current.proposal == text,
              plotReceipt(current, text: text) != nil else { throw WorkbenchError.message("检查期间正文或依据已变化，请重查。") }
        status = result.review.passed ? "本稿剧情检查通过，仍需你审阅确认。" : "发现剧情问题／待确认事项，请查看检查结果；当前稿已保留。"
    }
    func stopDiscussion() { if !generatingEpisodes && !analyzingScript { stop() } }
    func stop() {
        let client = analysisClient
        job?.cancel()
        guard analyzingScript, !cancellingAnalysis else { return }
        cancellingAnalysis = true
        analysisProgress = "正在停止本地分析…"
        if let deepSeek = client as? DeepSeekClient {
            Task { @MainActor [self] in
                do {
                    try await deepSeek.cancelImportedAnalysis(store: store)
                    analysisProgress = "已停止分析，已保存的部分卡片仍保留。"
                } catch {
                    self.error = "本地已停止；远端取消失败，后台请求可能仍在运行：\(error.localizedDescription)"
                    analysisProgress = "本地已停止，远端状态未知。"
                }
                cancellingAnalysis = false
            }
        } else {
            cancellingAnalysis = false
        }
    }
    func archive(_ id: UUID, archived: Bool) throws {
        try change { document in
            guard let index = document.cards.firstIndex(where: { $0.id == id }), document.cards[index].activeLockID == nil else {
                throw WorkbenchError.message("请先手动解锁，再归档这个元素。")
            }
            try WorkshopGlobalPolicy.requireMutable(document.cards[index])
            let card = document.cards[index]
            if !archived {
                guard !card.area.usesEpisode || card.episodeOrdinal <= document.spec.episodeCount else { throw WorkbenchError.message("请先恢复足够的计划集数。") }
                if card.area == .manuscript {
                    guard !document.cards(in: card.area).contains(where: { $0.id != id && $0.episodeOrdinal == card.episodeOrdinal }) else {
                        throw WorkbenchError.message("已有同一项，请先归档现有项。")
                    }
                }
            }
            document.cards[index].archived = archived
        }
    }
    func noteAdopted(_ id: UUID, hash: String) throws {
        try change { document in
            if let index = document.cards.firstIndex(where: { $0.id == id }) { document.cards[index].adoptedTextHash = hash }
        }
    }
}
