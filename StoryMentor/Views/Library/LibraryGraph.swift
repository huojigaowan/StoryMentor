import AppKit
import Observation
import QuartzCore
import SwiftUI

// MARK: Settings

/// 关系图's settings, after Obsidian's: 筛选, 分组, 显示 and 力度. 局部关系图
/// keeps its own; how deep it reaches is the tab's.
nonisolated struct LibraryGraphSettings: Codable, Equatable, Sendable {
    var search = ""
    var showsTags = false
    var showsMissing = false
    var showsOrphans = true
    var colorsByProject = true
    var showsArrows = false
    /// 0.1 … 5
    var nodeSize = 1.0
    /// 0.1 … 5
    var linkThickness = 1.0
    /// −3 … 3: how far in titles appear.
    var textFade = 0.0
    /// 0 … 1
    var centerForce = 0.5
    /// 0 … 20
    var repelForce = 10.0
    /// 0 … 1
    var linkForce = 1.0
    /// 30 … 500
    var linkDistance = 250.0
    var showsIncoming = true
    var showsOutgoing = true
    var showsNeighborLinks = true

    init() {}

    /// Keys added later read as their defaults.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let base = LibraryGraphSettings()
        search = try container.decodeIfPresent(String.self, forKey: .search) ?? base.search
        showsTags = try container.decodeIfPresent(Bool.self, forKey: .showsTags) ?? base.showsTags
        showsMissing = try container.decodeIfPresent(Bool.self, forKey: .showsMissing) ?? base.showsMissing
        showsOrphans = try container.decodeIfPresent(Bool.self, forKey: .showsOrphans) ?? base.showsOrphans
        colorsByProject = try container.decodeIfPresent(Bool.self, forKey: .colorsByProject) ?? base.colorsByProject
        showsArrows = try container.decodeIfPresent(Bool.self, forKey: .showsArrows) ?? base.showsArrows
        nodeSize = try container.decodeIfPresent(Double.self, forKey: .nodeSize) ?? base.nodeSize
        linkThickness = try container.decodeIfPresent(Double.self, forKey: .linkThickness) ?? base.linkThickness
        textFade = try container.decodeIfPresent(Double.self, forKey: .textFade) ?? base.textFade
        centerForce = try container.decodeIfPresent(Double.self, forKey: .centerForce) ?? base.centerForce
        repelForce = try container.decodeIfPresent(Double.self, forKey: .repelForce) ?? base.repelForce
        linkForce = try container.decodeIfPresent(Double.self, forKey: .linkForce) ?? base.linkForce
        linkDistance = try container.decodeIfPresent(Double.self, forKey: .linkDistance) ?? base.linkDistance
        showsIncoming = try container.decodeIfPresent(Bool.self, forKey: .showsIncoming) ?? base.showsIncoming
        showsOutgoing = try container.decodeIfPresent(Bool.self, forKey: .showsOutgoing) ?? base.showsOutgoing
        showsNeighborLinks = try container.decodeIfPresent(Bool.self, forKey: .showsNeighborLinks) ?? base.showsNeighborLinks
    }

    /// The forces as the simulation takes them.
    var forces: LibraryGraphSimulation.Forces {
        LibraryGraphSimulation.Forces(center: CGFloat(centerForce) * 0.08, repel: -CGFloat(repelForce) * 12,
                                      link: CGFloat(linkForce), distance: CGFloat(linkDistance) * 0.4)
    }
}

/// The two graphs' settings, kept between launches.
@MainActor
@Observable
final class LibraryGraphPreferences {
    static let globalKey = "storymentor.library.graph"
    static let localKey = "storymentor.library.localGraph"
    static let shared = LibraryGraphPreferences()

    var global: LibraryGraphSettings { didSet { if oldValue != global { store(global, Self.globalKey) } } }
    var local: LibraryGraphSettings { didSet { if oldValue != local { store(local, Self.localKey) } } }
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = LibraryWorkspaceModel.defaults) {
        self.defaults = defaults
        global = Self.read(Self.globalKey, from: defaults)
        local = Self.read(Self.localKey, from: defaults)
    }

    func settings(local isLocal: Bool) -> LibraryGraphSettings { isLocal ? local : global }

    func set(_ settings: LibraryGraphSettings, local isLocal: Bool) {
        if isLocal { local = settings } else { global = settings }
    }

    private static func read(_ key: String, from defaults: UserDefaults) -> LibraryGraphSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(LibraryGraphSettings.self, from: data) else { return LibraryGraphSettings() }
        return settings
    }

    private func store(_ settings: LibraryGraphSettings, _ key: String) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
    }
}

// MARK: Data

/// What the graph shows: sheets, the `[[链接]]` between them, and when
/// asked, #标签 and titles linked to but not yet written.
nonisolated struct LibraryGraphData: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case sheet, missing, tag
    }

    struct Node: Equatable, Sendable, Identifiable {
        let id: String
        let kind: Kind
        let title: String
        let sheetID: UUID?
        /// The top group the sheet sits in (a project, 收件箱, a notes group).
        let group: UUID?
        var tint: LibraryTint = .standard
        var degree = 0
    }

    struct Edge: Equatable, Hashable, Sendable {
        let from: Int
        let to: Int
    }

    var nodes: [Node] = []
    var edges: [Edge] = []
    /// The node the graph is drawn around: the sheet being written.
    var focus: Int?

    var sheetCount: Int { nodes.filter { $0.kind == .sheet }.count }
}

/// Each sheet's links and tags, from its digest (read once per change), and
/// the graph built from them.
@MainActor
final class LibraryGraphIndex {
    /// Compact graph names are display-only; link resolution keeps the sheet's
    /// original title so existing [[links]] still resolve.
    nonisolated static func nodeTitle(from markdown: String) -> String {
        let firstLine = MarkdownXL.title(of: markdown)
            .split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        guard !firstLine.isEmpty else { return "空白文稿" }
        var title = firstLine
        firstLine.enumerateSubstrings(in: firstLine.startIndex..<firstLine.endIndex, options: .bySentences) {
            sentence, _, _, stop in
            if let sentence { title = sentence.trimmingCharacters(in: .whitespacesAndNewlines) }
            stop = true
        }
        return title
    }

    func outline(of sheet: LibrarySheet) -> (links: [String], tags: [String]) {
        let digest = LibrarySheetDigests.shared.digest(for: sheet)
        var seen = Set<String>()
        return (digest.sheetLinks + digest.addresses.filter { UnifiedDocumentReference(url: $0)?.kind == .librarySheet },
                (sheet.keywords + digest.tags).filter { seen.insert($0).inserted })
    }

    /// The whole 文库, or with `center`, the sheets within `depth` links of it (局部关系图).
    func graph(of sheets: [LibrarySheet], settings: LibraryGraphSettings, center: UUID? = nil,
               depth: Int? = nil) -> LibraryGraphData {
        let live = sheets.filter { !LibraryStore.isInTrash($0) && $0.group != nil && $0.group?.kind != .screenplay }
        let byTitle = LibraryStore.titleIndex(of: live)
        let liveByID = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // As LibraryStore resolves a 双链: the namesake in the same project first.
        func resolve(_ title: String, from origin: LibrarySheet) -> LibrarySheet? {
            if let reference = UnifiedDocumentReference(url: title), reference.kind == .librarySheet {
                return liveByID[reference.documentID]
            }
            guard let namesakes = byTitle[LibraryStore.normalizedTitle(title)] else { return nil }
            guard namesakes.count > 1, let root = origin.group?.root.id else { return namesakes.first }
            return namesakes.first { $0.group?.root.id == root } ?? namesakes.first
        }
        var outgoing: [UUID: [UUID]] = [:], incoming: [UUID: [UUID]] = [:]
        var missing: [UUID: [String]] = [:], tags: [UUID: [String]] = [:]
        var byID: [UUID: LibrarySheet] = [:]
        for sheet in live {
            byID[sheet.id] = sheet
            let found = outline(of: sheet)
            for title in found.links {
                if let target = resolve(title, from: sheet) {
                    guard target.id != sheet.id else { continue }
                    outgoing[sheet.id, default: []].append(target.id)
                    incoming[target.id, default: []].append(sheet.id)
                } else {
                    missing[sheet.id, default: []].append(title)
                }
            }
            tags[sheet.id] = found.tags
        }

        var chosen: [UUID] = []
        let isLocal = depth != nil
        if let depth {
            guard let center, byID[center] != nil else { return LibraryGraphData() }
            var seen: Set<UUID> = [center]
            chosen = [center]
            var frontier = [center]
            for _ in 0..<max(1, depth) {
                var next: [UUID] = []
                for id in frontier {
                    var neighbours: [UUID] = []
                    if settings.showsOutgoing { neighbours += outgoing[id] ?? [] }
                    if settings.showsIncoming { neighbours += incoming[id] ?? [] }
                    for other in neighbours where seen.insert(other).inserted {
                        chosen.append(other)
                        next.append(other)
                    }
                }
                frontier = next
            }
        } else {
            let query = settings.search.trimmingCharacters(in: .whitespacesAndNewlines)
            chosen = live.filter { sheet in
                query.isEmpty || sheet.title.localizedCaseInsensitiveContains(query)
                    || sheet.text.localizedCaseInsensitiveContains(query)
            }
            .sorted { $0.createdAt < $1.createdAt }
            .map(\.id)
        }

        var data = LibraryGraphData()
        var index: [String: Int] = [:]
        var edges = Set<LibraryGraphData.Edge>()
        func add(_ node: LibraryGraphData.Node) -> Int {
            if let existing = index[node.id] { return existing }
            index[node.id] = data.nodes.count
            data.nodes.append(node)
            return data.nodes.count - 1
        }
        func link(_ from: Int, _ to: Int) {
            guard from != to else { return }
            edges.insert(LibraryGraphData.Edge(from: from, to: to))
        }
        let chosenSet = Set(chosen)
        for id in chosen {
            guard let sheet = byID[id] else { continue }
            _ = add(LibraryGraphData.Node(id: id.uuidString, kind: .sheet, title: Self.nodeTitle(from: sheet.text),
                                          sheetID: id, group: sheet.group?.root.id, tint: sheet.graphTint))
        }
        for id in chosen {
            guard let from = index[id.uuidString] else { continue }
            for target in outgoing[id] ?? [] where chosenSet.contains(target) {
                guard let to = index[target.uuidString] else { continue }
                if isLocal, !settings.showsNeighborLinks, id != center, target != center { continue }
                link(from, to)
            }
            if settings.showsMissing {
                for title in missing[id] ?? [] {
                    let key = LibraryStore.normalizedTitle(title)
                    guard !key.isEmpty else { continue }
                    let to = add(LibraryGraphData.Node(id: "missing:" + key, kind: .missing, title: title,
                                                       sheetID: nil, group: nil))
                    link(from, to)
                }
            }
            if settings.showsTags {
                for tag in tags[id] ?? [] {
                    let to = add(LibraryGraphData.Node(id: "tag:" + tag, kind: .tag, title: "#" + tag, sheetID: nil, group: nil))
                    link(from, to)
                }
            }
        }
        data.edges = edges.sorted { $0.from != $1.from ? $0.from < $1.from : $0.to < $1.to }
        for edge in data.edges {
            data.nodes[edge.from].degree += 1
            data.nodes[edge.to].degree += 1
        }
        let focusKey = center?.uuidString
        if !settings.showsOrphans {
            let kept = data.nodes.indices.filter { data.nodes[$0].degree > 0 || data.nodes[$0].id == focusKey }
            if kept.count < data.nodes.count {
                var remap: [Int: Int] = [:]
                for (new, old) in kept.enumerated() { remap[old] = new }
                data.nodes = kept.map { data.nodes[$0] }
                data.edges = data.edges.compactMap { edge in
                    guard let from = remap[edge.from], let to = remap[edge.to] else { return nil }
                    return LibraryGraphData.Edge(from: from, to: to)
                }
            }
        }
        data.focus = focusKey.flatMap { key in data.nodes.firstIndex { $0.id == key } }
        return data
    }
}

// MARK: Simulation

/// A force layout after d3-force: links pull like springs, every node pushes
/// the others away (Barnes–Hut once there are many), and a weak pull keeps
/// the whole near the middle. It cools and stops by itself.
nonisolated struct LibraryGraphSimulation {
    struct Body {
        var position: CGPoint
        var velocity = CGVector.zero
        /// Held under the pointer while dragged.
        var fixed: CGPoint?
    }

    struct Forces: Equatable {
        var center: CGFloat = 0.04
        var repel: CGFloat = -120
        var link: CGFloat = 1
        var distance: CGFloat = 100
    }

    static let alphaMin: CGFloat = 0.004
    static let alphaDecay: CGFloat = 1 - pow(0.001, 1.0 / 300)
    static let velocityDecay: CGFloat = 0.4

    var bodies: [Body] = []
    private(set) var edges: [LibraryGraphData.Edge] = []
    private(set) var degrees: [Int] = []
    var forces = Forces()
    var alpha: CGFloat = 1
    var alphaTarget: CGFloat = 0
    private var seed: UInt64 = 0x2545F4914F6CDD1D

    var isSettled: Bool { alpha < Self.alphaMin && alphaTarget == 0 }

    /// Where the `index`th new node starts: on a sunflower spiral.
    static func spiral(_ index: Int) -> CGPoint {
        let radius = 10 * sqrt(0.5 + CGFloat(index))
        let angle = CGFloat(index) * .pi * (3 - sqrt(5))
        return CGPoint(x: radius * cos(angle), y: radius * sin(angle))
    }

    mutating func set(bodies: [Body], edges: [LibraryGraphData.Edge]) {
        self.bodies = bodies
        self.edges = edges.filter { $0.from < bodies.count && $0.to < bodies.count }
        var degrees = Array(repeating: 0, count: bodies.count)
        for edge in self.edges {
            degrees[edge.from] += 1
            degrees[edge.to] += 1
        }
        self.degrees = degrees
    }

    private mutating func jiggle() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return (CGFloat(seed >> 33) / CGFloat(UInt32.max) - 0.5) * 1e-6
    }

    mutating func tick() {
        alpha += (alphaTarget - alpha) * Self.alphaDecay
        guard !bodies.isEmpty else { return }
        applyLinks()
        if bodies.count > 1 {
            if bodies.count > 250 { repelApproximately() } else { repelExactly() }
        }
        let center = forces.center * alpha
        for index in bodies.indices {
            var body = bodies[index]
            body.velocity.dx -= body.position.x * center
            body.velocity.dy -= body.position.y * center
            if let fixed = body.fixed {
                body.position = fixed
                body.velocity = .zero
            } else {
                body.velocity.dx *= 1 - Self.velocityDecay
                body.velocity.dy *= 1 - Self.velocityDecay
                body.position.x += body.velocity.dx
                body.position.y += body.velocity.dy
            }
            bodies[index] = body
        }
    }

    private mutating func applyLinks() {
        guard forces.link > 0 else { return }
        for edge in edges {
            let source = bodies[edge.from], target = bodies[edge.to]
            var dx = target.position.x + target.velocity.dx - source.position.x - source.velocity.dx
            var dy = target.position.y + target.velocity.dy - source.position.y - source.velocity.dy
            if dx == 0 { dx = jiggle() }
            if dy == 0 { dy = jiggle() }
            let length = sqrt(dx * dx + dy * dy)
            let strength = forces.link / CGFloat(max(1, min(degrees[edge.from], degrees[edge.to])))
            let pull = (length - forces.distance) / length * alpha * strength
            dx *= pull
            dy *= pull
            let bias = CGFloat(degrees[edge.from]) / CGFloat(max(1, degrees[edge.from] + degrees[edge.to]))
            bodies[edge.to].velocity.dx -= dx * bias
            bodies[edge.to].velocity.dy -= dy * bias
            bodies[edge.from].velocity.dx += dx * (1 - bias)
            bodies[edge.from].velocity.dy += dy * (1 - bias)
        }
    }

    private static let distanceMax2: CGFloat = 1_200 * 1_200

    private mutating func push(_ index: Int, dx: CGFloat, dy: CGFloat, mass: CGFloat) {
        var dx = dx, dy = dy
        if dx == 0 { dx = jiggle() }
        if dy == 0 { dy = jiggle() }
        var length = dx * dx + dy * dy
        guard length < Self.distanceMax2 else { return }
        if length < 1 { length = sqrt(length) }
        let strength = forces.repel * mass * alpha / length
        bodies[index].velocity.dx += dx * strength
        bodies[index].velocity.dy += dy * strength
    }

    private mutating func repelExactly() {
        for index in bodies.indices {
            let position = bodies[index].position
            for other in bodies.indices where other != index {
                push(index, dx: bodies[other].position.x - position.x, dy: bodies[other].position.y - position.y, mass: 1)
            }
        }
    }

    private struct Cell {
        var minX: CGFloat
        var minY: CGFloat
        var size: CGFloat
        var mass: CGFloat = 0
        var x: CGFloat = 0
        var y: CGFloat = 0
        /// The first of four children; −1 for a leaf.
        var child = -1
        /// A leaf's body; −1 when empty.
        var body = -1
    }

    private func quadrant(of point: CGPoint, in cell: Cell) -> Int {
        let half = cell.size / 2
        return (point.x >= cell.minX + half ? 1 : 0) + (point.y >= cell.minY + half ? 2 : 0)
    }

    private mutating func repelApproximately() {
        var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        for body in bodies {
            minX = min(minX, body.position.x); maxX = max(maxX, body.position.x)
            minY = min(minY, body.position.y); maxY = max(maxY, body.position.y)
        }
        var cells = [Cell(minX: minX - 1, minY: minY - 1, size: max(maxX - minX, maxY - minY) + 2)]
        cells.reserveCapacity(bodies.count * 3)
        for index in bodies.indices {
            let point = bodies[index].position
            var cell = 0
            var depth = 0
            while true {
                if cells[cell].child < 0 {
                    if cells[cell].body < 0 {
                        cells[cell].body = index
                        break
                    }
                    if depth > 40 { break }
                    let existing = cells[cell].body
                    cells[cell].body = -1
                    let first = cells.count
                    let half = cells[cell].size / 2
                    for quarter in 0..<4 {
                        cells.append(Cell(minX: cells[cell].minX + (quarter & 1 == 1 ? half : 0),
                                          minY: cells[cell].minY + (quarter & 2 == 2 ? half : 0), size: half))
                    }
                    cells[cell].child = first
                    cells[first + quadrant(of: bodies[existing].position, in: cells[cell])].body = existing
                }
                cell = cells[cell].child + quadrant(of: point, in: cells[cell])
                depth += 1
            }
        }
        // Children come after their parent: summing from the end fills each cell's mass.
        for cell in cells.indices.reversed() {
            if cells[cell].child < 0 {
                if cells[cell].body >= 0 {
                    cells[cell].mass = 1
                    cells[cell].x = bodies[cells[cell].body].position.x
                    cells[cell].y = bodies[cells[cell].body].position.y
                }
            } else {
                var mass: CGFloat = 0, x: CGFloat = 0, y: CGFloat = 0
                for quarter in 0..<4 {
                    let child = cells[cells[cell].child + quarter]
                    mass += child.mass
                    x += child.x * child.mass
                    y += child.y * child.mass
                }
                cells[cell].mass = mass
                if mass > 0 {
                    cells[cell].x = x / mass
                    cells[cell].y = y / mass
                }
            }
        }
        let theta2: CGFloat = 0.81
        var stack: [Int] = []
        stack.reserveCapacity(64)
        for index in bodies.indices {
            let position = bodies[index].position
            stack.append(0)
            while let current = stack.popLast() {
                let cell = cells[current]
                guard cell.mass > 0 else { continue }
                let dx = cell.x - position.x, dy = cell.y - position.y
                if cell.child < 0 {
                    if cell.body != index { push(index, dx: dx, dy: dy, mass: cell.mass) }
                } else if cell.size * cell.size / max(dx * dx + dy * dy, 0.0001) < theta2 {
                    push(index, dx: dx, dy: dy, mass: cell.mass)
                } else {
                    for quarter in 0..<4 { stack.append(cell.child + quarter) }
                }
            }
        }
    }
}

// MARK: Canvas

/// A node as VoiceOver finds it; pressing it opens the sheet.
nonisolated final class LibraryGraphNodeElement: NSAccessibilityElement {
    /// Set on the main actor before VoiceOver can see the element.
    nonisolated(unsafe) var press: (@MainActor @Sendable () -> Void)?

    /// VoiceOver presses on the main thread.
    override func accessibilityPerformPress() -> Bool {
        guard let action = press else { return false }
        MainActor.assumeIsolated { action() }
        return true
    }
}

/// The graph drawn and moved: nodes pushed apart and pulled together by
/// their links, a hovered node lit with its neighbours, a click opening it.
/// Drag a node to move it, drag the room to pan, pinch or scroll to zoom.
final class LibraryGraphCanvas: NSView {
    struct Colors: Equatable {
        var background: NSColor = .textBackgroundColor
        var text: NSColor = .labelColor
        var accent: NSColor = .controlAccentColor
    }

    var onOpen: ((LibraryGraphData.Node, Bool) -> Void)?
    var onFocus: (() -> Void)?
    var typography = InterfaceTypography() {
        didSet { if oldValue != typography { labels = [:]; needsDisplay = true } }
    }
    var colors = Colors() { didSet { if oldValue != colors { labels = [:]; needsDisplay = true } } }
    var settings = LibraryGraphSettings() {
        didSet {
            guard oldValue != settings else { return }
            if oldValue.forces != settings.forces {
                simulation.forces = settings.forces
                reheat(0.5)
            }
            needsDisplay = true
        }
    }
    /// Root groups in sidebar order, for 按项目着色.
    var groupTints: [UUID: NSColor] = [:] { didSet { needsDisplay = true } }

    private(set) var data = LibraryGraphData()
    private var simulation = LibraryGraphSimulation()
    private var neighbours: [[Int]] = []
    private var scale: CGFloat = 1
    private var pan = CGPoint.zero
    /// The camera follows the layout until the author moves it.
    private var followsLayout = true
    private var hovered: Int?
    private var dragging: (index: Int, moved: Bool)?
    private var panning: (start: NSPoint, pan: CGPoint, moved: Bool)?
    private var link: CADisplayLink?
    private var labels: [Int: NSAttributedString] = [:]

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("关系图")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Data

    func update(_ next: LibraryGraphData) {
        guard next != data else { return }
        var kept: [String: LibraryGraphSimulation.Body] = [:]
        for (index, node) in data.nodes.enumerated() where index < simulation.bodies.count {
            kept[node.id] = simulation.bodies[index]
        }
        let wasEmpty = data.nodes.isEmpty
        var placed = Array(repeating: false, count: next.nodes.count)
        var bodies: [LibraryGraphSimulation.Body] = next.nodes.enumerated().map { index, node in
            if var body = kept[node.id] {
                placed[index] = true
                body.fixed = nil
                return body
            }
            return LibraryGraphSimulation.Body(position: LibraryGraphSimulation.spiral(index))
        }
        // A new node starts beside a node it links to, so the layout grows without jumping.
        for edge in next.edges {
            if !placed[edge.to], placed[edge.from] {
                bodies[edge.to].position = CGPoint(x: bodies[edge.from].position.x + CGFloat.random(in: -20...20),
                                                   y: bodies[edge.from].position.y + CGFloat.random(in: -20...20))
                placed[edge.to] = true
            } else if !placed[edge.from], placed[edge.to] {
                bodies[edge.from].position = CGPoint(x: bodies[edge.to].position.x + CGFloat.random(in: -20...20),
                                                     y: bodies[edge.to].position.y + CGFloat.random(in: -20...20))
                placed[edge.from] = true
            }
        }
        data = next
        simulation.forces = settings.forces
        simulation.set(bodies: bodies, edges: next.edges)
        var lists = Array(repeating: [Int](), count: next.nodes.count)
        for edge in next.edges {
            lists[edge.from].append(edge.to)
            lists[edge.to].append(edge.from)
        }
        neighbours = lists
        labels = [:]
        toolTip = nil
        hovered = nil
        dragging = nil
        if wasEmpty { followsLayout = true }
        reheat(wasEmpty ? 1 : 0.3)
        setAccessibilityLabel("关系图：\(next.sheetCount) 篇文稿，\(next.edges.count) 条链接")
        needsDisplay = true
    }

    /// 重新排布: from the spiral again.
    func relayout() {
        var bodies = simulation.bodies
        for index in bodies.indices { bodies[index] = LibraryGraphSimulation.Body(position: LibraryGraphSimulation.spiral(index)) }
        simulation.set(bodies: bodies, edges: data.edges)
        followsLayout = true
        reheat(1)
    }

    private func reheat(_ alpha: CGFloat) {
        simulation.alpha = max(simulation.alpha, alpha)
        start()
    }

    // MARK: Running

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() } else if !simulation.isSettled { start() }
    }

    private func start() {
        guard link == nil, window != nil else { return }
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        simulation.tick()
        if followsLayout { fit(animated: true) }
        needsDisplay = true
        if simulation.isSettled { stop() }
    }

    /// The camera takes in every node.
    private func fit(animated: Bool) {
        guard !simulation.bodies.isEmpty, bounds.width > 40, bounds.height > 40 else { return }
        var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
        for body in simulation.bodies {
            minX = min(minX, body.position.x); maxX = max(maxX, body.position.x)
            minY = min(minY, body.position.y); maxY = max(maxY, body.position.y)
        }
        let width = max(maxX - minX, 80), height = max(maxY - minY, 80)
        // Reserve room for single-line labels and the corner controls. Use the
        // same zoom range as manual zooming, even for a small graph on a large screen.
        let horizontalPadding = min(160, bounds.width * 0.2)
        let wanted = max(0.05, min(8, min((bounds.width - horizontalPadding * 2) / width,
                                         max(1, bounds.height - 140) / height)))
        let target = CGPoint(x: -(minX + maxX) / 2 * wanted, y: -(minY + maxY) / 2 * wanted)
        let ease: CGFloat = animated ? 0.12 : 1
        scale += (max(0.05, wanted) - scale) * ease
        pan.x += (target.x - pan.x) * ease
        pan.y += (target.y - pan.y) * ease
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if followsLayout { fit(animated: false) }
        needsDisplay = true
    }

    // MARK: Geometry

    private var origin: CGPoint { CGPoint(x: bounds.midX + pan.x, y: bounds.midY + pan.y) }

    private func viewPoint(_ index: Int) -> CGPoint {
        let position = simulation.bodies[index].position
        return CGPoint(x: position.x * scale + origin.x, y: position.y * scale + origin.y)
    }

    private func worldPoint(_ point: NSPoint) -> CGPoint {
        CGPoint(x: (point.x - origin.x) / scale, y: (point.y - origin.y) / scale)
    }

    private func radius(_ index: Int) -> CGFloat {
        let node = data.nodes[index]
        let base: CGFloat = node.kind == .sheet ? 4 : 3
        return (base + sqrt(CGFloat(node.degree)) * 1.8) * CGFloat(settings.nodeSize)
    }

    private func node(at point: NSPoint) -> Int? {
        var best: (index: Int, distance: CGFloat)?
        for index in data.nodes.indices where index < simulation.bodies.count {
            let center = viewPoint(index)
            let distance = hypot(center.x - point.x, center.y - point.y)
            let reach = max(6, radius(index) * scale + 4)
            if distance <= reach, distance < (best?.distance ?? .infinity) { best = (index, distance) }
        }
        return best?.index
    }

    // MARK: Drawing

    func color(of index: Int) -> NSColor {
        let node = data.nodes[index]
        switch node.kind {
        case .tag: return .systemGreen
        case .missing: return colors.text.withAlphaComponent(0.3)
        case .sheet:
            if node.tint != .standard { return NSColor(node.tint.color) }
            if index == data.focus { return colors.accent }
            if settings.colorsByProject, let group = node.group, let tint = groupTints[group] { return tint }
            return colors.text.withAlphaComponent(0.55)
        }
    }

    private func label(_ index: Int) -> NSAttributedString {
        if let label = labels[index] { return label }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let made = NSAttributedString(string: data.nodes[index].title, attributes: [
            .font: typography.nativeFont(size: 12), .foregroundColor: colors.text,
            .paragraphStyle: paragraph,
        ])
        labels[index] = made
        return made
    }

    /// How visible titles are at this zoom: 文本透明度阈值 moves where they appear.
    private var labelAlpha: CGFloat {
        let threshold = 0.9 * pow(2, CGFloat(settings.textFade) * 0.5)
        return min(1, max(0, (scale - threshold) / (threshold * 0.5) + 1))
    }

    override func draw(_ dirtyRect: NSRect) {
        colors.background.setFill()
        dirtyRect.fill()
        guard !data.nodes.isEmpty, simulation.bodies.count == data.nodes.count,
              let context = NSGraphicsContext.current?.cgContext else {
            let message = NSAttributedString(string: "没有可显示的文稿", attributes: [
                .font: typography.nativeFont(size: 15), .foregroundColor: colors.text.withAlphaComponent(0.35),
            ])
            let size = message.size()
            message.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
            return
        }
        let points = data.nodes.indices.map(viewPoint)
        let visible = bounds.insetBy(dx: -40, dy: -40)
        let lit: Set<Int> = hovered.map { Set([$0] + neighbours[$0]) } ?? []
        let isHovering = hovered != nil
        let lineWidth = max(0.4, CGFloat(settings.linkThickness) * min(1.6, max(0.5, scale)))

        let normal = NSBezierPath(), bright = NSBezierPath()
        for edge in data.edges {
            let a = points[edge.from], b = points[edge.to]
            guard visible.contains(a) || visible.contains(b) || NSRect(x: min(a.x, b.x), y: min(a.y, b.y),
                                                                          width: abs(a.x - b.x) + 1, height: abs(a.y - b.y) + 1)
                .intersects(visible) else { continue }
            let path = isHovering && (edge.from == hovered || edge.to == hovered) ? bright : normal
            path.move(to: a)
            path.line(to: b)
        }
        normal.lineWidth = lineWidth
        colors.text.withAlphaComponent(isHovering ? 0.07 : 0.2).setStroke()
        normal.stroke()
        bright.lineWidth = lineWidth * 1.4
        colors.accent.withAlphaComponent(0.8).setStroke()
        bright.stroke()

        if settings.showsArrows {
            for edge in data.edges {
                let a = points[edge.from], b = points[edge.to]
                guard visible.contains(b) else { continue }
                let length = hypot(b.x - a.x, b.y - a.y)
                guard length > 1 else { continue }
                let ux = (b.x - a.x) / length, uy = (b.y - a.y) / length
                let tip = CGPoint(x: b.x - ux * (radius(edge.to) * scale + 1), y: b.y - uy * (radius(edge.to) * scale + 1))
                let size = max(3, 5 * min(1.5, scale)) * CGFloat(settings.linkThickness).squareRoot()
                let arrow = NSBezierPath()
                arrow.move(to: tip)
                arrow.line(to: CGPoint(x: tip.x - ux * size * 1.6 - uy * size, y: tip.y - uy * size * 1.6 + ux * size))
                arrow.line(to: CGPoint(x: tip.x - ux * size * 1.6 + uy * size, y: tip.y - uy * size * 1.6 - ux * size))
                arrow.close()
                let highlighted = isHovering && (edge.from == hovered || edge.to == hovered)
                (highlighted ? colors.accent : colors.text.withAlphaComponent(isHovering ? 0.1 : 0.3)).setFill()
                arrow.fill()
            }
        }

        for index in data.nodes.indices {
            let center = points[index]
            let r = max(1.5, radius(index) * scale)
            guard visible.insetBy(dx: -r, dy: -r).contains(center) else { continue }
            let dimmed = isHovering && !lit.contains(index)
            let rect = NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            let fill = color(of: index)
            (dimmed ? fill.withAlphaComponent(fill.alphaComponent * 0.3) : fill).setFill()
            NSBezierPath(ovalIn: rect).fill()
            if index == hovered || index == data.focus {
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: -2.5, dy: -2.5))
                ring.lineWidth = 1.5
                colors.accent.withAlphaComponent(0.9).setStroke()
                ring.stroke()
            }
        }

        let baseAlpha = labelAlpha
        for index in data.nodes.indices {
            let highlighted = isHovering && lit.contains(index)
            var alpha = highlighted ? 1 : baseAlpha * (isHovering ? 0.25 : 1)
            if index == data.focus { alpha = max(alpha, 0.9) }
            guard alpha > 0.02 else { continue }
            let center = points[index]
            guard visible.contains(center) else { continue }
            let text = label(index)
            let size = text.size()
            // Titles keep a readable size when the graph is zoomed out to them.
            let textScale = highlighted || index == data.focus ? max(1, min(scale, 1.6)) : min(max(scale, 0.6), 1.6)
            context.saveGState()
            context.setAlpha(alpha)
            context.translateBy(x: center.x, y: center.y + radius(index) * scale + 3)
            context.scaleBy(x: textScale, y: textScale)
            let width = min(size.width, 180)
            text.draw(in: NSRect(x: -width / 2, y: 0, width: width, height: ceil(size.height)))
            context.restoreGState()
        }
    }

    // MARK: Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow,
                                                              .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let found = node(at: convert(event.locationInWindow, from: nil))
        if found != hovered {
            hovered = found
            toolTip = found.map { data.nodes[$0].title }
            needsDisplay = true
        }
        (found == nil ? NSCursor.arrow : NSCursor.pointingHand).set()
    }

    override func mouseExited(with event: NSEvent) {
        if hovered != nil {
            hovered = nil
            toolTip = nil
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onFocus?()
        let point = convert(event.locationInWindow, from: nil)
        if let index = node(at: point) {
            dragging = (index, false)
            simulation.bodies[index].fixed = simulation.bodies[index].position
        } else {
            panning = (point, pan, false)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if var drag = dragging {
            if !drag.moved {
                drag.moved = true
                dragging = drag
                simulation.alphaTarget = 0.3
                reheat(0.3)
            }
            simulation.bodies[drag.index].fixed = worldPoint(point)
            needsDisplay = true
        } else if var move = panning {
            move.moved = true
            panning = move
            followsLayout = false
            pan = CGPoint(x: move.pan.x + point.x - move.start.x, y: move.pan.y + point.y - move.start.y)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let drag = dragging {
            simulation.bodies[drag.index].fixed = nil
            simulation.alphaTarget = 0
            if !drag.moved, drag.index < data.nodes.count {
                onOpen?(data.nodes[drag.index], event.modifierFlags.contains(.command))
            }
        }
        dragging = nil
        panning = nil
    }

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.command) {
            followsLayout = false
            pan.x += event.scrollingDeltaX
            pan.y += event.scrollingDeltaY
            needsDisplay = true
        } else {
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.1
            zoom(by: exp(delta), at: convert(event.locationInWindow, from: nil))
        }
    }

    override func magnify(with event: NSEvent) {
        zoom(by: 1 + event.magnification, at: convert(event.locationInWindow, from: nil))
    }

    private func zoom(by factor: CGFloat, at point: NSPoint) {
        let world = worldPoint(point)
        let next = min(8, max(0.05, scale * factor))
        guard next != scale else { return }
        followsLayout = false
        scale = next
        // The point under the pointer stays put.
        pan = CGPoint(x: point.x - bounds.midX - world.x * scale, y: point.y - bounds.midY - world.y * scale)
        needsDisplay = true
    }

    /// 显示全部: back to taking in every node.
    func showAll() {
        followsLayout = true
        fit(animated: false)
        needsDisplay = true
    }

    // MARK: Accessibility

    override func accessibilityChildren() -> [Any]? {
        guard simulation.bodies.count == data.nodes.count else { return [] }
        return data.nodes.indices.compactMap { index -> Any? in
            let center = viewPoint(index)
            guard bounds.contains(center), let window else { return nil }
            let r = max(6, radius(index) * scale)
            let rect = convert(NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2), to: nil)
            let node = data.nodes[index]
            let kind = node.kind == .tag ? "标签" : (node.kind == .missing ? "未创建的文稿" : "文稿")
            let element = LibraryGraphNodeElement()
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel("\(node.title)，\(kind)，\(node.degree) 条链接")
            element.setAccessibilityFrame(window.convertToScreen(rect))
            element.setAccessibilityParent(self)
            element.press = { [weak self] in self?.onOpen?(node, false) }
            return element
        }
    }
}

struct LibraryGraphView: NSViewRepresentable {
    let data: LibraryGraphData
    let settings: LibraryGraphSettings
    let colors: LibraryGraphCanvas.Colors
    let groupTints: [UUID: NSColor]
    /// Asked to lay out again or to take in every node.
    let command: LibraryGraphCommand?
    let onOpen: (LibraryGraphData.Node, Bool) -> Void
    let onFocus: () -> Void

    func makeNSView(context: Context) -> LibraryGraphCanvas {
        let canvas = LibraryGraphCanvas(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        update(canvas, context: context)
        return canvas
    }

    func updateNSView(_ canvas: LibraryGraphCanvas, context: Context) {
        update(canvas, context: context)
    }

    private func update(_ canvas: LibraryGraphCanvas, context: Context) {
        canvas.typography = context.environment.interfaceTypography
        canvas.onOpen = onOpen
        canvas.onFocus = onFocus
        canvas.colors = colors
        canvas.groupTints = groupTints
        canvas.settings = settings
        canvas.update(data)
        if let command, command.id != context.coordinator.handled {
            context.coordinator.handled = command.id
            switch command.kind {
            case .relayout: canvas.relayout()
            case .showAll: canvas.showAll()
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var handled: UUID?
    }
}

struct LibraryGraphCommand: Equatable {
    enum Kind { case relayout, showAll }
    let id = UUID()
    let kind: Kind
}

// MARK: Pane

/// 关系图 and 局部关系图 as a tab: the graph, its settings in the corner as
/// Obsidian keeps them, and what it holds at the foot.
struct LibraryGraphPane: View {
    let tab: LibraryTab
    let context: LibraryPaneContext

    @State private var showsSettings = false
    @State private var command: LibraryGraphCommand?
    @State private var fullScreen = LibraryGraphFullScreen()

    private var isLocal: Bool { tab.content == .localGraph }

    var body: some View {
        LibraryGraphFullScreenHost(presentation: fullScreen, content: graphContent)
    }

    @ViewBuilder private var graphContent: some View {
        let preferences = LibraryGraphPreferences.shared
        let settings = preferences.settings(local: isLocal)
        let editor = context.layout.editorTab
        let center = editor.flatMap { $0.session.sheetID ?? $0.content.sheetIDs.first }
        let sheets = Array(context.sheetsByID.values)
        let data = context.model.graphIndex.graph(of: sheets, settings: settings, center: center,
                                                  depth: isLocal ? tab.graphDepth : nil)
        let palette = context.palette
        LibraryGraphView(
            data: data, settings: settings,
            colors: LibraryGraphCanvas.Colors(background: palette.background, text: palette.text,
                                              accent: .controlAccentColor),
            groupTints: groupTints(for: sheets),
            command: command,
            onOpen: { node, newTab in open(node, newTab: newTab) },
            onFocus: { context.layout.activate(tab) })
        .overlay(alignment: .topTrailing) {
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 6) {
                    Button {
                        command = LibraryGraphCommand(kind: .showAll)
                    } label: {
                        Image(systemName: "viewfinder")
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .help("适应窗口：缩放并居中显示全部节点")
                    .accessibilityLabel("适应窗口")
                    .accessibilityIdentifier("library.graph.fit")
                    Button { fullScreen.toggle() } label: {
                        Image(systemName: fullScreen.isPresented ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .help(fullScreen.isPresented ? "退出全屏（Esc）" : "全屏显示关系图")
                    .accessibilityLabel(fullScreen.isPresented ? "退出关系图全屏" : "全屏显示关系图")
                    .accessibilityIdentifier("library.graph.fullscreen")
                    Button {
                        withAnimation(.snappy(duration: 0.18)) { showsSettings.toggle() }
                    } label: {
                        Image(systemName: showsSettings ? "xmark" : "gearshape")
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .help(showsSettings ? "关闭设置" : "关系图设置")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color(nsColor: palette.text).opacity(0.7))
                if showsSettings {
                    LibraryGraphSettingsPanel(
                        settings: Binding(get: { preferences.settings(local: isLocal) },
                                          set: { preferences.set($0, local: isLocal) }),
                        isLocal: isLocal,
                        depth: Binding(get: { tab.graphDepth }, set: {
                            tab.graphDepth = $0
                            context.layout.changed()
                        }),
                        onRelayout: { command = LibraryGraphCommand(kind: .relayout) })
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(10)
        }
        .overlay(alignment: .bottomLeading) {
            Text(summary(data, center: center))
                .interfaceFont(.system(size: 11))
                .foregroundStyle(Color(nsColor: palette.secondaryText))
                .padding(10)
                .allowsHitTesting(false)
        }
    }

    private func summary(_ data: LibraryGraphData, center: UUID?) -> String {
        if isLocal, center == nil { return "打开一篇文稿，局部关系图会显示它附近的链接。" }
        return "\(data.sheetCount) 篇文稿 · \(data.edges.count) 条链接"
    }

    /// 按项目着色: each project its own colour (its tint, else one of a few).
    private func groupTints(for sheets: [LibrarySheet]) -> [UUID: NSColor] {
        let fallback: [NSColor] = [.systemBlue, .systemOrange, .systemPurple, .systemPink, .systemTeal, .systemYellow,
                                   .systemRed, .systemIndigo, .systemBrown, .systemMint]
        var roots: [UUID: LibraryGroup] = [:]
        for sheet in sheets { if let root = sheet.group?.root { roots[root.id] = root } }
        var tints: [UUID: NSColor] = [:]
        for (offset, root) in roots.values.sorted(by: LibraryOrdering.groups).enumerated() {
            tints[root.id] = root.tint == .standard ? fallback[offset % fallback.count] : NSColor(root.tint.color)
        }
        return tints
    }

    private func open(_ node: LibraryGraphData.Node, newTab: Bool) {
        fullScreen.exit()
        switch node.kind {
        case .sheet:
            guard let id = node.sheetID else { return }
            // From 关系图, a sheet opens beside it; ⌘ opens it in a new tab.
            context.onOpenSheet(id, newTab ? .newTab : .current)
        case .missing:
            context.onOpenLink(.sheet(node.title))
        case .tag:
            context.onOpenLink(.tag(String(node.title.dropFirst())))
        }
    }
}

/// The panel in the graph's corner.
struct LibraryGraphSettingsPanel: View {
    @Binding var settings: LibraryGraphSettings
    let isLocal: Bool
    @Binding var depth: Int
    let onRelayout: () -> Void

    @AppStorage("storymentor.library.graph.sections") private var openSections = "filter"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                section("filter", "筛选") {
                    if isLocal {
                        Stepper("深度：\(depth)", value: $depth, in: 1...3)
                        Toggle("入链", isOn: $settings.showsIncoming)
                        Toggle("出链", isOn: $settings.showsOutgoing)
                        Toggle("邻居间链接", isOn: $settings.showsNeighborLinks)
                    } else {
                        TextField("搜索文稿…", text: $settings.search)
                            .textFieldStyle(.roundedBorder)
                    }
                    Toggle("标签", isOn: $settings.showsTags)
                    Toggle("未创建的文稿", isOn: $settings.showsMissing)
                    Toggle("孤立文稿", isOn: $settings.showsOrphans)
                }
                section("groups", "分组") {
                    Toggle("按项目着色", isOn: $settings.colorsByProject)
                }
                section("display", "显示") {
                    Toggle("箭头", isOn: $settings.showsArrows)
                    slider("文本透明度阈值", value: $settings.textFade, in: -3...3)
                    slider("节点大小", value: $settings.nodeSize, in: 0.1...5)
                    slider("连线粗细", value: $settings.linkThickness, in: 0.1...5)
                    Button("重新排布", action: onRelayout)
                }
                section("forces", "力度") {
                    slider("中心力", value: $settings.centerForce, in: 0...1)
                    slider("排斥力", value: $settings.repelForce, in: 0...20)
                    slider("连线力", value: $settings.linkForce, in: 0...1)
                    slider("连线距离", value: $settings.linkDistance, in: 30...500)
                }
                Button("恢复默认设置") {
                    let search = settings.search
                    settings = LibraryGraphSettings()
                    settings.search = search
                }
                .buttonStyle(.link)
                .interfaceFont(.system(size: 11))
                .padding(.top, 6)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .interfaceFont(.system(size: 12))
            .padding(12)
        }
        .frame(width: 250)
        .frame(maxHeight: 460)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator))
    }

    private func isOpen(_ key: String) -> Bool { openSections.split(separator: ",").contains { $0 == key } }

    private func toggle(_ key: String) {
        var keys = openSections.split(separator: ",").map(String.init)
        if let index = keys.firstIndex(of: key) { keys.remove(at: index) } else { keys.append(key) }
        openSections = keys.joined(separator: ",")
    }

    private func section(_ key: String, _ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                toggle(key)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .interfaceFont(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isOpen(key) ? 90 : 0))
                    Text(title).interfaceFont(.system(size: 12, weight: .semibold))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 3)
            if isOpen(key) {
                VStack(alignment: .leading, spacing: 8, content: content)
                    .padding(.leading, 13)
                    .padding(.bottom, 6)
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            Slider(value: value, in: range)
        }
    }
}
