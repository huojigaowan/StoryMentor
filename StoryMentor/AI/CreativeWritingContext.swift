import Foundation

/// Source coordinates are produced by the application, never by a model.
nonisolated struct CreativeEvidenceReference: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let documentID: UUID
    let title: String
    let range: CreativeTextRange
    let quote: String
    let note: String
    let sourceHash: String
}

nonisolated struct CreativeContextCoverage: Codable, Equatable, Sendable {
    let totalDocuments: Int
    let readDocuments: Int
    let completeDocuments: Int
    let excerptDocuments: Int
    let omittedDocuments: Int

    init(totalDocuments: Int = 0, readDocuments: Int = 0, completeDocuments: Int = 0,
         excerptDocuments: Int = 0, omittedDocuments: Int = 0) {
        self.totalDocuments = totalDocuments
        self.readDocuments = readDocuments
        self.completeDocuments = completeDocuments
        self.excerptDocuments = excerptDocuments
        self.omittedDocuments = omittedDocuments
    }

    var summary: String {
        "目录共 \(totalDocuments) 份正文：本轮上下文含全文 \(completeDocuments) 份、片段 \(excerptDocuments) 份，\(omittedDocuments) 份未包含。此范围不代表全剧检查通过。"
    }
}

/// Which 资料 one request carried. Locked entries that did not fit are named,
/// so the author can see which settings the model was not shown this time.
nonisolated struct CreativeMaterialCoverage: Codable, Equatable, Sendable {
    let bindingTotal: Int
    let bindingProvided: Int
    let referenceProvided: Int
    let omittedBindingTitles: [String]

    init(bindingTotal: Int = 0, bindingProvided: Int = 0, referenceProvided: Int = 0,
         omittedBindingTitles: [String] = []) {
        self.bindingTotal = bindingTotal
        self.bindingProvided = bindingProvided
        self.referenceProvided = referenceProvided
        self.omittedBindingTitles = omittedBindingTitles
    }
}

nonisolated struct CreativeContextExcerpt: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let documentID: UUID
    let title: String
    let range: CreativeTextRange
    let text: String
    let sourceHash: String

    init(source: CreativeDocumentSnapshot, range: NSRange) {
        self.documentID = source.documentID
        self.title = source.title
        self.range = CreativeTextRange(range)
        self.text = (source.text as NSString).substring(with: range)
        self.sourceHash = source.contentHash
        self.id = "\(source.documentID.uuidString):\(range.location):\(range.length):\(source.contentHash)"
    }
}

nonisolated struct CreativeWritingContextPacket: Sendable {
    let input: String
    let fingerprint: String
    let excerpts: [CreativeContextExcerpt]
    let readDocumentIDs: [UUID]
    let coverage: CreativeContextCoverage
    var materials = CreativeMaterialCoverage()
    /// Timeline cards sent by title only because their text did not fit.
    var omittedPlanTitles: [String] = []
}

/// 八卦周天推演全流程结果的上下文载荷
/// 故事页的设计，写正文时随请求带去。只带作者落定的；本集梗概是这一集的轴。
nonisolated struct StoryJourneyContextPayload: Codable, Sendable {
    struct Person: Codable, Sendable {
        let name: String
        let identity: String
        let toLead: String
        let want: String
        let manner: String
    }
    struct Step: Codable, Sendable {
        let number: Int
        let title: String
        let action: String
        let hook: String
    }
    struct Episode: Codable, Sendable {
        let episode: Int
        let title: String
        let situation: String
        let conflict: String
        let close: String
    }

    let lead: String?
    let want: String?
    let fear: String?
    let block: String?
    let price: String?
    let people: [Person]
    let steps: [Step]
    let ending: String?
    let currentEpisodeOutline: Episode?
    let previousEpisodeOutline: Episode?
    /// 「留扣」或「收场」
    let endingMode: String?
    let previousEpisodeEndingText: String?
}

nonisolated struct BaguaRitualContextPayload: Codable, Sendable {
    struct HexagramInfo: Codable, Sendable {
        let name: String
        let upper: String
        let lower: String
        let movingLines: [Int]
        let structuralNotes: [String]
    }

    struct OracleInfo: Codable, Sendable {
        let image: String
        let mainBrain: String
        let yongShen: String
        let jiShen: String
        let yuanShen: String
        let yangCore: String
        let yinCore: String
        let coreTension: String
        let shiWei: String
        let verdict: String
    }

    struct PersonaInfo: Codable, Sendable {
        let name: String
        let trigram: String
        let role: String
        let relation: String
        let desire: String
        let cost: String
        let tieToMain: String
    }

    struct FoldInfo: Codable, Sendable {
        let index: Int
        let trigram: String
        let title: String
        let guanMu: String
        let action: String
        let reversal: String
        /// 程序定下的定象：只给本集所在之折
        var anchors: [String]? = nil
    }

    struct StagingInfo: Codable, Sendable {
        let foldIndex: Int
        let episodeRange: String
        let title: String
        let hook: String
        let cliffhanger: String
    }

    struct EpisodeOutlineInfo: Codable, Sendable {
        let episode: Int
        let foldIndex: Int
        let trigram: String
        let title: String
        let situation: String
        let conflict: String
        let cliffhanger: String
    }

    let invocation: String
    let hexagram: HexagramInfo?
    let oracle: OracleInfo?
    let personas: [PersonaInfo]
    let folds: [FoldInfo]
    /// 本集所在之折（不足八集时一集管几折，各折都在）
    let currentFold: [FoldInfo]
    let currentEpisodeStagings: [StagingInfo]
    let allStagings: [StagingInfo]
    /// 本集的收尾形态：留扣或大收煞，连同写法
    let endingMode: String?
    let currentEpisodeOutline: EpisodeOutlineInfo?
    let previousEpisodeOutline: EpisodeOutlineInfo?
    let allEpisodeOutlines: [EpisodeOutlineInfo]
    let previousEpisodeEndingText: String?
}


/// A deterministic lexical search over every episode, followed by a bounded
/// source packet. This is retrieval coverage, not a semantic consistency score.
nonisolated enum CreativeWritingContextBuilder {
    static let maximumSelectionUTF16 = 18_000
    static let maximumSourceUTF16 = 64_000
    static let neighboringContextUTF16 = 2_400
    static let continuationTailUTF16 = 24_000
    static let insertionContextUTF16 = 9_000
    static let insertionPointUTF16 = 1_600
    static let excerptUTF16 = 1_200
    static let bindingMaterialsUTF16 = 32_000
    static let referenceMaterialsUTF16 = 8_000
    static let episodePlanUTF16 = 12_000
    static let otherEpisodeTitlesUTF16 = 4_000

    static func make(intent: CreativeIntent, sources: [CreativeDocumentSnapshot],
                     conversation: [ChatMessage], currentProposal: String?) throws -> CreativeWritingContextPacket {
        try Task.checkCancellation()
        guard !sources.isEmpty, Set(sources.map(\.documentID)).count == sources.count,
              sources.allSatisfy({ $0.contentHash == LockedBundleStore.hash($0.text) }) else {
            throw WorkbenchError.message("正文快照不完整或存在重复，请重新打开本轮创作。")
        }
        guard intent.scope.count == 1, let scope = intent.scope.first,
              let targetIndex = sources.firstIndex(where: { $0.documentID == scope.documentID }) else {
            throw WorkbenchError.message("请先选择当前要试写的一段正文。联动修改需要另建明确范围。")
        }
        let target = sources[targetIndex]
        guard valid(scope.range.nsRange, in: target.text) else {
            throw WorkbenchError.message("选段已无法定位，请重新选中原文。")
        }
        if let goal = intent.writingGoal {
            try CreativeWritingScopePolicy.validate(goal: goal, range: scope.range, text: target.text)
        }
        guard scope.range.length <= maximumSelectionUTF16 else {
            throw WorkbenchError.message("这一段超过当前单次试写预算。请先选一场戏或更短的片段；原稿和其他集会完整保留。")
        }
        if let currentProposal, currentProposal.utf16.count > 36_000 {
            throw WorkbenchError.message("当前试稿过长，请保留它，并从较小的原文范围继续打磨。")
        }
        let selectedText = (target.text as NSString).substring(with: scope.range.nsRange)
        let protectedText = try intent.protectedSpans.map { span -> ProtectedText in
            guard span.range.length > 0,
                  let source = sources.first(where: { $0.documentID == span.documentID }),
                  valid(span.range.nsRange, in: source.text) else {
                throw WorkbenchError.message("需要逐字保留的内容已无法定位，请重新选择。")
            }
            let text = (source.text as NSString).substring(with: span.range.nsRange)
            guard LockedBundleStore.hash(text) == span.contentHash else {
                throw WorkbenchError.message("需要保留的原句已改变，请重新确认本轮范围。")
            }
            return ProtectedText(documentID: span.documentID, text: text)
        }
        let retainedConversation = try boundedConversation(conversation)
        let latestInstruction = conversation.last(where: { $0.role == "user" })?.content ?? intent.instruction
        let decisions = intent.decisions.filter { decision in
            guard decision.projectID == intent.projectID else { return false }
            switch decision.scope {
            case .project(let id): return id == intent.projectID
            case .document(let id): return id == target.documentID
            case .intent(let id): return id == intent.id
            }
        }
        let storyNotes = (intent.storyNotes ?? []).filter {
            $0.applies(projectID: intent.projectID, documentID: target.documentID)
        }
        guard intent.instruction.utf16.count <= 12_000,
              intent.preservations.joined().utf16.count + protectedText.map(\.text).joined().utf16.count
                + decisions.map(\.text).joined().utf16.count + storyNotes.map(\.text).joined().utf16.count <= 24_000 else {
            throw WorkbenchError.message("本轮指令或记忆过长，请只保留这次需要的决定、计划和问题。")
        }
        // 首尾帧 must see the ending it leads into, not only its first lines.
        let bridges = intent.writingGoal?.reach == .bridge
        let insertionPoint = intent.writingGoal?.kind == .insertion
            ? InsertionPoint(text: target.text, location: scope.range.location,
                             afterUTF16: bridges ? insertionPointUTF16 * 2 : insertionPointUTF16 / 2) : nil
        let plan = intent.episodePlan.map(boundedPlan)
        let planText = intent.episodePlan.map { plan in
            plan.cards.map { $0.title + "\n" + $0.text }.joined(separator: "\n")
        } ?? ""
        let query = ([intent.writingGoal?.stopAt ?? "", latestInstruction, intent.instruction,
                     String((currentProposal ?? "").prefix(2_000)),
                     String(selectedText.prefix(4_000)),
                     String((insertionPoint?.before ?? "").suffix(1_200)),
                     String(planText.prefix(2_000))] + storyNotes.map(\.text) + decisions.map(\.text))
            .joined(separator: "\n")
        let terms = queryTerms(query)
        let materials = selectMaterials(intent.storyMaterials ?? [], terms: terms)
        let targetLength = target.text.utf16.count
        // Both new-writing points need what came earlier in this document:
        // a relationship or clue introduced long ago still governs the stroke.
        let isContinuation = intent.writingGoal?.kind == .continuation || insertionPoint != nil
        let beforeBudget = intent.writingGoal?.kind == .continuation ? continuationTailUTF16
            : (insertionPoint != nil ? insertionContextUTF16 : neighboringContextUTF16)
        let targetRange = composedRange(
            text: target.text,
            location: max(0, scope.range.location - beforeBudget),
            end: min(targetLength, scope.range.location + scope.range.length
                     + (bridges ? insertionContextUTF16 : neighboringContextUTF16))
        )
        var excerpts = [CreativeContextExcerpt(source: target, range: targetRange)]
        for span in intent.protectedSpans {
            guard let source = sources.first(where: { $0.documentID == span.documentID }) else { continue }
            let alreadyIncluded = excerpts.contains {
                $0.documentID == span.documentID && $0.range.location <= span.range.location
                    && $0.range.location + $0.range.length >= span.range.location + span.range.length
            }
            if !alreadyIncluded { excerpts.append(CreativeContextExcerpt(source: source, range: span.range.nsRange)) }
        }
        var remaining = maximumSourceUTF16 - excerpts.reduce(0) { $0 + $1.text.utf16.count }
        guard remaining >= 0 else {
            throw WorkbenchError.message("选段与必须保留的原文超过本轮上下文预算，请缩小试写范围。")
        }
        var candidates: [Candidate] = []

        // There is deliberately no episode-count prefix here. Episode 49 has the
        // same opportunity to supply a relevant excerpt as episode 1.
        // Continuations also search earlier parts of the current document. A
        // tail alone cannot carry a relationship or clue introduced long ago.
        for (index, source) in sources.enumerated() where index != targetIndex || isContinuation {
            try Task.checkCancellation()
            let length = source.text.utf16.count
            guard length > 0 else { continue }
            let adjacent = abs(index - targetIndex) == 1
            let titleLabels = [source.title, source.title.components(separatedBy: " · ").first ?? ""]
            let titleMentioned = titleLabels.contains {
                !$0.isEmpty && query.range(of: $0, options: [.literal, .caseInsensitive]) != nil
            }
            let ranges: [NSRange]
            if length <= 3_200 {
                ranges = [NSRange(location: 0, length: length)]
            } else {
                ranges = stride(from: 0, to: length, by: excerptUTF16 - 200).map { start in
                    composedRange(text: source.text, location: start, end: min(length, start + excerptUTF16))
                }
            }
            var ranked: [Candidate] = []
            for range in ranges {
                try Task.checkCancellation()
                let text = (source.text as NSString).substring(with: range)
                let score = terms.reduce(0) { result, term in
                    result + (text.range(of: term, options: [.literal, .caseInsensitive]) == nil ? 0 : min(term.count, 6))
                } + (titleMentioned ? 200 : 0) + (adjacent ? 8 : 0)
                guard score > 0 else { continue }
                ranked.append(Candidate(sourceIndex: index, range: range, score: score))
            }
            ranked.sort(by: ordered)
            // Two localized windows per source keep one verbose episode from
            // displacing evidence in the rest of the series.
            let limit = titleMentioned ? 6 : (index == targetIndex && isContinuation ? 4 : 2)
            var distinct: [Candidate] = []
            for candidate in ranked {
                guard !distinct.contains(where: { NSIntersectionRange($0.range, candidate.range).length > 0 }) else { continue }
                guard !excerpts.contains(where: {
                    $0.documentID == source.documentID
                        && NSIntersectionRange($0.range.nsRange, candidate.range).length > 0
                }) else { continue }
                distinct.append(candidate)
                if distinct.count == limit { break }
            }
            candidates.append(contentsOf: distinct)
        }
        candidates.sort(by: ordered)
        var readIDs = Set(excerpts.map(\.documentID))
        // First give relevant documents one window each; then fill in additional
        // windows. The actual inclusion set, not the directory, becomes readSet.
        for firstPass in [true, false] {
            for candidate in candidates {
                try Task.checkCancellation()
                let source = sources[candidate.sourceIndex]
                if firstPass && readIDs.contains(source.documentID) { continue }
                guard candidate.range.length <= remaining else { continue }
                guard !excerpts.contains(where: {
                    $0.documentID == source.documentID
                        && NSIntersectionRange($0.range.nsRange, candidate.range).length > 0
                }) else { continue }
                excerpts.append(CreativeContextExcerpt(source: source, range: candidate.range))
                readIDs.insert(source.documentID)
                remaining -= candidate.range.length
            }
        }
        let completeCount = sources.filter { source in
            excerpts.contains { $0.documentID == source.documentID
                && $0.range.location == 0 && $0.range.length == source.text.utf16.count }
        }.count
        let coverage = CreativeContextCoverage(
            totalDocuments: sources.count,
            readDocuments: readIDs.count,
            completeDocuments: completeCount,
            excerptDocuments: readIDs.count - completeCount,
            omittedDocuments: sources.count - readIDs.count
        )
        let currentEpisode = intent.episodeOrdinal ?? intent.episodePlan?.episode ?? 1
        var previousEpisodeEndingText: String? = nil
        if currentEpisode > 1 {
            let prevEpStr = "第\(currentEpisode - 1)集"
            if let prevDoc = sources.first(where: {
                $0.documentID != target.documentID && ($0.title.contains(prevEpStr) || $0.title.contains("\(currentEpisode - 1)"))
            }) {
                previousEpisodeEndingText = episodeEnding(of: prevDoc.text)
            }
        }
        // 全剧集数取作品框架（资料第一条「集数：N 集」），集归何折与收尾形态都按它算。
        let episodeTotal = (intent.storyMaterials ?? []).first { $0.kind == WorkFrame.title }
            .flatMap { WorkFrame.episodeCount(in: $0.text) }
        let baguaPayload = buildBaguaPayload(intent.baguaRitual, currentEpisode: currentEpisode,
                                             episodeTotal: episodeTotal,
                                             previousEpisodeEndingText: previousEpisodeEndingText)
        let input = Input(
            instruction: intent.instruction, mode: intent.mode.title,
            writingGoal: intent.writingGoal,
            selectedText: selectedText, insertionPoint: insertionPoint, currentProposal: currentProposal,
            preservations: intent.preservations, protectedText: protectedText,
            authorDecisions: decisions, storyNotes: storyNotes,
            storyMaterials: materials.entries, materialsCoverage: materials.coverage,
            episodePlan: plan?.entry,
            baguaRitual: baguaPayload,
            storyJourney: buildJourneyPayload(intent.storyJourney, currentEpisode: currentEpisode, episodeTotal: episodeTotal,
                                              previousEpisodeEndingText: previousEpisodeEndingText),
            conversation: retainedConversation,
            omittedConversationMessages: conversation.count - retainedConversation.count,
            sourceManifest: sources.map { Manifest(source: $0) },
            excerpts: excerpts, coverage: coverage
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = String(decoding: try encoder.encode(input), as: UTF8.self)
        return CreativeWritingContextPacket(
            input: encoded, fingerprint: LockedBundleStore.hash(encoded), excerpts: excerpts,
            readDocumentIDs: sources.filter { readIDs.contains($0.documentID) }.map(\.documentID),
            coverage: coverage, materials: materials.coverage, omittedPlanTitles: plan?.omitted ?? []
        )
    }


    /// 一集正文的结尾：最后 limit 个字，空稿为 nil。正文试写承接上一集、分集纪从第N集起重推都用它。
    static func episodeEnding(of text: String, limit: Int = 600) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.suffix(min(limit, trimmed.count)))
    }

    /// 故事页的设计：只带作者点过落定的。还什么都没落定就不带。
    static func buildJourneyPayload(_ record: StoryJourneyRecord?, currentEpisode: Int?, episodeTotal: Int?,
                                    previousEpisodeEndingText: String?) -> StoryJourneyContextPayload? {
        guard let record else { return nil }
        func settled(_ target: StoryJourneyTarget) -> Bool { record.state(of: target) == .settled }
        let who = settled(.who) ? record.who : nil
        let stake = settled(.stake) ? record.stake : nil
        let people = record.people.filter { settled(.person($0.id)) }
        let steps = record.steps.enumerated().filter { settled(.step($0.element.id)) }
        let ending = settled(.ending) ? record.ending : nil
        let episodes = record.episodes.filter { settled(.episode($0.episode)) }
        guard who != nil || stake != nil || !steps.isEmpty || !episodes.isEmpty else { return nil }
        func outline(_ number: Int) -> StoryJourneyContextPayload.Episode? {
            episodes.first { $0.episode == number }.map {
                .init(episode: $0.episode, title: $0.title, situation: $0.situation, conflict: $0.conflict, close: $0.close)
            }
        }
        let episode = max(1, currentEpisode ?? 1)
        let total = episodeTotal ?? episodes.map(\.episode).max()
        return StoryJourneyContextPayload(
            lead: who.map { "\($0.name)，\($0.identity)。\($0.task)" },
            want: stake?.want, fear: stake?.fear, block: stake?.block, price: stake?.price,
            people: people.map { .init(name: $0.name, identity: $0.identity, toLead: $0.bond.title, want: $0.want, manner: $0.pull) },
            steps: steps.map { .init(number: $0.offset + 1, title: $0.element.title, action: $0.element.action, hook: $0.element.hook) },
            ending: ending.map { [$0.got?.title, $0.paid.isEmpty ? nil : "交出：\($0.paid)", $0.action].compactMap { $0 }.joined(separator: "。") },
            currentEpisodeOutline: outline(episode),
            previousEpisodeOutline: episode > 1 ? outline(episode - 1) : nil,
            endingMode: total.map { episode >= $0 ? "收场" : "留扣" },
            previousEpisodeEndingText: previousEpisodeEndingText
        )
    }

    static func buildBaguaPayload(_ record: BaguaRitualRecord?, currentEpisode: Int?, episodeTotal: Int? = nil,
                                  previousEpisodeEndingText: String?) -> BaguaRitualContextPayload? {
        guard let record else { return nil }
        guard record.oracle != nil || !record.personas.isEmpty || !record.folds.isEmpty || !record.stagings.isEmpty || !record.episodeOutlines.isEmpty else { return nil }

        let hexInfo = record.cast.map { cast in
            BaguaRitualContextPayload.HexagramInfo(
                name: cast.primary.fullName,
                upper: cast.primary.upper.rawValue,
                lower: cast.primary.lower.rawValue,
                movingLines: cast.movingLines,
                structuralNotes: cast.structuralNotes
            )
        }

        let oracleInfo = record.oracle.map { oracle in
            BaguaRitualContextPayload.OracleInfo(
                image: oracle.image,
                mainBrain: oracle.mainBrain,
                yongShen: oracle.yongShen,
                jiShen: oracle.jiShen,
                yuanShen: oracle.yuanShen,
                yangCore: oracle.yangCore,
                yinCore: oracle.yinCore,
                coreTension: oracle.coreTension,
                shiWei: oracle.shiWei,
                verdict: oracle.verdict
            )
        }

        let personaInfos = record.personas.map { p in
            BaguaRitualContextPayload.PersonaInfo(
                name: p.name,
                trigram: p.trigramRaw,
                role: p.role,
                relation: p.relation,
                desire: p.desire,
                cost: p.cost,
                tieToMain: p.tieToMain
            )
        }

        let foldInfos = record.folds.map { f in
            BaguaRitualContextPayload.FoldInfo(
                index: f.index,
                trigram: f.trigramRaw,
                title: f.title,
                guanMu: f.guanMu,
                action: f.action,
                reversal: f.reversal
            )
        }

        // 本集所在之折：分集纪里有本集，以它为准（程序分配）；没有就按作品框架的集数算。
        let episode = max(1, currentEpisode ?? 1)
        let outline = record.episodeOutlines.first { $0.episode == episode }
        let total = episodeTotal ?? record.episodeOutlines.map(\.episode).max()
        var span: ClosedRange<Int>? = outline?.foldSpan
        if span == nil, let total, episode <= total {
            span = BaguaZhouTian.episodeFoldSpans(total: total)[episode - 1]
        }
        let anchors = record.cast.map(BaguaZhouTian.anchors(for:)) ?? [:]
        var currentFolds: [BaguaRitualContextPayload.FoldInfo] = []
        var currentStagings: [BaguaStagingScene] = []
        if let span {
            for f in record.folds.sorted(by: { $0.index < $1.index }) where span.contains(f.index) {
                var info = BaguaRitualContextPayload.FoldInfo(
                    index: f.index, trigram: f.trigramRaw, title: f.title,
                    guanMu: f.guanMu, action: f.action, reversal: f.reversal
                )
                info.anchors = anchors[f.index]
                currentFolds.append(info)
            }
            currentStagings = record.stagings.filter { span.contains($0.foldIndex) }
        }
        let endingMode = total.map { total -> String in
            BaguaEndingMode.mode(forEpisode: episode, total: total, finalOverride: record.endingOverride).rule
        }
        let stagingInfos: (BaguaStagingScene) -> BaguaRitualContextPayload.StagingInfo = { s in
            BaguaRitualContextPayload.StagingInfo(
                foldIndex: s.foldIndex,
                episodeRange: s.episodeRange,
                title: s.title,
                hook: s.hook,
                cliffhanger: s.cliffhanger
            )
        }

        let currentOutline = currentEpisode.flatMap { ep in
            record.episodeOutlines.first(where: { $0.episode == ep })
        }
        let prevOutline = currentEpisode.flatMap { ep in
            record.episodeOutlines.first(where: { $0.episode == ep - 1 })
        }
        let outlineInfos: (BaguaZhouTianEpisode) -> BaguaRitualContextPayload.EpisodeOutlineInfo = { o in
            BaguaRitualContextPayload.EpisodeOutlineInfo(
                episode: o.episode,
                foldIndex: o.foldIndex,
                trigram: o.trigramRaw,
                title: o.title,
                situation: o.situation,
                conflict: o.conflict,
                cliffhanger: o.cliffhanger
            )
        }

        return BaguaRitualContextPayload(
            invocation: record.invocation,
            hexagram: hexInfo,
            oracle: oracleInfo,
            personas: personaInfos,
            folds: foldInfos,
            currentFold: currentFolds,
            currentEpisodeStagings: currentStagings.map(stagingInfos),
            allStagings: record.stagings.map(stagingInfos),
            endingMode: endingMode,
            currentEpisodeOutline: currentOutline.map(outlineInfos),
            previousEpisodeOutline: prevOutline.map(outlineInfos),
            allEpisodeOutlines: record.episodeOutlines.map(outlineInfos),
            previousEpisodeEndingText: previousEpisodeEndingText
        )
    }

    /// Every card keeps its title and place, so the order is never lost. Text
    /// goes in, in order, while it fits; the titles whose text did not are named.
    /// Other episodes' titles go nearest episode first.
    private static func boundedPlan(_ plan: CreativeEpisodePlan) -> (entry: EpisodePlanEntry, omitted: [String]) {
        var budget = episodePlanUTF16
        var omitted: [String] = []
        func cards(_ items: [CreativeEpisodePlan.Card]) -> [EpisodePlanEntry.Card] {
            items.map { card in
                let size = card.title.utf16.count + card.text.utf16.count
                guard !card.text.isEmpty, size > budget else {
                    budget -= min(budget, size)
                    return EpisodePlanEntry.Card(id: card.id, title: card.title, text: card.text.isEmpty ? nil : card.text,
                                                 pages: card.pages)
                }
                omitted.append(card.title.isEmpty ? "未命名卡片" : card.title)
                return EpisodePlanEntry.Card(id: card.id, title: card.title, text: nil, pages: card.pages)
            }
        }
        // Top lane first, so a short budget keeps the top level whole.
        let lanes = plan.lanes.map { EpisodePlanEntry.Lane(title: $0.title, level: $0.level, cards: cards($0.cards)) }
        var titleBudget = otherEpisodeTitlesUTF16
        let nearest = plan.otherEpisodes.sorted {
            let left = abs($0.episode - plan.episode), right = abs($1.episode - plan.episode)
            return left != right ? left < right : $0.episode < $1.episode
        }
        var others: [CreativeEpisodePlan.Reserved] = []
        for item in nearest {
            let size = item.titles.reduce(0) { $0 + $1.utf16.count }
            guard size <= titleBudget else { continue }
            titleBudget -= size
            others.append(item)
        }
        let entry = EpisodePlanEntry(episode: plan.episode, lanes: lanes,
                                     otherEpisodes: others.sorted { $0.episode < $1.episode }, omittedTexts: omitted)
        return (entry, omitted)
    }

    /// Binding 资料 first, most relevant to this request first, within their own
    /// budget; whatever does not fit is named, never dropped silently. Other
    /// episodes' 分集 entries are reference only and go in only when this
    /// request touches them.
    private static func selectMaterials(_ materials: [CreativeStoryMaterial], terms: [String])
        -> (entries: [MaterialEntry], coverage: CreativeMaterialCoverage) {
        let groups = StoryMaterialGroup.allCases
        func score(_ material: CreativeStoryMaterial) -> Int {
            let text = material.title + "\n" + material.text
            return terms.reduce(0) { $0 + (text.range(of: $1, options: [.literal, .caseInsensitive]) == nil ? 0 : min($1.count, 6)) }
        }
        func size(_ material: CreativeStoryMaterial) -> Int { material.title.utf16.count + material.text.utf16.count }
        func isFrame(_ material: CreativeStoryMaterial) -> Bool {
            material.group.canonical == .theme || material.group == .premise || material.group == .genre
                || [WorkshopArea.premise.title, WorkshopArea.genre.title].contains(material.kind)
        }
        func ranked(_ items: [CreativeStoryMaterial]) -> [(material: CreativeStoryMaterial, score: Int)] {
            items.map { ($0, score($0)) }.sorted { lhs, rhs in
                // Keep the 主题 table, an old premise and any inherited format constraints
                // available even when this request is about another part of the story.
                if lhs.material.isWorkFrame != rhs.material.isWorkFrame { return lhs.material.isWorkFrame }
                let leftPremise = isFrame(lhs.material)
                let rightPremise = isFrame(rhs.material)
                if leftPremise != rightPremise { return leftPremise }
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                let left = groups.firstIndex(of: lhs.material.group.canonical) ?? 0
                let right = groups.firstIndex(of: rhs.material.group.canonical) ?? 0
                if left != right { return left < right }
                return lhs.material.id.uuidString < rhs.material.id.uuidString
            }
        }
        let binding = ranked(materials.filter(\.isBinding))
        var chosen: [CreativeStoryMaterial] = []
        var omitted: [String] = []
        var budget = bindingMaterialsUTF16
        for item in binding {
            if size(item.material) <= budget {
                chosen.append(item.material)
                budget -= size(item.material)
            } else {
                omitted.append(item.material.title.isEmpty ? item.material.kind : item.material.title)
            }
        }
        var referenceBudget = referenceMaterialsUTF16
        var references = 0
        for item in ranked(materials.filter { !$0.isBinding }) where item.score > 0 && size(item.material) <= referenceBudget {
            chosen.append(item.material)
            referenceBudget -= size(item.material)
            references += 1
        }
        let entries = chosen.sorted { lhs, rhs in
            if lhs.isWorkFrame != rhs.isWorkFrame { return lhs.isWorkFrame }
            if isFrame(lhs) != isFrame(rhs) { return isFrame(lhs) }
            let left = groups.firstIndex(of: lhs.group.canonical) ?? 0
            let right = groups.firstIndex(of: rhs.group.canonical) ?? 0
            if left != right { return left < right }
            if lhs.isBinding != rhs.isBinding { return lhs.isBinding }
            return lhs.id.uuidString < rhs.id.uuidString
        }.map(MaterialEntry.init)
        return (entries, CreativeMaterialCoverage(bindingTotal: binding.count,
            bindingProvided: binding.count - omitted.count, referenceProvided: references,
            omittedBindingTitles: omitted))
    }

    static func verifiedEvidence(sourceID: String, quote: String, note: String,
                                 excerpts: [CreativeContextExcerpt]) -> CreativeEvidenceReference? {
        guard !quote.isEmpty, quote.utf16.count <= 4_000,
              let excerpt = excerpts.first(where: { $0.id == sourceID }) else { return nil }
        let text = excerpt.text as NSString
        let match = text.range(of: quote, options: .literal)
        guard match.location != NSNotFound else { return nil }
        let nextCharacter = NSMaxRange(text.rangeOfComposedCharacterSequence(at: match.location))
        // Repeated lines cannot give a unique evidence anchor. Do not guess.
        // Start after one character, so overlapping matches are rejected too.
        if nextCharacter < text.length,
           text.range(of: quote, options: .literal,
                      range: NSRange(location: nextCharacter, length: text.length - nextCharacter)).location != NSNotFound {
            return nil
        }
        guard Array(text.substring(with: match).utf16) == Array(quote.utf16),
              valid(match, in: excerpt.text) else { return nil }
        return CreativeEvidenceReference(
            id: UUID(), documentID: excerpt.documentID, title: excerpt.title,
            range: CreativeTextRange(location: excerpt.range.location + match.location, length: match.length),
            quote: quote, note: note, sourceHash: excerpt.sourceHash
        )
    }

    private static func boundedConversation(_ conversation: [ChatMessage]) throws -> [ChatMessage] {
        if let latest = conversation.last, latest.content.utf16.count > 12_000 {
            throw WorkbenchError.message("这条要求过长，请把剧本文字放入正文，再描述本次想改什么。")
        }
        var result: [ChatMessage] = []
        var budget = 24_000
        for message in conversation.suffix(16).reversed() {
            guard message.role == "user" || message.role == "assistant" else { continue }
            guard message.content.utf16.count <= budget else { break }
            result.append(message)
            budget -= message.content.utf16.count
        }
        return result.reversed()
    }

    private static func queryTerms(_ query: String) -> [String] {
        let stopWords: Set<String> = ["这个", "那个", "这里", "我们", "他们", "她们", "一个", "一下",
                                      "剧本", "修改", "可以", "不要", "需要", "然后", "还是", "已经",
                                      "with", "that", "this", "from", "have", "the", "and"]
        guard let regex = try? NSRegularExpression(pattern: #"[\p{L}\p{N}_]+"#) else { return [] }
        let text = query as NSString
        var result: [String] = []
        var seen = Set<String>()
        func add(_ value: String) {
            let normalized = value.lowercased()
            if normalized.count >= 2, !stopWords.contains(normalized), seen.insert(normalized).inserted {
                result.append(normalized)
            }
        }
        for match in regex.matches(in: query, range: NSRange(location: 0, length: text.length)) {
            let word = text.substring(with: match.range)
            let characters = Array(word)
            if characters.count <= 12 { add(word) }
            let hasHan = word.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }
            if hasHan && characters.count >= 2 {
                for width in [3, 2] where characters.count >= width {
                    for start in 0...(characters.count - width) {
                        add(String(characters[start..<(start + width)]))
                        if result.count >= 80 { return result }
                    }
                }
            }
            if result.count >= 80 { break }
        }
        return result
    }

    private static func valid(_ range: NSRange, in text: String) -> Bool {
        let length = text.utf16.count
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= length, range.length <= length - range.location else { return false }
        // Offsets must sit on composed-character boundaries. A range that splits
        // a surrogate pair or a grapheme cluster would silently decode as U+FFFD.
        let ns = text as NSString
        // An insertion point has no characters of its own. NSString widens an
        // empty range to the character after it, so check the boundary itself.
        if range.length == 0 {
            return range.location == 0 || range.location == length
                || ns.rangeOfComposedCharacterSequence(at: range.location).location == range.location
        }
        return ns.rangeOfComposedCharacterSequences(for: range) == range
    }

    private static func composedRange(text: String, location: Int, end: Int) -> NSRange {
        let ns = text as NSString
        guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
        let start = min(max(0, location), ns.length)
        let finish = min(max(start, end), ns.length)
        guard finish > start else { return NSRange(location: start, length: 0) }
        return ns.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: finish - start))
    }

    private nonisolated struct Candidate {
        let sourceIndex: Int
        let range: NSRange
        let score: Int
    }

    private static func ordered(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.sourceIndex != rhs.sourceIndex { return lhs.sourceIndex < rhs.sourceIndex }
        return lhs.range.location < rhs.range.location
    }

    private nonisolated struct Manifest: Encodable {
        let documentID: UUID
        let title: String
        let contentHash: String
        let utf16Length: Int
        init(source: CreativeDocumentSnapshot) {
            documentID = source.documentID; title = source.title
            contentHash = source.contentHash; utf16Length = source.text.utf16.count
        }
    }

    private nonisolated struct MaterialEntry: Encodable {
        let id: UUID
        let group: String
        let kind: String
        let title: String
        let status: String
        let binding: Bool
        let episode: Int?
        let text: String

        let references: [MaterialReference]

        init(_ material: CreativeStoryMaterial) {
            references = material.references ?? []
            id = material.id
            group = material.groupTitle
            kind = material.kind
            title = material.title
            status = material.status.rawValue
            binding = material.isBinding
            episode = material.episode
            text = material.text
        }
    }

    private nonisolated struct EpisodePlanEntry: Encodable {
        nonisolated struct Card: Encodable {
            let id: UUID
            let title: String
            /// nil: there was no room for the text this time.
            let text: String?
            let pages: String?
        }

        nonisolated struct Lane: Encodable {
            let title: String
            let level: Int
            let cards: [Card]
        }

        let episode: Int
        let lanes: [Lane]
        let otherEpisodes: [CreativeEpisodePlan.Reserved]
        let omittedTexts: [String]
    }

    private nonisolated struct ProtectedText: Encodable {
        let documentID: UUID
        let text: String
    }

    /// The text on either side of an in-place stroke. The model sees where the
    /// caret is; the application keeps the offset.
    private nonisolated struct InsertionPoint: Encodable {
        let before: String
        let after: String

        init(text: String, location: Int, afterUTF16: Int) {
            let value = text as NSString
            let start = max(0, location - CreativeWritingContextBuilder.insertionPointUTF16)
            let end = min(value.length, location + afterUTF16)
            // An empty side stays empty; NSString would widen it to a character.
            before = location > start ? value.substring(with: value.rangeOfComposedCharacterSequences(
                for: NSRange(location: start, length: location - start))) : ""
            after = end > location ? value.substring(with: value.rangeOfComposedCharacterSequences(
                for: NSRange(location: location, length: end - location))) : ""
        }
    }

    private nonisolated struct Input: Encodable {
        let instruction: String
        let mode: String
        let writingGoal: CreativeWritingGoal?
        let selectedText: String
        let insertionPoint: InsertionPoint?
        let currentProposal: String?
        let preservations: [String]
        let protectedText: [ProtectedText]
        let authorDecisions: [CreativeAuthorDecision]
        let storyNotes: [CreativeStoryNote]
        let storyMaterials: [MaterialEntry]
        let materialsCoverage: CreativeMaterialCoverage
        let episodePlan: EpisodePlanEntry?
        let baguaRitual: BaguaRitualContextPayload?
        let storyJourney: StoryJourneyContextPayload?
        let conversation: [ChatMessage]
        let omittedConversationMessages: Int
        let sourceManifest: [Manifest]
        let excerpts: [CreativeContextExcerpt]
        let coverage: CreativeContextCoverage
    }
}
