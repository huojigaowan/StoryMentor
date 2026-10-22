import Foundation

/// Where the screenplay stands and the one next step, worked out from what is
/// on the page and the board — never from a model — so the same work always
/// shows the same progress. Flow needs a clear near goal and feedback that
/// moves when the work moves (Csikszentmihalyi; Amabile & Kramer's small
/// wins): every step is small enough to finish in a few minutes, and every
/// finished step moves the bar. Steps are offers: the author may skip the
/// outline or work anywhere else; the bar still counts what is written.
nonisolated enum ScreenplayFlow {
    /// One episode as far as it is written, in the 作品框架's unit.
    nonisolated struct Episode: Equatable, Sendable {
        let ordinal: Int
        let measure: Double
    }

    /// Four stages: the 作品框架 every look needs, the 一句话 the board is
    /// built around, an episode's outline, and the 正文. 主题、人物、情节 are
    /// not stages: the board has no fixed categories, so nothing waits for a
    /// column to be filled.
    nonisolated enum Stage: String, CaseIterable, Identifiable, Sendable {
        case frame, premise, outline, draft

        var id: Self { self }

        var title: String {
            switch self {
            case .frame: "作品框架"
            case .premise: "一句话"
            case .outline: "分集大纲"
            case .draft: "正文"
            }
        }
    }

    nonisolated struct StageStatus: Equatable, Identifiable, Sendable {
        let stage: Stage
        let done: Int
        let total: Int
        /// What is there now, or what is missing, in a few words.
        let detail: String
        let skipped: Bool

        var id: Stage { stage }
        var isDone: Bool { total > 0 && done >= total }
    }

    /// A step small enough to finish now: the frame, an episode's outline in
    /// one line, or one episode written.
    nonisolated enum Step: Hashable, Sendable {
        case frame
        case premise
        case outline(episode: Int)
        case draft(episode: Int)
        case finished

        /// Kept in the 作品框架 when skipped. Every episode's outline skips
        /// together. Keys of steps there are no longer (theme, hero…) may
        /// still be in an older frame; nothing reads them.
        var key: String {
            switch self {
            case .frame: "frame"
            case .premise: "premise"
            case .outline: "outline"
            case .draft: "draft"
            case .finished: "finished"
            }
        }

        /// The frame is what every look needs; writing is the screenplay itself.
        var canSkip: Bool {
            switch self {
            case .premise, .outline: true
            case .frame, .draft, .finished: false
            }
        }

        var stage: Stage {
            switch self {
            case .frame: .frame
            case .premise: .premise
            case .outline: .outline
            case .draft, .finished: .draft
            }
        }

        var title: String {
            switch self {
            case .frame: "写下作品框架：类型、集数、每集多长"
            case .premise: "写下这部戏的一句话"
            case .outline(let episode): "第\(episode)集一句话：发生什么，结尾留下什么"
            case .draft(let episode): "写第\(episode)集"
            case .finished: "全剧初稿写完了"
            }
        }

        var placeholder: String {
            switch self {
            case .premise: "主题、一句话故事、前提，都写在这一句里"
            case .outline: "这一集发生什么，结尾停在哪里"
            default: ""
            }
        }

        /// The same step in a few words, for the line at the foot of a page.
        var short: String {
            switch self {
            case .frame: "写下作品框架"
            case .premise: "写下一句话"
            case .outline(let episode): "第\(episode)集一句话大纲"
            case .draft(let episode): "写第\(episode)集"
            case .finished: "全剧初稿写完了"
            }
        }

        /// A smaller piece of the same step, for when it will not come.
        var smaller: String {
            switch self {
            case .frame: "只写类型，其他的以后再填。"
            case .premise: "先只写：谁，在什么处境里。别的以后再加。"
            case .outline: "先只写这一集的最后一个画面。"
            case .draft: "先只写这一集的第一场：在哪里、谁在、他想要什么。"
            case .finished: "从第一集开始通读，只标出读不下去的地方，先不改。"
            }
        }
    }

    nonisolated enum Place: Sendable {
        /// On the 节拍板: the outline first.
        case board
        /// On the paper: writing steps.
        case paper
    }

    nonisolated struct Snapshot: Equatable, Sendable {
        let stages: [StageStatus]
        let next: Step
        /// The whole screenplay, 0…1: the frame, the outlines not skipped and
        /// the written episodes, by how much each moves the work.
        let fraction: Double
        /// The episodes to be written: the frame's count, or as many as exist.
        let episodeCount: Int
        let written: Double
        let targetTotal: Double?
        /// Each episode's length so far, by its number.
        let measures: [Int: Double]
        /// Episodes at their target length, or begun when the frame gives none.
        let writtenEpisodes: Set<Int>
    }

    // MARK: Reading the work

    /// How much each kind of work moves the whole: the episodes written are
    /// most of it.
    static let weights: [String: Double] = ["frame": 4, "premise": 4, "outline": 18, "draft": 74]

    static func snapshot(frame: WorkFrame, plan: ScreenplayStoryPlan, episodes: [Episode],
                         current: Int, place: Place) -> Snapshot {
        let count = max(1, frame.episodeCount ?? max(episodes.map(\.ordinal).max() ?? 1, plan.lastPlannedEpisode))
        let measures = Dictionary(episodes.map { ($0.ordinal, $0.measure) }, uniquingKeysWith: { first, _ in first })
        let outlined = Set(plan.timeline.compactMap(\.episode).filter { (1...count).contains($0) })
        let least = frame.target.map { Double($0.lowerBound) }
        func isWritten(_ ordinal: Int) -> Bool {
            let measure = measures[ordinal] ?? 0
            return least.map { measure >= $0 } ?? (measure > 0)
        }
        let writtenCount = (1...count).filter(isWritten).count
        let written = (1...count).reduce(0.0) { $0 + (measures[$1] ?? 0) }

        // Stages, as the 进度 list shows them.
        var stages: [StageStatus] = []
        let frameDone = [frame.hasGenre, frame.episodeCount != nil, frame.hasLength].filter { $0 }.count
        stages.append(.init(stage: .frame, done: frameDone, total: 3,
                            detail: frame.isEmpty ? "还没写" : frame.summary, skipped: false))
        let premise = plan.premiseText
        stages.append(.init(stage: .premise, done: premise == nil ? 0 : 1, total: 1,
                            detail: premise ?? "还没写",
                            skipped: frame.isSkipped(Step.premise.key)))
        stages.append(.init(stage: .outline, done: outlined.count, total: count,
                            detail: "\(outlined.count)/\(count) 集有大纲",
                            skipped: frame.isSkipped(Step.outline(episode: 1).key)))
        let unit = frame.unit.title
        let draftDetail = least.map { "\(writtenCount)/\(count) 集写够 · 共 \(format(written)) / \(format($0 * Double(count))) \(unit)" }
            ?? "\(writtenCount)/\(count) 集已动笔 · 共 \(format(written)) \(unit)"
        stages.append(.init(stage: .draft, done: writtenCount, total: count, detail: draftDetail, skipped: false))

        // The whole, by weight; a skipped outline leaves the sum.
        var reached = 0.0, possible = 0.0
        func add(_ key: String, _ part: Double) {
            guard !frame.isSkipped(key) else { return }
            let weight = weights[key] ?? 0
            possible += weight
            reached += weight * min(1, max(0, part))
        }
        add("frame", frame.hasGenre ? 1 : 0)
        add("premise", premise == nil ? 0 : 1)
        add("outline", Double(outlined.count) / Double(count))
        if let least, least > 0 {
            add("draft", (1...count).reduce(0.0) { $0 + min(1, (measures[$1] ?? 0) / least) } / Double(count))
        } else {
            add("draft", Double(writtenCount) / Double(count))
        }
        let fraction = possible > 0 ? reached / possible : 0

        return Snapshot(stages: stages,
                        next: next(frame: frame, hasPremise: premise != nil, count: count, outlined: outlined,
                                   isWritten: isWritten, current: current, place: place),
                        fraction: fraction, episodeCount: count, written: written,
                        targetTotal: least.map { $0 * Double(count) },
                        measures: measures, writtenEpisodes: Set((1...count).filter(isWritten)))
    }

    /// The skip keys a stage's steps are kept under.
    static func keys(of stage: Stage) -> [String] {
        switch stage {
        case .premise: [Step.premise.key]
        case .outline: [Step.outline(episode: 1).key]
        case .frame, .draft: []
        }
    }

    /// The first thing not done yet. On the paper that is the episode being
    /// written; on the board, the 一句话 and then an episode's outline, unless
    /// the author skipped them.
    static func next(frame: WorkFrame, hasPremise: Bool = true, count: Int, outlined: Set<Int>,
                     isWritten: (Int) -> Bool, current: Int, place: Place) -> Step {
        guard frame.hasGenre else { return .frame }
        func writing() -> Step {
            if (1...count).contains(current), !isWritten(current) { return .draft(episode: current) }
            if let later = (1...count).first(where: { $0 >= current && !isWritten($0) })
                ?? (1...count).first(where: { !isWritten($0) }) {
                return .draft(episode: later)
            }
            return .finished
        }
        guard place == .board else { return writing() }
        if !hasPremise, !frame.isSkipped(Step.premise.key) { return .premise }
        if !frame.isSkipped(Step.outline(episode: 1).key),
           let episode = (1...count).first(where: { !outlined.contains($0) }) {
            return .outline(episode: episode)
        }
        return writing()
    }

    /// How far one episode is toward its target, 0…1; nil without a target.
    static func progress(of measure: Double, frame: WorkFrame) -> Double? {
        guard let least = frame.target?.lowerBound, least > 0 else { return nil }
        return min(1, measure / Double(least))
    }

    /// "312", "1.5": whole characters, tenths of a minute or page.
    static func format(_ value: Double) -> String {
        if value >= 100 || value == value.rounded() { return Int(value.rounded()).formatted() }
        return String(format: "%.1f", value)
    }
}
