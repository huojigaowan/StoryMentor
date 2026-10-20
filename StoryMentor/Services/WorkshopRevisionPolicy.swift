import Foundation

nonisolated enum WorkshopRevisionPolicy {
    static func recordChanges(before: StoryWorkshop, after: inout StoryWorkshop) {
        let old = Dictionary(uniqueKeysWithValues: before.cards.map { ($0.id, WorkshopCardSnapshot($0)) })
        let now = Dictionary(uniqueKeysWithValues: after.cards.map { ($0.id, WorkshopCardSnapshot($0)) })
        var changes = Dictionary(uniqueKeysWithValues: (after.revisionChanges ?? []).map { ($0.id, $0) })
        for id in Set(old.keys).intersection(now.keys) {
            guard old[id]!.area != .manuscript, old[id]!.contentHash != now[id]!.contentHash else { continue }
            let base = changes[id]?.before ?? old[id]!
            if base.contentHash == now[id]!.contentHash { changes.removeValue(forKey: id) }
            else { changes[id] = WorkshopCardChange(before: base, after: now[id]!, changedAt: .now) }
        }
        after.revisionChanges = changes.isEmpty ? nil : changes.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    static func impacts(document: StoryWorkshop, changedIDs: Set<UUID>) -> [WorkshopCardImpact] {
        let active = document.cards.filter { !$0.archived && $0.area != .manuscript }
        let byID = Dictionary(uniqueKeysWithValues: document.cards.map { ($0.id, $0) })
        var result: [UUID: (reasons: Set<String>, sources: Set<UUID>, inferred: Bool)] = [:]
        var explicitSources: [UUID: Set<UUID>] = [:]
        let changed = changedIDs.compactMap { byID[$0] }
        let basisReverse = Dictionary(grouping: active.flatMap { card in
            card.links.filter { $0.role == .basis }.map { ($0.sourceID, card.id) }
        }, by: \.0).mapValues { $0.map(\.1) }
        for source in changed {
            var queue = basisReverse[source.id] ?? []
            var visited = Set<UUID>()
            while let targetID = queue.popLast() {
                guard visited.insert(targetID).inserted, let target = byID[targetID], !target.archived, target.area != .manuscript else { continue }
                add(target.id, reason: "依据元素发生变化", source: source.id, inferred: false, to: &result)
                explicitSources[target.id, default: []].insert(source.id)
                queue.append(contentsOf: basisReverse[target.id] ?? [])
            }
            for target in active where target.id != source.id {
                let related = target.links.contains { $0.role == .related && $0.sourceID == source.id }
                    || source.links.contains { $0.role == .related && $0.sourceID == target.id }
                if related { add(target.id, reason: "关联元素发生变化", source: source.id, inferred: true, to: &result) }
                let referenceNames = names(for: source, document: document)
                if [.characters, .location, .prop].contains(source.area), referenceNames.contains(where: { contains($0, in: target) }) {
                    add(target.id, reason: source.area == .characters ? "人物名称出现在卡片内容中" : "元素名称出现在卡片内容中", source: source.id, inferred: true, to: &result)
                }
                if source.area.usesEpisode && target.area.usesEpisode && source.episodeOrdinal == target.episodeOrdinal {
                    add(target.id, reason: "同集内容可能需要复核", source: source.id, inferred: true, to: &result)
                }
                if globalDirection(source.area), rank(source.area) <= rank(target.area) {
                    add(target.id, reason: "创作方向变化可能影响后续内容（待核对）", source: source.id, inferred: true, to: &result)
                }
                if reverseDirection(source.area) {
                    add(target.id, reason: "全局设定变化可能影响其他卡片（待核对）", source: source.id, inferred: true, to: &result)
                }
            }
        }
        return active.filter { !changedIDs.contains($0.id) }.compactMap { card in
            guard let value = result[card.id] else { return nil }
            let hash = WorkshopCardSnapshot(card).contentHash
            let unresolved = value.sources.filter { sourceID in
                document.revisionChanges?.first(where: { $0.id == sourceID })?.resolvedTargetHashes?[card.id] != hash
            }
            guard !unresolved.isEmpty else { return nil }
            let explicit = !unresolved.isDisjoint(with: explicitSources[card.id] ?? [])
            let reasons = value.reasons.filter { $0 != "依据元素发生变化" || explicit }.sorted()
            return WorkshopCardImpact(id: card.id, reasons: reasons, sourceIDs: unresolved.sorted { $0.uuidString < $1.uuidString }, inferred: !explicit)
        }
    }

    static func orderedCardIDs(_ selected: Set<UUID>, document: StoryWorkshop) throws -> [UUID] {
        let byID = Dictionary(uniqueKeysWithValues: document.cards.map { ($0.id, $0) })
        for id in selected {
            guard let card = byID[id] else { throw WorkbenchError.message("排序所选卡片不存在。") }
            guard !card.archived else { throw WorkbenchError.message("归档卡片不能参与修订排序。") }
            guard card.area != .manuscript else { throw WorkbenchError.message("单集正文不能参与卡片修订排序。") }
        }
        var state: [UUID: Int] = [:], output: [UUID] = []
        func visit(_ id: UUID) throws {
            if state[id] == 1 { throw WorkbenchError.message("依据关系形成循环，无法排序。") }
            if state[id] == 2 { return }
            guard let card = byID[id] else { throw WorkbenchError.message("依据卡片不存在。") }
            guard !card.archived else { throw WorkbenchError.message("依据卡片已归档，无法排序。") }
            guard card.area != .manuscript else { throw WorkbenchError.message("单集正文不能作为修订依据。") }
            state[id] = 1
            let bases = card.links.filter { $0.role == .basis }.map(\.sourceID).sorted {
                (byID[$0].map(stableKey) ?? $0.uuidString) < (byID[$1].map(stableKey) ?? $1.uuidString)
            }
            for base in bases { try visit(base) }
            state[id] = 2
            if selected.contains(id) { output.append(id) }
        }
        for id in selected.sorted(by: { stableKey(byID[$0]!) < stableKey(byID[$1]!) }) { try visit(id) }
        return output
    }

    private static func add(_ id: UUID, reason: String, source: UUID, inferred: Bool, to result: inout [UUID: (reasons: Set<String>, sources: Set<UUID>, inferred: Bool)]) {
        let existed = result[id] != nil
        var value = result[id] ?? ([], [], inferred)
        value.reasons.insert(reason); value.sources.insert(source); value.inferred = value.inferred || inferred
        if existed, !inferred { value.inferred = false }
        result[id] = value
    }
    private static func contains(_ name: String, in card: WorkshopCard) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (card.title.localizedCaseInsensitiveContains(name) || card.draft.localizedCaseInsensitiveContains(name))
    }
    private static func names(for source: WorkshopCard, document: StoryWorkshop) -> [String] {
        var titles = [source.title]
        if let change = document.revisionChanges?.first(where: { $0.id == source.id }) {
            titles += [change.before.title, change.after.title]
        }
        guard [.characters, .location, .prop].contains(source.area) else { return titles }
        return titles.flatMap { title in
            let main = title.replacingOccurrences(of: "：", with: ":").split(separator: ":", maxSplits: 1).last.map(String.init) ?? title
            let cleaned = main.trimmingCharacters(in: .whitespacesAndNewlines)
            let open = cleaned.firstIndex(where: { $0 == "（" || $0 == "(" })
            let close = open.flatMap { start in cleaned[start...].firstIndex(where: { $0 == "）" || $0 == ")" }) }
            let aliases: [String] = if let open, let close, open < close { [String(cleaned[cleaned.index(after: open)..<close])] } else { [] }
            let withoutAlias = cleaned.replacingOccurrences(of: #"[（(].*$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return ([cleaned, withoutAlias] + aliases).filter { $0.count >= 2 }
        }
    }
    private static func globalDirection(_ area: WorkshopArea) -> Bool { WorkshopGlobalPolicy.isGlobal(area: area) }
    // Broad review scope is separate from immutable global decisions: a whole
    // synopsis or structural revision may need review across every storyline.
    private static func reverseDirection(_ area: WorkshopArea) -> Bool { [.synopsis, .structure, .timeline, .world].contains(area) }
    private static func rank(_ area: WorkshopArea) -> Int {
        area.influenceLevel.rawValue
    }
    private static func stableKey(_ card: WorkshopCard) -> String {
        String(format: "%02d|%02d|%03d|%@|%@", rank(card.area), card.area.influenceOrder, card.episodeOrdinal, card.title, card.id.uuidString)
    }
}
