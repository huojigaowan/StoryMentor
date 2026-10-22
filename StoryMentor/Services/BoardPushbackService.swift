import Foundation
import Observation

/// 推回: the author has written something, the model names what about it the
/// audience would see coming and asks one question; what to change or write
/// next is the author's. It never offers a replacement, a direction or a
/// rewrite, and changes nothing.
nonisolated enum BoardPushbackTarget: Hashable, Codable, Sendable {
    /// A board card of the author's own, or a 资料 card.
    case card(UUID)
    /// A line the author drew between two cards.
    case link(UUID)
    /// One episode's outline, read in order.
    case outline(Int)
}

/// What a round is about, as the author has it now.
nonisolated struct BoardPushbackSubject: Equatable, Sendable {
    nonisolated struct Card: Equatable, Sendable {
        let id: UUID
        let title: String
        let text: String
        /// The 资料 type, such as 主题 or 人物; nil for a card of the board's own.
        var kind: String?
        /// "第1集 · 大纲 1 · 4–5.125" when it sits on an outline.
        var outline: String?
        /// Its pages on the episode's outline, for an outline round.
        var pages: String?

        /// A 资料 card's title is only its label (an empty 主题 table is
        /// titled 主题), so it counts once its table has words.
        var isBlank: Bool { text.isEmpty && (kind != nil || title.isEmpty) }
    }

    nonisolated struct Lane: Equatable, Sendable {
        let title: String
        let level: Int
        let cards: [Card]
    }

    nonisolated enum Shape: Equatable, Sendable {
        case card(Card)
        case link(from: Card, to: Card, bidirectional: Bool)
        case outline(episode: Int, lanes: [Lane])
    }

    let shape: Shape

    /// Every card the quote may come from, in reading order.
    var cards: [Card] {
        switch shape {
        case .card(let card): [card]
        case .link(let from, let to, _): [from, to]
        case .outline(_, let lanes): lanes.flatMap(\.cards)
        }
    }

    var isBlank: Bool { cards.allSatisfy(\.isBlank) }

    var title: String {
        switch shape {
        case .card(let card): Self.name(card)
        case .link(let from, let to, let both): Self.name(from) + (both ? " ↔ " : " → ") + Self.name(to)
        case .outline(let episode, _): "第\(episode)集大纲"
        }
    }

    /// Changes whenever anything sent about the subject changes, so an
    /// earlier round can say the subject was changed after it.
    var fingerprint: String {
        func line(_ card: Card) -> String { card.title + "\u{1F}" + card.text }
        let parts: [String]
        switch shape {
        case .card(let card): parts = ["card", line(card)]
        case .link(let from, let to, let both): parts = ["link", line(from), line(to), both ? "both" : "one"]
        case .outline(let episode, let lanes):
            parts = ["outline", String(episode)] + lanes.flatMap { lane in
                ["\(lane.level) \(lane.title)"] + lane.cards.map { line($0) + "\u{1F}" + ($0.pages ?? "") }
            }
        }
        return LockedBundleStore.hash(parts.joined(separator: "\u{1E}"))
    }

    static func name(_ card: Card) -> String { card.title.isEmpty ? "未命名卡片" : card.title }
}

nonisolated struct BoardPushbackRound: Identifiable, Codable, Equatable, Sendable {
    /// 推回 names what the audience may see coming; 换镜头 reads the same
    /// words under two or three borrowed descriptions. Both end on one question.
    nonisolated enum Kind: String, Codable, Sendable {
        case pushback, lens
    }

    /// One borrowed description: its name, the words it lands on, and what
    /// they could be read as through it.
    nonisolated struct Reading: Codable, Equatable, Sendable {
        let lens: String
        let quote: String
        let cardID: UUID?
        let reading: String
    }

    let id: UUID
    /// nil on rounds saved before 换镜头, which were all 推回.
    var kind: Kind?
    /// The subject's fingerprint when it was sent.
    let fingerprint: String
    /// A card's words when it was sent; the next round shows them to the model.
    let before: String?
    /// Words copied from the subject that make it predictable; empty for 换镜头.
    let quote: String
    /// The card the quote is on; for 换镜头, the first reading's.
    let quotedCardID: UUID?
    let quotedCardTitle: String?
    /// What the audience may guess, the most likely first; empty for 换镜头.
    let guess: String
    var otherGuesses: [String]?
    /// Words that show what the author took for granted, and what that is.
    var assumptionQuote: String?
    var assumptionCardID: UUID?
    var assumption: String?
    var readings: [Reading]?
    let question: String
    /// The author's answer, and the board card it became.
    var answer: String?
    var answerCardID: UUID?
    /// The author marked it 有道理，但不适合这个故事: later rounds keep off
    /// that angle and the card shows no open question for it.
    var setAside: Bool?
    let createdAt: Date

    var isLens: Bool { kind == .lens }
    var isSetAside: Bool { setAside == true }
    var guesses: [String] { ([guess] + (otherGuesses ?? [])).filter { !$0.isEmpty } }
}

nonisolated struct BoardPushbackRequest: Sendable {
    let subject: BoardPushbackSubject
    /// 资料, the subject's own cards left out.
    let materials: [CreativeStoryMaterial]
    /// The board's other cards and every line drawn between cards.
    let board: MaterialBoard
    /// Earlier rounds on the same subject, oldest first.
    let earlier: [BoardPushbackRound]
    /// Rounds elsewhere the author set aside as not for this story.
    var declined: [BoardPushbackRound] = []
}

@MainActor
enum BoardPushbackService {
    static let materialsUTF16 = 24_000
    static let boardUTF16 = 16_000
    /// One card or 资料 entry; a 人物 table can be long.
    static let maximumCardUTF16 = 20_000
    static let outlineUTF16 = 20_000
    static let earlierRounds = 3
    /// Set-aside rounds from elsewhere on the board the model keeps off.
    static let declinedRounds = 8
    /// Twice what the prompt asks for: a reply past these did not keep to the task.
    static let maximumQuote = 80
    static let maximumGuess = 120
    static let maximumGuesses = 3
    static let maximumAssumption = 100
    static let maximumQuestion = 80
    static let maximumLens = 24
    static let maximumReading = 140
    /// Verdicts on the writing. A predictable beat is information about it,
    /// not a fault, so a reply that grades the author is not shown.
    static let verdicts = ["老套", "俗套", "陈词滥调", "窠臼", "平庸", "没有新意", "缺乏新意", "毫无新意", "不够新颖", "打分", "评分"]
    /// A 换镜头 reading that turns into advice.
    static let advice = ["建议", "不妨", "可以改", "改成", "应该改", "应当改"]

    static func prepare(_ request: BoardPushbackRequest) throws -> (input: String, omitted: [String]) {
        let subject = request.subject
        guard !subject.isBlank else {
            throw WorkbenchError.message("先写下你自己的一句，再推回。")
        }
        var omitted: [String] = []
        let target: String
        var card: Input.Card?
        var link: Input.Link?
        var outline: Input.Outline?
        switch subject.shape {
        case .card(let one):
            try checkSize(one)
            target = "card"
            card = .init(one)
        case .link(let from, let to, let both):
            try checkSize(from)
            try checkSize(to)
            target = "link"
            link = .init(from: .init(from), to: .init(to), bidirectional: both)
        case .outline(let episode, let lanes):
            target = "outline"
            var budget = outlineUTF16
            outline = .init(episode: episode, lanes: lanes.map { lane in
                .init(title: lane.title, level: lane.level, cards: lane.cards.map { card in
                    budget -= card.title.utf16.count
                    let fits = card.text.utf16.count <= budget
                    if fits { budget -= card.text.utf16.count } else { omitted.append(BoardPushbackSubject.name(card)) }
                    return .init(title: card.title, text: fits ? card.text : nil, kind: card.kind, outline: nil, pages: card.pages)
                })
            })
        }
        var budget = materialsUTF16
        let groups = StoryMaterialGroup.allCases
        let materials = request.materials.filter(\.isBinding).sorted {
            (groups.firstIndex(of: $0.group.canonical) ?? 0) < (groups.firstIndex(of: $1.group.canonical) ?? 0)
        }.map { material -> Input.Material in
            let name = material.title.isEmpty ? material.kind : material.title
            budget -= name.utf16.count
            let fits = material.text.utf16.count <= budget
            if fits { budget -= material.text.utf16.count } else { omitted.append(name) }
            return .init(kind: material.kind, title: name, text: fits ? material.text : nil)
        }
        budget = boardUTF16
        let board = request.board.cards.map { card -> Input.BoardCard in
            budget -= card.title.utf16.count + (card.outline?.utf16.count ?? 0)
            let fits = card.text.utf16.count <= budget
            if fits { budget -= card.text.utf16.count } else { omitted.append(card.title.isEmpty ? "未命名卡片" : card.title) }
            return .init(title: card.title, text: fits ? card.text : nil, outline: card.outline)
        }
        let connections = request.board.connections.filter { line in
            guard line.utf16.count <= budget else { return false }
            budget -= line.utf16.count
            return true
        }
        let input = Input(
            target: target, card: card, link: link, outline: outline,
            story: .init(materials: materials, board: board, connections: connections, omitted: omitted),
            earlier: request.earlier.suffix(earlierRounds).map(Input.Earlier.init),
            declined: request.declined.suffix(declinedRounds).map(Input.Declined.init))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (String(decoding: try encoder.encode(input), as: UTF8.self), omitted)
    }

    static func respond(_ request: BoardPushbackRequest, kind: BoardPushbackRound.Kind = .pushback,
                        store: LockedBundleStore, client: any StoryAICompleting,
                        requestID: UUID) async throws -> BoardPushbackRound {
        let prepared = try prepare(request)
        try Task.checkCancellation()
        // A reply that slips on the rules is asked for once more before the
        // author hears about it: one slip should not cost them a click.
        var slip: Error?
        for attempt in 0..<2 {
            let completion = try await client.perform(task: kind == .lens ? .boardLens : .boardPushback,
                                                      input: prepared.input, store: store, revising: nil, context: nil,
                                                      requestID: attempt == 0 ? requestID : UUID())
            try Task.checkCancellation()
            do {
                return try round(from: completion.content, kind: kind, subject: request.subject)
            } catch let error as WorkbenchError {
                slip = error
            }
        }
        throw slip ?? WorkbenchError.message("模型的推回不完整，什么都没有改动，可以再推一次。")
    }

    private static func round(from content: String, kind: BoardPushbackRound.Kind,
                              subject: BoardPushbackSubject) throws -> BoardPushbackRound {
        let before: String? = switch subject.shape {
        case .card(let card): [card.title, card.text].filter { !$0.isEmpty }.joined(separator: "\n")
        case .link, .outline: nil
        }
        switch kind {
        case .pushback:
            let reply = try decode(content, subject: subject)
            return BoardPushbackRound(id: UUID(), kind: .pushback, fingerprint: subject.fingerprint, before: before,
                                      quote: reply.quote, quotedCardID: reply.card.id, quotedCardTitle: reply.card.title,
                                      guess: reply.guesses[0],
                                      otherGuesses: reply.guesses.count > 1 ? Array(reply.guesses.dropFirst()) : nil,
                                      assumptionQuote: reply.assumption?.quote, assumptionCardID: reply.assumption?.card.id,
                                      assumption: reply.assumption?.note,
                                      question: reply.question, createdAt: .now)
        case .lens:
            let reply = try decodeLens(content, subject: subject)
            let first = subject.cards.first { $0.id == reply.readings[0].cardID }
            return BoardPushbackRound(id: UUID(), kind: .lens, fingerprint: subject.fingerprint, before: before,
                                      quote: "", quotedCardID: first?.id, quotedCardTitle: first?.title,
                                      guess: "", readings: reply.readings, question: reply.question, createdAt: .now)
        }
    }

    nonisolated struct Pushback {
        nonisolated struct Assumption {
            let quote: String
            let card: BoardPushbackSubject.Card
            let note: String
        }
        let quote: String
        let card: BoardPushbackSubject.Card
        /// One to three, the most likely first.
        let guesses: [String]
        /// Dropped when the model could not point at the author's own words.
        let assumption: Assumption?
        let question: String
    }

    /// Short fields, every quote really on one of the subject's cards, a
    /// real question with no answer slipped into it, and no verdict. What
    /// can be kept is kept: a guess that runs long or passes a verdict is
    /// left out while another remains, past three only three show, an
    /// example offered after the question is cut off.
    static func decode(_ content: String, subject: BoardPushbackSubject) throws -> Pushback {
        let response: Response
        do {
            let normalized = try GeminiWebBridge.normalizedJSON(content)
            response = try JSONDecoder().decode(Response.self, from: Data(normalized.utf8))
        } catch {
            throw WorkbenchError.message("模型的推回不完整，什么都没有改动，可以再推一次。")
        }
        let quote = unquoted(response.quote)
        let given = response.guesses.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let asked = response.question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty, !given.isEmpty, !asked.isEmpty else {
            throw WorkbenchError.message("模型的推回缺了一项，什么都没有改动，可以再推一次。")
        }
        guard let card = quotedCard(quote, in: subject) else {
            throw WorkbenchError.message("模型引用的话不在\(subject.title)上，这次推回没有显示，可以再推一次。")
        }
        let guesses = Array(given.filter { $0.count <= maximumGuess && !judges($0) }.prefix(maximumGuesses))
        guard !guesses.isEmpty, !judges(asked) else {
            if given.contains(where: judges) || judges(asked) {
                throw WorkbenchError.message("模型在评判你写得好不好，而不是推回。这次没有显示，可以再推一次。")
            }
            throw WorkbenchError.message("模型没有只推回：它写长了、没有提问，或在问题里给了答案。这次没有显示，可以再推一次。")
        }
        guard quote.count <= maximumQuote, let question = askable(asked) else {
            throw WorkbenchError.message("模型没有只推回：它写长了、没有提问，或在问题里给了答案。这次没有显示，可以再推一次。")
        }
        var assumption: Pushback.Assumption?
        if let given = response.assumption {
            let words = unquoted(given.quote)
            let note = given.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !words.isEmpty, !note.isEmpty, words.count <= maximumQuote, note.count <= maximumAssumption,
               !judges(note), let on = quotedCard(words, in: subject) {
                assumption = .init(quote: words, card: on, note: note)
            }
        }
        return Pushback(quote: quote, card: card, guesses: guesses, assumption: assumption, question: question)
    }

    /// Two or three readings, each on the author's own words, no advice or
    /// verdict in them, and one question. A reading that breaks a rule is
    /// left out while two others remain; past three only three show.
    static func decodeLens(_ content: String, subject: BoardPushbackSubject) throws
        -> (readings: [BoardPushbackRound.Reading], question: String) {
        let response: LensResponse
        do {
            let normalized = try GeminiWebBridge.normalizedJSON(content)
            response = try JSONDecoder().decode(LensResponse.self, from: Data(normalized.utf8))
        } catch {
            throw WorkbenchError.message("模型换的镜头不完整，什么都没有改动，可以再换一次。")
        }
        guard let question = askable(response.question), !judges(question) else {
            throw WorkbenchError.message("模型没有给出两三种读法和一个问题，这次没有显示，可以再换一次。")
        }
        var readings: [BoardPushbackRound.Reading] = []
        var slip: String?
        for given in response.readings where readings.count < 3 {
            let lens = given.lens.trimmingCharacters(in: .whitespacesAndNewlines)
            let quote = unquoted(given.quote)
            let reading = given.reading.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lens.isEmpty, !quote.isEmpty, !reading.isEmpty, lens.count <= maximumLens,
                  quote.count <= maximumQuote, reading.count <= maximumReading else {
                slip = "模型的读法写长了或缺了一项，这次没有显示，可以再换一次。"
                continue
            }
            guard let card = quotedCard(quote, in: subject) else {
                slip = "模型引用的话不在\(subject.title)上，这次没有显示，可以再换一次。"
                continue
            }
            guard !judges(reading), !advice.contains(where: reading.contains) else {
                slip = "模型在给改法或评判，而不是换一种读法。这次没有显示，可以再换一次。"
                continue
            }
            guard !readings.contains(where: { $0.lens == lens }) else {
                slip = "模型的几个镜头重复了，这次没有显示，可以再换一次。"
                continue
            }
            readings.append(.init(lens: lens, quote: quote, cardID: card.id, reading: reading))
        }
        guard readings.count >= 2 else {
            throw WorkbenchError.message(slip ?? "模型没有给出两三种读法和一个问题，这次没有显示，可以再换一次。")
        }
        return (readings, question)
    }

    nonisolated static func unquoted(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "「」『』“”\"'‘’")))
    }

    private static func quotedCard(_ quote: String, in subject: BoardPushbackSubject) -> BoardPushbackSubject.Card? {
        quotedCard(quote, among: subject.cards)
    }

    /// The card the words are copied from, spacing aside, the first in
    /// `cards` that has them. A model often swaps a comma, drops a full stop
    /// or skips a middle with "…": the words themselves must still be there,
    /// in order, on one card.
    nonisolated static func quotedCard(_ quote: String, among cards: [BoardPushbackSubject.Card]) -> BoardPushbackSubject.Card? {
        func squeezed(_ text: String) -> String { text.filter { !$0.isWhitespace } }
        let needle = squeezed(quote)
        if let exact = cards.first(where: { squeezed($0.title).contains(needle) || squeezed($0.text).contains(needle) }) {
            return exact
        }
        func bare(_ text: String) -> String { text.filter { $0.isLetter || $0.isNumber } }
        let pieces = quote.replacingOccurrences(of: "...", with: "…").components(separatedBy: "…").map(bare).filter { !$0.isEmpty }
        guard pieces.joined().count >= 2 else { return nil }
        return cards.first { card in
            [card.title, card.text].contains { field in
                var rest = Substring(bare(field))
                for piece in pieces {
                    guard let found = rest.range(of: piece) else { return false }
                    rest = rest[found.upperBound...]
                }
                return true
            }
        }
    }

    /// A short question, with no answer offered by way of example.
    private static func asks(_ question: String) -> Bool {
        !question.isEmpty && question.count <= maximumQuestion
            && (question.contains("？") || question.contains("?"))
            && !examples.contains(where: question.contains)
    }

    private static let examples = ["比如", "例如", "譬如"]
    private static let interrogatives = ["吗", "呢", "谁", "什么", "哪里", "哪个", "哪一", "哪些", "哪儿", "哪种",
                                         "怎么", "怎样", "为何", "为什么", "是否", "多少", "难道"]

    /// The question as it can be shown: an example offered after it is cut
    /// off, and a question that forgot its mark gets "？". nil when what is
    /// left does not ask.
    static func askable(_ text: String) -> String? {
        var question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cut = examples.compactMap({ question.range(of: $0)?.lowerBound }).min() {
            question = String(question[..<cut])
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,、：:；;—")))
        }
        if !question.contains("？"), !question.contains("?"), interrogatives.contains(where: question.contains) {
            question = question.trimmingCharacters(in: CharacterSet(charactersIn: "。．.！!…")) + "？"
        }
        return asks(question) ? question : nil
    }

    static func judges(_ text: String) -> Bool { verdicts.contains(where: text.contains) }

    private static func checkSize(_ card: BoardPushbackSubject.Card) throws {
        guard card.title.utf16.count + card.text.utf16.count <= maximumCardUTF16 else {
            throw WorkbenchError.message("「\(BoardPushbackSubject.name(card))」超过 \(maximumCardUTF16.formatted()) 字符，推回只看一处，请先拆开。")
        }
    }

    private nonisolated struct Input: Encodable {
        struct Card: Encodable {
            let title: String; let text: String?; let kind: String?; let outline: String?; let pages: String?
            init(title: String, text: String?, kind: String?, outline: String?, pages: String?) {
                self.title = title; self.text = text; self.kind = kind; self.outline = outline; self.pages = pages
            }
            init(_ card: BoardPushbackSubject.Card) {
                self.init(title: card.title, text: card.text, kind: card.kind, outline: card.outline, pages: nil)
            }
        }
        struct Link: Encodable { let from: Card; let to: Card; let bidirectional: Bool }
        struct Lane: Encodable { let title: String; let level: Int; let cards: [Card] }
        struct Outline: Encodable { let episode: Int; let lanes: [Lane] }
        struct Material: Encodable { let kind: String; let title: String; let text: String? }
        struct BoardCard: Encodable { let title: String; let text: String?; let outline: String? }
        struct Story: Encodable {
            let materials: [Material]
            let board: [BoardCard]
            let connections: [String]
            let omitted: [String]
        }
        /// What was said before, so the next round does not say it again.
        struct Earlier: Encodable {
            let kind: String
            let before: String?
            let guesses: [String]?
            let assumption: String?
            let lenses: [String]?
            let question: String
            let answer: String?
            let setAside: Bool?
            init(_ round: BoardPushbackRound) {
                kind = round.isLens ? "lens" : "pushback"
                before = round.before
                guesses = round.isLens ? nil : round.guesses
                assumption = round.assumption
                lenses = round.readings.map { $0.map { $0.lens + "：" + $0.reading } }
                question = round.question
                answer = round.answer
                setAside = round.isSetAside ? true : nil
            }
        }
        /// An angle the author said does not fit this story.
        struct Declined: Encodable {
            let guesses: [String]?
            let lenses: [String]?
            let question: String
            init(_ round: BoardPushbackRound) {
                guesses = round.isLens ? nil : round.guesses
                lenses = round.readings.map { $0.map(\.lens) }
                question = round.question
            }
        }
        let target: String
        let card: Card?
        let link: Link?
        let outline: Outline?
        let story: Story
        let earlier: [Earlier]
        let declined: [Declined]
    }

    private nonisolated struct Response: Decodable {
        struct Assumption: Decodable { let quote: String; let note: String }
        let quote: String
        let guesses: [String]
        let assumption: Assumption?
        let question: String

        private enum Keys: String, CodingKey { case quote, guesses, guess, assumption, question }

        /// guesses is a list; a single string, or the older guess field, is one guess.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            quote = try container.decode(String.self, forKey: .quote)
            question = try container.decode(String.self, forKey: .question)
            if let list = try? container.decode([String].self, forKey: .guesses) {
                guesses = list
            } else if let one = try? container.decode(String.self, forKey: .guesses) {
                guesses = [one]
            } else {
                guesses = [try container.decode(String.self, forKey: .guess)]
            }
            assumption = try? container.decodeIfPresent(Assumption.self, forKey: .assumption)
        }
    }

    private nonisolated struct LensResponse: Decodable {
        struct Reading: Decodable { let lens: String; let quote: String; let reading: String }
        let readings: [Reading]
        let question: String
    }
}

/// The board's 推回 rounds, saved with the project. One round is sent at a
/// time. A round only ever adds to this record; the cards, 资料 and outline
/// change only by the author's hand.
@MainActor
@Observable
final class BoardPushbackSession: StrokeRequestOwner {
    nonisolated static let path = "board-pushback/rounds.json"
    /// Rounds kept on one subject, newest last.
    nonisolated static let roundsKept = 12

    /// Each subject's rounds, oldest first.
    private(set) var rounds: [BoardPushbackTarget: [BoardPushbackRound]] = [:]
    private(set) var sending: BoardPushbackTarget?
    /// What the round under way is: a 推回 or a 换镜头.
    private(set) var sendingKind: BoardPushbackRound.Kind = .pushback
    private(set) var errors: [BoardPushbackTarget: String] = [:]
    /// Set when the saved rounds cannot be read or written. An unreadable
    /// file is never written over.
    private(set) var storageProblem: String?
    var isSending: Bool { sending != nil }

    @ObservationIgnored private let store: LockedBundleStore?
    @ObservationIgnored private var readOnly = false
    @ObservationIgnored private var requestTask: Task<Void, Never>?
    @ObservationIgnored private var requestID: UUID?

    /// Without a store the rounds last as long as the session.
    init(store: LockedBundleStore? = nil) {
        self.store = store
        guard let store, let url = try? store.url(Self.path), FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let saved = try JSONDecoder().decode(Saved.self, from: Data(contentsOf: url))
            guard saved.schemaVersion == 1 else { throw WorkbenchError.message("版本不对") }
            rounds = Dictionary(saved.entries.map { ($0.target, $0.rounds) }, uniquingKeysWith: { first, _ in first })
        } catch {
            readOnly = true
            storageProblem = "以前的推回记录读不出来，原文件没有动；这次的推回不会保存。"
        }
    }

    func latest(_ target: BoardPushbackTarget) -> BoardPushbackRound? { rounds[target]?.last }

    /// Rounds anywhere on the board the author set aside, oldest first.
    func declined(besides target: BoardPushbackTarget) -> [BoardPushbackRound] {
        rounds.filter { $0.key != target }.values.joined().filter(\.isSetAside).sorted { $0.createdAt < $1.createdAt }
    }

    /// One round on the subject as it is now. `read` opens the project and
    /// gathers the subject, 资料 and the rest of the board from disk; a
    /// failure there sends nothing.
    func push(_ target: BoardPushbackTarget, kind: BoardPushbackRound.Kind = .pushback,
              settings: AISettingsStore?, client injected: (any StoryAICompleting)? = nil,
              read: () throws -> (store: LockedBundleStore, subject: BoardPushbackSubject,
                                  materials: [CreativeStoryMaterial], board: MaterialBoard)) {
        guard !isSending else { return }
        let request: BoardPushbackRequest
        let store: LockedBundleStore
        do {
            let parts = try read()
            store = parts.store
            request = BoardPushbackRequest(subject: parts.subject, materials: parts.materials, board: parts.board,
                                           earlier: rounds[target] ?? [], declined: declined(besides: target))
            _ = try BoardPushbackService.prepare(request)
        } catch {
            errors[target] = error.localizedDescription
            return
        }
        let token = UUID()
        requestID = token
        sending = target
        sendingKind = kind
        errors[target] = nil
        StoryDigestCoordinator.shared.strokeStarted(self)
        requestTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.requestID == token {
                    self.requestID = nil
                    self.requestTask = nil
                    self.sending = nil
                    StoryDigestCoordinator.shared.strokeFinished()
                }
            }
            do {
                let client: any StoryAICompleting
                if let injected { client = injected } else { client = try await Self.client(settings: settings) }
                try Task.checkCancellation()
                guard self.requestID == token else { return }
                let round = try await BoardPushbackService.respond(request, kind: kind, store: store, client: client,
                                                                   requestID: token)
                guard self.requestID == token else { return }
                var kept = (self.rounds[target] ?? []) + [round]
                if kept.count > Self.roundsKept { kept.removeFirst(kept.count - Self.roundsKept) }
                self.rounds[target] = kept
                self.save()
            } catch is CancellationError {
            } catch {
                guard self.requestID == token else { return }
                self.errors[target] = error.localizedDescription
            }
        }
    }

    /// The author answered a round with a card of their own.
    func noteAnswer(_ answer: String, cardID: UUID, round roundID: UUID, on target: BoardPushbackTarget) {
        guard let index = rounds[target]?.firstIndex(where: { $0.id == roundID }) else { return }
        rounds[target]?[index].answer = answer
        rounds[target]?[index].answerCardID = cardID
        save()
    }

    /// 有道理，但不适合这个故事, or taken back.
    func setAside(_ roundID: UUID, on target: BoardPushbackTarget, _ aside: Bool) {
        guard let index = rounds[target]?.firstIndex(where: { $0.id == roundID }) else { return }
        rounds[target]?[index].setAside = aside ? true : nil
        save()
    }

    /// Rounds on cards and lines that are gone. Outline rounds stay.
    func prune(keepingCards cards: Set<UUID>, links: Set<UUID>) {
        let kept = rounds.filter { target, _ in
            switch target {
            case .card(let id): cards.contains(id)
            case .link(let id): links.contains(id)
            case .outline: true
            }
        }
        guard kept.count != rounds.count else { return }
        rounds = kept
        save()
    }

    func stop() {
        let wasSending = requestID != nil
        requestID = nil
        requestTask?.cancel()
        requestTask = nil
        sending = nil
        if wasSending { StoryDigestCoordinator.shared.strokeFinished() }
    }

    func clearError(_ target: BoardPushbackTarget) { errors[target] = nil }

    private func save() {
        guard let store, !readOnly else { return }
        let saved = Saved(entries: rounds.map { Saved.Entry(target: $0.key, rounds: $0.value) }
            .sorted { ($0.rounds.first?.createdAt ?? .distantPast) < ($1.rounds.first?.createdAt ?? .distantPast) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            try store.write(String(decoding: try encoder.encode(saved), as: UTF8.self), to: Self.path)
            storageProblem = nil
        } catch {
            storageProblem = "推回记录没能保存：\(error.localizedDescription)"
        }
    }

    private static func client(settings: AISettingsStore?) async throws -> any StoryAICompleting {
        #if DEBUG
        if CreativePreviewClient.isEnabled { return CreativePreviewClient() }
        #endif
        guard let settings else { throw WorkbenchError.message("还没有可用的 AI 连接。") }
        return DeepSeekClient(configuration: try await settings.readyConfiguration(for: .draft))
    }

    private nonisolated struct Saved: Codable {
        struct Entry: Codable {
            let target: BoardPushbackTarget
            let rounds: [BoardPushbackRound]
        }
        var schemaVersion = 1
        var entries: [Entry]
    }
}
