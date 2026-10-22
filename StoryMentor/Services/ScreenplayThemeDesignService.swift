import Foundation
import Observation

/// 编剧理论体系下的“一句话前提 / 一句话故事（Premise / Logline）”设计提案
struct ThemeDesignProposal: Identifiable, Codable, Equatable, Sendable {
    var id: UUID = UUID()
    var genre: String
    var theoryBasis: String
    var premise: String
    var breakdown: String
    var analysis: String

    enum CodingKeys: String, CodingKey {
        case id, genre, theoryBasis, premise, breakdown, analysis
    }

    init(
        id: UUID = UUID(),
        genre: String,
        theoryBasis: String,
        premise: String,
        breakdown: String,
        analysis: String
    ) {
        self.id = id
        self.genre = genre
        self.theoryBasis = theoryBasis
        self.premise = premise
        self.breakdown = breakdown
        self.analysis = analysis
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        self.genre = try container.decode(String.self, forKey: .genre)
        self.theoryBasis = try container.decode(String.self, forKey: .theoryBasis)
        self.premise = try container.decode(String.self, forKey: .premise)
        self.breakdown = try container.decode(String.self, forKey: .breakdown)
        self.analysis = try container.decode(String.self, forKey: .analysis)
    }
}

/// 主题设计模型返回的整体结果
struct ThemeDesignResult: Codable, Sendable {
    var proposals: [ThemeDesignProposal]
    var summary: String?
}

/// 节拍板主题设计会话状态（管理当前生成、历史提案及应用状态）
@MainActor
@Observable
final class ThemeDesignSession {
    var isGenerating: Bool = false
    var proposals: [ThemeDesignProposal] = []
    var summary: String? = nil
    var errorMessage: String? = nil
    var appliedProposalID: UUID? = nil
    var lastGeneratedAt: Date? = nil

    func reset() {
        isGenerating = false
        proposals = []
        summary = nil
        errorMessage = nil
        appliedProposalID = nil
        lastGeneratedAt = nil
    }
}

/// 主题设计服务：读取节拍板所有卡片与连线，通过 AI 生成符合编剧理论的 3 个一句话前提
enum ScreenplayThemeDesignService {
    struct RequestPayload: Codable, Sendable {
        struct CardItem: Codable, Sendable {
            var id: String
            var title: String
            var text: String
            var isPremise: Bool
        }
        struct ConnectionItem: Codable, Sendable {
            var from: String
            var to: String
        }
        var cards: [CardItem]
        var connections: [ConnectionItem]
        var currentPremise: String?
        var frame: String?
    }

    /// 提取节拍板上的所有有效卡片与关系
    static func extractBoardPayload(plan: ScreenplayStoryPlan, frame: String?) -> RequestPayload {
        let validBeats = plan.beats.filter { beat in
            if beat.isPremise { return false } // 现有前提单独传递
            let title = beat.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = beat.body.trimmingCharacters(in: .whitespacesAndNewlines)
            return !title.isEmpty || !body.isEmpty
        }

        let cards = validBeats.map { beat in
            RequestPayload.CardItem(
                id: beat.id.uuidString,
                title: beat.title.trimmingCharacters(in: .whitespacesAndNewlines),
                text: beat.body.trimmingCharacters(in: .whitespacesAndNewlines),
                isPremise: false
            )
        }

        let beatMap = Dictionary(plan.beats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let connections = plan.connections.compactMap { conn -> RequestPayload.ConnectionItem? in
            guard let from = beatMap[conn.sourceID], let to = beatMap[conn.targetID] else { return nil }
            let fromTitle = from.title.isEmpty ? (from.isPremise ? "一句话" : "卡片") : from.title
            let toTitle = to.title.isEmpty ? (to.isPremise ? "一句话" : "卡片") : to.title
            return RequestPayload.ConnectionItem(from: fromTitle, to: toTitle)
        }

        return RequestPayload(
            cards: cards,
            connections: connections,
            currentPremise: plan.premiseText,
            frame: frame?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? frame : nil
        )
    }

    /// 发起 AI 生成请求
    static func generate(
        plan: ScreenplayStoryPlan,
        frame: String?,
        store: LockedBundleStore,
        client: any StoryAICompleting
    ) async throws -> [ThemeDesignProposal] {
        let payload = extractBoardPayload(plan: plan, frame: frame)
        guard !payload.cards.isEmpty || payload.currentPremise != nil else {
            throw WorkbenchError.message("节拍板上还没有可用的卡片内容，请先在节拍板上记录情节或灵感。")
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let inputData = try encoder.encode(payload)
        let inputString = String(decoding: inputData, as: UTF8.self)

        let completion = try await client.perform(
            task: .themeDesign,
            input: inputString,
            store: store,
            revising: nil
        )

        return try parseProposals(from: completion.content)
    }

    /// 解析模型输出的 JSON
    static func parseProposals(from jsonString: String) throws -> [ThemeDesignProposal] {
        let clean = jsonString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^```json\\s*", with: "", options: .regularExpression)
            .replacingOccurrences(of: "^```\\s*", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s*```$", with: "", options: .regularExpression)

        guard let data = clean.data(using: .utf8) else {
            throw WorkbenchError.message("未能解析 AI 返回的主题设计结果。")
        }

        do {
            let result = try JSONDecoder().decode(ThemeDesignResult.self, from: data)
            if !result.proposals.isEmpty {
                return result.proposals
            }
        } catch {
            // 尝试直接作为数组解析
            if let proposals = try? JSONDecoder().decode([ThemeDesignProposal].self, from: data), !proposals.isEmpty {
                return proposals
            }
            throw WorkbenchError.message("AI 返回的主题格式不匹配：\(error.localizedDescription)")
        }

        throw WorkbenchError.message("未能获得有效的一句话故事方案。")
    }
}
