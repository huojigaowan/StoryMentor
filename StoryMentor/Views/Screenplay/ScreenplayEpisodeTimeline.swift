import AppKit
import SwiftUI

/// Where a dragged card would land on the outline: the lane, the page it
/// would start on and the pages it covers.
nonisolated struct ScreenplayTimelineDropTarget: Equatable {
    var lane: String
    var start: Double
    var length: Double
}

/// The outline's measures, as Final Draft's Outline Editor draws them.
nonisolated enum ScreenplayTimelineLayout {
    static let labelWidth = 90.0
    static let laneHeight = 15.0
    static let barHeight = 13.0
    static let rulerHeight = 27.0
    static let scriptHeight = 15.0
    static let scrollerHeight = 17.0
    static let defaultPointsPerPage = 120.0
    static let minimumPointsPerPage = 6.0
    static let maximumPointsPerPage = 960.0

    static func height(lanes: Int) -> Double {
        laneHeight * Double(lanes) + rulerHeight + scriptHeight + scrollerHeight
    }

    static func clampedPointsPerPage(_ value: Double) -> Double {
        guard value.isFinite else { return defaultPointsPerPage }
        return min(maximumPointsPerPage, max(minimumPointsPerPage, value))
    }

    /// Pages the outline runs: the episode's target, its script or its last
    /// card, whichever goes furthest, and two pages of room past it.
    static func pages(target: Double, script: Double, lastCardEnd: Double) -> Double {
        max(target, script, lastCardEnd - 1).rounded(.up) + 2
    }

    /// Pages between numbers on the ruler, so the numbers stay apart.
    static func labelInterval(pointsPerPage: Double) -> Int {
        [1, 2, 5, 10, 20, 50, 100].first { Double($0) * pointsPerPage >= 36 } ?? 100
    }

    /// Pages between ruler ticks: eighths zoomed in, whole pages or more zoomed out.
    static func tickInterval(pointsPerPage: Double) -> Double {
        [0.125, 0.25, 0.5, 1, 2, 5, 10].first { $0 * pointsPerPage >= 6 } ?? 10
    }

    /// Pages between the lines across the lanes: every half page, fewer zoomed out.
    static func gridInterval(pointsPerPage: Double) -> Double {
        [0.5, 1, 2, 5, 10, 20, 50].first { $0 * pointsPerPage >= 24 } ?? 50
    }
}

/// Final Draft's beat board and outline colours in dark mode, with light ones
/// beside them for a light Mac.
enum ScreenplayPlanningPalette {
    static let board = dynamic(dark: 0x292929, light: 0xF2F2F2)
    static let boardGrid = dynamic(dark: 0x4C4C4C, light: 0xDCDCDC)
    static let card = dynamic(dark: 0x4C4C4C, light: 0xFFFFFF)
    static let placeholder = dynamic(dark: 0x8C8C8C, light: 0xA8A8A8)
    static let selection = Color(red: 0x5F / 255, green: 0x8C / 255, blue: 0xF8 / 255)
    static let lane = dynamic(dark: 0x323232, light: 0xFFFFFF)
    static let laneGrid = dynamic(dark: 0x3C3C3C, light: 0xEBEBEB)
    static let chrome = dynamic(dark: 0x292929, light: 0xF0F0F0)
    static let separator = dynamic(dark: 0x232323, light: 0xDADADA)
    static let scroller = dynamic(dark: 0x33363A, light: 0xE6E8EB)
    static let laneLabel = dynamic(dark: 0x8E99E3, light: 0x4B55C8)
    static let bar = dynamic(dark: 0x474747, light: 0xD6D6D6)
    static let hint = dynamic(dark: 0x3A3A3A, light: 0xD4D4D4)

    static func dynamic(dark: Int, light: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
                           blue: Double(value & 0xFF) / 255, alpha: 1)
        })
    }
}

extension ScreenplayBeatColor {
    /// The card's fill; nil leaves it the board's grey.
    var fill: Color? {
        rgb.map { Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue) }
    }

    /// Lines and dots that stand for the card.
    var tint: Color { fill ?? .gray }
}

/// Each scene of the open episode for the outline's 正文 row, in pages. A
/// text is parsed once; the row is drawn from what was kept.
@MainActor
final class ScreenplayOutlineScript {
    nonisolated struct Scene: Equatable {
        var heading: String
        var summary: String
        var pages: Double
        var hasHeading: Bool
    }

    private var parsed: [Int: (text: String, scenes: [Scene])] = [:]

    func scenes(episode: Int, text: String) -> [Scene] {
        if let kept = parsed[episode], kept.text == text { return kept.scenes }
        let scenes = Self.scenes(in: text)
        parsed[episode] = (text, scenes)
        return scenes
    }

    /// A page is about 54 lines or a minute on screen, whichever the scene
    /// fills sooner.
    static func scenes(in text: String) -> [Scene] {
        FountainParser.scenes(in: text).map { scene in
            let lines = Double(scene.text.split(separator: "\n", omittingEmptySubsequences: false).count)
            return Scene(heading: FountainParser.displaySceneHeading(scene.heading), summary: scene.summary,
                         pages: max(lines / 54, scene.estimatedDurationSeconds / 60, 0.125),
                         hasHeading: scene.hasHeading)
        }
    }
}

/// How far the outline is scrolled. The grid and ruler behind the lanes and
/// the scroller read it; nothing else redraws as the outline scrolls.
@MainActor @Observable
final class ScreenplayOutlineScroll {
    var offset = 0.0
    var contentWidth = 0.0
    var visibleWidth = 0.0
}

/// Where the pointer last was on a lane. Not observed: moving the mouse
/// redraws nothing.
@MainActor
private final class ScreenplayOutlinePointer {
    var page = 1.0
}

private nonisolated struct ScreenplayOutlineMetrics: Equatable {
    var offset: Double
    var content: Double
    var visible: Double
}

/// The outline at the top of the 节拍板, as Final Draft's Outline Editor: the
/// lanes' names down the left, the lanes, a page ruler and the 正文 row, with
/// the scroller and zoom under them. It is the outline of the episode open in
/// 正文; what sits on it goes with every request written for that episode.
struct ScreenplayEpisodeTimeline: View {
    let controller: ScreenplayPlanningController
    var onHide: () -> Void = {}
    @State private var script = ScreenplayOutlineScript()
    @State private var scroll = ScreenplayOutlineScroll()
    @State private var position = ScrollPosition(edge: .leading)
    @AppStorage("storymentor.outline.points-per-page") private var storedPointsPerPage =
        ScreenplayTimelineLayout.defaultPointsPerPage
    @State private var renaming: ScreenplayOutlineLane?
    @State private var renameText = ""
    @State private var editingTarget = false
    @State private var targetText = ""

    private var pointsPerPage: Double { ScreenplayTimelineLayout.clampedPointsPerPage(storedPointsPerPage) }

    var body: some View {
        let plan = controller.plan
        let episode = controller.outlineEpisode
        let scenes = script.scenes(episode: episode, text: controller.session.project.screenplayText)
        let pages = ScreenplayTimelineLayout.pages(target: Double(controller.outlineTargetPages),
                                                   script: scenes.reduce(0) { $0 + $1.pages },
                                                   lastCardEnd: plan.lastPage(episode: episode))
        let width = max(pages * pointsPerPage, scroll.visibleWidth)
        let beats = Dictionary(plan.beats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let dragged = controller.timelineDragBeatID.flatMap { plan.slot(for: $0)?.lane }
        let lanesHeight = ScreenplayTimelineLayout.laneHeight * Double(plan.lanes.count)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                labels(plan.lanes, episode: episode)
                ZStack(alignment: .topLeading) {
                    ScreenplayOutlineBackdrop(scroll: scroll, lanes: plan.lanes.count, pointsPerPage: pointsPerPage)
                    ScrollView(.horizontal) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(plan.lanes) { lane in
                                ScreenplayOutlineLaneRow(controller: controller, lane: lane, episode: episode,
                                                         width: width, pointsPerPage: pointsPerPage, beats: beats,
                                                         actions: actions)
                                    .zIndex(dragged == lane.id ? 1 : 0)
                            }
                            Color.clear.frame(width: width, height: ScreenplayTimelineLayout.rulerHeight)
                            ScreenplayOutlineScriptStrip(scenes: scenes, width: width, pointsPerPage: pointsPerPage)
                        }
                        .frame(width: width, alignment: .leading)
                        .coordinateSpace(.named("screenplay-timeline"))
                    }
                    .scrollIndicators(.never)
                    .scrollPosition($position)
                    .scrollDisabled(controller.boardDragActive || controller.timelineDragBeatID != nil)
                    // The outline starts right under the toolbar; its blur would
                    // cover the first lane.
                    .scrollEdgeEffectHidden(true, for: .top)
                    .onScrollGeometryChange(for: ScreenplayOutlineMetrics.self) { geometry in
                        ScreenplayOutlineMetrics(offset: geometry.contentOffset.x, content: geometry.contentSize.width,
                                                 visible: geometry.containerSize.width)
                    } action: { _, metrics in
                        scroll.offset = metrics.offset
                        scroll.contentWidth = metrics.content
                        if scroll.visibleWidth != metrics.visible { scroll.visibleWidth = metrics.visible }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("screenplay-planning")) } action: {
                        controller.timelineViewport = $0
                    }
                    if plan.slots(episode: episode).isEmpty {
                        Text("把节拍拖到这里排大纲")
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(ScreenplayPlanningPalette.hint)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: lanesHeight)
                            .allowsHitTesting(false)
                    }
                }
            }
            HStack(spacing: 0) {
                ScreenplayPlanningPalette.chrome.frame(width: ScreenplayTimelineLayout.labelWidth)
                ScreenplayOutlineScroller(scroll: scroll) { position.scrollTo(x: $0) }
                Slider(value: Binding(get: { log(pointsPerPage) }, set: { zoom(to: exp($0)) }),
                       in: log(ScreenplayTimelineLayout.minimumPointsPerPage)...log(ScreenplayTimelineLayout.maximumPointsPerPage))
                    .controlSize(.mini)
                    .frame(width: 80)
                    .padding(.horizontal, 8)
                    .accessibilityLabel("大纲缩放")
            }
            .frame(height: ScreenplayTimelineLayout.scrollerHeight)
            .background(ScreenplayPlanningPalette.scroller)
        }
        .frame(height: ScreenplayTimelineLayout.height(lanes: plan.lanes.count))
        .onAppear { controller.outlinePointsPerPage = pointsPerPage }
        .onChange(of: pointsPerPage) { _, value in controller.outlinePointsPerPage = value }
        .onDisappear {
            controller.timelineViewport = .zero
            controller.outlineLaneFrames = [:]
        }
        .alert("重命名泳道", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("名称", text: $renameText)
            Button("取消", role: .cancel) { renaming = nil }
            Button("好") {
                if let lane = renaming { controller.renameLane(lane.id, to: renameText) }
                renaming = nil
            }
        }
        .alert("更改目标页数", isPresented: $editingTarget) {
            TextField("页数", text: $targetText)
            Button("取消", role: .cancel) {}
            Button("好") {
                if let pages = Int(targetText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    controller.setOutlineTargetPages(pages)
                }
            }
        } message: {
            Text("这一集预计写多少页。大纲按这个长度画出页码。")
        }
        .accessibilityIdentifier("screenplay.episode-timeline")
    }

    private var actions: ScreenplayOutlineActions {
        ScreenplayOutlineActions(
            newBeat: { lane, page in
                controller.addBeat(episode: controller.outlineEpisode, lane: lane, start: page)
            },
            changeTarget: {
                targetText = String(controller.outlineTargetPages)
                editingTarget = true
            },
            canChangeTarget: controller.canChangeOutlineTarget,
            hide: onHide)
    }

    /// The left page stays where it is.
    private func zoom(to value: Double) {
        let old = pointsPerPage
        let next = ScreenplayTimelineLayout.clampedPointsPerPage(value)
        guard abs(next - old) > 0.01 else { return }
        let left = scroll.offset / old
        storedPointsPerPage = next
        position.scrollTo(x: left * next)
    }

    private func labels(_ lanes: [ScreenplayOutlineLane], episode: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(lanes.enumerated()), id: \.element.id) { index, lane in
                ScreenplayOutlineLaneLabel(controller: controller, lane: lane, index: index, count: lanes.count) {
                    renameText = lane.title
                    renaming = lane
                }
            }
            Text("第\(episode)集")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 8)
                .frame(height: ScreenplayTimelineLayout.rulerHeight)
                .help("大纲是正文里打开的这一集的；在侧栏换一集，这里就换成那一集的大纲。")
            Text("正文")
                .font(.custom("Courier", size: 10))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 8)
                .frame(height: ScreenplayTimelineLayout.scriptHeight)
        }
        .frame(width: ScreenplayTimelineLayout.labelWidth, alignment: .top)
        .background(ScreenplayPlanningPalette.chrome)
    }
}

/// What the outline's menus do beyond the plan itself.
private struct ScreenplayOutlineActions {
    var newBeat: (String, Double) -> Void
    var changeTarget: () -> Void
    var canChangeTarget: Bool
    var hide: () -> Void

    @ViewBuilder var trailingItems: some View {
        Divider()
        Button("更改目标页数…", action: changeTarget)
            .disabled(!canChangeTarget)
            .help(canChangeTarget ? "" : "短剧每集一页")
        Button("隐藏大纲编辑器", action: hide)
    }
}

/// A lane's name, set in as far as the lane is, with Final Draft's "…" menu
/// when the pointer is over it.
private struct ScreenplayOutlineLaneLabel: View {
    let controller: ScreenplayPlanningController
    let lane: ScreenplayOutlineLane
    let index: Int
    let count: Int
    let rename: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Text(lane.title)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(ScreenplayPlanningPalette.laneLabel)
                .lineLimit(1)
                .padding(.leading, 9 + Double(lane.indent) * 6)
            Spacer(minLength: 2)
            Menu {
                menuItems
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 9, weight: .bold))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.trailing, 4)
            .opacity(hovering ? 1 : 0)
            .accessibilityLabel("\(lane.title)泳道操作")
        }
        .frame(height: ScreenplayTimelineLayout.laneHeight)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu { menuItems }
        .overlay(alignment: .bottom) {
            ScreenplayPlanningPalette.separator.frame(height: 1).allowsHitTesting(false)
        }
    }

    @ViewBuilder private var menuItems: some View {
        let plan = controller.plan
        Button("添加泳道") { controller.addLane(after: lane.id) }
            .disabled(plan.lanes.count >= ScreenplayOutlineLane.maximumCount)
        Button("删除泳道") { controller.removeLane(lane.id) }
            .disabled(plan.lanes.count <= 1)
        if plan.canIndent(lane.id) || plan.canOutdent(lane.id) {
            Divider()
            if plan.canIndent(lane.id) {
                Button("缩进", systemImage: "increase.indent") { controller.indentLane(lane.id, by: 1) }
            }
            if plan.canOutdent(lane.id) {
                Button("取消缩进", systemImage: "decrease.indent") { controller.indentLane(lane.id, by: -1) }
            }
        }
        Divider()
        Button("重命名…", action: rename)
        if count > 1 {
            Divider()
            if index > 0 {
                Button("上移泳道", systemImage: "arrow.up") { controller.moveLane(lane.id, by: -1) }
            }
            if index < count - 1 {
                Button("下移泳道", systemImage: "arrow.down") { controller.moveLane(lane.id, by: 1) }
            }
        }
    }
}

/// The lanes' grid and the ruler, drawn for the part on screen only, so a
/// long outline zoomed in costs no more than a short one.
private struct ScreenplayOutlineBackdrop: View {
    let scroll: ScreenplayOutlineScroll
    let lanes: Int
    let pointsPerPage: Double

    var body: some View {
        let offset = scroll.offset
        Canvas { context, size in
            let laneHeight = ScreenplayTimelineLayout.laneHeight
            let lanesBottom = laneHeight * Double(lanes)
            let rulerBottom = lanesBottom + ScreenplayTimelineLayout.rulerHeight
            let firstPage = 1 + offset / pointsPerPage
            let lastPage = 1 + (offset + size.width) / pointsPerPage
            func x(_ page: Double) -> Double { (page - 1) * pointsPerPage - offset }

            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: lanesBottom)),
                         with: .color(ScreenplayPlanningPalette.lane))
            context.fill(Path(CGRect(x: 0, y: lanesBottom, width: size.width, height: size.height - lanesBottom)),
                         with: .color(ScreenplayPlanningPalette.chrome))
            var grid = Path()
            let gridStep = ScreenplayTimelineLayout.gridInterval(pointsPerPage: pointsPerPage)
            var page = ((firstPage - 1) / gridStep).rounded(.down) * gridStep + 1
            while page <= lastPage + gridStep {
                grid.move(to: CGPoint(x: x(page).rounded() + 0.5, y: 0))
                grid.addLine(to: CGPoint(x: x(page).rounded() + 0.5, y: lanesBottom))
                page += gridStep
            }
            context.stroke(grid, with: .color(ScreenplayPlanningPalette.laneGrid), lineWidth: 1)
            var separators = Path()
            for lane in 1...max(1, lanes) {
                let y = laneHeight * Double(lane) - 0.5
                separators.move(to: CGPoint(x: 0, y: y))
                separators.addLine(to: CGPoint(x: size.width, y: y))
            }
            separators.move(to: CGPoint(x: 0, y: rulerBottom + 0.5))
            separators.addLine(to: CGPoint(x: size.width, y: rulerBottom + 0.5))
            context.stroke(separators, with: .color(ScreenplayPlanningPalette.separator), lineWidth: 1)

            // Ticks every eighth of a page when there is room, taller at each page.
            var ticks = Path()
            let tickStep = ScreenplayTimelineLayout.tickInterval(pointsPerPage: pointsPerPage)
            let labelStep = ScreenplayTimelineLayout.labelInterval(pointsPerPage: pointsPerPage)
            page = ((firstPage - 1) / tickStep).rounded(.down) * tickStep + 1
            while page <= lastPage + tickStep {
                let whole = abs(page - page.rounded()) < 0.001
                let labelled = whole && (Int(page.rounded()) - 1) % labelStep == 0
                let half = abs(page * 2 - (page * 2).rounded()) < 0.001
                let height = labelled ? 9.0 : (whole ? 6.0 : (half ? 4.5 : 3.0))
                let tickX = x(page).rounded() + 0.5
                ticks.move(to: CGPoint(x: tickX, y: rulerBottom - 1))
                ticks.addLine(to: CGPoint(x: tickX, y: rulerBottom - 1 - height))
                if labelled {
                    let number = Int(page.rounded())
                    let text = Text(verbatim: "\(number)").font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(Color.secondary)
                    if tickX < 6 {
                        context.draw(text, at: CGPoint(x: tickX + 2, y: lanesBottom + 9), anchor: .leading)
                    } else {
                        context.draw(text, at: CGPoint(x: tickX, y: lanesBottom + 9), anchor: .center)
                    }
                }
                page += tickStep
            }
            context.stroke(ticks, with: .color(Color.secondary.opacity(0.8)), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}

/// One lane of the episode's outline: its cards where they start, and where
/// a dragged card would land.
private struct ScreenplayOutlineLaneRow: View {
    let controller: ScreenplayPlanningController
    let lane: ScreenplayOutlineLane
    let episode: Int
    let width: Double
    let pointsPerPage: Double
    let beats: [UUID: ScreenplayBeat]
    let actions: ScreenplayOutlineActions
    @State private var pointer = ScreenplayOutlinePointer()

    var body: some View {
        let slots = controller.plan.slots(episode: episode, lane: lane.id)
        let target = controller.timelineDropTarget.flatMap { $0.lane == lane.id ? $0 : nil }
        ZStack(alignment: .topLeading) {
            Color.clear
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    if case .active(let location) = phase { pointer.page = 1 + location.x / pointsPerPage }
                }
                .contextMenu {
                    Button("新建节拍") { actions.newBeat(lane.id, pointer.page) }
                    actions.trailingItems
                }
            if let target {
                UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 6.5,
                                       topTrailingRadius: 6.5)
                    .stroke(ScreenplayPlanningPalette.selection, lineWidth: 1.5)
                    .frame(width: max(4, target.length * pointsPerPage), height: ScreenplayTimelineLayout.barHeight)
                    .offset(x: (target.start - 1) * pointsPerPage, y: 1)
                    .allowsHitTesting(false)
            }
            ForEach(slots) { slot in
                if let beat = beats[slot.beatID] {
                    ScreenplayOutlineBar(controller: controller, beat: beat, slot: slot, pointsPerPage: pointsPerPage,
                                         actions: actions)
                }
            }
        }
        .frame(width: width, height: ScreenplayTimelineLayout.laneHeight, alignment: .topLeading)
        .help("把节拍板上的卡片拖到这一行，放在哪一页就从哪一页开始")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("screenplay-planning")) } action: { frame in
            controller.outlineLaneFrames[lane.id] = frame
        }
        .onDisappear { controller.outlineLaneFrames[lane.id] = nil }
    }
}

/// A card on the outline: a bar from the page it starts on, as long as the
/// pages it covers. Drag it to move it, drag either end to change its pages.
private struct ScreenplayOutlineBar: View {
    let controller: ScreenplayPlanningController
    let beat: ScreenplayBeat
    let slot: ScreenplayTimelineSlot
    let pointsPerPage: Double
    let actions: ScreenplayOutlineActions
    @State private var offset = CGSize.zero
    @State private var dragging = false
    @State private var grab = 0.0
    /// Start and length while an end is held; saved on release.
    @State private var resizing: (start: Double, length: Double)?
    @State private var hovering = false
    @State private var showsPreview = false

    private var title: String { beat.title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var start: Double { resizing?.start ?? slot.start }
    private var length: Double { resizing?.length ?? slot.length }
    private static let edge = 5.0

    var body: some View {
        let width = max(4, length * pointsPerPage)
        let handles = width >= Self.edge * 4
        HStack(spacing: 0) {
            if handles { edgeHandle(leading: true) }
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(beat.color.fill == nil ? Color.primary : Color.black.opacity(0.85))
                .lineLimit(1)
                .padding(.leading, handles ? 0 : 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(movePan)
                .onTapGesture { controller.selectOnTimeline(beat.id) }
            if handles { edgeHandle(leading: false) }
        }
        .frame(width: width, height: ScreenplayTimelineLayout.barHeight)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 6.5,
                                   topTrailingRadius: 6.5)
                .fill(beat.color.fill ?? ScreenplayPlanningPalette.bar)
                .opacity(dragging ? 0.85 : 1)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 6.5,
                                          topTrailingRadius: 6.5))
        .overlay {
            if controller.selectionOnTimeline, controller.selectedBeatID == beat.id {
                UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 6.5,
                                       topTrailingRadius: 6.5)
                    .strokeBorder(ScreenplayPlanningPalette.selection, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .shadow(color: .black.opacity(dragging ? 0.3 : 0), radius: 4, y: 2)
        .offset(x: (start - 1) * pointsPerPage + offset.width, y: 1 + offset.height)
        .zIndex(dragging ? 1 : 0)
        .onHover { inside in
            hovering = inside
            if !inside { showsPreview = false }
        }
        .task(id: hovering) {
            guard hovering else { return }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, hovering, !dragging, resizing == nil else { return }
            showsPreview = true
        }
        .popover(isPresented: $showsPreview, arrowEdge: .bottom) {
            ScreenplayBeatPreview(beat: beat, goal: controller.plan.goalText(of: beat.id, episode: controller.outlineEpisode))
        }
        .contextMenu {
            Button("新建节拍") { actions.newBeat(slot.lane, slot.end) }
            Divider()
            Button("显示") { show() }
            Button("移除") { controller.unplace(beat.id) }
            Divider()
            ScreenplayBeatColorPalette(color: beat.color) { controller.setColor(beat.id, $0) }
            actions.trailingItems
        }
        .accessibilityLabel("\(controller.plan.laneTitle(slot.lane))：\(title.isEmpty ? "未命名节拍" : title)，第"
                            + (controller.plan.pageRange(of: beat.id) ?? "") + "页")
    }

    private var movePan: ScreenplayStablePan {
        ScreenplayStablePan(space: "screenplay-timeline", locationSpace: "screenplay-planning") { delta, location in
            if !dragging {
                dragging = true
                showsPreview = false
                controller.beginTimelineDrag(beat.id)
                grab = controller.grabPages(beat.id, at: CGPoint(x: location.x - delta.width, y: location.y - delta.height))
            }
            offset = delta
            controller.updateTimelineDrop(beat.id, at: location, grab: grab)
        } onEnd: { _, location in
            controller.updateTimelineDrop(beat.id, at: location, grab: grab)
            let moved = controller.dropOnTimeline(beat.id)
            finishDrag(animated: !moved)
        } onCancel: {
            finishDrag(animated: true)
        }
    }

    /// Either end changes the pages the card covers, in eighths of a page;
    /// the other end stays.
    private func edgeHandle(leading: Bool) -> some View {
        Color.clear
            .frame(width: Self.edge)
            .contentShape(Rectangle())
            .pointerStyle(.frameResize(position: leading ? .leading : .trailing))
            .gesture(ScreenplayStablePan(space: "screenplay-timeline",
                cursor: NSCursor.frameResize(position: leading ? .leading(relativeTo: .leftToRight)
                                                               : .trailing(relativeTo: .leftToRight), directions: .all)) { delta, _ in
                if resizing == nil {
                    showsPreview = false
                    controller.selectOnTimeline(beat.id)
                }
                resizing = proposed(delta.width, leading: leading)
            } onEnd: { delta, _ in
                let next = proposed(delta.width, leading: leading)
                resizing = nil
                if next.start != slot.start || next.length != slot.length {
                    controller.resizeOnTimeline(beat.id, start: next.start, length: next.length)
                }
            } onCancel: {
                resizing = nil
            })
            .help("左右拖动，改这张卡片的页数")
    }

    private func proposed(_ dx: Double, leading: Bool) -> (start: Double, length: Double) {
        let pages = dx / pointsPerPage
        guard leading else { return (slot.start, ScreenplayTimelineSlot.clampedLength(slot.length + pages)) }
        let start = min(ScreenplayTimelineSlot.clampedStart(slot.start + pages), slot.end - ScreenplayTimelineSlot.step)
        return (start, ScreenplayTimelineSlot.clampedLength(slot.end - start))
    }

    /// Final Draft's 显示: the card on the board. A 资料 entry is not on the
    /// board, so it opens on the 资料 page.
    private func show() {
        if beat.templateArea != nil {
            UserDefaults.standard.set(ScreenplayPlanningMode.board.rawValue, forKey: "storymentor.planning.mode")
            controller.focus(beat.id)
        } else {
            controller.select(beat.id)
            controller.revealBeatID = beat.id
        }
    }

    private func finishDrag(animated: Bool) {
        dragging = false
        controller.endTimelineDrag()
        if animated {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) { offset = .zero }
        } else {
            offset = .zero
        }
    }
}

/// The open episode's scenes as written, each as long as its text runs.
private struct ScreenplayOutlineScriptStrip: View {
    let scenes: [ScreenplayOutlineScript.Scene]
    let width: Double
    let pointsPerPage: Double

    var body: some View {
        let starts = scenes.reduce(into: [Double]()) { result, scene in
            result.append((result.last ?? 0) + scene.pages)
        }
        ZStack(alignment: .topLeading) {
            ForEach(Array(scenes.enumerated()), id: \.offset) { index, scene in
                Text(scene.hasHeading ? scene.heading : "")
                    .font(.custom("Courier", size: 9).bold())
                    .lineLimit(1)
                    .padding(.horizontal, 3)
                    .frame(width: max(2, scene.pages * pointsPerPage - 1), height: ScreenplayTimelineLayout.scriptHeight - 3,
                           alignment: .leading)
                    .background(ScreenplayPlanningPalette.lane)
                    .overlay(Rectangle().stroke(ScreenplayPlanningPalette.laneGrid, lineWidth: 1))
                    .clipped()
                    .offset(x: (index == 0 ? 0 : starts[index - 1]) * pointsPerPage, y: 1.5)
                    .help(scene.hasHeading ? scene.heading + (scene.summary.isEmpty ? "" : "\n" + scene.summary)
                          : "这段正文还没有场景标题")
            }
        }
        .frame(width: width, height: ScreenplayTimelineLayout.scriptHeight, alignment: .topLeading)
    }
}

/// The outline's own scroller, beside the zoom as in Final Draft.
private struct ScreenplayOutlineScroller: View {
    let scroll: ScreenplayOutlineScroll
    let scrollTo: (Double) -> Void
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geometry in
            let track = max(1, geometry.size.width - 8)
            let content = max(scroll.contentWidth, 1)
            let visible = min(scroll.visibleWidth, content)
            let thumb = min(track, max(24, track * visible / content))
            let range = max(0, content - visible)
            let x = range > 0 ? (track - thumb) * min(1, max(0, scroll.offset / range)) : 0
            Capsule()
                .fill(Color.secondary.opacity(0.5))
                .frame(width: thumb, height: 7)
                .offset(x: 4 + x, y: (geometry.size.height - 7) / 2)
                .opacity(range > 0 ? 1 : 0)
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    if dragStart == nil { dragStart = scroll.offset }
                    let perPoint = range / max(1, track - thumb)
                    scrollTo(min(range, max(0, (dragStart ?? 0) + value.translation.width * perPoint)))
                }.onEnded { _ in dragStart = nil })
        }
    }
}

/// A card as Final Draft shows it over the outline: title, text and where it
/// sits.
struct ScreenplayBeatPreview: View {
    let beat: ScreenplayBeat
    let goal: String?

    var body: some View {
        let colored = beat.color.fill != nil
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(beat.title.isEmpty ? "节拍标题" : beat.title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(beat.title.isEmpty ? ScreenplayPlanningPalette.placeholder
                                     : (colored ? Color.black : Color.primary))
                Spacer(minLength: 8)
                if let goal { ScreenplayBeatGoal(text: goal, colored: colored) }
            }
            Text(beat.body.isEmpty ? "内容" : beat.body)
                .font(.system(size: 12))
                .foregroundStyle(beat.body.isEmpty ? ScreenplayPlanningPalette.placeholder
                                 : (colored ? Color.black : Color.primary))
                .lineLimit(4)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: ScreenplayBeat.defaultWidth, height: ScreenplayBeat.defaultHeight, alignment: .topLeading)
        .background(beat.color.fill ?? ScreenplayPlanningPalette.card)
    }
}

/// Where a card sits on an outline, at its top right: "目标：4 – 5⅛".
struct ScreenplayBeatGoal: View {
    let text: String
    let colored: Bool

    var body: some View {
        let parts = text.split(separator: "：", maxSplits: 1).map(String.init)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if parts.count == 2 {
                Text(parts[0] + "：").font(.system(size: 8).italic())
            }
            Text(parts.last ?? text).font(.system(size: 12, weight: .semibold).italic())
        }
        .foregroundStyle(colored ? Color.black : Color.primary)
        .lineLimit(1)
    }
}

/// Final Draft's row of colour swatches in a menu.
struct ScreenplayBeatColorPalette: View {
    let color: ScreenplayBeatColor
    let choose: (ScreenplayBeatColor) -> Void

    var body: some View {
        Picker("颜色", selection: Binding(get: { color }, set: { choose($0) })) {
            ForEach(ScreenplayBeatColor.allCases) { swatch in
                Label(swatch.title, systemImage: swatch == .none ? "circle.slash" : "circle.fill")
                    .tint(swatch.fill ?? .secondary)
                    .tag(swatch)
            }
        }
        .pickerStyle(.palette)
    }
}

extension ScreenplayStoryPlan {
    /// The card's place on an outline as its corner shows it: "目标：4 – 5⅛"
    /// on the open episode's outline, "第3集：4 – 5⅛" on another's.
    func goalText(of beatID: UUID, episode: Int) -> String? {
        guard let slot = slot(for: beatID), let number = slot.episode else { return nil }
        let range = ScreenplayTimelineSlot.pageFraction(slot.start) + " – " + ScreenplayTimelineSlot.pageFraction(slot.end)
        return (number == episode ? "目标" : "第\(number)集") + "：" + range
    }
}
