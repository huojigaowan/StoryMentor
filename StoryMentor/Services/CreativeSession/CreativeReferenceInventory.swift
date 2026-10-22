import Foundation

/// A displayable receipt of the input that was actually sent, not a new search
/// through today's documents. It travels with the reply and its saved record.
nonisolated struct CreativeReferenceInventory: Codable, Equatable, Sendable {
    enum Category: String, Codable, CaseIterable, Sendable {
        case manuscript, material, outline, decision, memory

        var title: String {
            switch self {
            case .manuscript: "正文"
            case .material: "资料"
            case .outline: "大纲"
            case .decision: "作者决定"
            case .memory: "计划与问题"
            }
        }
    }

    enum Coverage: String, Codable, Sendable {
        case full, excerpt, titleOnly, notProvided, unknown

        var title: String {
            switch self {
            case .full: "完整提供"
            case .excerpt: "片段／摘要"
            case .titleOnly: "仅标题"
            case .notProvided: "未提供"
            case .unknown: "范围未知"
            }
        }
    }

    struct Part: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let label: String
        let text: String
        var sourceRange: CreativeTextRange? = nil
    }

    struct Entry: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let category: Category
        let title: String
        let coverage: Coverage
        let detail: String
        let parts: [Part]
    }

    var schemaVersion = 1
    let entries: [Entry]
    let omittedConversationMessages: Int

    var summary: String {
        let provided = entries.filter { [.full, .excerpt].contains($0.coverage) }.count
        let titles = entries.filter { $0.coverage == .titleOnly }.count
        let omitted = entries.filter { $0.coverage == .notProvided }.count
        let unknown = entries.filter { $0.coverage == .unknown }.count
        return "内容 \(provided) 项 · 仅标题 \(titles) 项 · 未提供 \(omitted) 项"
            + (unknown > 0 ? " · 范围未知 \(unknown) 项" : "")
    }

    init(input: String, requestIntent: CreativeIntent? = nil) throws {
        let sent = try JSONDecoder().decode(SentInput.self, from: Data(input.utf8))
        var entries = Self.manuscripts(sent)
        entries += Self.materials(sent, requestIntent: requestIntent)
        entries += Self.outline(sent, original: requestIntent?.episodePlan)
        entries += (sent.authorDecisions ?? []).map { decision in
            Entry(id: "decision:\(decision.id)", category: .decision, title: "作者决定",
                  coverage: .full, detail: "这次请求实际提供的决定。",
                  parts: [Part(id: decision.id.uuidString, label: "请求时的内容", text: decision.text)])
        }
        entries += (sent.storyNotes ?? []).map { note in
            Entry(id: "memory:\(note.id)", category: .memory, title: note.kind.title,
                  coverage: .full, detail: "这次请求实际提供的计划或问题。",
                  parts: [Part(id: note.id.uuidString, label: "请求时的内容", text: note.text)])
        }
        self.entries = entries
        omittedConversationMessages = sent.omittedConversationMessages ?? 0
    }

    private static func manuscripts(_ sent: SentInput) -> [Entry] {
        sent.sourceManifest.map { source in
            let excerpts = sent.excerpts.filter { $0.documentID == source.documentID }
                .sorted { $0.range.location < $1.range.location }
            let valid = excerpts.allSatisfy { excerpt in
                excerpt.sourceHash == source.contentHash && excerpt.range.location >= 0
                    && excerpt.range.length >= 0 && excerpt.range.location <= source.utf16Length
                    && excerpt.range.length <= source.utf16Length - excerpt.range.location
                    && excerpt.text.utf16.count == excerpt.range.length
            }
            let coverage: Coverage
            let detail: String
            if !valid {
                coverage = .unknown
                detail = "保存的片段与正文版本或范围不一致，不能确认提供范围。"
            } else if excerpts.isEmpty {
                coverage = .notProvided
                detail = source.utf16Length == 0 ? "这份正文当时为空。"
                    : "目录中有这份正文，但本次没有选入原文片段；可能与本轮关联较少或受篇幅限制。"
            } else if coversWholeSource(excerpts, length: source.utf16Length) {
                coverage = .full
                detail = "这次提供了该版本的全部正文。"
            } else {
                coverage = .excerpt
                detail = "仅提供下列 \(excerpts.count) 个片段，其余正文未提供。"
            }
            let parts = valid ? excerpts.enumerated().map { index, excerpt in
                Part(id: excerpt.id, label: "原文片段 \(index + 1) · \(excerpt.text.count) 字",
                     text: excerpt.text, sourceRange: excerpt.range)
            } : []
            return Entry(id: "manuscript:\(source.documentID)", category: .manuscript,
                         title: source.title.isEmpty ? "未命名正文" : source.title,
                         coverage: coverage, detail: detail, parts: parts)
        }
    }

    private static func coversWholeSource(_ excerpts: [CreativeContextExcerpt], length: Int) -> Bool {
        var end = 0
        for excerpt in excerpts {
            guard excerpt.range.location <= end else { return false }
            end = max(end, excerpt.range.location + excerpt.range.length)
        }
        return end == length
    }

    private static func materials(_ sent: SentInput, requestIntent: CreativeIntent?) -> [Entry] {
        let provided = sent.storyMaterials ?? []
        let original = requestIntent?.storyMaterials
        var entries = provided.map { material in
            let snapshot = original?.first { $0.id == material.id }
            let complete = snapshot.map { $0.text.utf16.elementsEqual(material.text.utf16) } ?? true
            return Entry(id: "material:\(material.id)", category: .material,
                         title: material.title.isEmpty ? material.kind : material.title,
                         coverage: complete ? .full : .excerpt,
                         detail: material.group + (material.binding ? " · 本故事设定" : " · 其他集的衔接参考"),
                         parts: [Part(id: material.id.uuidString, label: "请求时实际提供的内容", text: material.text)])
        }
        if let original {
            let providedIDs = Set(provided.map(\.id))
            entries += original.filter { !providedIDs.contains($0.id) }.map { material in
                Entry(id: "material:\(material.id)", category: .material,
                      title: material.title.isEmpty ? material.kind : material.title,
                      coverage: .notProvided,
                      detail: material.isBinding ? "本故事设定因本次篇幅限制未提供，仍需遵守，请自行核对。"
                        : "其他集的衔接资料；本轮相关性或篇幅筛选未选入。",
                      parts: [])
            }
        } else {
            // Older callers may not have the full material snapshot. The packet
            // only names omitted binding entries; never invent omitted IDs.
            entries += (sent.materialsCoverage?.omittedBindingTitles ?? []).enumerated().map { index, title in
                Entry(id: "omitted-material:\(index)", category: .material, title: title,
                      coverage: .notProvided, detail: "本故事设定因本次篇幅限制未提供，仍需遵守，请自行核对。", parts: [])
            }
        }
        return entries
    }

    private static func outline(_ sent: SentInput, original: CreativeEpisodePlan?) -> [Entry] {
        guard let plan = sent.episodePlan else { return [] }
        var entries: [Entry] = []
        for (laneIndex, lane) in plan.lanes.enumerated() {
            for card in lane.cards {
                let originalCard = original?.cards.first { $0.id == card.id }
                let missingReason: String
                if let originalCard {
                    missingReason = originalCard.text.isEmpty ? "；该卡片当时没有正文，只提供标题和位置。"
                        : "；篇幅限制，只提供标题和位置。"
                } else {
                    missingReason = "；本次只提供标题和位置，未提供卡片正文。"
                }
                let detail = "第\(plan.episode)集 · \(lane.title)"
                    + (card.pages.map { " · 第\($0)页" } ?? "")
                    + (card.text == nil ? missingReason : "")
                entries.append(Entry(id: "outline:\(laneIndex):\(card.id)", category: .outline,
                    title: card.title.isEmpty ? "未命名卡片" : card.title,
                    coverage: card.text == nil ? .titleOnly : .full, detail: detail,
                    parts: card.text.map { [Part(id: card.id.uuidString, label: "请求时的卡片内容", text: $0)] } ?? []))
            }
        }
        for other in plan.otherEpisodes {
            entries.append(Entry(id: "other-outline:\(other.episode)", category: .outline,
                title: "第\(other.episode)集大纲", coverage: .titleOnly,
                detail: "其他集仅提供卡片标题，防止把它们写进本集。",
                parts: [Part(id: "titles", label: "实际提供的标题", text: other.titles.joined(separator: "\n"))]))
        }
        if let original {
            let included = Set(plan.otherEpisodes.map(\.episode))
            entries += original.otherEpisodes.filter { !included.contains($0.episode) }.map { other in
                Entry(id: "other-outline:\(other.episode)", category: .outline,
                      title: "第\(other.episode)集大纲", coverage: .notProvided,
                      detail: "其他集标题因本次篇幅限制未提供。", parts: [])
            }
        }
        return entries
    }

    private struct SentInput: Decodable {
        let sourceManifest: [Manifest]
        let excerpts: [CreativeContextExcerpt]
        let storyMaterials: [Material]?
        let materialsCoverage: CreativeMaterialCoverage?
        let episodePlan: Plan?
        let authorDecisions: [CreativeAuthorDecision]?
        let storyNotes: [CreativeStoryNote]?
        let omittedConversationMessages: Int?
    }

    private struct Manifest: Decodable {
        let documentID: UUID
        let title: String
        let contentHash: String
        let utf16Length: Int
    }

    private struct Material: Decodable {
        let id: UUID
        let group: String
        let kind: String
        let title: String
        let binding: Bool
        let text: String
    }

    private struct Plan: Decodable {
        struct Card: Decodable {
            let id: UUID
            let title: String
            let text: String?
            let pages: String?
        }
        struct Lane: Decodable {
            let title: String
            let cards: [Card]
        }
        let episode: Int
        let lanes: [Lane]
        let otherEpisodes: [CreativeEpisodePlan.Reserved]
        let omittedTexts: [String]?
    }
}
