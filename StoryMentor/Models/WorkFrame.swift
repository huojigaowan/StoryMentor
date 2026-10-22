import Foundation
import Observation

/// 作品框架: what kind of drama this is and how long it runs — 类型与基调,
/// 时代与世界, 集数, 每集篇幅. The author writes it once, in 进度; every AI
/// request carries it as the first 资料, so none runs without the genre. (A
/// trial once wrote a modern rooftop for an ancient court drama because the
/// genre sat on a board card that request never read.) Progress counts against
/// its numbers. Stored as `frame.json` in the project folder.
nonisolated struct WorkFrame: Codable, Equatable, Sendable {
    nonisolated enum Unit: String, Codable, CaseIterable, Identifiable, Sendable {
        case characters, minutes, pages

        var id: Self { self }

        var title: String {
            switch self {
            case .characters: "字"
            case .minutes: "分钟"
            case .pages: "页"
            }
        }
    }

    /// The 资料 entry requests carry; fixed once the frame is first written.
    var id = UUID()
    /// 类型与基调: 古代传奇人生，大男主，权谋.
    var genre = ""
    /// 时代与世界, when the genre does not already say it. May stay empty.
    var world = ""
    var episodeCount: Int?
    var unit: Unit = .characters
    var lengthMin: Int?
    var lengthMax: Int?
    /// Planning steps the author chose to go without (`ScreenplayFlow.Step.key`).
    var skipped: [String] = []

    static let fileName = "frame.json"
    static let title = "作品框架"
    static let maximumEpisodes = 120
    /// Said before a request is sent, not after a trial came back in the wrong world.
    static let missingGenre = "AI 还不知道这部戏是什么类型。先写下作品框架的类型与基调（试一笔下方或八卦页顶部都能写），它才动笔。"
    /// 看一眼 from the market compares the drama with others of its kind: without
    /// the genre there is nothing to compare, so nothing is sent.
    static let marketNeedsGenre = "从市场看，要先知道这是什么类型的戏：先在八卦页顶部的作品框架里写下类型。"
    /// How the genre's line starts in `materialText`.
    static let genreLabel = "类型与基调："

    init(id: UUID = UUID(), genre: String = "", world: String = "", episodeCount: Int? = nil,
         unit: Unit = .characters, lengthMin: Int? = nil, lengthMax: Int? = nil, skipped: [String] = []) {
        self.id = id
        self.genre = genre
        self.world = world
        self.episodeCount = episodeCount
        self.unit = unit
        self.lengthMin = lengthMin
        self.lengthMax = lengthMax
        self.skipped = skipped
    }

    private enum CodingKeys: String, CodingKey {
        case id, genre, world, episodeCount, unit, lengthMin, lengthMax, skipped
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        genre = try container.decodeIfPresent(String.self, forKey: .genre) ?? ""
        world = try container.decodeIfPresent(String.self, forKey: .world) ?? ""
        episodeCount = try container.decodeIfPresent(Int.self, forKey: .episodeCount)
        unit = try container.decodeIfPresent(Unit.self, forKey: .unit) ?? .characters
        lengthMin = try container.decodeIfPresent(Int.self, forKey: .lengthMin)
        lengthMax = try container.decodeIfPresent(Int.self, forKey: .lengthMax)
        skipped = try container.decodeIfPresent([String].self, forKey: .skipped) ?? []
    }

    var hasGenre: Bool { !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var hasLength: Bool { (lengthMin ?? lengthMax) != nil }
    var isComplete: Bool { hasGenre && episodeCount != nil && hasLength }
    var isEmpty: Bool { !hasGenre && world.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && episodeCount == nil && !hasLength }

    /// How long an episode should run: from the least to the most, either
    /// given alone standing for both.
    var target: ClosedRange<Int>? {
        switch (lengthMin, lengthMax) {
        case let (low?, high?): min(low, high)...max(low, high)
        case let (low?, nil): low...low
        case let (nil, high?): high...high
        default: nil
        }
    }

    /// "375–500 字", "90 分钟"; nil without a length.
    var lengthLabel: String? {
        guard let target else { return nil }
        let numbers = target.lowerBound == target.upperBound
            ? "\(target.lowerBound)" : "\(target.lowerBound)–\(target.upperBound)"
        return numbers + " " + unit.title
    }

    /// One line for the 进度 header: "古代传奇人生，大男主，权谋 · 40 集 · 每集 375–500 字".
    var summary: String {
        var parts: [String] = []
        if hasGenre { parts.append(genre.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let world = self.world.trimmingCharacters(in: .whitespacesAndNewlines)
        if !world.isEmpty { parts.append(world) }
        if let episodeCount { parts.append("\(episodeCount) 集") }
        if let lengthLabel { parts.append((episodeCount == 1 ? "" : "每集 ") + lengthLabel) }
        return parts.joined(separator: " · ")
    }

    /// The frame as requests read it, as the first 资料 entry.
    var materialText: String {
        var lines: [String] = []
        if hasGenre { lines.append(Self.genreLabel + genre.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let world = self.world.trimmingCharacters(in: .whitespacesAndNewlines)
        if !world.isEmpty { lines.append("时代与世界：" + world) }
        if let episodeCount { lines.append("集数：\(episodeCount) 集") }
        if let lengthLabel { lines.append((episodeCount == 1 ? "篇幅：" : "每集篇幅：") + lengthLabel) }
        return lines.joined(separator: "\n")
    }

    /// How far one episode's text runs, in the frame's unit. A page is about
    /// a minute on screen.
    static func measure(_ text: String, in unit: Unit) -> Double {
        switch unit {
        case .characters: Double(ManuscriptWordCount.count(in: text))
        case .minutes, .pages: ChineseScreenplayTiming.estimatedSeconds(in: text) / 60
        }
    }

    func isSkipped(_ key: String) -> Bool { skipped.contains(key) }

    // MARK: Reading the author's own cards

    /// A frame read from what the author already wrote on the board: a card
    /// titled 类型/题材/形式 holds the genre, 时代/背景/世界 the world, and
    /// any card or the 主题 table's 题材与形式 may say "一共40集" or
    /// "每集375–500字". Nothing is guessed beyond those words; nil when none say it.
    static func suggestion(from notes: [(title: String, text: String)]) -> WorkFrame? {
        var frame = WorkFrame()
        for note in notes {
            let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let firstLine = text.components(separatedBy: .newlines).first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            if !frame.hasGenre, ["类型", "题材", "形式", "基调", "风格", "题材与形式"].contains(where: { title.contains($0) }),
               !firstLine.isEmpty, numbers(in: firstLine).isEmpty || firstLine.count > 12 {
                frame.genre = String(firstLine.prefix(80))
            }
            if frame.world.isEmpty, ["时代", "背景", "世界"].contains(where: { title.contains($0) }), !firstLine.isEmpty {
                frame.world = String(firstLine.prefix(80))
            }
            if frame.episodeCount == nil, let count = episodeCount(in: text) { frame.episodeCount = count }
            if !frame.hasLength, let length = length(in: text) {
                frame.unit = length.unit
                frame.lengthMin = length.low
                frame.lengthMax = length.high
            }
        }
        return frame.isEmpty ? nil : frame
    }

    /// "一共40集", "共 40 集", "全剧40集", "40集".
    static func episodeCount(in text: String) -> Int? {
        let patterns = [#"(?:一共|共|全剧|总共|计划)\s*(\d{1,3})\s*集"#, #"(\d{1,3})\s*集(?!数)"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text),
                  let value = Int(text[range]), (1...maximumEpisodes).contains(value) else { continue }
            // "第3集" is an episode, not how many there are.
            let before = text[..<range.lowerBound].last
            if before == "第" { continue }
            return value
        }
        return nil
    }

    /// "每集375–500字", "每集 800 字", "每集2分钟", "90 分钟", "120页".
    static func length(in text: String) -> (unit: Unit, low: Int, high: Int)? {
        let units: [(String, Unit)] = [("字", .characters), ("分钟", .minutes), ("页", .pages)]
        for (word, unit) in units {
            let pattern = #"(\d{1,5})\s*(?:[–—\-~～至到]\s*(\d{1,5}))?\s*"# + word
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let lowRange = Range(match.range(at: 1), in: text), let low = Int(text[lowRange]), low > 0 else { continue }
                let high = Range(match.range(at: 2), in: text).flatMap { Int(text[$0]) } ?? low
                // "第3页" is a place, not a length.
                if text[..<lowRange.lowerBound].last == "第" { continue }
                return (unit, min(low, high), max(low, high))
            }
        }
        return nil
    }

    private static func numbers(in text: String) -> [Int] {
        text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    }
}

/// Every project's 作品框架, read once and kept, so the toolbar, the sidebar
/// and the paper see a change at once.
@MainActor @Observable
final class WorkFrameStore {
    static let shared = WorkFrameStore()

    /// Filled as projects are first read, which may happen while a view is
    /// drawn: reading notifies no one; saving does, through `revision`.
    @ObservationIgnored private var frames: [UUID: WorkFrame] = [:]
    private var revision = 0
    private(set) var problem: String?

    func frame(for projectID: UUID) -> WorkFrame {
        _ = revision
        if let frame = frames[projectID] { return frame }
        let frame = (try? LockedBundleStore.project(projectID)).flatMap { try? Self.read(store: $0) } ?? WorkFrame()
        frames[projectID] = frame
        return frame
    }

    @discardableResult func save(_ frame: WorkFrame, for projectID: UUID) -> Bool {
        do {
            let store = try LockedBundleStore.project(projectID)
            try Self.write(frame, store: store)
            frames[projectID] = frame
            revision += 1
            problem = nil
            // A trial written before the frame changed says its basis changed.
            CreativeReferenceChanges.post(store: store)
            return true
        } catch {
            problem = "作品框架没有存上：\(error.localizedDescription)"
            return false
        }
    }

    /// Changes one part of a project's frame: read, change, save; nothing is
    /// written when nothing changed.
    @discardableResult func update(_ projectID: UUID, _ change: (inout WorkFrame) -> Void) -> Bool {
        var frame = self.frame(for: projectID)
        let before = frame
        change(&frame)
        guard frame != before else { return true }
        return save(frame, for: projectID)
    }

    /// For tests and a project folder restored underneath the app.
    func forget(_ projectID: UUID) {
        frames[projectID] = nil
        revision += 1
    }

    nonisolated static func read(store: LockedBundleStore) throws -> WorkFrame? {
        let url = try store.url(WorkFrame.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(WorkFrame.self, from: Data(contentsOf: url))
    }

    nonisolated static func write(_ frame: WorkFrame, store: LockedBundleStore) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: try encoder.encode(frame), as: UTF8.self), to: WorkFrame.fileName)
    }
}
