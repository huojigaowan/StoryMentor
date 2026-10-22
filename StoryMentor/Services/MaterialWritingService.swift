import Foundation

/// What one 资料试写 round works on.
nonisolated struct MaterialTrialScope: Codable, Equatable, Sendable {
    nonisolated enum Kind: String, Codable, CaseIterable, Sendable {
        /// The entry is empty: write a first version.
        case draft
        /// Fill what is empty or plainly missing; keep the rest as it is.
        case fill
        /// Rework only the selected passage.
        case selection
        /// Polish the whole entry.
        case whole
        /// Write on from the end.
        case append
        /// Work 正文整理's news into the entry.
        case merge
        /// Read-only planning feedback; never offers an adoptable replacement.
        case review
    }

    var kind: Kind
    /// For `.selection`: where the passage was in the entry's text, in UTF-16.
    var range: CreativeTextRange?

    init(kind: Kind, range: CreativeTextRange? = nil) {
        self.kind = kind
        self.range = range
    }

    var title: String {
        switch kind {
        case .draft: "起稿"
        case .fill: "补全空白"
        case .selection: "改所选"
        case .whole: "改整条"
        case .append: "接着写"
        case .merge: "整合正文整理"
        case .review: "检查规划"
        }
    }

    var symbol: String {
        switch kind {
        case .draft: "sparkle"
        case .fill: "text.badge.plus"
        case .selection: "selection.pin.in.out"
        case .whole: "doc.text"
        case .append: "text.append"
        case .merge: "arrow.triangle.merge"
        case .review: "checklist"
        }
    }

    var placeholder: String {
        switch kind {
        case .draft: "一句话：想要一个怎样的设定？可以留空"
        case .fill: "想先补哪里？可以留空"
        case .selection: "这一段想怎么改？"
        case .whole: "想怎么改？比如：再具体一点，别写成百科"
        case .append: "接下来写什么？可以留空"
        case .merge: "整合时要注意什么？可以留空"
        case .review: "检查动机、因果、信息与分场衔接，可补充关注点"
        }
    }

    /// Rounds that need no words from the author.
    var acceptsEmptyInstruction: Bool { kind != .selection && kind != .whole }
}

/// News from 正文整理 to work into an entry.
nonisolated struct MaterialTrialNote: Codable, Equatable, Sendable {
    let itemID: UUID
    let episodeID: UUID
    let episode: String
    let text: String
    let quote: String?
}

/// A beat-board card that is not 资料: an idea or a note such as the genre or
/// the length the author wants.
nonisolated struct MaterialBoardCard: Codable, Equatable, Sendable {
    let title: String
    let text: String
    /// "第1集 · 大纲 1 · 4–5.125" when it sits on an outline; nil when only on the board.
    let outline: String?
}

nonisolated struct MaterialBoard: Equatable, Sendable {
    var cards: [MaterialBoardCard] = []
    /// "A → B" for each line drawn between cards.
    var connections: [String] = []

    /// Cards sent before whose title and text are no longer on the board.
    static func dropped(from sent: [MaterialBoardCard], now cards: [MaterialBoardCard]) -> [MaterialBoardCard] {
        sent.filter { old in !cards.contains { $0.title == old.title && $0.text == old.text } }
    }

    static func union(_ sent: [MaterialBoardCard], _ cards: [MaterialBoardCard]) -> [MaterialBoardCard] {
        sent + cards.filter { card in !sent.contains { $0.title == card.title && $0.text == card.text } }
    }
}

nonisolated struct MaterialWritingRequest: Sendable {
    let entryID: UUID
    let area: WorkshopArea
    let title: String
    /// The entry as it was when the round began.
    let text: String
    let scope: MaterialTrialScope
    let instruction: String
    let notes: [MaterialTrialNote]
    let conversation: [ChatMessage]
    /// The trial on the paper, with the author's edits; nil starts from `text`.
    let currentProposal: String?
    /// The rest of the 资料, this entry left out.
    let materials: [CreativeStoryMaterial]
    var references: [MaterialReference] = []
    /// The beat board's own cards and lines; empty for the planning check.
    var board = MaterialBoard()
    /// Cards this round sent earlier that are gone from the board now.
    var droppedBoard: [MaterialBoardCard] = []
}

nonisolated struct MaterialWritingReply: Equatable, Sendable {
    let reply: String
    /// The entry's complete new text, or nil when the model only talked.
    let proposal: String?
}

/// One explicit author request, one provider request, nothing written until
/// the author keeps the trial.
@MainActor
enum MaterialWritingService {
    static let materialsUTF16 = 24_000
    static let boardUTF16 = 16_000
    static let droppedBoardUTF16 = 6_000
    static let maximumEntryUTF16 = 20_000
    static let selectionContextUTF16 = 200

    static func prepare(_ request: MaterialWritingRequest) throws
        -> (input: String, omitted: [String], omittedBoard: [String]) {
        guard request.text.utf16.count <= maximumEntryUTF16,
              (request.currentProposal?.utf16.count ?? 0) <= maximumEntryUTF16 else {
            throw WorkbenchError.message("这条资料超过 \(maximumEntryUTF16.formatted()) 字符，请先拆成几条再试。")
        }
        let text = request.text as NSString
        var selection: Input.Selection?
        if request.scope.kind == .selection {
            guard let range = request.scope.range?.nsRange, range.length > 0,
                  NSMaxRange(range) <= text.length else {
                throw WorkbenchError.message("请先在资料里选中要改的一段。")
            }
            let beforeStart = max(0, range.location - selectionContextUTF16)
            let afterEnd = min(text.length, NSMaxRange(range) + selectionContextUTF16)
            selection = .init(
                before: text.substring(with: NSRange(location: beforeStart, length: range.location - beforeStart)),
                text: text.substring(with: range),
                after: text.substring(with: NSRange(location: NSMaxRange(range), length: afterEnd - NSMaxRange(range))))
        }
        let chosen = choose(request.materials.filter { $0.id != request.entryID })
        let board = chooseBoard(request.board)
        let area = request.area.materialArea
        let input = Input(
            entry: .init(id: request.entryID, group: area.materialGroup.title, kind: area.title, title: request.title,
                         text: request.text, fields: area.templateFields, form: area.pillar != nil,
                         question: area.question, focus: area.craftFocus),
            scope: .init(kind: request.scope.kind.rawValue, selection: selection),
            instruction: request.instruction,
            notes: request.notes.map { .init(episode: $0.episode, text: $0.text, quote: $0.quote) },
            conversation: request.conversation.map { .init(role: $0.role, content: $0.content) },
            currentProposal: request.currentProposal,
            storyMaterials: chosen.sent.map {
                .init(id: $0.id, group: $0.groupTitle, kind: $0.kind, title: $0.title, episode: $0.episode,
                      binding: $0.isBinding, text: $0.text)
            },
            links: Array(Dictionary(request.references.map { ($0.id, $0) }
                + chosen.sent.flatMap { ($0.references ?? []).map { ($0.id, $0) } },
                uniquingKeysWith: { first, _ in first }).values).sorted { $0.id.uuidString < $1.id.uuidString },
            omittedMaterialTitles: chosen.omitted,
            boardCards: board.cards, boardConnections: board.connections, omittedBoardTitles: board.omitted,
            droppedBoardCards: dropped(request.droppedBoard))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (String(decoding: try encoder.encode(input), as: UTF8.self), chosen.omitted, board.omitted)
    }

    static func respond(_ request: MaterialWritingRequest, store: LockedBundleStore,
                        client: any StoryAICompleting, requestID: UUID) async throws -> MaterialWritingReply {
        let prepared = try prepare(request)
        try Task.checkCancellation()
        let completion = try await client.perform(task: .materialWriting, input: prepared.input, store: store,
                                                  revising: nil, context: nil, requestID: requestID)
        try Task.checkCancellation()
        let reply = try decode(completion.content, omitted: prepared.omitted, omittedBoard: prepared.omittedBoard)
        return request.scope.kind == .review ? MaterialWritingReply(reply: reply.reply, proposal: nil)
            : keepingTheAuthorsTheme(reply, request: request)
    }

    /// The 主题 sentence is the author's judgment. A trial may move the
    /// author's own words into an empty 「主题」 column; a sentence nobody
    /// wrote is taken out of the trial, and the reply says so.
    static func keepingTheAuthorsTheme(_ reply: MaterialWritingReply, request: MaterialWritingRequest) -> MaterialWritingReply {
        guard request.area.materialArea.pillar == .theme, let proposal = reply.proposal,
              let label = StoryPillar.theme.fields.first?.label else { return reply }
        let before = StoryForm.parse(request.currentProposal ?? request.text, as: .theme)[label]
        var trial = StoryForm.parse(proposal, as: .theme)
        let written = trial[label].trimmingCharacters(in: .whitespacesAndNewlines)
        guard before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !written.isEmpty else { return reply }
        let authors = [request.text, request.currentProposal ?? "", request.instruction]
            + request.conversation.filter { $0.role == "user" }.map(\.content)
            + request.notes.flatMap { [$0.text, $0.quote ?? ""] }
            + request.materials.map(\.text)
            + request.board.cards.flatMap { [$0.title, $0.text] }
        if authors.contains(where: { $0.contains(written) }) { return reply }
        trial[label] = ""
        return MaterialWritingReply(reply: reply.reply + "\n\n「主题」栏留给你自己写：AI 没有替你填这句判断。",
                                    proposal: trial.render(as: .theme))
    }

    static func decode(_ content: String, omitted: [String], omittedBoard: [String] = []) throws -> MaterialWritingReply {
        let response: Response
        do {
            let normalized = try GeminiWebBridge.normalizedJSON(content)
            response = try JSONDecoder().decode(Response.self, from: Data(normalized.utf8))
        } catch {
            throw WorkbenchError.message("模型回复缺少完整的说明或试稿，资料没有改动，可以调整要求后重试。")
        }
        var reply = response.reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty else { throw WorkbenchError.message("模型没有给出有效回复，资料没有改动。") }
        if !omitted.isEmpty {
            let names = omitted.prefix(8).map { "「\($0)」" }.joined(separator: "、") + (omitted.count > 8 ? " 等" : "")
            reply += "\n\n其他资料中有 \(omitted.count) 条因篇幅这次只给了标题：\(names)。它们的内容本次没有被对照。"
        }
        if !omittedBoard.isEmpty {
            let names = omittedBoard.prefix(8).map { "「\($0)」" }.joined(separator: "、") + (omittedBoard.count > 8 ? " 等" : "")
            reply += "\n\n节拍板上有 \(omittedBoard.count) 张卡片因篇幅这次只给了标题：\(names)。"
        }
        let proposal = response.proposal.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        return MaterialWritingReply(reply: reply, proposal: proposal)
    }

    /// The 作品框架 goes first, then binding material in category order. Other episodes' 分集
    /// entries fill what room is left. What does not fit is named.
    private static func choose(_ materials: [CreativeStoryMaterial]) -> (sent: [CreativeStoryMaterial], omitted: [String]) {
        let groups = StoryMaterialGroup.allCases
        let ordered = materials.sorted { lhs, rhs in
            if lhs.isWorkFrame != rhs.isWorkFrame { return lhs.isWorkFrame }
            if lhs.isBinding != rhs.isBinding { return lhs.isBinding }
            let left = groups.firstIndex(of: lhs.group.canonical) ?? 0
            let right = groups.firstIndex(of: rhs.group.canonical) ?? 0
            if left != right { return left < right }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        var budget = materialsUTF16
        var sent: [CreativeStoryMaterial] = []
        var omitted: [String] = []
        for material in ordered {
            let size = material.title.utf16.count + material.text.utf16.count
            if size <= budget {
                sent.append(material)
                budget -= size
            } else if material.isBinding {
                omitted.append(material.title.isEmpty ? material.kind : material.title)
            }
        }
        return (sent, omitted)
    }

    /// Every card's title goes; texts go in board order while they fit. A
    /// card whose text is left out is named so the reply can say so.
    private static func chooseBoard(_ board: MaterialBoard)
        -> (cards: [Input.BoardCard], connections: [String], omitted: [String]) {
        var budget = boardUTF16
        var cards: [Input.BoardCard] = []
        var omitted: [String] = []
        for card in board.cards {
            let name = card.title.isEmpty ? "未命名卡片" : card.title
            budget -= card.title.utf16.count + (card.outline?.utf16.count ?? 0)
            let fits = card.text.isEmpty || card.text.utf16.count <= budget
            if fits { budget -= card.text.utf16.count } else { omitted.append(name) }
            cards.append(.init(title: card.title, text: fits ? card.text : nil, outline: card.outline))
        }
        var connections: [String] = []
        for line in board.connections {
            guard line.utf16.count <= budget else { break }
            budget -= line.utf16.count
            connections.append(line)
        }
        return (cards, connections, omitted)
    }

    /// Enough of each dropped card to recognise what came from it; past the
    /// budget only the title.
    private static func dropped(_ cards: [MaterialBoardCard]) -> [Input.BoardCard] {
        var budget = droppedBoardUTF16
        return cards.map { card in
            budget -= card.title.utf16.count
            let fits = card.text.utf16.count <= budget
            if fits { budget -= card.text.utf16.count }
            return .init(title: card.title, text: fits ? card.text : nil, outline: nil)
        }
    }

    private nonisolated struct Input: Encodable {
        struct Entry: Encodable {
            let id: UUID
            let group: String; let kind: String; let title: String; let text: String
            let fields: [String]; let form: Bool; let question: String; let focus: [String]
        }
        struct Selection: Encodable { let before: String; let text: String; let after: String }
        struct Scope: Encodable { let kind: String; let selection: Selection? }
        struct Note: Encodable { let episode: String; let text: String; let quote: String? }
        struct Message: Encodable { let role: String; let content: String }
        struct Material: Encodable {
            let id: UUID
            let group: String; let kind: String; let title: String; let episode: Int?; let binding: Bool; let text: String
        }
        struct BoardCard: Encodable { let title: String; let text: String?; let outline: String? }
        let entry: Entry
        let scope: Scope
        let instruction: String
        let notes: [Note]
        let conversation: [Message]
        let currentProposal: String?
        let storyMaterials: [Material]
        let links: [MaterialReference]
        let omittedMaterialTitles: [String]
        let boardCards: [BoardCard]
        let boardConnections: [String]
        let omittedBoardTitles: [String]
        let droppedBoardCards: [BoardCard]
    }

    private nonisolated struct Response: Decodable {
        let reply: String
        let proposal: String?
    }
}

/// What a trial changed, for the paper and the trial bar. Additions are
/// marked on the paper; removals are counted and listed so a merge that
/// quietly drops something can be seen.
nonisolated struct MaterialTextDiff: Equatable, Sendable {
    /// Added text in the candidate, as UTF-16 ranges.
    var inserted: [NSRange] = []
    /// Passages of the original that the candidate no longer has.
    var removed: [String] = []
    var insertedCount = 0
    var removedCount = 0

    var isEmpty: Bool { insertedCount == 0 && removedCount == 0 }

    /// Character by character for ordinary entries; line by line for very
    /// long ones, where a character diff would stall the page.
    static func between(_ base: String, _ candidate: String) -> MaterialTextDiff {
        guard base != candidate else { return MaterialTextDiff() }
        let byCharacter = base.count + candidate.count <= 8_000
        let old = units(base, byCharacter: byCharacter)
        let new = units(candidate, byCharacter: byCharacter)
        var insertedOffsets: [Int] = []
        var removedOffsets: [Int] = []
        for change in new.difference(from: old) {
            switch change {
            case .insert(let offset, _, _): insertedOffsets.append(offset)
            case .remove(let offset, _, _): removedOffsets.append(offset)
            }
        }
        var diff = MaterialTextDiff()
        var utf16Starts: [Int] = []
        var position = 0
        for unit in new {
            utf16Starts.append(position)
            position += unit.utf16.count
        }
        for run in runs(insertedOffsets.sorted()) {
            let start = utf16Starts[run.lowerBound]
            let end = run.upperBound + 1 < utf16Starts.count ? utf16Starts[run.upperBound + 1] : position
            diff.inserted.append(NSRange(location: start, length: end - start))
            diff.insertedCount += run.reduce(0) { $0 + new[$1].count }
        }
        for run in runs(removedOffsets.sorted()) {
            let passage = run.map { old[$0] }.joined()
            diff.removedCount += passage.count
            if !passage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { diff.removed.append(passage) }
        }
        return diff
    }

    private static func units(_ text: String, byCharacter: Bool) -> [String] {
        if byCharacter { return text.map(String.init) }
        var lines: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.byLines, .substringNotRequired]) { _, _, enclosing, _ in
            lines.append(String(text[enclosing]))
        }
        return lines
    }

    private static func runs(_ offsets: [Int]) -> [ClosedRange<Int>] {
        var result: [ClosedRange<Int>] = []
        for offset in offsets {
            if let last = result.last, last.upperBound + 1 == offset {
                result[result.count - 1] = last.lowerBound...offset
            } else {
                result.append(offset...offset)
            }
        }
        return result
    }
}
