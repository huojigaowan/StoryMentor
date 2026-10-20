import Foundation

nonisolated enum WorkshopRevisionMode: String, Codable, Sendable {
    case propagation, directionChange
}

nonisolated enum WorkshopRevisionBatchStatus: String, Codable, Sendable {
    case queued, running, paused, interrupted, awaitingReview, blocked, applied, cancelled, stale
    var title: String {
        switch self {
        case .queued: "等待处理"
        case .running: "后台处理中"
        case .paused: "已暂停"
        case .interrupted: "等待继续"
        case .awaitingReview: "等待作者审核"
        case .blocked: "一致性检查需处理"
        case .applied: "已采用"
        case .cancelled: "已取消，候选保留"
        case .stale: "依据已变化，请重新建立批次"
        }
    }
}

nonisolated enum WorkshopRevisionItemStatus: String, Codable, Sendable {
    case pending, generating, generated, failed, applied
    var title: String {
        switch self {
        case .pending: "待处理"
        case .generating: "生成中"
        case .generated: "候选已保存"
        case .failed: "待处理问题"
        case .applied: "已采用"
        }
    }
}

nonisolated struct WorkshopRevisionItem: Codable, Identifiable, Sendable {
    var id: UUID { before.cardID }
    let before: WorkshopCardSnapshot
    var proposal: String?
    var explanation = ""
    var status: WorkshopRevisionItemStatus = .pending
    var reviewed = false
    var error: String?
    /// Safe, user-visible provider labels. Transport/request IDs are deliberately
    /// not persisted here so a retry cannot be mistaken for the original call.
    var generationProvider: String?
    var generationModel: String?
    var reviewProvider: String?
    var reviewModel: String?
}

nonisolated struct WorkshopRevisionProviderTransition: Codable, Sendable {
    let date: Date
    let generationProvider: String?
    let generationModel: String?
    let reviewProvider: String?
    let reviewModel: String?
}

nonisolated struct WorkshopRevisionFinding: Codable, Sendable {
    let cardID: UUID
    let candidateQuote: String
    let evidenceQuote: String
    let reason: String
}

nonisolated struct WorkshopRevisionReview: Codable, Sendable {
    static let dimensions = ["direction", "lockedFacts", "characters", "relationships", "timeline", "causality"]
    let verdict: String
    let checkedCardIDs: [UUID]
    let checks: [ConsistencyCheck]
    let findings: [WorkshopRevisionFinding]
    var passed: Bool {
        verdict == "pass" && checks.count == Self.dimensions.count &&
        Set(checks.map(\.dimension)) == Set(Self.dimensions) &&
        checks.allSatisfy { $0.status == "pass" && !$0.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } && findings.isEmpty
    }
    var report: String {
        let titles = ["direction": "创作方向", "lockedFacts": "锁定约束", "characters": "人物与动机",
                      "relationships": "人物关系", "timeline": "时间与知情边界", "causality": "因果与衔接",
                      "pass": "通过", "block": "需修正", "uncertain": "待确认"]
        return (passed ? "一致性检查通过，仍需作者审核。" : "发现问题或不确定事项，暂不能采用。") + "\n\n" +
            checks.map { "\(titles[$0.dimension] ?? $0.dimension)：\(titles[$0.status] ?? $0.status) — \($0.reason)" }.joined(separator: "\n") +
            (findings.isEmpty ? "" : "\n\n" + findings.map {
                "候选原句：\($0.candidateQuote)\n核对依据：\($0.evidenceQuote)\n\($0.reason)"
            }.joined(separator: "\n\n"))
    }
}

nonisolated struct WorkshopRevisionBatch: Codable, Identifiable, Sendable {
    let id: UUID
    let projectID: UUID
    var revision = 0
    var status: WorkshopRevisionBatchStatus = .queued
    /// Optional in persisted records for compatibility with pre-direction batches.
    var mode: WorkshopRevisionMode = .propagation
    let createdAt: Date
    let sourceIDs: [UUID]
    let changes: [WorkshopCardChange]
    let instruction: String
    let contextFingerprint: String
    var items: [WorkshopRevisionItem]
    var review: WorkshopRevisionReview?
    var checkedCount = 0
    var reviewedCandidateHash: String?
    /// Individual review receipts are bound to the exact candidate for that card.
    var perItemReviews: [UUID: WorkshopRevisionReview]?
    var perItemReviewHashes: [UUID: String]?
    /// The final review is bound to the exact full candidate batch.
    var finalReviewHash: String?
    /// Migration-only receipt for batches written before per-item receipts.
    /// It records coverage without pretending the old cumulative review was per-card.
    var legacyReview: WorkshopRevisionReview?
    var legacyReviewedCount: Int?
    var legacyCandidateHash: String?
    /// Optional so records written before provider provenance was introduced
    /// continue to decode without a migration rewrite.
    var providerHistory: [WorkshopRevisionProviderTransition]?
    var error: String?
    var finishedAt: Date?

    var isDirectionChange: Bool { mode == .directionChange }

    enum CodingKeys: String, CodingKey {
        case id, projectID, revision, status, mode, createdAt, sourceIDs, changes, instruction,
             contextFingerprint, items, review, checkedCount, reviewedCandidateHash,
             perItemReviews, perItemReviewHashes, finalReviewHash, legacyReview,
             legacyReviewedCount, legacyCandidateHash, providerHistory, error, finishedAt
    }

    init(id: UUID, projectID: UUID, revision: Int = 0, status: WorkshopRevisionBatchStatus = .queued,
         mode: WorkshopRevisionMode = .propagation, createdAt: Date, sourceIDs: [UUID],
         changes: [WorkshopCardChange], instruction: String, contextFingerprint: String,
         items: [WorkshopRevisionItem], review: WorkshopRevisionReview? = nil, checkedCount: Int = 0,
         reviewedCandidateHash: String? = nil, perItemReviews: [UUID: WorkshopRevisionReview]? = nil,
         perItemReviewHashes: [UUID: String]? = nil, finalReviewHash: String? = nil,
         legacyReview: WorkshopRevisionReview? = nil, legacyReviewedCount: Int? = nil,
         legacyCandidateHash: String? = nil, providerHistory: [WorkshopRevisionProviderTransition]? = nil,
         error: String? = nil, finishedAt: Date? = nil) {
        self.id = id; self.projectID = projectID; self.revision = revision; self.status = status; self.mode = mode
        self.createdAt = createdAt; self.sourceIDs = sourceIDs; self.changes = changes; self.instruction = instruction
        self.contextFingerprint = contextFingerprint; self.items = items; self.review = review
        self.checkedCount = checkedCount; self.reviewedCandidateHash = reviewedCandidateHash
        self.perItemReviews = perItemReviews; self.perItemReviewHashes = perItemReviewHashes
        self.finalReviewHash = finalReviewHash; self.legacyReview = legacyReview
        self.legacyReviewedCount = legacyReviewedCount; self.legacyCandidateHash = legacyCandidateHash
        self.providerHistory = providerHistory; self.error = error; self.finishedAt = finishedAt
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); projectID = try c.decode(UUID.self, forKey: .projectID)
        revision = try c.decodeIfPresent(Int.self, forKey: .revision) ?? 0
        status = try c.decodeIfPresent(WorkshopRevisionBatchStatus.self, forKey: .status) ?? .queued
        mode = try c.decodeIfPresent(WorkshopRevisionMode.self, forKey: .mode) ?? .propagation
        createdAt = try c.decode(Date.self, forKey: .createdAt); sourceIDs = try c.decode([UUID].self, forKey: .sourceIDs)
        changes = try c.decode([WorkshopCardChange].self, forKey: .changes); instruction = try c.decode(String.self, forKey: .instruction)
        contextFingerprint = try c.decode(String.self, forKey: .contextFingerprint); items = try c.decode([WorkshopRevisionItem].self, forKey: .items)
        review = try c.decodeIfPresent(WorkshopRevisionReview.self, forKey: .review); checkedCount = try c.decodeIfPresent(Int.self, forKey: .checkedCount) ?? 0
        reviewedCandidateHash = try c.decodeIfPresent(String.self, forKey: .reviewedCandidateHash)
        perItemReviews = try c.decodeIfPresent([UUID: WorkshopRevisionReview].self, forKey: .perItemReviews)
        perItemReviewHashes = try c.decodeIfPresent([UUID: String].self, forKey: .perItemReviewHashes)
        finalReviewHash = try c.decodeIfPresent(String.self, forKey: .finalReviewHash)
        legacyReview = try c.decodeIfPresent(WorkshopRevisionReview.self, forKey: .legacyReview)
        legacyReviewedCount = try c.decodeIfPresent(Int.self, forKey: .legacyReviewedCount); legacyCandidateHash = try c.decodeIfPresent(String.self, forKey: .legacyCandidateHash)
        providerHistory = try c.decodeIfPresent([WorkshopRevisionProviderTransition].self, forKey: .providerHistory)
        error = try c.decodeIfPresent(String.self, forKey: .error); finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
    }

    static func candidateHash(_ items: [WorkshopRevisionItem]) -> String {
        LockedBundleStore.hash(items.map {
            let text = $0.proposal ?? ""
            return "\($0.id.uuidString)|\(text.utf8.count)|\(text)"
        }.joined(separator: "\n"))
    }
}
