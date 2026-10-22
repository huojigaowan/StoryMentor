import Foundation

/// Novel requests bypass screenplay locks and Fountain prompts. The service
/// produces a candidate only; it has no editor, model-context or adoption API.
nonisolated enum LibraryAIService {
    static let maximumSelectionUTF16 = 12_000
    static let maximumBeforeUTF16 = 6_000
    static let maximumAfterUTF16 = 4_000
    static let maximumProposalUTF16 = 24_000

    static func prepare(action: LibraryAIAction, sheetID: UUID, title: String,
                        text: String, range: CreativeTextRange,
                        instruction: String = "", style: String = "", form: WritingForm? = nil,
                        projectContext: ProjectWritingContextPacket? = nil) throws -> LibraryAIRequest {
        try validRange(range.nsRange, in: text)
        let ns = text as NSString
        var selected = range.nsRange
        if action == .continueWriting {
            guard selected.length == 0 else {
                throw WorkbenchError.message("续写需要一个光标位置，请先收起选区；已有文字不会被替换。")
            }
        } else if selected.length == 0 {
            guard action == .feedback, ns.length > 0 else {
                throw WorkbenchError.message("请先选中一段文字，再使用\(action.title)。")
            }
            let probe = NSRange(location: min(selected.location, ns.length - 1), length: 0)
            selected = ns.paragraphRange(for: probe)
            if selected.length > maximumSelectionUTF16 {
                let start = max(selected.location, min(range.location, ns.length) - maximumSelectionUTF16 / 2)
                selected = inwardRange(in: ns, from: start,
                    through: min(NSMaxRange(selected), start + maximumSelectionUTF16))
            }
        }
        guard selected.length <= maximumSelectionUTF16 else {
            throw WorkbenchError.message("这段文字超过单次试写范围，请缩小选区。不会截掉所选内容后继续发送。")
        }
        try rejectCodeBlockSelection(selected, in: ns)
        let direction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let style = style.trimmingCharacters(in: .whitespacesAndNewlines)
        guard direction.utf16.count <= 4_000, style.utf16.count <= 2_000 else {
            throw WorkbenchError.message("这次要求或文风说明过长，请缩短后再试。")
        }
        let sourceSelection = ns.substring(with: selected)
        // Identity replacement also validates the endpoints without changing
        // the source; an empty caret may not sit inside an object either.
        try LibraryAIObjectPolicy.validate(text: text, range: CreativeTextRange(selected), replacement: sourceSelection)
        let objects = try LibraryAIObjectPolicy.objects(text: text, range: CreativeTextRange(selected))
        let id = UUID()
        let protections = objects.enumerated().map { index, object in
            LibraryAIProtectedObject(token: "⟦保留对象:\(id.uuidString):\(index)⟧",
                                     source: object.source, kind: object.kind.rawValue)
        }
        var masked = sourceSelection as NSString
        for (object, protection) in zip(objects, protections).reversed() {
            let local = NSRange(location: object.range.location - selected.location, length: object.range.length)
            masked = masked.replacingCharacters(in: local, with: protection.token) as NSString
        }
        let before = inwardRange(in: ns, from: max(0, selected.location - maximumBeforeUTF16), through: selected.location)
        let after = inwardRange(in: ns, from: NSMaxRange(selected),
            through: min(ns.length, NSMaxRange(selected) + maximumAfterUTF16))
        return LibraryAIRequest(id: id, sheetID: sheetID, title: title,
            sourceHash: LockedBundleStore.hash(text), sourceUTF16Count: ns.length,
            range: CreativeTextRange(selected), action: action,
            instruction: direction.isEmpty ? (form?.instruction(for: action) ?? action.defaultInstruction) : direction, style: style,
            selectedText: sourceSelection, before: ns.substring(with: before), after: ns.substring(with: after),
            beforeRange: CreativeTextRange(before), afterRange: CreativeTextRange(after),
            protectedObjects: protections, maskedSelection: masked as String,
            form: form, projectContext: projectContext)
    }

    @MainActor
    static func respond(request: LibraryAIRequest, currentProposal: String? = nil,
                        store: LockedBundleStore, client: any StoryAICompleting,
                        requestID: UUID) async throws -> LibraryAIReply {
        try Task.checkCancellation()
        let input = try encodedInput(request: request, currentProposal: currentProposal)
        let completion = try await client.perform(task: .libraryWriting, input: input, store: store,
            revising: nil, context: nil, requestID: requestID)
        try Task.checkCancellation()
        return try decode(content: completion.content, request: request)
    }

    static func encodedInput(request: LibraryAIRequest, currentProposal: String? = nil) throws -> String {
        guard request.schemaVersion == 1 else { throw WorkbenchError.message("这份小说试稿的请求版本无法识别。") }
        let proposal = try currentProposal.map { try maskProposal($0, for: request) }
        let input = Input(action: request.action.rawValue, instruction: request.instruction, style: request.style,
            documentTitle: request.title, selectedText: request.maskedSelection,
            before: request.before, after: request.after, currentProposal: proposal,
            protectedMarkers: request.protectedObjects.map(\.token),
            omittedBeforeUTF16: request.omittedBeforeUTF16, omittedAfterUTF16: request.omittedAfterUTF16,
            form: request.form?.title, formGuidance: request.form?.guidance, projectContext: request.projectContext)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(input), as: UTF8.self)
    }

    static func decode(content: String, request: LibraryAIRequest) throws -> LibraryAIReply {
        let normalized = try GeminiWebBridge.normalizedJSON(content)
        let response: Response
        do { response = try JSONDecoder().decode(Response.self, from: Data(normalized.utf8)) }
        catch { throw WorkbenchError.message("模型回复缺少完整的说明或试稿字段，原文和已有试稿没有改变。") }
        guard !response.reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkbenchError.message("模型没有给出有效说明，请调整要求后再试。")
        }
        let evidence = (response.evidence ?? []).filter { item in
            guard !item.quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            let source = item.sourceID == "selection" ? request.selectedText
                : request.projectContext?.excerpts.first(where: { $0.id == item.sourceID })?.text
            return source?.range(of: item.quote, options: .literal) != nil
        }
        if request.action.isReadOnly {
            guard response.proposal == nil else {
                throw WorkbenchError.message("本次是只读反馈，模型却返回了替换稿；这份结果未被采用，请重试。")
            }
            return LibraryAIReply(reply: response.reply, proposal: nil, request: request, evidence: evidence)
        }
        guard let candidate = response.proposal else {
            return LibraryAIReply(reply: response.reply, proposal: nil, request: request, evidence: evidence)
        }
        guard !candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              candidate.utf16.count <= maximumProposalUTF16 else {
            throw WorkbenchError.message("模型给出的试稿为空或过长，原文没有改变。")
        }
        let proposal = try restoreObjects(candidate, request: request)
        try validateProposal(proposal, request: request)
        return LibraryAIReply(reply: response.reply, proposal: proposal, request: request, evidence: evidence)
    }

    /// Also useful before retrying a hand-edited candidate. Final adoption must
    /// still validate against the complete live text through the editor bridge.
    static func validateProposal(_ proposal: String, request: LibraryAIRequest) throws {
        guard !request.action.isReadOnly else { throw WorkbenchError.message("只读反馈没有可采用的试稿。") }
        guard !proposal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              proposal.utf16.count <= maximumProposalUTF16 else {
            throw WorkbenchError.message("试稿为空或过长，请调整后再试。")
        }
        try LibraryAIObjectPolicy.validate(text: request.selectedText,
            range: CreativeTextRange(location: 0, length: request.selectedText.utf16.count), replacement: proposal)
        guard !proposal.contains("⟦保留对象:") else {
            throw WorkbenchError.message("试稿仍含有未恢复的文稿对象标记，原文没有改变。")
        }
    }

    private static func maskProposal(_ proposal: String, for request: LibraryAIRequest) throws -> String {
        try validateProposal(proposal, request: request)
        let objects = LibraryTextObject.objects(in: proposal)
        guard objects.count == request.protectedObjects.count,
              zip(objects, request.protectedObjects).allSatisfy({ pair in pair.0.source == pair.1.source && pair.0.kind.rawValue == pair.1.kind }) else {
            throw WorkbenchError.message("试稿中的链接、图片、脚注或表格已变化，请保留原对象后再试。")
        }
        var masked = proposal as NSString
        for (object, protection) in zip(objects, request.protectedObjects).reversed() {
            masked = masked.replacingCharacters(in: object.range, with: protection.token) as NSString
        }
        return masked as String
    }

    private static func restoreObjects(_ candidate: String, request: LibraryAIRequest) throws -> String {
        var previousEnd = 0
        for object in request.protectedObjects {
            let ns = candidate as NSString
            let match = ns.range(of: object.token, options: .literal)
            guard match.location != NSNotFound, match.location >= previousEnd,
                  ns.range(of: object.token, options: .literal,
                    range: NSRange(location: NSMaxRange(match), length: ns.length - NSMaxRange(match))).location == NSNotFound else {
                throw WorkbenchError.message("模型没有完整保留文稿对象，试稿未进入采用流程。可以缩小选区后再试。")
            }
            previousEnd = NSMaxRange(match)
        }
        var restored = candidate
        for object in request.protectedObjects { restored = restored.replacingOccurrences(of: object.token, with: object.source) }
        guard !restored.contains("⟦保留对象:") else {
            throw WorkbenchError.message("模型返回了无法识别的文稿对象标记，原文没有改变。")
        }
        return restored
    }

    private static func validRange(_ range: NSRange, in text: String) throws {
        let ns = text as NSString
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0,
              range.location <= ns.length, range.length <= ns.length - range.location else {
            throw WorkbenchError.message("选区已经变化，请重新选择需要处理的文字。")
        }
        let valid = range.length == 0
            ? (range.location == 0 || range.location == ns.length
                || ns.rangeOfComposedCharacterSequence(at: range.location).location == range.location)
            : ns.rangeOfComposedCharacterSequences(for: range) == range
        guard valid else { throw WorkbenchError.message("选区切开了一个完整字符，请重新选择文字。") }
    }

    /// Code can contain text that looks like a link without being one. This
    /// prose workflow rejects those ranges instead of retokenizing them as
    /// live objects after the surrounding fence has fallen outside the packet.
    private static func rejectCodeBlockSelection(_ range: NSRange, in text: NSString) throws {
        let blocks = MarkdownXL.blocks(in: text, around: range)
        func isCode(_ block: MarkdownXL.Block) -> Bool { block.kind == .code || block.kind == .codeFence }
        if let first = blocks.first, isCode(first) {
            throw WorkbenchError.message("写作 AI 暂不处理代码块内的文字。请把光标或选区移到普通正文。")
        }
        if blocks.contains(where: isCode) {
            throw WorkbenchError.message("选区包含代码块，写作 AI 不会把其中的文本当作链接或正文改写。请缩小到普通正文。")
        }
    }

    /// Clip inward, so a long emoji never pushes the packet beyond its budget.
    private static func inwardRange(in text: NSString, from start: Int, through end: Int) -> NSRange {
        var lower = start
        var upper = end
        if lower > 0, lower < text.length {
            let character = text.rangeOfComposedCharacterSequence(at: lower)
            if character.location != lower { lower = NSMaxRange(character) }
        }
        if upper > 0, upper < text.length {
            let character = text.rangeOfComposedCharacterSequence(at: upper)
            if character.location != upper { upper = character.location }
        }
        return NSRange(location: min(lower, upper), length: max(0, upper - lower))
    }

    private struct Input: Encodable {
        let action: String
        let instruction: String
        let style: String
        let documentTitle: String
        let selectedText: String
        let before: String
        let after: String
        let currentProposal: String?
        let protectedMarkers: [String]
        let omittedBeforeUTF16: Int
        let omittedAfterUTF16: Int
        let form: String?
        let formGuidance: String?
        let projectContext: ProjectWritingContextPacket?
    }

    private struct Response: Decodable {
        let reply: String
        let proposal: String?
        let evidence: [LibraryAIEvidence]?
        private enum CodingKeys: CodingKey { case reply, proposal, evidence }
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            guard values.contains(.proposal) else {
                throw DecodingError.keyNotFound(CodingKeys.proposal,
                    .init(codingPath: decoder.codingPath, debugDescription: "Explicit proposal or null required."))
            }
            reply = try values.decode(String.self, forKey: .reply)
            proposal = try values.decodeIfPresent(String.self, forKey: .proposal)
            evidence = try values.decodeIfPresent([LibraryAIEvidence].self, forKey: .evidence)
        }
    }
}
