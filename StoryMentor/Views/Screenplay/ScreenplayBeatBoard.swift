import AppKit
import SwiftUI

/// The board's measures, as Final Draft's Beat Board has them.
nonisolated enum ScreenplayBeatBoardLayout {
    /// A grid line every 40 points; cards snap to it.
    static let grid = 40.0
    static let minimumZoom = 0.25
    static let maximumZoom = 2.0
}

/// The free board, as Final Draft's Beat Board: cards on a grid, double-click
/// anywhere for a new one. Nothing here reaches a request until it is dragged
/// onto the outline above; 资料 has its own page.
struct ScreenplayBeatBoard: View {
    let controller: ScreenplayPlanningController
    @AppStorage("storymentor.board.zoom") private var storedZoom = 1.0
    @FocusState private var isBoardFocused: Bool

    private var zoom: Double {
        min(ScreenplayBeatBoardLayout.maximumZoom, max(ScreenplayBeatBoardLayout.minimumZoom, storedZoom))
    }

    /// Untyped cards only. A typed card is 资料 and lives on the 资料 page.
    private var boardBeats: [ScreenplayBeat] {
        controller.plan.beats.filter { $0.templateArea == nil }
    }

    var body: some View {
        let beats = boardBeats
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let extent = boardExtent(beats)
                let width = max(geometry.size.width / zoom, extent.width)
                let height = max(geometry.size.height / zoom, extent.height)
                ScrollViewReader { scroll in
                    ScrollView([.horizontal, .vertical]) {
                        ZStack(alignment: .topLeading) {
                            ScreenplayBeatBoardGrid()
                                .contentShape(Rectangle())
                                .gesture(SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture())
                                    .onEnded { event in
                                        switch event {
                                        case .first(let tap):
                                            isBoardFocused = false
                                            controller.addBeat(at: tap.location)
                                        case .second:
                                            controller.flushTextEdits()
                                            controller.activeTextBeatID = nil
                                            controller.selectedBeatID = nil
                                            controller.selectedConnectionID = nil
                                            isBoardFocused = true
                                        }
                                    })
                                .onContinuousHover(coordinateSpace: .local) { phase in
                                    if case .active(let location) = phase { controller.boardPointer = location }
                                }
                                .contextMenu { boardMenu }
                            connections(beats)
                            ForEach(beats) { beat in
                                ScreenplayBeatCard(beat: beat, zoom: zoom, controller: controller)
                                    .offset(x: beat.x, y: beat.y)
                                    .id(beat.id)
                            }
                        }
                        .coordinateSpace(.named("beat-board"))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("screenplay-planning")) } action: {
                            controller.boardContentFrame = $0
                        }
                        .frame(width: width, height: height, alignment: .topLeading)
                        .scaleEffect(zoom, anchor: .topLeading)
                        .frame(width: width * zoom, height: height * zoom, alignment: .topLeading)
                    }
                    .scrollDisabled(controller.boardDragActive)
                    .scrollClipDisabled(controller.boardDragActive)
                    .background(ScreenplayPlanningPalette.board)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("screenplay-planning")) } action: {
                        controller.boardViewport = $0
                    }
                    .onChange(of: controller.revealBeatID) { _, id in
                        if let id { withAnimation { scroll.scrollTo(id, anchor: .center) } }
                    }
                }
                .overlay {
                    if beats.isEmpty {
                        Text("双击新建节拍")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(ScreenplayPlanningPalette.hint)
                            .allowsHitTesting(false)
                    }
                }
            }
            bottomBar
        }
        .focusable()
        .focused($isBoardFocused)
        .focusEffectDisabled()
        .focusedValue(\.screenplayBoardController, controller.activeTextBeatID == nil ? controller : nil)
        .onDeleteCommand { deleteSelection() }
        .onChange(of: controller.selectedBeatID) { _, id in
            if id != nil, controller.activeTextBeatID == nil { isBoardFocused = true }
        }
        .accessibilityIdentifier("screenplay.beat-board")
    }

    private func deleteSelection() {
        if controller.selectedConnectionID != nil {
            controller.deleteSelectedConnection()
        } else if let id = controller.selectedBeatID {
            controller.deleteBeat(id)
        }
    }

    /// Final Draft keeps the board's zoom at its foot; connecting says so there.
    private var bottomBar: some View {
        HStack(spacing: 8) {
            if let source = controller.connectingFrom,
               let beat = controller.plan.beats.first(where: { $0.id == source }) {
                Text("从「\(beat.title.isEmpty ? "节拍" : beat.title)」连线：点击目标节拍")
                Button("取消") { controller.connectingFrom = nil }
                    .buttonStyle(.borderless)
            }
            Spacer(minLength: 4)
            Slider(value: Binding(get: { zoom }, set: { storedZoom = ($0 * 20).rounded() / 20 }),
                   in: ScreenplayBeatBoardLayout.minimumZoom...ScreenplayBeatBoardLayout.maximumZoom)
                .controlSize(.mini)
                .frame(width: 96)
                .accessibilityLabel("节拍板缩放")
            Text("\(Int((zoom * 100).rounded()))%")
                .monospacedDigit()
                .frame(width: 36, alignment: .trailing)
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(ScreenplayPlanningPalette.chrome)
        .overlay(alignment: .top) { ScreenplayPlanningPalette.separator.frame(height: 1) }
    }

    /// Final Draft's board menu: a new card where the pointer is, paste, and the grid.
    @ViewBuilder private var boardMenu: some View {
        Button("新建节拍") { controller.addBeat(at: controller.boardPointer) }
        Divider()
        Button("剪切") {}.disabled(true)
        Button("拷贝") {}.disabled(true)
        Button("粘贴") { controller.pasteBeat(at: controller.boardPointer) }
            .disabled(!controller.canPasteBeat)
        Divider()
        Toggle("吸附网格", isOn: Binding(
            get: { controller.plan.snapsToGrid },
            set: { value in controller.change { $0.snapsToGrid = value } }
        ))
    }

    /// The board stays at least as large as the card being resized, so
    /// shrinking it does not pull the board out from under the pointer.
    private func boardExtent(_ beats: [ScreenplayBeat]) -> CGSize {
        var maxX = 0.0
        var maxY = 0.0
        for beat in beats {
            var frame = beat.boardFrame
            if controller.resizingBeatID == beat.id, let preview = controller.resizePreviewFrame { frame = frame.union(preview) }
            maxX = max(maxX, frame.maxX)
            maxY = max(maxY, frame.maxY)
        }
        return CGSize(width: maxX + ScreenplayBeatBoardLayout.grid * 3, height: maxY + ScreenplayBeatBoardLayout.grid * 3)
    }

    private func displayed(_ beat: ScreenplayBeat) -> ScreenplayBeat {
        guard controller.resizingBeatID == beat.id, let frame = controller.resizePreviewFrame else { return beat }
        var copy = beat
        copy.x = frame.minX
        copy.y = frame.minY
        copy.width = frame.width
        copy.height = frame.height
        return copy
    }

    private func connections(_ shown: [ScreenplayBeat]) -> some View {
        let beats = Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0) })
        return ZStack {
            ForEach(controller.plan.connections) { link in
                if let source = beats[link.sourceID], let target = beats[link.targetID] {
                    BeatConnectionLink(link: link, source: displayed(source), target: displayed(target),
                                       selected: controller.selectedConnectionID == link.id,
                                       select: {
                                           isBoardFocused = true
                                           controller.selectConnection(link.id)
                                       },
                                       recolor: { controller.recolorConnection(link.id, color: $0) },
                                       reverse: { controller.reverseConnection(link.id) },
                                       toggleBidirectional: { controller.toggleBidirectional(link.id) },
                                       delete: { controller.deleteConnection(link.id) })
                }
            }
        }
    }
}

/// The board's lines, every 40 points across and down.
private struct ScreenplayBeatBoardGrid: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ScreenplayPlanningPalette.board))
            var lines = Path()
            let step = ScreenplayBeatBoardLayout.grid
            for x in stride(from: step, to: size.width, by: step) {
                lines.addRect(CGRect(x: x - 1, y: 0, width: 2, height: size.height))
            }
            for y in stride(from: step, to: size.height, by: step) {
                lines.addRect(CGRect(x: 0, y: y - 1, width: size.width, height: 2))
            }
            context.fill(lines, with: .color(ScreenplayPlanningPalette.boardGrid))
        }
    }
}

private struct BeatConnector {
    var from: CGPoint
    var to: CGPoint
    var leave: CGVector
    var approach: CGVector

    static func between(source: ScreenplayBeat, target: ScreenplayBeat) -> BeatConnector {
        let sourceBox = source.boardFrame
        let targetBox = target.boardFrame
        let dx = targetBox.midX - sourceBox.midX
        let dy = targetBox.midY - sourceBox.midY
        let horizontal = abs(dx) >= abs(dy)
        let from: CGPoint
        let to: CGPoint
        let leave: CGVector
        let approach: CGVector
        if horizontal {
            if dx >= 0 {
                from = CGPoint(x: sourceBox.maxX, y: sourceBox.midY)
                to = CGPoint(x: targetBox.minX, y: targetBox.midY)
                leave = CGVector(dx: 1, dy: 0)
                approach = CGVector(dx: -1, dy: 0)
            } else {
                from = CGPoint(x: sourceBox.minX, y: sourceBox.midY)
                to = CGPoint(x: targetBox.maxX, y: targetBox.midY)
                leave = CGVector(dx: -1, dy: 0)
                approach = CGVector(dx: 1, dy: 0)
            }
        } else if dy >= 0 {
            from = CGPoint(x: sourceBox.midX, y: sourceBox.maxY)
            to = CGPoint(x: targetBox.midX, y: targetBox.minY)
            leave = CGVector(dx: 0, dy: 1)
            approach = CGVector(dx: 0, dy: -1)
        } else {
            from = CGPoint(x: sourceBox.midX, y: sourceBox.minY)
            to = CGPoint(x: targetBox.midX, y: targetBox.maxY)
            leave = CGVector(dx: 0, dy: -1)
            approach = CGVector(dx: 0, dy: 1)
        }
        return BeatConnector(from: from, to: to, leave: leave, approach: approach)
    }

    func curve(bidirectional: Bool) -> Path {
        let distance = hypot(to.x - from.x, to.y - from.y)
        let bend = min(150, max(42, distance * 0.42))
        let tipInset: CGFloat = 11
        let start = bidirectional
            ? CGPoint(x: from.x + leave.dx * tipInset, y: from.y + leave.dy * tipInset)
            : from
        let end = CGPoint(x: to.x + approach.dx * tipInset, y: to.y + approach.dy * tipInset)
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end,
                      control1: CGPoint(x: start.x + leave.dx * bend, y: start.y + leave.dy * bend),
                      control2: CGPoint(x: end.x + approach.dx * bend, y: end.y + approach.dy * bend))
        return path
    }

    var arrow: Path { arrowHead(tip: to, pointing: CGVector(dx: -approach.dx, dy: -approach.dy)) }
    var sourceArrow: Path { arrowHead(tip: from, pointing: CGVector(dx: -leave.dx, dy: -leave.dy)) }

    private func arrowHead(tip: CGPoint, pointing: CGVector) -> Path {
        let angle = atan2(pointing.dy, pointing.dx)
        let length: CGFloat = 11
        let width: CGFloat = 6.5
        func point(_ localX: CGFloat, _ localY: CGFloat) -> CGPoint {
            CGPoint(x: tip.x + localX * cos(angle) - localY * sin(angle),
                    y: tip.y + localX * sin(angle) + localY * cos(angle))
        }
        var path = Path()
        path.move(to: point(0, 0))
        path.addLine(to: point(-length, width))
        path.addQuadCurve(to: point(-length, -width), control: point(-length * 0.62, 0))
        path.closeSubpath()
        return path
    }
}

private struct BeatConnectionLink: View {
    let link: ScreenplayBeatConnection
    let source: ScreenplayBeat
    let target: ScreenplayBeat
    let selected: Bool
    let select: () -> Void
    let recolor: (ScreenplayBeatColor?) -> Void
    let reverse: () -> Void
    let toggleBidirectional: () -> Void
    let delete: () -> Void

    var body: some View {
        let connector = BeatConnector.between(source: source, target: target)
        let startTint = link.color?.tint ?? source.color.tint
        let endTint = link.color?.tint ?? target.color.tint
        let curve = connector.curve(bidirectional: link.bidirectional)
        ZStack {
            Canvas { context, _ in
                let halo = GraphicsContext.Shading.color(startTint.opacity(selected ? 0.30 : 0.14))
                context.stroke(curve, with: halo, style: StrokeStyle(lineWidth: selected ? 8 : 5.5, lineCap: .round))
                let shading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [startTint.opacity(0.72), endTint]),
                    startPoint: connector.from,
                    endPoint: connector.to)
                context.stroke(curve, with: shading, style: StrokeStyle(lineWidth: selected ? 2.3 : 1.55, lineCap: .round))
                context.fill(connector.arrow, with: .color(endTint))
                if link.bidirectional {
                    context.fill(connector.sourceArrow, with: .color(startTint))
                }
            }
            .allowsHitTesting(false)
            curve.stroke(Color.clear, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .contentShape(curve.stroke(style: StrokeStyle(lineWidth: 16, lineCap: .round)))
        }
        .onTapGesture { select() }
        .contextMenu {
            Button("逆转方向", action: reverse)
            Button(link.bidirectional ? "取消双向箭头" : "双向箭头", action: toggleBidirectional)
            Divider()
            Menu("线条颜色") {
                Button("跟随节拍") { recolor(nil) }
                Divider()
                ForEach(ScreenplayBeatColor.allCases) { color in
                    Button {
                        recolor(color)
                    } label: {
                        Label(color.title, systemImage: link.color == color ? "checkmark" : "circle.fill")
                    }
                }
            }
            Button("删除连线", role: .destructive, action: delete)
        }
        .accessibilityLabel("连线")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// An edge or corner of a card that resizes it.
private nonisolated enum BeatResizeEdge: CaseIterable {
    case top, bottom, leading, trailing, topLeading, topTrailing, bottomLeading, bottomTrailing

    var movesLeft: Bool { self == .leading || self == .topLeading || self == .bottomLeading }
    var movesRight: Bool { self == .trailing || self == .topTrailing || self == .bottomTrailing }
    var movesTop: Bool { self == .top || self == .topLeading || self == .topTrailing }
    var movesBottom: Bool { self == .bottom || self == .bottomLeading || self == .bottomTrailing }
    var isCorner: Bool { (movesLeft || movesRight) && (movesTop || movesBottom) }

    var alignment: Alignment {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        }
    }

    @MainActor var pointer: FrameResizePosition {
        switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        }
    }

    @MainActor var cursor: NSCursor {
        let position: NSCursor.FrameResizePosition = switch self {
        case .top: .top
        case .bottom: .bottom
        case .leading: .left
        case .trailing: .right
        case .topLeading: .topLeft
        case .topTrailing: .topRight
        case .bottomLeading: .bottomLeft
        case .bottomTrailing: .bottomRight
        }
        return NSCursor.frameResize(position: position, directions: .all)
    }

    /// The card's frame with this edge moved by `delta`.
    func frame(_ frame: CGRect, moved delta: CGSize) -> CGRect {
        var left = frame.minX, right = frame.maxX, top = frame.minY, bottom = frame.maxY
        if movesLeft { left = min(left + delta.width, right - ScreenplayBeat.minWidth) }
        if movesRight { right = max(right + delta.width, left + ScreenplayBeat.minWidth) }
        if movesTop { top = min(top + delta.height, bottom - ScreenplayBeat.minHeight) }
        if movesBottom { bottom = max(bottom + delta.height, top + ScreenplayBeat.minHeight) }
        left = max(0, left)
        top = max(0, top)
        return CGRect(x: left, y: top, width: min(ScreenplayBeat.maxWidth, right - left),
                      height: min(ScreenplayBeat.maxHeight, bottom - top))
    }
}

/// A card as Final Draft draws one: flat, its colour or the board's grey,
/// title and text, and where it sits on an outline at its top right. Click
/// picks it, double-click edits its words, drag moves it, any edge resizes it.
private struct ScreenplayBeatCard: View {
    let beat: ScreenplayBeat
    let zoom: Double
    let controller: ScreenplayPlanningController
    @FocusState private var focusedField: Field?
    @State private var isDragging = false
    @State private var dragDelta = CGSize.zero
    @State private var dragBoardFrame = CGRect.zero
    @State private var resizeFrame: CGRect?
    @State private var lastTap: TimeInterval?
    private enum Field: Hashable { case title, body }

    private var selected: Bool { controller.selectedBeatID == beat.id }
    private var editing: Bool { focusedField != nil }
    private var isLifted: Bool { controller.draggingBeatID == beat.id }
    /// 拖进大纲时卡片缩成横条大小，露出下面的落点框，作者才看得见会落在哪一页。
    private var shrinksOntoOutline: Bool { isLifted && controller.timelineDropTarget != nil }
    private var isLinkTarget: Bool { controller.dragHoverBeatID == beat.id }
    private var frame: CGRect { resizeFrame ?? beat.boardFrame }
    /// Board points, so the edge stays about as wide on screen at any zoom.
    private var edgeWidth: Double { 6 / max(zoom, 0.25) }
    private var colored: Bool { beat.color.fill != nil }
    private var ink: Color { colored ? Color.black : Color.primary }
    /// The card as the model has it this instant. Text fields read it, not the
    /// `beat` this view was built with: every keystroke changes the plan and
    /// redraws the board, and a redraw from the older copy would put back the
    /// text from before the last keystroke, losing it.
    private var liveBeat: ScreenplayBeat { controller.plan.beats.first { $0.id == beat.id } ?? beat }

    var body: some View {
        let goal = controller.plan.goalText(of: beat.id, episode: controller.outlineEpisode)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    if liveBeat.title.isEmpty {
                        Text("节拍标题")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(ScreenplayPlanningPalette.placeholder)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: Binding(
                        get: { liveBeat.title }, set: { controller.editText(beat.id, title: $0) }
                    ), axis: .vertical)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(ink)
                        .lineLimit(1...3)
                        .textFieldStyle(.plain)
                        .focused($focusedField, equals: .title)
                        .onSubmit { focusedField = .body }
                        .disabled(controller.isReadOnly(beat))
                        .accessibilityLabel("节拍标题")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let goal { ScreenplayBeatGoal(text: goal, colored: colored) }
            }
            ZStack(alignment: .topLeading) {
                if liveBeat.body.isEmpty {
                    Text("内容")
                        .font(.system(size: 12))
                        .foregroundStyle(ScreenplayPlanningPalette.placeholder)
                        .allowsHitTesting(false)
                }
                TextEditor(text: Binding(get: { liveBeat.body }, set: { controller.editText(beat.id, body: $0) }))
                    .font(.system(size: 12))
                    .foregroundStyle(ink)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    // The editor sets its text 5 points in; the title is not.
                    .padding(.leading, -5)
                    .focused($focusedField, equals: .body)
                    .disabled(controller.isReadOnly(beat))
                    .accessibilityLabel("内容")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        // Words are edited only after a double-click; until then the card
        // takes every click and drag.
        .allowsHitTesting(editing)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: frame.width, height: frame.height, alignment: .topLeading)
        .background(beat.color.fill ?? ScreenplayPlanningPalette.card)
        .clipped()
        .overlay {
            if selected || isLinkTarget {
                Rectangle().strokeBorder(ScreenplayPlanningPalette.selection, lineWidth: 3).allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        // One tap gesture tells a double-click from a click itself, so a click
        // picks the card at once and the second click is never also a pick.
        .gesture(SpatialTapGesture().onEnded { tap($0.location) }, isEnabled: !editing)
        // Always attached: switching it off would rebuild the text fields and
        // drop the focus that switched it off.
        .gesture(cardPan)
        .overlay { resizeEdges }
        .shadow(color: .black.opacity(isLifted ? 0.35 : 0), radius: 12, y: 6)
        .scaleEffect(shrinksOntoOutline ? 0.2 : 1, anchor: .topLeading)
        .opacity(shrinksOntoOutline ? 0.85 : 1)
        .animation(.easeOut(duration: 0.12), value: shrinksOntoOutline)
        .offset(x: frame.minX - beat.x + dragDelta.width, y: frame.minY - beat.y + dragDelta.height)
        .animation(isDragging ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: dragDelta)
        .zIndex(isLifted || isLinkTarget || resizeFrame != nil || editing ? 3 : 0)
        .onChange(of: focusedField) { _, field in
            controller.flushTextEdits()
            if field != nil { controller.activeTextBeatID = beat.id }
            else if controller.activeTextBeatID == beat.id { controller.activeTextBeatID = nil }
            if field != nil {
                if controller.connectingFrom != nil { controller.select(beat.id); focusedField = nil }
                else { controller.selectedBeatID = beat.id }
            }
        }
        .task(id: controller.focusTitleBeatID) {
            guard controller.focusTitleBeatID == beat.id else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            focusedField = .title
            // Taken once. Left in place, coming back to the board would select
            // the whole title again and the next key would replace it.
            controller.focusTitleBeatID = nil
        }
        .contextMenu { cardMenu }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("节拍：\(beat.title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Final Draft's card menu, then what this board adds: 资料 and links.
    @ViewBuilder private var cardMenu: some View {
        Menu("对齐所选") {
            Button("对齐网格") { controller.alignToGrid(beat.id) }
        }
        if controller.plan.slot(for: beat.id)?.episode != nil {
            Button("移出大纲") { controller.unplace(beat.id) }
        }
        Divider()
        Button("剪切") { controller.cutBeat(beat.id) }
            .disabled(controller.isReadOnly(beat))
        Button("拷贝") { controller.copyBeat(beat.id) }
        Button("粘贴") { controller.pasteBeat(at: controller.boardPointer) }
            .disabled(!controller.canPasteBeat)
        Divider()
        ScreenplayBeatColorPalette(color: beat.color) { controller.setColor(beat.id, $0) }
        Divider()
        if beat.workshopCardID == nil {
            Menu("转为资料") {
                ScreenplayBeatTemplateItems { area in
                    guard controller.addTemplate(area, replacing: beat.id) != nil else { return }
                    // It is 资料 now and has left the board; show it where it went.
                    UserDefaults.standard.set(ScreenplayPlanningMode.board.rawValue, forKey: "storymentor.planning.mode")
                }
            }
            .help("变成资料页里的一条资料，标题和内容不变；它会离开节拍板")
        }
        Button("从此节拍连线") { controller.connectingFrom = beat.id }
        let links = controller.plan.connections.filter { $0.sourceID == beat.id || $0.targetID == beat.id }
        if !links.isEmpty {
            Menu("移除连线") {
                ForEach(links) { link in
                    let other = link.sourceID == beat.id ? link.targetID : link.sourceID
                    Button(controller.plan.beats.first(where: { $0.id == other }).map { $0.title.isEmpty ? "节拍" : $0.title } ?? "节拍") {
                        controller.deleteConnection(link.id)
                    }
                }
            }
        }
        Divider()
        Button(beat.workshopCardID == nil ? "删除节拍" : "归档节拍", role: .destructive) { controller.deleteBeat(beat.id) }
            .disabled(controller.isReadOnly(beat))
    }

    /// Every edge and corner resizes, as on Final Draft's board; nothing is drawn there.
    private var resizeEdges: some View {
        ZStack {
            ForEach(BeatResizeEdge.allCases, id: \.self) { edge in
                // A side runs the card's length; a corner is twice as deep.
                let depth = edge.isCorner ? edgeWidth * 2 : edgeWidth
                Color.clear
                    .frame(width: edge.movesLeft || edge.movesRight ? depth : nil,
                           height: edge.movesTop || edge.movesBottom ? depth : nil)
                    .contentShape(Rectangle())
                    .pointerStyle(.frameResize(position: edge.pointer))
                    .gesture(resizePan(edge))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge.alignment)
                    .zIndex(edge.isCorner ? 1 : 0)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("调整节拍大小")
        .accessibilityIdentifier("screenplay.beat-resize")
    }

    private func resizePan(_ edge: BeatResizeEdge) -> ScreenplayStablePan {
        ScreenplayStablePan(space: "beat-board", cursor: edge.cursor) { delta, _ in
            if resizeFrame == nil {
                focusedField = nil
                controller.selectedBeatID = beat.id
                controller.selectedConnectionID = nil
                controller.beginBoardDrag()
                controller.resizingBeatID = beat.id
            }
            let next = edge.frame(beat.boardFrame, moved: delta)
            resizeFrame = next
            controller.resizePreviewFrame = next
        } onEnd: { delta, _ in
            finishResize(edge.frame(beat.boardFrame, moved: delta))
        } onCancel: {
            guard resizeFrame != nil else { return }
            finishResize(nil)
        }
    }

    private func finishResize(_ proposed: CGRect?) {
        resizeFrame = nil
        controller.resizePreviewFrame = nil
        controller.resizingBeatID = nil
        controller.endBoardDrag()
        if let proposed { controller.resizeBeat(beat.id, to: proposed) }
    }

    private func tap(_ location: CGPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastTap, now - last <= NSEvent.doubleClickInterval {
            lastTap = nil
            edit(at: location)
        } else {
            lastTap = now
            selectForKeyboard()
        }
    }

    /// The words under the double-click: the title or the text.
    private func edit(at location: CGPoint) {
        guard !controller.isReadOnly(beat) else { selectForKeyboard(); return }
        controller.select(beat.id)
        focusedField = location.y < 30 ? .title : .body
    }

    private func selectForKeyboard() {
        focusedField = nil
        controller.focusTitleBeatID = nil
        controller.claimKeyboard()
        controller.select(beat.id)
    }

    /// Board points of the card, less its edges, where a press moves it.
    private var dragArea: CGRect {
        beat.boardFrame.insetBy(dx: edgeWidth, dy: edgeWidth)
    }

    private var cardPan: ScreenplayStablePan {
        ScreenplayStablePan(space: "beat-board", locationSpace: "screenplay-planning", accepts: { point in
            !self.editing && self.dragArea.contains(point)
        }) { delta, location in
            if !isDragging {
                isDragging = true
                dragBoardFrame = controller.boardContentFrame
                controller.beginBoardDrag()
                controller.select(beat.id)
            }
            dragDelta = delta
            controller.updateBoardDrag(beat.id, at: location, boardFrame: dragBoardFrame, zoom: zoom)
        } onEnd: { _, location in
            isDragging = false
            controller.updateBoardDrag(beat.id, at: location, boardFrame: dragBoardFrame, zoom: zoom)
            let boardPoint = ScreenplayPlanningController.boardPoint(
                fromPlanning: location, boardFrame: dragBoardFrame, zoom: zoom)
            // The outline sits over the board's scrolled-away top, so a drop there
            // puts the card on the outline and never moves or links it under it.
            let scheduled = controller.dropOnTimeline(beat.id)
            if !scheduled, let target = controller.beatID(atBoardPoint: boardPoint, excluding: beat.id) {
                controller.change { $0.connect(beat.id, to: target) }
            } else if !scheduled, controller.boardViewport.contains(location) {
                controller.moveBeat(beat.id, to: CGPoint(x: beat.x + dragDelta.width, y: beat.y + dragDelta.height))
                dragDelta = .zero
                controller.endBoardDrag()
                return
            }
            returnDragHome()
        } onCancel: {
            isDragging = false
            returnDragHome()
        }
    }

    private func returnDragHome() {
        controller.dragHoverBeatID = nil
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            dragDelta = .zero
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(320))
            controller.endBoardDrag()
        }
    }
}

/// 添加 by the 资料 groups: a blank entry of each type.
struct ScreenplayBeatTemplateItems: View {
    let action: (WorkshopArea) -> Void
    var body: some View {
        ForEach(StoryMaterialGroup.allCases) { group in
            Menu(group.title, systemImage: group.icon) {
                ForEach(group.areas) { area in
                    Button(area.title, systemImage: area.icon) { action(area) }
                }
            }
        }
    }
}
