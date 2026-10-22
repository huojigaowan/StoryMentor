import Foundation

/// A reference points at existing entries; their text has one authoritative home.
nonisolated struct MaterialReference: Codable, Equatable, Identifiable, Sendable {
    nonisolated enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case reference, character, consequence, contains, setupPayoff, theme
        var id: Self { self }
        var title: String {
            switch self {
            case .reference: "参考"
            case .character: "涉及人物"
            case .consequence: "引出后果"
            case .contains: "包含"
            case .setupPayoff: "铺垫与回收"
            case .theme: "回应主题"
            }
        }
        var incomingTitle: String {
            switch self {
            case .reference: "被参考于"
            case .character: "参与"
            case .consequence: "起因"
            case .contains: "属于"
            case .setupPayoff: "对应铺垫"
            case .theme: "体现于"
            }
        }
    }

    var id = UUID()
    let sourceID: UUID
    let targetID: UUID
    let kind: Kind
}

nonisolated extension ScreenplayStoryPlan {
    /// Containment is a hierarchy. General references may form a network.
    func canReference(_ sourceID: UUID, to targetID: UUID, kind: MaterialReference.Kind) -> Bool {
        guard sourceID != targetID,
              let source = beats.first(where: { $0.id == sourceID }),
              let target = beats.first(where: { $0.id == targetID }),
              source.templateArea != nil, target.templateArea != nil,
              !materialReferences.contains(where: {
                  $0.sourceID == sourceID && $0.targetID == targetID && $0.kind == kind
              }) else { return false }
        if kind == .character { return target.templateArea == .characters }
        if kind == .theme { return target.templateArea == .theme }
        guard kind == .contains else { return true }
        var pending = [targetID]
        var visited = Set<UUID>()
        while let id = pending.popLast() {
            if id == sourceID { return false }
            guard visited.insert(id).inserted else { continue }
            pending += materialReferences.filter { $0.sourceID == id && $0.kind == .contains }.map(\.targetID)
        }
        return true
    }

    @discardableResult mutating func addReference(_ sourceID: UUID, to targetID: UUID,
                                                  kind: MaterialReference.Kind) -> Bool {
        guard canReference(sourceID, to: targetID, kind: kind) else { return false }
        materialReferences.append(MaterialReference(sourceID: sourceID, targetID: targetID, kind: kind))
        return true
    }

    func references(for id: UUID) -> [MaterialReference] {
        materialReferences.filter { $0.sourceID == id || $0.targetID == id }
    }
}
