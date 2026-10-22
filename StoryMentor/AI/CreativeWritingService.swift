import Foundation

nonisolated struct CreativeWritingReply: Sendable {
    let reply: String
    let replacement: String?
    let readDocumentIDs: [UUID]
    let contextFingerprint: String
    let evidence: [CreativeEvidenceReference]
    let coverage: CreativeContextCoverage
    let referenceInventory: CreativeReferenceInventory?

    init(reply: String, replacement: String?, readDocumentIDs: [UUID] = [],
         contextFingerprint: String = "", evidence: [CreativeEvidenceReference] = [],
         coverage: CreativeContextCoverage = .init(), referenceInventory: CreativeReferenceInventory? = nil) {
        self.reply = reply; self.replacement = replacement
        self.readDocumentIDs = readDocumentIDs; self.contextFingerprint = contextFingerprint
        self.evidence = evidence; self.coverage = coverage
        self.referenceInventory = referenceInventory
    }
}

/// One explicit author request, one provider request. There is no automatic
/// card creation, adoption, or model fallback.
@MainActor
enum CreativeWritingService {
    static func respond(
        intent: CreativeIntent, sources: [CreativeDocumentSnapshot],
        conversation: [ChatMessage], currentProposal: String?,
        store: LockedBundleStore, client: any StoryAICompleting, requestID: UUID,
        progress: (@MainActor @Sendable (String) -> Void)? = nil
    ) async throws -> CreativeWritingReply {
        try Task.checkCancellation()
        progress?("正在定位原文与跨集片段…")
        let preparation = Task.detached(priority: .userInitiated) {
            try CreativeWritingContextBuilder.make(
                intent: intent, sources: sources, conversation: conversation, currentProposal: currentProposal
            )
        }
        let packet = try await withTaskCancellationHandler(
            operation: { try await preparation.value },
            onCancel: { preparation.cancel() }
        )
        try Task.checkCancellation()
        progress?("正在请求当前模型，等待试稿…")
        let completion = try await client.perform(
            task: .creativeWriting, input: packet.input, store: store,
            revising: nil, context: nil, requestID: requestID
        )
        try Task.checkCancellation()
        progress?("正在核对回复格式与原文引用…")
        return try decode(completion.content, packet: packet, requestIntent: intent)
    }

    static func decode(_ content: String, packet: CreativeWritingContextPacket,
                       requestIntent: CreativeIntent? = nil) throws -> CreativeWritingReply {
        let normalized = try GeminiWebBridge.normalizedJSON(content)
        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: Data(normalized.utf8))
        } catch {
            throw WorkbenchError.message("模型回复缺少完整的讨论或试稿字段。原稿与已有候选已保留，请调整要求后重试。")
        }
        guard !response.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("模型没有给出有效回复，原稿与已有候选已保留。")
        }
        var verified: [CreativeEvidenceReference] = []
        var unverified = 0
        var seen = Set<String>()
        for item in response.evidence {
            guard let evidence = CreativeWritingContextBuilder.verifiedEvidence(
                sourceID: item.sourceID, quote: item.quote, note: item.note, excerpts: packet.excerpts
            ) else { unverified += 1; continue }
            let key = "\(evidence.documentID):\(evidence.range.location):\(evidence.range.length)"
            if seen.insert(key).inserted { verified.append(evidence) }
        }
        var qualification = unverified > 0
            ? "\n\n有 \(unverified) 条模型引用未能在本次原文中唯一定位，未列为已核验依据。相关判断仍需你核对。"
            : ""
        let omitted = packet.materials.omittedBindingTitles
        if !omitted.isEmpty {
            let names = omitted.prefix(8).map { "「\($0)」" }.joined(separator: "、") + (omitted.count > 8 ? " 等" : "")
            qualification += "\n\n需要遵守的资料共 \(packet.materials.bindingTotal) 条，其中 \(omitted.count) 条因篇幅这次没有提供给 AI：\(names)。这些设定本次没有被对照，请自行核对。"
        }
        let omittedPlan = packet.omittedPlanTitles
        if !omittedPlan.isEmpty {
            let names = omittedPlan.prefix(8).map { "「\($0)」" }.joined(separator: "、") + (omittedPlan.count > 8 ? " 等" : "")
            qualification += "\n\n本集大纲上有 \(omittedPlan.count) 张卡片因篇幅这次只提供了标题和位置：\(names)。它们的内容本次没有被对照。"
        }
        return CreativeWritingReply(
            reply: response.reply + qualification, replacement: response.proposal,
            readDocumentIDs: packet.readDocumentIDs, contextFingerprint: packet.fingerprint,
            evidence: verified, coverage: packet.coverage,
            referenceInventory: try? CreativeReferenceInventory(input: packet.input, requestIntent: requestIntent)
        )
    }

    private nonisolated struct ModelEvidence: Decodable {
        let sourceID: String
        let quote: String
        let note: String
    }

    private nonisolated struct Response: Decodable {
        let reply: String
        let proposal: String?
        let evidence: [ModelEvidence]

        private enum CodingKeys: String, CodingKey { case reply, proposal, evidence }
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            guard values.contains(.proposal), values.contains(.evidence) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                    debugDescription: "The response must explicitly include proposal and evidence."))
            }
            reply = try values.decode(String.self, forKey: .reply)
            proposal = try values.decodeIfPresent(String.self, forKey: .proposal)
            evidence = try values.decode([ModelEvidence].self, forKey: .evidence)
        }
    }
}
