import Foundation

/// A bounded, deterministic snapshot used by workshop requests.
nonisolated struct WorkshopContextPacket: Sendable {
    let text: String
    let includedCardIDs: Set<UUID>
    let broadScope: Bool
    let fingerprint: String
    let sourceCharacters: Int
    let sentCharacters: Int
}

nonisolated enum WorkshopContextSelector {
    private static let globalAreas: Set<WorkshopArea> = [
        .genre, .premise, .synopsis, .theme, .conflict, .world, .rule,
        .structure, .ending, .timeline
    ]
    private static let entityAreas: Set<WorkshopArea> = [.characters, .location, .prop]

    static func make(document: StoryWorkshop,
                     plan: ScreenplayStoryPlan?,
                     targetIDs: Set<UUID>,
                     sourceIDs: Set<UUID> = [],
                     focusText: String = "",
                     finalReview: Bool = false) -> WorkshopContextPacket {
        let byID = Dictionary(uniqueKeysWithValues: document.cards.map { ($0.id, $0) })
        let active = document.cards.filter { !$0.archived && $0.area != .manuscript }
        let activeIDs = Set(active.map(\.id))
        let targets = targetIDs.intersection(activeIDs)
        let sources = sourceIDs.intersection(activeIDs)
        let requested = targets.union(sources)
        let targetCards = requested.compactMap { byID[$0] }
        // A source card is mandatory context, but only an explicitly selected
        // global-direction target widens the request to the whole board.
        let broad = finalReview || targets.contains { id in byID[id].map { globalAreas.contains($0.area) } == true }

        var included = Set<UUID>()
        if finalReview || broad { included = activeIDs }
        for card in active where card.activeLockID != nil { included.insert(card.id) }
        // Directional canon is cheap, high-value context for every request.
        included.formUnion(active.filter { globalAreas.contains($0.area) }.map(\.id))
        included.formUnion(requested)

        if !broad && !finalReview {
            expandBasis(&included, byID: byID, activeIDs: activeIDs)
            // Related links are intentionally bidirectional, even in old files
            // which only stored one side of the relation.
            var changed = true
            while changed {
                changed = false
                for card in active where !included.contains(card.id) {
                    let touches = card.links.contains { link in
                        link.role == .related && included.contains(link.sourceID)
                    } || included.contains(where: { id in
                        byID[id]?.links.contains { $0.role == .related && $0.sourceID == card.id } == true
                    })
                    if touches { included.insert(card.id); changed = true }
                }
            }

            if let plan {
                let relevantBeatIDs = boardNeighbors(for: targets, plan: plan)
                for beat in plan.beats where relevantBeatIDs.contains(beat.id) {
                    if let cardID = beat.workshopCardID, activeIDs.contains(cardID) { included.insert(cardID) }
                }
            }

            let entities = active.filter { card in
                guard entityAreas.contains(card.area) else { return false }
                if requested.contains(card.id) { return true }
                let entityNames = names(for: card, document: document)
                return targetCards.contains { target in cardMatches(target, names: entityNames) }
                    || entityNames.contains { focusText.localizedCaseInsensitiveContains($0) }
            }
            let names = entities.flatMap { names(for: $0, document: document) }
            if !names.isEmpty {
                for card in active where cardMatches(card, names: names) { included.insert(card.id) }
            }

            let episodeTargets = targetCards.filter { $0.area == .outline || $0.area == .scenes }.map(\.episodeOrdinal)
            if !episodeTargets.isEmpty {
                for card in active where [.outline, .scenes].contains(card.area)
                    && episodeTargets.contains(where: { abs($0 - card.episodeOrdinal) <= 1 }) {
                    included.insert(card.id)
                }
            }
            expandBasis(&included, byID: byID, activeIDs: activeIDs)
        }

        // Free board cards are brainstorming: they come along only once the author
        // has put them into an episode on the timeline. Archived linked beats are
        // deliberately omitted, and linked beats are represented by their card.
        let board = plan.map { boardText(plan: $0, workshop: document, included: included, finalReview: finalReview) } ?? ""
        let cards = active.sorted(by: stableCardOrder)
        let selectedCards = cards.filter { included.contains($0.id) }
        let cardText = selectedCards.map { render($0, document: document, plan: plan) }.joined(separator: "\n\n")
        let omitted = cards.filter { !included.contains($0.id) }.map {
            "- \($0.id) · \($0.title) · 类型：\($0.area.title) · 第\($0.episodeOrdinal)集"
        }
        let inventory = omitted.isEmpty ? "（无）" : omitted.joined(separator: "\n")
        let templateAreas = Set(selectedCards.filter { targets.contains($0.id) }.map(\.area))
        let templates = templateAreas.sorted { $0.rawValue < $1.rawValue }.map { "### \($0.title)\n\($0.template)" }.joined(separator: "\n\n")
        let sections = [
            "<共创上下文>\n范围：\(broad ? "全局" : "目标相关")；锁定内容必须遵守，草稿仅作待定素材。",
            templates.isEmpty ? "目标模板：\n（无）" : "目标模板：\n\(templates)",
            "保留卡片（正文逐字完整）：\n\(cardText.isEmpty ? "（无）" : cardText)",
            board.isEmpty ? "节拍板：\n（无）" : board,
            "省略的活动卡片清单（仅用于告知遗漏，不是事实依据）：\n\(inventory)",
            "</共创上下文>"
        ]
        let text = sections.joined(separator: "\n\n")
        let sourceText = active.map { render($0, document: document, plan: plan) }.joined(separator: "\n\n") + "\n" + boardSource(plan: plan, workshop: document)
        return WorkshopContextPacket(text: text,
                                     includedCardIDs: included,
                                     broadScope: broad,
                                     fingerprint: LockedBundleStore.hash(text),
                                     sourceCharacters: sourceText.count,
                                     sentCharacters: text.count)
    }

    private static func stableCardOrder(_ lhs: WorkshopCard, _ rhs: WorkshopCard) -> Bool {
        if lhs.episodeOrdinal != rhs.episodeOrdinal { return lhs.episodeOrdinal < rhs.episodeOrdinal }
        if lhs.area.rawValue != rhs.area.rawValue { return lhs.area.rawValue < rhs.area.rawValue }
        if lhs.title != rhs.title { return lhs.title < rhs.title }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func expandBasis(_ included: inout Set<UUID>, byID: [UUID: WorkshopCard], activeIDs: Set<UUID>) {
        var changed = true
        while changed {
            changed = false
            for id in included {
                guard let card = byID[id] else { continue }
                for link in card.links where link.role == .basis && activeIDs.contains(link.sourceID) {
                    if included.insert(link.sourceID).inserted { changed = true }
                }
            }
        }
    }

    private static func render(_ card: WorkshopCard, document: StoryWorkshop, plan: ScreenplayStoryPlan?) -> String {
        let status = WorkshopPolicy.state(of: card, in: document).title
        var value = "### \(card.area.title) / \(card.title) · 状态：\(status) · 第\(card.episodeOrdinal)集 · ID:\(card.id)\n草稿（完整）：\n\(card.draft)"
        if let lock = card.lock, lock.text != card.draft {
            value += "\n当前锁定版（完整）：\n\(lock.text)"
        }
        let links = card.links.sorted { $0.sourceID.uuidString < $1.sourceID.uuidString }.map { "\($0.role.title)：\($0.sourceID)" }.joined(separator: "、")
        value += "\n关联共创元素：\(links.isEmpty ? "（无）" : links)"
        return value
    }

    private static func boardNeighbors(for cardIDs: Set<UUID>, plan: ScreenplayStoryPlan) -> Set<UUID> {
        let linked = Set(plan.beats.filter { $0.workshopCardID.map(cardIDs.contains) == true }.map(\.id))
        var result = linked
        for connection in plan.connections where linked.contains(connection.sourceID) || linked.contains(connection.targetID) {
            result.insert(connection.sourceID); result.insert(connection.targetID)
        }
        return result
    }

    private static func boardText(plan: ScreenplayStoryPlan, workshop: StoryWorkshop, included: Set<UUID>, finalReview: Bool) -> String {
        let byID = Dictionary(uniqueKeysWithValues: plan.beats.map { ($0.id, $0) })
        let retained = retainedBeats(plan: plan, workshop: workshop, included: included)
        var lines = ["节拍板（时间线按集排定与保留节点元数据）："]
        // The plan keeps its timeline by episode, lane and start page.
        let scheduled = plan.timeline.filter { $0.episode != nil && retained.contains($0.beatID) }
        for slot in scheduled {
            guard let beat = byID[slot.beatID], let episode = slot.episode else { continue }
            lines.append("大纲：\(beat.title) [\(beat.id)] · 第\(episode)集 · \(plan.laneTitle(slot.lane)) · 第"
                         + (plan.pageRange(of: beat.id) ?? "?") + "页")
        }
        for beat in plan.beats.filter({ retained.contains($0.id) }).sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            if beat.workshopCardID == nil {
                lines.append("- \(beat.title) · 类型：\(beat.templateArea?.title ?? "节拍") · ID:\(beat.id)\n  正文（完整）：\n\(beat.body)")
            } else {
                lines.append("- 关联节拍：\(beat.title) · ID:\(beat.id) · 共创卡片：\(beat.workshopCardID!)")
            }
        }
        let connections = plan.connections.filter { retained.contains($0.sourceID) && retained.contains($0.targetID) }
        for link in connections { lines.append("节拍连线：\(byID[link.sourceID]?.title ?? "") [\(link.sourceID)] → \(byID[link.targetID]?.title ?? "") [\(link.targetID)]\(link.bidirectional ? "（双向）" : "")") }
        return retained.isEmpty ? "" : lines.joined(separator: "\n")
    }

    /// Linked beats follow their card. An unlinked typed card is 资料; an
    /// untyped one is a board idea and stays out until it is in an episode.
    private static func retainedBeats(plan: ScreenplayStoryPlan, workshop: StoryWorkshop, included: Set<UUID>) -> Set<UUID> {
        let scheduled = Set(plan.timeline.filter { $0.episode != nil }.map(\.beatID))
        return Set(plan.beats.compactMap { beat -> UUID? in
            guard let cardID = beat.workshopCardID else {
                return beat.templateArea != nil || scheduled.contains(beat.id) ? beat.id : nil
            }
            guard workshop.cards.first(where: { $0.id == cardID })?.archived != true else { return nil }
            return included.contains(cardID) ? beat.id : nil
        })
    }

    private static func boardSource(plan: ScreenplayStoryPlan?, workshop: StoryWorkshop) -> String {
        guard let plan else { return "" }
        let unlinked = retainedBeats(plan: plan, workshop: workshop, included: [])
        return plan.beats.filter { $0.workshopCardID == nil && unlinked.contains($0.id) }
            .map { "\($0.title)\n\($0.body)" }.joined(separator: "\n")
    }

    private static func cardMatches(_ card: WorkshopCard, names: [String]) -> Bool {
        names.contains { name in card.title.localizedCaseInsensitiveContains(name) || card.draft.localizedCaseInsensitiveContains(name) || card.lock?.text.localizedCaseInsensitiveContains(name) == true }
    }

    private static func names(for card: WorkshopCard, document: StoryWorkshop) -> [String] {
        var values = [card.title]
        if let change = document.revisionChanges?.first(where: { $0.id == card.id }) { values += [change.before.title, change.after.title] }
        // Explicit alias fields are evidence; do not infer arbitrary names from prose.
        let body = card.draft + "\n" + (card.lock?.text ?? "")
        if let regex = try? NSRegularExpression(pattern: #"(?:别名|旧名|曾用名|又名|昵称)\s*[:：]\s*([^\s，。；、\n（）()]{2,30})"#) {
            for match in regex.matches(in: body, range: NSRange(body.startIndex..<body.endIndex, in: body)) {
                if let range = Range(match.range(at: 1), in: body) { values.append(String(body[range])) }
            }
        }
        return values.flatMap { raw in
            let main = raw.replacingOccurrences(of: "：", with: ":").split(separator: ":", maxSplits: 1).last.map(String.init) ?? raw
            let cleaned = main.trimmingCharacters(in: .whitespacesAndNewlines)
            let withoutAlias = cleaned.replacingOccurrences(of: #"[（(].*$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            var alias = ""
            if let regex = try? NSRegularExpression(pattern: #"(?:（([^）]*)）|\(([^)]*)\))"#),
               let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)) {
                let first = match.range(at: 1)
                let second = match.range(at: 2)
                if first.location != NSNotFound { alias = (cleaned as NSString).substring(with: first) }
                else if second.location != NSNotFound { alias = (cleaned as NSString).substring(with: second) }
            }
            return [cleaned, withoutAlias, alias].filter { $0.count >= 2 }
        }
    }
}
