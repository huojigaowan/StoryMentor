import Foundation

/// Rules for cards that become immutable project-wide decisions once locked.
/// Keep this list deliberately small and explicit so adding a new global area
/// is a product decision rather than an accidental consequence of impact rank.
nonisolated enum WorkshopGlobalPolicy {
    static func isGlobal(area: WorkshopArea) -> Bool {
        [.premise, .theme, .conflict, .rule, .ending].contains(area)
    }

    static func isFinalized(_ card: WorkshopCard) -> Bool {
        isGlobal(area: card.area) && card.activeLockID != nil
    }

    static func requireMutable(_ card: WorkshopCard) throws {
        guard !isFinalized(card) else {
            throw WorkbenchError.message("\(card.title)已作为全局前提定案，后续创作须遵守；请调整下游方案。")
        }
    }

    static func requireRevisionMutable(_ card: WorkshopCard) throws {
        guard !isFinalized(card) else {
            throw WorkbenchError.message("修订批次不能替换已定案的全局前提：\(card.title)。后续创作须遵守，请调整下游方案。")
        }
    }

    /// A new global decision may only depend on other finalized global
    /// decisions. Existing historical cards are intentionally left untouched.
    static func validateBasisForNewLock(_ card: WorkshopCard, in document: StoryWorkshop) throws {
        let bases = card.links.filter { $0.role == .basis }
        for link in bases {
            guard let source = document.cards.first(where: { $0.id == link.sourceID }) else { continue }
            guard isFinalized(source), WorkshopPolicy.state(of: source, in: document) == .locked else {
                throw WorkbenchError.message("全局前提不能以可变的局部卡片“\(source.title)”为依据；请先锁定全局依据，或改为一起讨论。")
            }
        }
    }

    /// Protects the immutable portion of an already finalized global card at
    /// the persistence boundary. Discussion messages and other status fields
    /// remain writable, while all card identity/lock material stays fixed.
    static func validateTransition(from old: StoryWorkshop?, to new: StoryWorkshop) throws {
        let oldByID = Dictionary(uniqueKeysWithValues: (old?.cards ?? []).map { ($0.id, $0) })
        for oldCard in old?.cards ?? [] where isFinalized(oldCard) {
            guard let newCard = new.cards.first(where: { $0.id == oldCard.id }) else {
                throw WorkbenchError.message("已定案的全局前提不能被删除或归档。")
            }
            // 资料 has no locks any more. Retiring one leaves the card exactly as
            // it was locked, its versions kept; nothing else may change with it.
            if newCard.activeLockID == nil, newCard.area == oldCard.area, newCard.title == oldCard.title,
               newCard.draft == (oldCard.lock?.text ?? oldCard.draft),
               newCard.episodeOrdinal == oldCard.episodeOrdinal, newCard.archived == oldCard.archived,
               newCard.links == oldCard.links,
               newCard.versions.map(\.id) == oldCard.versions.map(\.id),
               newCard.versions.map(\.contentHash) == oldCard.versions.map(\.contentHash) {
                continue
            }
            guard newCard.area == oldCard.area,
                  newCard.title == oldCard.title,
                  newCard.draft == oldCard.draft,
                  newCard.episodeOrdinal == oldCard.episodeOrdinal,
                  newCard.archived == oldCard.archived,
                  newCard.links == oldCard.links,
                  newCard.usesLegacyContext == oldCard.usesLegacyContext,
                  newCard.migratedDependencyHash == oldCard.migratedDependencyHash,
                  newCard.activeLockID == oldCard.activeLockID,
                  newCard.versions.count == oldCard.versions.count,
                  newCard.versions.enumerated().allSatisfy({ index, version in
                      guard oldCard.versions.indices.contains(index) else { return false }
                      let prior = oldCard.versions[index]
                      return version.id == prior.id && version.number == prior.number &&
                          version.title == prior.title && version.text == prior.text &&
                          version.episodeOrdinal == prior.episodeOrdinal &&
                          version.dependencyHash == prior.dependencyHash &&
                          version.contentHash == prior.contentHash && version.createdAt == prior.createdAt
                  }) else {
                throw WorkbenchError.message("已定案的全局前提只能追加讨论或状态记录，不能修改内容、依据、归档状态或锁定版本。")
            }
        }
        for newCard in new.cards where isGlobal(area: newCard.area) && newCard.activeLockID != nil {
            if let oldCard = oldByID[newCard.id], isFinalized(oldCard) { continue }
            try validateBasisForNewLock(newCard, in: new)
        }
    }
}
