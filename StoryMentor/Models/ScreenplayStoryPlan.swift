import Foundation
import CoreGraphics

/// Final Draft's beat colours, in the order its menus show them. `none` is a
/// card left grey. The earlier eight keep their stored names.
nonisolated enum ScreenplayBeatColor: String, Codable, CaseIterable, Identifiable {
    case none, pink, red, orange, yellow, olive, green, teal, blue, periwinkle, purple, brown, gray
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "无颜色"
        case .pink: "粉色"
        case .red: "红色"
        case .orange: "橙色"
        case .yellow: "黄色"
        case .olive: "橄榄色"
        case .green: "绿色"
        case .teal: "青色"
        case .blue: "蓝色"
        case .periwinkle: "灰蓝色"
        case .purple: "紫色"
        case .brown: "棕色"
        case .gray: "灰色"
        }
    }
    /// sRGB, as Final Draft paints its swatches and the cards that use them.
    var rgb: (red: Double, green: Double, blue: Double)? {
        func hex(_ value: Int) -> (Double, Double, Double) {
            (Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
        }
        switch self {
        case .none: return nil
        case .pink: return hex(0xE5A2DF)
        case .red: return hex(0xEE6F82)
        case .orange: return hex(0xF2AA69)
        case .yellow: return hex(0xE7CD73)
        case .olive: return hex(0x989400)
        case .green: return hex(0x94C472)
        case .teal: return hex(0x8DCCBC)
        case .blue: return hex(0x68AEF0)
        case .periwinkle: return hex(0x9FB4DE)
        case .purple: return hex(0xB59DEA)
        case .brown: return hex(0xB8857B)
        case .gray: return hex(0xC4C4C4)
        }
    }
}

/// A card the board keeps for one purpose. Only the 一句话 is: the one
/// sentence the author writes for what the drama is — its theme, its story
/// in a line, its premise. The board is built around it; it is never
/// deleted, cut or put on an outline, and only the author writes it.
nonisolated enum ScreenplayBeatRole: String, Codable, Sendable {
    case premise

    static let premiseTitle = "一句话"
}

nonisolated struct ScreenplayBeat: Codable, Equatable, Identifiable {
    /// A new card, the size Final Draft gives one.
    static let defaultWidth = 240.0
    static let defaultHeight = 100.0
    /// Files from before cards had a size held the card at this size.
    static let legacyHeight = 180.0
    static let minWidth = 120.0
    static let minHeight = 60.0
    static let maxWidth = 960.0
    static let maxHeight = 720.0
    /// A 主题, 人物 or 情节 card: two columns of its small cards.
    static let materialWidth = 480.0
    /// The 一句话 card, wide enough for a sentence and a version or two.
    static let premiseWidth = 480.0
    static let premiseHeight = 140.0

    var id = UUID()
    var title = "新节拍"
    var body = ""
    var color: ScreenplayBeatColor = .none
    var x: Double = 40
    var y: Double = 40
    /// Board points. Older files omit these and decode as the original card.
    var width = defaultWidth
    var height = defaultHeight
    var templateAreaRaw: String?
    var workshopCardID: UUID?
    /// nil for every card but the 一句话.
    var role: ScreenplayBeatRole?

    var isPremise: Bool { role == .premise }
    var templateArea: WorkshopArea? { templateAreaRaw.flatMap(WorkshopArea.init(rawValue:)) }
    var boardFrame: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    private enum CodingKeys: String, CodingKey {
        case id, title, body, color, x, y, width, height, templateAreaRaw, workshopCardID, role
    }

    init(id: UUID = UUID(), title: String = "新节拍", body: String = "", color: ScreenplayBeatColor = .none,
         x: Double = 40, y: Double = 40, width: Double = ScreenplayBeat.defaultWidth,
         height: Double = ScreenplayBeat.defaultHeight, templateAreaRaw: String? = nil, workshopCardID: UUID? = nil) {
        self.id = id
        self.title = title
        self.body = body
        self.color = color
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.templateAreaRaw = templateAreaRaw
        self.workshopCardID = workshopCardID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "新节拍"
        body = try container.decodeIfPresent(String.self, forKey: .body) ?? ""
        // Cards were blue until a card could have no colour; `ScreenplayStoryPlan`
        // turns that old default grey once.
        color = try container.decodeIfPresent(ScreenplayBeatColor.self, forKey: .color) ?? .blue
        x = try container.decodeIfPresent(Double.self, forKey: .x) ?? 48
        y = try container.decodeIfPresent(Double.self, forKey: .y) ?? 48
        width = Self.clamped(try container.decodeIfPresent(Double.self, forKey: .width), fallback: Self.defaultWidth,
                              minimum: Self.minWidth, maximum: Self.maxWidth)
        height = Self.clamped(try container.decodeIfPresent(Double.self, forKey: .height), fallback: Self.legacyHeight,
                               minimum: Self.minHeight, maximum: Self.maxHeight)
        templateAreaRaw = try container.decodeIfPresent(String.self, forKey: .templateAreaRaw)
        workshopCardID = try container.decodeIfPresent(UUID.self, forKey: .workshopCardID)
        role = try? container.decodeIfPresent(ScreenplayBeatRole.self, forKey: .role)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(body, forKey: .body)
        try container.encode(color, forKey: .color)
        try container.encode(x, forKey: .x)
        try container.encode(y, forKey: .y)
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        try container.encode(templateAreaRaw, forKey: .templateAreaRaw)
        try container.encode(workshopCardID, forKey: .workshopCardID)
        try container.encodeIfPresent(role, forKey: .role)
    }

    /// Grid snap, then clamp, so a release near the minimum does not collapse the card.
    static func snappedSize(width: Double, height: Double, grid: Double) -> (width: Double, height: Double) {
        (snapped(width, grid: grid, minimum: minWidth, maximum: maxWidth),
         snapped(height, grid: grid, minimum: minHeight, maximum: maxHeight))
    }

    private static func clamped(_ value: Double?, fallback: Double, minimum: Double, maximum: Double) -> Double {
        guard let value, value.isFinite else { return fallback }
        return min(maximum, max(minimum, value))
    }

    private static func snapped(_ value: Double, grid: Double, minimum: Double, maximum: Double) -> Double {
        guard value.isFinite else { return minimum }
        let step = grid > 1 ? grid : 1
        return min(maximum, max(minimum, (value / step).rounded() * step))
    }
}

/// One lane of the outline, as in Final Draft's Outline Editor. A lane set in
/// one step further than the lane above it breaks that lane's cards into parts.
nonisolated struct ScreenplayOutlineLane: Codable, Equatable, Identifiable {
    /// The first three keep the names the fixed 节拍、序列、场景 rows were
    /// stored under, so the cards on those rows stay in them.
    var id: String
    var title: String
    var indent: Int
    /// Points, saved with this lane across episodes and app launches.
    var height: Double

    static let maximumIndent = 3
    static let maximumCount = 8
    static let defaultHeight = 40.0
    static let minimumHeight = 28.0
    static let maximumHeight = 240.0

    init(id: String = UUID().uuidString, title: String, indent: Int = 0,
         height: Double = ScreenplayOutlineLane.defaultHeight) {
        self.id = id
        self.title = title
        self.indent = min(Self.maximumIndent, max(0, indent))
        self.height = Self.clampedHeight(height)
    }

    private enum CodingKeys: String, CodingKey { case id, title, indent, height }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try values.decode(String.self, forKey: .id),
                  title: try values.decode(String.self, forKey: .title),
                  indent: try values.decodeIfPresent(Int.self, forKey: .indent) ?? 0,
                  height: try values.decodeIfPresent(Double.self, forKey: .height) ?? Self.defaultHeight)
    }

    static func clampedHeight(_ value: Double) -> Double {
        guard value.isFinite else { return defaultHeight }
        return min(maximumHeight, max(minimumHeight, value.rounded()))
    }

    /// 大纲 1 and 大纲 2, the two lanes Final Draft starts with.
    static let standard = [ScreenplayOutlineLane(id: "beats", title: "大纲 1", indent: 0),
                           ScreenplayOutlineLane(id: "sequences", title: "大纲 2", indent: 1)]
    /// The old 场景 row, given back as a third lane where it held cards.
    static let legacyScenes = ScreenplayOutlineLane(id: "scenes", title: "大纲 3", indent: 2)
}

/// One card on an episode's outline: the lane it is in, the page it starts on
/// and the pages it covers, the way Final Draft places an outline element.
/// `episode` is the one-based episode number, so an episode can be planned
/// before it is written. nil is a card from the old page timeline that the
/// author has not given an episode yet: no episode's request carries it.
nonisolated struct ScreenplayTimelineSlot: Codable, Equatable, Identifiable {
    var id = UUID()
    var beatID: UUID
    var episode: Int?
    var lane: String
    /// The page the card starts on; page 1 is where the episode begins.
    var start: Double
    var length: Double
    /// Left to right within its lane, kept in step with `start`. Files from
    /// before cards had a start page have only this.
    var order = 0

    /// Positions and lengths go in eighths of a page, as in Final Draft.
    static let step = 0.125
    /// A card dropped on the outline covers half a page.
    static let defaultLength = 0.5
    static let maximumLength = 300.0
    static let lastPage = 999.0

    static func clampedLength(_ value: Double) -> Double {
        guard value.isFinite else { return defaultLength }
        return min(maximumLength, max(step, (value / step).rounded() * step))
    }

    static func clampedStart(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(lastPage, max(1, (value / step).rounded() * step))
    }

    /// A page position for a request: 4, 4.5, 5.125.
    static func pageLabel(_ value: Double) -> String {
        let rounded = (value * 1_000).rounded() / 1_000
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        var text = String(format: "%.3f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        return text
    }

    /// A page position as Final Draft writes it on the page: 4, 4½, 5⅛.
    static func pageFraction(_ value: Double) -> String {
        let eighths = Int((value / step).rounded())
        let whole = eighths / 8
        let glyph = ["", "⅛", "¼", "⅜", "½", "⅝", "¾", "⅞"][eighths % 8]
        return whole == 0 && !glyph.isEmpty ? glyph : String(whole) + glyph
    }

    private enum CodingKeys: String, CodingKey {
        /// The lane is stored as "track", the name it had when the rows were fixed.
        case id, beatID, episode, lane = "track", start, length, order
    }

    init(id: UUID = UUID(), beatID: UUID, episode: Int?, lane: String = ScreenplayOutlineLane.standard[0].id,
         start: Double = 1, length: Double = ScreenplayTimelineSlot.defaultLength, order: Int = 0) {
        self.id = id
        self.beatID = beatID
        self.episode = episode
        self.lane = lane
        self.start = Self.clampedStart(start)
        self.length = Self.clampedLength(length)
        self.order = order
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        beatID = try container.decode(UUID.self, forKey: .beatID)
        episode = try container.decodeIfPresent(Int.self, forKey: .episode)
        lane = try container.decodeIfPresent(String.self, forKey: .lane) ?? ScreenplayOutlineLane.standard[0].id
        order = try container.decodeIfPresent(Int.self, forKey: .order) ?? 0
        // Cards placed before the outline had lengths covered a page each.
        length = Self.clampedLength(try container.decodeIfPresent(Double.self, forKey: .length) ?? 1)
        // 0 until the plan lays the row's older cards end to end.
        start = try container.decodeIfPresent(Double.self, forKey: .start).map(Self.clampedStart) ?? 0
    }

    var end: Double { start + length }
}

nonisolated struct ScreenplayBeatConnection: Codable, Equatable, Identifiable {
    var id = UUID()
    var sourceID: UUID
    var targetID: UUID
    var color: ScreenplayBeatColor?
    var bidirectional = false

    init(id: UUID = UUID(), sourceID: UUID, targetID: UUID, color: ScreenplayBeatColor? = nil, bidirectional: Bool = false) {
        self.id = id
        self.sourceID = sourceID
        self.targetID = targetID
        self.color = color
        self.bidirectional = bidirectional
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        sourceID = try container.decode(UUID.self, forKey: .sourceID)
        targetID = try container.decode(UUID.self, forKey: .targetID)
        color = try container.decodeIfPresent(ScreenplayBeatColor.self, forKey: .color)
        bidirectional = try container.decodeIfPresent(Bool.self, forKey: .bidirectional) ?? false
    }
}

/// The live board is the whole-series plan, stored once per project.
/// documentOptions still carries a copy for older files and FDX round-trip.
nonisolated struct ScreenplayStoryPlan: Codable, Equatable {
    static let maximumEpisode = 999

    var beats: [ScreenplayBeat] = []
    /// The outline's lanes, top to bottom. Every episode's outline has these.
    var lanes = ScreenplayOutlineLane.standard
    /// Cards the author put on an episode's outline. A card left only on the
    /// board is brainstorming: no request reads it.
    var timeline: [ScreenplayTimelineSlot] = []
    var connections: [ScreenplayBeatConnection] = []
    var materialReferences: [MaterialReference] = []
    var snapsToGrid = true
    /// 资料 used to have its own page, and its cards sat on the board out of
    /// sight. False until `placingMaterialsOnBoard()` has moved them beside
    /// the board's own cards, once.
    var materialsOnBoard = false
    /// False until 资料 cards, shown as small cards, have been widened, sized
    /// and lined up again once (`ScreenplayMaterialCardLayout.tiling`).
    var materialsTiled = false
    /// Earlier wordings of the 一句话, oldest first: each the sentence as it
    /// stood before the author went back into it.
    var premiseVersions: [String] = []

    init() {}

    private enum CodingKeys: String, CodingKey {
        case beats, outlineLanes, timeline, connections, materialReferences, snapsToGrid, materialsOnBoard, materialsTiled
        case premiseVersions
        /// The old page timeline, read once and never written again.
        case lanes, placements
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        beats = try container.decodeIfPresent([ScreenplayBeat].self, forKey: .beats) ?? []
        connections = try container.decodeIfPresent([ScreenplayBeatConnection].self, forKey: .connections) ?? []
        materialReferences = try container.decodeIfPresent([MaterialReference].self, forKey: .materialReferences) ?? []
        snapsToGrid = try container.decodeIfPresent(Bool.self, forKey: .snapsToGrid) ?? true
        materialsOnBoard = try container.decodeIfPresent(Bool.self, forKey: .materialsOnBoard) ?? false
        materialsTiled = try container.decodeIfPresent(Bool.self, forKey: .materialsTiled) ?? false
        premiseVersions = (try? container.decodeIfPresent([String].self, forKey: .premiseVersions)) ?? []
        if let saved = try container.decodeIfPresent([ScreenplayTimelineSlot].self, forKey: .timeline) {
            timeline = saved
        } else {
            timeline = Self.unassigned(
                lanes: try container.decodeIfPresent([LegacyLane].self, forKey: .lanes) ?? [],
                placements: try container.decodeIfPresent([LegacyPlacement].self, forKey: .placements) ?? [])
        }
        if let saved = try container.decodeIfPresent([ScreenplayOutlineLane].self, forKey: .outlineLanes) {
            lanes = saved
        } else {
            // Written before the outline had lanes of its own: cards were blue
            // unless the author picked a colour, and Final Draft's are grey.
            for index in beats.indices where beats[index].templateArea == nil && beats[index].color == .blue {
                beats[index].color = .none
            }
            if timeline.contains(where: { $0.lane == ScreenplayOutlineLane.legacyScenes.id }) {
                lanes.append(ScreenplayOutlineLane.legacyScenes)
            }
        }
        normalizeTimeline()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(beats, forKey: .beats)
        try container.encode(lanes, forKey: .outlineLanes)
        try container.encode(timeline, forKey: .timeline)
        try container.encode(connections, forKey: .connections)
        try container.encode(materialReferences, forKey: .materialReferences)
        try container.encode(snapsToGrid, forKey: .snapsToGrid)
        try container.encode(materialsOnBoard, forKey: .materialsOnBoard)
        try container.encode(materialsTiled, forKey: .materialsTiled)
        if !premiseVersions.isEmpty { try container.encode(premiseVersions, forKey: .premiseVersions) }
    }

    private nonisolated struct LegacyLane: Decodable {
        var id: UUID
    }

    private nonisolated struct LegacyPlacement: Decodable {
        var id: UUID?
        var beatID: UUID
        var laneID: UUID?
        var startPage: Double?
    }

    /// Old rows held page positions, which say nothing about episodes. Their cards
    /// keep the old left-to-right order under 未定集 until the author drops them
    /// into an episode.
    private static func unassigned(lanes: [LegacyLane], placements: [LegacyPlacement]) -> [ScreenplayTimelineSlot] {
        let row = Dictionary(lanes.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return placements.enumerated().sorted { lhs, rhs in
            let left = lhs.element.startPage ?? 1, right = rhs.element.startPage ?? 1
            if left != right { return left < right }
            let leftRow = lhs.element.laneID.flatMap { row[$0] } ?? .max
            let rightRow = rhs.element.laneID.flatMap { row[$0] } ?? .max
            if leftRow != rightRow { return leftRow < rightRow }
            return lhs.offset < rhs.offset
        }.enumerated().map { order, item in
            var slot = ScreenplayTimelineSlot(id: item.element.id ?? UUID(), beatID: item.element.beatID, episode: nil,
                                              length: 1, order: order)
            slot.start = 0
            return slot
        }
    }

    func lane(_ id: String) -> ScreenplayOutlineLane? {
        lanes.first { $0.id == id }
    }

    func laneTitle(_ id: String) -> String {
        lane(id)?.title ?? "大纲"
    }

    /// Cards in one lane of an episode, by the page they start on. A nil
    /// episode is 未定集.
    func slots(episode: Int?, lane: String) -> [ScreenplayTimelineSlot] {
        timeline.filter { $0.episode == episode && $0.lane == lane }.sorted { $0.start < $1.start }
    }

    func slots(episode: Int?) -> [ScreenplayTimelineSlot] {
        timeline.filter { $0.episode == episode }
    }

    func slot(for beatID: UUID) -> ScreenplayTimelineSlot? {
        timeline.first { $0.beatID == beatID }
    }

    /// The pages a card covers in its episode, "4–5.125". nil off the outline.
    func pageRange(of beatID: UUID) -> String? {
        guard let slot = slot(for: beatID) else { return nil }
        return ScreenplayTimelineSlot.pageLabel(slot.start) + "–" + ScreenplayTimelineSlot.pageLabel(slot.end)
    }

    /// The card's place on an outline as its corner shows it: "目标：4 – 5⅛"
    /// on the open episode's outline, "第3集：4 – 5⅛" on another's.
    func goalText(of beatID: UUID, episode: Int) -> String? {
        guard let slot = slot(for: beatID), let number = slot.episode else { return nil }
        let range = ScreenplayTimelineSlot.pageFraction(slot.start) + " – " + ScreenplayTimelineSlot.pageFraction(slot.end)
        return (number == episode ? "目标" : "第\(number)集") + "：" + range
    }

    /// Where the episode's last card ends; 1 when it has none.
    func lastPage(episode: Int?) -> Double {
        slots(episode: episode).map(\.end).max() ?? 1
    }

    var lastPlannedEpisode: Int { timeline.compactMap(\.episode).max() ?? 0 }

    /// Puts a card on an episode's outline, moving it if it sat elsewhere; a
    /// card has one place. It keeps the length it had; a new one covers half a
    /// page. Without a start it goes after the lane's last card.
    mutating func place(_ beatID: UUID, episode: Int, lane: String, start: Double? = nil) {
        // The 一句话 is the whole drama's, not a beat of one episode.
        guard beats.contains(where: { $0.id == beatID && !$0.isPremise }), self.lane(lane) != nil else { return }
        let target = min(Self.maximumEpisode, max(1, episode))
        let previous = slot(for: beatID)
        timeline.removeAll { $0.beatID == beatID }
        let page = start ?? slots(episode: target, lane: lane).map(\.end).max() ?? 1
        timeline.append(ScreenplayTimelineSlot(id: previous?.id ?? UUID(), beatID: beatID, episode: target, lane: lane,
                                               start: page, length: previous?.length ?? ScreenplayTimelineSlot.defaultLength))
        normalizeTimeline()
    }

    /// Where a card on the outline starts and how many pages it covers.
    mutating func resize(_ beatID: UUID, start: Double? = nil, length: Double) {
        guard let index = timeline.firstIndex(where: { $0.beatID == beatID }) else { return }
        if let start { timeline[index].start = ScreenplayTimelineSlot.clampedStart(start) }
        timeline[index].length = ScreenplayTimelineSlot.clampedLength(length)
        normalizeTimeline()
    }

    /// The card stays on the board.
    mutating func unplace(_ beatID: UUID) {
        timeline.removeAll { $0.beatID == beatID }
        normalizeTimeline()
    }

    /// Planned cards follow their episode when episodes are renumbered.
    mutating func renumberEpisodes(_ map: (Int) -> Int) {
        for index in timeline.indices {
            if let episode = timeline[index].episode { timeline[index].episode = map(episode) }
        }
        normalizeTimeline()
    }

    // MARK: Lanes

    /// A lane under `id`, set in as far as it is, named after the next free number.
    @discardableResult mutating func addLane(after id: String) -> String? {
        guard lanes.count < ScreenplayOutlineLane.maximumCount, let index = lanes.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let used = Set(lanes.map(\.title))
        let number = (1...).first { !used.contains("大纲 \($0)") } ?? lanes.count + 1
        let lane = ScreenplayOutlineLane(title: "大纲 \(number)", indent: lanes[index].indent)
        lanes.insert(lane, at: index + 1)
        return lane.id
    }

    /// Its cards leave the outline and stay on the board. The last lane stays.
    mutating func removeLane(_ id: String) {
        guard lanes.count > 1 else { return }
        lanes.removeAll { $0.id == id }
        timeline.removeAll { $0.lane == id }
        normalizeTimeline()
    }

    mutating func renameLane(_ id: String, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = lanes.firstIndex(where: { $0.id == id }) else { return }
        lanes[index].title = trimmed
    }

    mutating func resizeLane(_ id: String, height: Double) {
        guard let index = lanes.firstIndex(where: { $0.id == id }) else { return }
        lanes[index].height = ScreenplayOutlineLane.clampedHeight(height)
    }

    /// One step in is as far as one past the lane above; the top lane stays out.
    func canIndent(_ id: String) -> Bool {
        guard let index = lanes.firstIndex(where: { $0.id == id }), index > 0 else { return false }
        return lanes[index].indent <= lanes[index - 1].indent && lanes[index].indent < ScreenplayOutlineLane.maximumIndent
    }

    func canOutdent(_ id: String) -> Bool {
        (lane(id)?.indent ?? 0) > 0
    }

    mutating func indentLane(_ id: String, by step: Int) {
        guard let index = lanes.firstIndex(where: { $0.id == id }),
              step > 0 ? canIndent(id) : canOutdent(id) else { return }
        lanes[index].indent += step > 0 ? 1 : -1
    }

    mutating func moveLane(_ id: String, by step: Int) {
        guard let index = lanes.firstIndex(where: { $0.id == id }) else { return }
        let target = index + (step > 0 ? 1 : -1)
        guard lanes.indices.contains(target) else { return }
        lanes.swapAt(index, target)
        // The top lane is never set in.
        lanes[0].indent = 0
    }

    private nonisolated struct TimelineRow: Hashable {
        var episode: Int?
        var lane: String
    }

    /// One place per existing card, each in a lane that exists, positions in
    /// eighths of a page, orders 0, 1, 2 … by start in every lane, and one
    /// stored order for the array, so equal plans compare equal. Cards from
    /// before cards had a start page are laid end to end in their old order.
    mutating func normalizeTimeline() {
        if lanes.isEmpty { lanes = ScreenplayOutlineLane.standard }
        let known = Set(beats.map(\.id))
        var seen = Set<UUID>()
        var kept = timeline.enumerated().filter { known.contains($0.element.beatID) && seen.insert($0.element.beatID).inserted }
        for item in kept where lane(item.element.lane) == nil {
            let used = Set(lanes.map(\.title))
            let number = (1...).first { !used.contains("大纲 \($0)") } ?? lanes.count + 1
            lanes.append(ScreenplayOutlineLane(id: item.element.lane, title: "大纲 \(number)",
                                               indent: min(ScreenplayOutlineLane.maximumIndent, lanes.count)))
        }
        let laneOrder = Dictionary(lanes.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        // Older cards: end to end in their old order, after any placed ones.
        let unplaced = kept.indices.filter { kept[$0].element.start == 0 }
            .sorted { kept[$0].element.order < kept[$1].element.order }
        var ends: [TimelineRow: Double] = [:]
        for item in kept where item.element.start > 0 {
            let row = TimelineRow(episode: item.element.episode, lane: item.element.lane)
            ends[row] = max(ends[row, default: 1], item.element.end)
        }
        for index in unplaced {
            let row = TimelineRow(episode: kept[index].element.episode, lane: kept[index].element.lane)
            kept[index].element.start = ends[row, default: 1]
            ends[row] = kept[index].element.start + kept[index].element.length
        }
        let sorted = kept.sorted { lhs, rhs in
            let left = lhs.element, right = rhs.element
            if left.episode != right.episode { return (left.episode ?? 0) < (right.episode ?? 0) }
            if left.lane != right.lane { return (laneOrder[left.lane] ?? 0) < (laneOrder[right.lane] ?? 0) }
            if left.start != right.start { return left.start < right.start }
            return lhs.offset < rhs.offset
        }
        var next: [TimelineRow: Int] = [:]
        timeline = sorted.map { item in
            var slot = item.element
            slot.start = ScreenplayTimelineSlot.clampedStart(slot.start)
            slot.length = ScreenplayTimelineSlot.clampedLength(slot.length)
            let row = TimelineRow(episode: slot.episode, lane: slot.lane)
            slot.order = next[row, default: 0]
            next[row] = slot.order + 1
            return slot
        }
    }

    /// Keep this plan, and add beats and timeline cards the other episode saved.
    func unioning(_ other: ScreenplayStoryPlan) -> ScreenplayStoryPlan {
        var next = self
        let knownIDs = Set(next.beats.map(\.id))
        let knownCards = Set(next.beats.compactMap(\.workshopCardID))
        for beat in other.beats {
            if knownIDs.contains(beat.id) { continue }
            if let card = beat.workshopCardID, knownCards.contains(card) { continue }
            if beat.isPremise, next.premise != nil { continue }
            next.beats.append(beat)
        }
        for lane in other.lanes where next.lane(lane.id) == nil { next.lanes.append(lane) }
        let beatIDs = Set(next.beats.map(\.id))
        let placed = Set(next.timeline.map(\.beatID))
        for slot in other.timeline where beatIDs.contains(slot.beatID) && !placed.contains(slot.beatID) {
            next.timeline.append(slot)
        }
        for link in other.connections where beatIDs.contains(link.sourceID) && beatIDs.contains(link.targetID)
            && !next.connections.contains(where: { $0.id == link.id || ($0.sourceID == link.sourceID && $0.targetID == link.targetID) }) {
            next.connections.append(link)
        }
        for link in other.materialReferences where next.canReference(link.sourceID, to: link.targetID, kind: link.kind) {
            next.materialReferences.append(link)
        }
        next.normalizeTimeline()
        return next
    }

    // MARK: 一句话

    static let maximumPremiseVersions = 20

    /// The 一句话 card, once the board has one.
    var premise: ScreenplayBeat? { beats.first(where: \.isPremise) }

    /// The sentence as it stands now, trimmed; nil while unwritten.
    var premiseText: String? {
        let text = premise?.body.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? nil : text
    }

    /// Puts the 一句话 on the board when it has none: above every card, at
    /// the left, so the author meets it first. A board that has one is left
    /// as it is.
    mutating func ensurePremise() {
        guard premise == nil else { return }
        let grid = ScreenplayBeatBoardLayout.grid
        var card = ScreenplayBeat(title: ScreenplayBeatRole.premiseTitle, width: ScreenplayBeat.premiseWidth,
                                  height: ScreenplayBeat.premiseHeight)
        card.role = .premise
        let clear = CGRect(x: grid, y: grid, width: card.width, height: card.height).insetBy(dx: -grid / 2, dy: -grid / 2)
        if beats.contains(where: { $0.boardFrame.intersects(clear) }) {
            let spot = openSpot(width: card.width, height: card.height)
            card.x = spot.x
            card.y = spot.y
        } else {
            card.x = grid
            card.y = grid
        }
        // Last in order, so no card's number moves.
        beats.append(card)
    }

    /// Keeps the sentence as it stood, before the author writes over it.
    /// The same wording twice in a row, or an empty one, is not kept again.
    mutating func keepPremiseVersion(_ text: String) {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, premiseVersions.last != words else { return }
        premiseVersions.removeAll { $0 == words }
        premiseVersions.append(words)
        if premiseVersions.count > Self.maximumPremiseVersions {
            premiseVersions.removeFirst(premiseVersions.count - Self.maximumPremiseVersions)
        }
    }

    /// An earlier wording becomes the sentence again; the one it replaces is kept.
    mutating func restorePremise(_ version: String) {
        guard let index = beats.firstIndex(where: \.isPremise) else { return }
        let now = beats[index].body
        guard now.trimmingCharacters(in: .whitespacesAndNewlines) != version else { return }
        premiseVersions.removeAll { $0 == version }
        keepPremiseVersion(now)
        beats[index].body = version
    }

    mutating func removeBeat(_ id: UUID) {
        beats.removeAll { $0.id == id }
        timeline.removeAll { $0.beatID == id }
        connections.removeAll { $0.sourceID == id || $0.targetID == id }
        materialReferences.removeAll { $0.sourceID == id || $0.targetID == id }
        normalizeTimeline()
    }

    mutating func connect(_ source: UUID, to target: UUID) {
        guard source != target, beats.contains(where: { $0.id == source }),
              beats.contains(where: { $0.id == target }),
              !connections.contains(where: { $0.sourceID == source && $0.targetID == target }) else { return }
        connections.append(.init(sourceID: source, targetID: target))
    }

    /// Episode `episode`'s outline, lane by lane, plus the titles other
    /// episodes hold. nil when no episode has a card. Empty cards and 未定集
    /// are left out.
    func episodePlan(_ episode: Int) -> CreativeEpisodePlan? {
        let byID = Dictionary(beats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func cards(_ number: Int, _ lane: String) -> [CreativeEpisodePlan.Card] {
            slots(episode: number, lane: lane).compactMap { slot in
                byID[slot.beatID].map { CreativeEpisodePlan.Card($0, pages: pageRange(of: slot.beatID)) }
            }
            .filter { !$0.title.isEmpty || !$0.text.isEmpty }
        }
        let others = Set(timeline.compactMap(\.episode)).subtracting([episode]).sorted().compactMap { number in
            let titles = lanes.flatMap { cards(number, $0.id) }.map(\.title).filter { !$0.isEmpty }
            return titles.isEmpty ? nil : CreativeEpisodePlan.Reserved(episode: number, titles: titles)
        }
        let plan = CreativeEpisodePlan(episode: episode, lanes: lanes.compactMap { lane in
            let laneCards = cards(episode, lane.id)
            return laneCards.isEmpty ? nil : CreativeEpisodePlan.Lane(title: lane.title, level: lane.indent + 1, cards: laneCards)
        }, otherEpisodes: others)
        return plan.isEmpty && others.isEmpty ? nil : plan
    }

    /// What generating episode `episode` must follow. Only cards on the outline
    /// count; the rest of the board is brainstorming and is not sent.
    func generationBrief(episode: Int) -> String {
        guard let plan = episodePlan(episode) else { return "" }
        var lines = ["大纲是作者排定的分集安排：只有拖进大纲的卡片才算数，节拍板上没有拖进大纲的卡片是头脑风暴，没有提供，也不能当作设定。大纲不能改写已锁定的人设、事实或规则；发现冲突时先指出，不能自行裁决。"]
        func numbered(_ cards: [CreativeEpisodePlan.Card]) -> [String] {
            cards.enumerated().map { index, card in
                "\(index + 1). \(card.title.isEmpty ? "未命名" : card.title)" + (card.pages.map { "（第\($0)页）" } ?? "")
                    + (card.text.isEmpty ? "" : "\n   \(card.text)")
            }
        }
        if plan.isEmpty {
            lines.append("第\(episode)集在大纲上没有卡片。不要把其他集的卡片挪进本集。")
        } else {
            lines.append("写第\(episode)集时按以下先后展开，不跳过、不调换；缩进更深的一层是上一层的细分：")
            for lane in plan.lanes {
                lines.append("## " + String(repeating: "  ", count: max(0, lane.level - 1)) + lane.title)
                lines += numbered(lane.cards)
            }
        }
        if !plan.otherEpisodes.isEmpty {
            lines.append("以下卡片排在其他集，属于那一集，不要写进第\(episode)集：")
            lines += plan.otherEpisodes.map { "- 第\($0.episode)集：" + $0.titles.joined(separator: "、") }
        }
        return lines.joined(separator: "\n")
    }
}

nonisolated enum SeriesStoryPlanStore {
    static let path = "planning/series-plan.json"

    static func generationBrief(projectID: UUID, episode: Int) -> String {
        read(projectID: projectID)?.generationBrief(episode: episode) ?? ""
    }

    static func read(projectID: UUID) -> ScreenplayStoryPlan? {
        guard let store = try? LockedBundleStore.project(projectID) else { return nil }
        return try? read(store: store)
    }

    /// nil when the project has no plan yet. A file that cannot be decoded throws.
    static func read(store: LockedBundleStore) throws -> ScreenplayStoryPlan? {
        let url = try store.url(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(ScreenplayStoryPlan.self, from: Data(contentsOf: url))
    }

    static func write(_ plan: ScreenplayStoryPlan, projectID: UUID) throws {
        try write(plan, store: LockedBundleStore.project(projectID))
    }

    static func write(_ plan: ScreenplayStoryPlan, store: LockedBundleStore) throws {
        // A file becoming unreadable after the editor opened is still protected.
        _ = try read(store: store)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try store.write(String(decoding: encoder.encode(plan), as: UTF8.self), to: path)
        CreativeReferenceChanges.post(store: store)
    }
}
